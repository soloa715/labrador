package proxy

import (
	"context"
	"crypto/tls"
	"encoding/base64"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	xproxy "golang.org/x/net/proxy"
)

var direct = (&net.Dialer{}).DialContext

func hello(t *testing.T, tlsOn bool) *httptest.Server {
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Proxy-Authorization") != "" {
			t.Errorf("proxy credentials leaked to upstream")
		}
		io.WriteString(w, "hello "+r.URL.Path)
	})
	var s *httptest.Server
	if tlsOn {
		s = httptest.NewTLSServer(h)
	} else {
		s = httptest.NewServer(h)
	}
	t.Cleanup(s.Close)
	return s
}

func get(t *testing.T, c *http.Client, u string) (int, string) {
	t.Helper()
	resp, err := c.Get(u)
	if err != nil {
		t.Fatalf("GET %s: %v", u, err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(b)
}

func listen(t *testing.T) *Server {
	p, err := Listen(direct, NewToken(), t.Logf)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { p.Close() })
	return p
}

func TestHTTPForward(t *testing.T) {
	up := hello(t, false)
	p := listen(t)
	pu, _ := url.Parse(p.HTTPURL())
	c := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
	for i := 0; i < 3; i++ { // keep-alive reuse
		code, body := get(t, c, up.URL+"/x")
		if code != 200 || body != "hello /x" {
			t.Fatalf("got %d %q", code, body)
		}
	}
}

func TestHTTPConnect(t *testing.T) {
	up := hello(t, true)
	p := listen(t)
	pu, _ := url.Parse(p.HTTPURL())
	c := &http.Client{Transport: &http.Transport{
		Proxy:           http.ProxyURL(pu),
		TLSClientConfig: &tls.Config{InsecureSkipVerify: true},
	}}
	code, body := get(t, c, up.URL+"/secure")
	if code != 200 || body != "hello /secure" {
		t.Fatalf("got %d %q", code, body)
	}
}

func TestSOCKS5(t *testing.T) {
	up := hello(t, false)
	p := listen(t)
	d, err := xproxy.SOCKS5("tcp", p.Addr(), &xproxy.Auth{User: User, Password: p.Token()}, xproxy.Direct)
	if err != nil {
		t.Fatal(err)
	}
	c := &http.Client{Transport: &http.Transport{
		DialContext: func(ctx context.Context, n, a string) (net.Conn, error) {
			return d.(xproxy.ContextDialer).DialContext(ctx, n, a)
		},
	}}
	code, body := get(t, c, up.URL+"/socks")
	if code != 200 || body != "hello /socks" {
		t.Fatalf("got %d %q", code, body)
	}
}

func TestRejectsWithoutToken(t *testing.T) {
	up := hello(t, false)
	p := listen(t)
	pu, _ := url.Parse("http://" + p.Addr())
	c := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
	code, _ := get(t, c, up.URL)
	if code != http.StatusProxyAuthRequired {
		t.Fatalf("no token: got %d, want 407", code)
	}
	pu, _ = url.Parse("http://labrador:wrong@" + p.Addr())
	c = &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
	code, _ = get(t, c, up.URL)
	if code != http.StatusProxyAuthRequired {
		t.Fatalf("bad token: got %d, want 407", code)
	}

	d, _ := xproxy.SOCKS5("tcp", p.Addr(), &xproxy.Auth{User: User, Password: "wrong"}, xproxy.Direct)
	if _, err := d.Dial("tcp", strings.TrimPrefix(up.URL, "http://")); err == nil {
		t.Fatal("SOCKS with bad token succeeded")
	}
}

func TestBadGateway(t *testing.T) {
	p, err := Listen(func(context.Context, string, string) (net.Conn, error) {
		return nil, io.EOF
	}, NewToken(), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	pu, _ := url.Parse(p.HTTPURL())
	c := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
	code, _ := get(t, c, "http://nowhere.invalid/")
	if code != http.StatusBadGateway {
		t.Fatalf("got %d, want 502", code)
	}
}

func TestWebSocketUpgrade(t *testing.T) {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Proxy-Authorization") != "" {
			t.Errorf("proxy credentials leaked to upstream")
		}
		if r.Header.Get("Upgrade") != "websocket" || !strings.EqualFold(r.Header.Get("Connection"), "upgrade") ||
			r.URL.Path != "/ws" || r.Header.Get("Origin") != "http://panel" {
			t.Errorf("handshake changed: %s %v", r.URL, r.Header)
		}
		c, rw, err := w.(http.Hijacker).Hijack()
		if err != nil {
			t.Error(err)
			return
		}
		defer c.Close()
		io.WriteString(c, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
		line, _ := rw.ReadString('\n')
		io.WriteString(c, "echo "+line)
	}))
	t.Cleanup(up.Close)
	p := listen(t)
	pu, _ := url.Parse(p.HTTPURL())
	c, err := net.Dial("tcp", pu.Host)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	pass, _ := pu.User.Password()
	auth := base64.StdEncoding.EncodeToString([]byte(pu.User.Username() + ":" + pass))
	io.WriteString(c, "GET "+up.URL+"/ws HTTP/1.1\r\nHost: x\r\nOrigin: http://panel\r\nProxy-Authorization: Basic "+auth+
		"\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\nhi\n")
	b, _ := io.ReadAll(c)
	if s := string(b); !strings.HasPrefix(s, "HTTP/1.1 101") || !strings.HasSuffix(s, "echo hi\n") {
		t.Fatalf("got %q", s)
	}
}
