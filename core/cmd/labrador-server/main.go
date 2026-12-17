// Command labrador-server is the Labrador home server: an admin sets up
// the homelab's services once from the app, and everyone who joins with
// an invite code gets them, without ever seeing the API keys.
//
//	labrador-server -data /data -listen :8470
//
// With TS_AUTHKEY set it also joins the tailnet as "labrador" (or
// -hostname) and serves there, and reaches services over the tailnet.
//
// Locked out? `labrador-server invite` and `labrador-server token` make an
// admin invite or token straight from the data directory (see admin.go).
package main

import (
	"context"
	"errors"
	"flag"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/soloa715/labrador/core/server"
	"github.com/soloa715/labrador/core/tailnet"
)

func main() {
	if len(os.Args) > 1 && (os.Args[1] == "invite" || os.Args[1] == "token") {
		os.Exit(runAdmin(os.Args[1], os.Args[2:]))
	}
	listen := flag.String("listen", env("LABRADOR_LISTEN", ":8470"), "address to serve on (empty: tailnet only)")
	data := flag.String("data", env("LABRADOR_DATA", "./labrador-data"), "directory for the server's state")
	name := flag.String("name", env("LABRADOR_NAME", ""), "name shown in the app (default Home)")
	setup := flag.String("setup-code", env("LABRADOR_SETUP_CODE", ""), "first admin's setup code (default: random, printed)")
	hostname := flag.String("hostname", env("TS_HOSTNAME", "labrador"), "name on the tailnet")
	control := flag.String("control-url", env("TS_CONTROL_URL", ""), "Headscale URL (default Tailscale)")
	watch := flag.Duration("watch", envDuration("LABRADOR_WATCH", time.Minute), "how often to check services for notifications (0: never)")
	docker := flag.String("docker", env("LABRADOR_DOCKER", "/var/run/docker.sock"), "Docker socket to share as \"Docker on this server\" (empty: none)")
	flag.Parse()

	if err := checkWritable(*data); err != nil {
		log.Fatalf("labrador-server: %v", err)
	}
	store, code, err := server.Open(*data, *name, *setup)
	if err != nil {
		log.Fatalf("labrador-server: %v", err)
	}
	srv := &server.Server{Store: store}
	if *docker != "" {
		if fi, err := os.Stat(*docker); err == nil && fi.Mode()&os.ModeSocket != 0 {
			srv.DockerSocket = *docker
			log.Printf("labrador-server: sharing Docker from %s (safe calls only)", *docker)
		}
	}

	var lns []net.Listener
	if key := os.Getenv("TS_AUTHKEY"); key != "" {
		node, err := tailnet.Start(tailnet.Config{
			ControlURL: *control, AuthKey: key, Hostname: *hostname,
			StateDir: filepath.Join(*data, "tailnet"), Logf: log.Printf,
		})
		if err != nil {
			log.Fatalf("labrador-server: tailnet: %v", err)
		}
		defer node.Close()
		ln, err := node.Listen("tcp", ":80")
		if err != nil {
			log.Fatalf("labrador-server: tailnet listen: %v", err)
		}
		lns = append(lns, ln)
		// Reach services over the tailnet when they are on it, and
		// the host network otherwise.
		host := &net.Dialer{Timeout: 10 * time.Second}
		srv.Dial = func(ctx context.Context, network, addr string) (net.Conn, error) {
			h, _, _ := net.SplitHostPort(addr)
			if ip, err := netip.ParseAddr(h); (err == nil && node.ClaimsIP(ip)) || node.ClaimsName(h) {
				return node.DialContext(ctx, network, addr)
			}
			return host.DialContext(ctx, network, addr)
		}
		srv.Tailnet = func() server.TailnetInfo {
			ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			defer cancel()
			st, err := node.Status(ctx)
			if err != nil || st.Self == nil {
				return server.TailnetInfo{}
			}
			// The IPv4 address works whether or not MagicDNS is on.
			for _, ip := range st.Self.IPs {
				if !strings.Contains(ip, ":") {
					return server.TailnetInfo{URL: "http://" + ip, ControlURL: *control}
				}
			}
			return server.TailnetInfo{}
		}
		log.Printf("labrador-server: on the tailnet as http://%s", *hostname)
	}
	if *listen != "" {
		ln, err := net.Listen("tcp", *listen)
		if err != nil {
			log.Fatalf("labrador-server: %v", err)
		}
		lns = append(lns, ln)
		log.Printf("labrador-server: listening on %s", ln.Addr())
	}
	if len(lns) == 0 {
		log.Fatal("labrador-server: nothing to listen on: set -listen or TS_AUTHKEY")
	}
	if code != "" {
		log.Printf("labrador-server: no admin yet. In the Labrador app, open Settings, Labrador server, and enter this setup code: %s", code)
	}

	ctx, stopWatch := context.WithCancel(context.Background())
	defer stopWatch()
	if *watch > 0 {
		go srv.Watch(ctx, *watch)
	}

	hs := &http.Server{Handler: srv, ReadHeaderTimeout: 20 * time.Second}
	errs := make(chan error, len(lns))
	for _, ln := range lns {
		go func() { errs <- hs.Serve(ln) }()
	}
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	select {
	case <-stop:
	case err := <-errs:
		if !errors.Is(err, http.ErrServerClosed) {
			log.Printf("labrador-server: %v", err)
		}
	}
	stopWatch()
	sctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = hs.Shutdown(sctx)
}

func envDuration(k string, def time.Duration) time.Duration {
	if v := os.Getenv(k); v != "" {
		if d, err := time.ParseDuration(v); err == nil {
			return d
		}
		log.Printf("labrador-server: %s=%q isn't a duration like 1m; using %s", k, v, def)
	}
	return def
}

func env(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}
