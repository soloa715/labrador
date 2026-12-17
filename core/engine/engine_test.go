package engine

import (
	"context"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"tailscale.com/ipn/store/mem"
	"tailscale.com/net/netns"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"

	"github.com/soloa715/labrador/core/tailnet"
)

const magicDNS = "tail-lab.ts.net"

// startControl runs an in-process coordination server and DERP relay, the
// same way tsnet's own tests do. It stands in for Tailscale or Headscale.
func startControl(t *testing.T) string {
	netns.SetEnabled(false)
	t.Cleanup(func() { netns.SetEnabled(true) })
	derpMap := integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1")
	control := &testcontrol.Server{
		DERPMap:        derpMap,
		DNSConfig:      &tailcfg.DNSConfig{Proxied: true},
		MagicDNSDomain: magicDNS,
		Logf:           logger.Discard,
	}
	control.HTTPTestServer = httptest.NewUnstartedServer(control)
	control.HTTPTestServer.Start()
	t.Cleanup(control.HTTPTestServer.Close)
	return control.HTTPTestServer.URL
}

// startLabNode is a machine in the user's lab running a service on :8989.
func startLabNode(t *testing.T, ctx context.Context, controlURL string) string {
	s := &tsnet.Server{
		Dir:        t.TempDir(),
		ControlURL: controlURL,
		Hostname:   "sonarr",
		Store:      new(mem.Store),
		Ephemeral:  true,
		Logf:       logger.Discard,
	}
	t.Cleanup(func() { s.Close() })
	st, err := s.Up(ctx)
	if err != nil {
		t.Fatal(err)
	}
	ln, err := s.Listen("tcp", ":8989")
	if err != nil {
		t.Fatal(err)
	}
	go http.Serve(ln, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, "sonarr over tailnet: "+r.Host)
	}))
	return st.TailscaleIPs[0].String()
}

func TestTailnetEndToEnd(t *testing.T) {
	if testing.Short() {
		t.Skip("starts a control server and two tailnet nodes")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	controlURL := startControl(t)
	labIP := startLabNode(t, ctx, controlURL)

	e := New()
	defer e.Stop()
	pi, err := e.Start()
	if err != nil {
		t.Fatal(err)
	}
	if err := e.TailnetUp(tailnet.Config{ControlURL: controlURL, Hostname: "labrador-test", Ephemeral: true}); err != nil {
		t.Fatal(err)
	}

	// Wait until the node is Running and sees the lab peer.
	var st Status
	for {
		st = e.Status(ctx)
		if st.Tailnet != nil && st.Tailnet.State == "Running" && len(st.Tailnet.Peers) > 0 {
			break
		}
		select {
		case <-ctx.Done():
			t.Fatalf("tailnet never came up: %+v", st.Tailnet)
		case <-time.After(200 * time.Millisecond):
		}
	}
	if p := st.Tailnet.Peers[0]; p.Name != "sonarr" || p.IPs[0] != labIP {
		t.Fatalf("peer = %+v", p)
	}

	pu, _ := url.Parse(pi.HTTPURL)
	client := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}, Timeout: 30 * time.Second}
	for _, target := range []string{
		"http://" + labIP + ":8989/",           // 100.x IP
		"http://sonarr." + magicDNS + ":8989/", // MagicDNS FQDN
		"http://sonarr:8989/",                  // bare MagicDNS name
	} {
		resp, err := client.Get(target)
		if err != nil {
			t.Fatalf("GET %s: %v", target, err)
		}
		b, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		if !strings.HasPrefix(string(b), "sonarr over tailnet") {
			t.Fatalf("GET %s: %d %q", target, resp.StatusCode, b)
		}
	}

	// The probe and the forwarder use the same route.
	pr := e.Probe(ctx, "http://sonarr:8989/")
	if pr.Route != tailnet.Name || pr.Status != 200 {
		t.Fatalf("probe = %+v", pr)
	}
	fi, err := e.Forward("http://sonarr:8989", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp, err := (&http.Client{Jar: newJar()}).Get(fi.URL)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if string(b) != "sonarr over tailnet: sonarr:8989" {
		t.Fatalf("forwarder: %q", b)
	}

	if err := e.TailnetDown(false); err != nil {
		t.Fatal(err)
	}
	if got := e.Router().Route(ctx, labIP+":8989"); got != "direct" {
		t.Fatalf("after down, route = %s", got)
	}
}

func TestDispatch(t *testing.T) {
	e := New()
	defer e.Stop()
	var env struct {
		OK     bool            `json:"ok"`
		Error  string          `json:"error"`
		Result json.RawMessage `json:"result"`
	}
	call := func(m, a string) {
		t.Helper()
		env.OK, env.Error, env.Result = false, "", nil
		if err := json.Unmarshal(Dispatch(e, m, []byte(a)), &env); err != nil {
			t.Fatal(err)
		}
	}
	call("start", "")
	var pi ProxyInfo
	json.Unmarshal(env.Result, &pi)
	if !env.OK || pi.Port == 0 || len(pi.Token) != 32 {
		t.Fatalf("start: %+v %s", env, env.Result)
	}
	call("status", "")
	if !env.OK || !strings.Contains(string(env.Result), `"proxy"`) {
		t.Fatalf("status: %s", env.Result)
	}
	call("wireguard.up", `{"config":"[Interface]\nPrivateKey = x"}`)
	if env.OK || env.Error == "" {
		t.Fatalf("bad wg config accepted")
	}
	call("route", `{"address":"100.100.1.1:80"}`)
	if !strings.Contains(string(env.Result), `"direct"`) {
		t.Fatalf("route with no tailnet: %s", env.Result)
	}
	call("nope", "")
	if env.OK {
		t.Fatal("unknown method accepted")
	}
}

func TestScanFindsOpenPorts(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			c.Close()
		}
	}()
	closed, _ := net.Listen("tcp", "127.0.0.1:0")
	closedAddr := closed.Addr().String()
	closed.Close()

	e := New()
	open := ln.Addr().String()
	got := e.Scan(context.Background(), []string{closedAddr, open, open}, time.Second)
	if len(got) != 1 || got[0] != open {
		t.Fatalf("scan = %v, want [%s]", got, open)
	}
	res := Dispatch(e, "scan", []byte(`{"targets":["`+open+`"],"timeoutMs":500}`))
	if !strings.Contains(string(res), open) {
		t.Fatalf("dispatch scan: %s", res)
	}
}
