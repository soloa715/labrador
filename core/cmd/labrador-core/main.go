// Command labrador-core runs the core on its own, for checking connectivity
// on a desktop without the Flutter app:
//
//	labrador-core -control-url https://headscale.example.com
//	labrador-core -wg-conf home.conf -probe http://192.168.1.10:8989
//
// It prints the proxy URL (point curl at it with -x) and the login URL when
// the tailnet needs one, then status every few seconds.
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"time"

	"github.com/soloa715/labrador/core/engine"
	"github.com/soloa715/labrador/core/tailnet"
)

func main() {
	controlURL := flag.String("control-url", "", "Tailscale/Headscale control URL (empty: Tailscale)")
	authKey := flag.String("authkey", os.Getenv("TS_AUTHKEY"), "pre-auth key (optional)")
	hostname := flag.String("hostname", "labrador-cli", "node name on the tailnet")
	stateDir := flag.String("state-dir", "", "where to keep node state (empty: in memory)")
	noTailnet := flag.Bool("no-tailnet", false, "don't start the tailnet node")
	wgConf := flag.String("wg-conf", "", "WireGuard wg-quick config file")
	probe := flag.String("probe", "", "URL to fetch once connected")
	every := flag.Duration("every", 5*time.Second, "status interval")
	flag.Parse()

	e := engine.New()
	pi, err := e.Start()
	if err != nil {
		log.Fatal(err)
	}
	fmt.Printf("proxy: %s\n       %s\n", pi.HTTPURL, pi.SOCKSURL)
	if !*noTailnet {
		if err := e.TailnetUp(tailnet.Config{ControlURL: *controlURL, AuthKey: *authKey, Hostname: *hostname, StateDir: *stateDir, Ephemeral: *stateDir == ""}); err != nil {
			log.Fatal(err)
		}
	}
	if *wgConf != "" {
		b, err := os.ReadFile(*wgConf)
		if err != nil {
			log.Fatal(err)
		}
		if err := e.WireGuardUp(string(b)); err != nil {
			log.Fatal(err)
		}
	}
	defer e.Stop()

	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt)
	t := time.NewTicker(*every)
	defer t.Stop()
	probed := false
	lastLogin := ""
	for {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		st := e.Status(ctx)
		cancel()
		if st.Tailnet != nil && st.Tailnet.LoginURL != "" && st.Tailnet.LoginURL != lastLogin {
			lastLogin = st.Tailnet.LoginURL
			fmt.Printf("\nlog in: %s\n\n", lastLogin)
		}
		b, _ := json.MarshalIndent(struct {
			Tailnet   any `json:"tailnet,omitempty"`
			WireGuard any `json:"wireguard,omitempty"`
			Runtime   any `json:"runtime"`
		}{st.Tailnet, st.WireGuard, st.Runtime}, "", "  ")
		fmt.Println(string(b))
		ready := st.Tailnet == nil || st.Tailnet.State == "Running"
		if *probe != "" && !probed && ready {
			probed = true
			ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
			r := e.Probe(ctx, *probe)
			cancel()
			b, _ := json.MarshalIndent(r, "", "  ")
			fmt.Printf("probe: %s\n", b)
		}
		select {
		case <-sig:
			return
		case <-t.C:
		}
	}
}
