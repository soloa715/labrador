// Package fakelab runs a pretend homelab on one machine, for end-to-end
// tests of the app without real infrastructure:
//
//   - a coordination server (Tailscale's testcontrol, standing in for
//     Tailscale or Headscale) with a DERP relay,
//   - a tailnet machine called "sonarr" serving HTTP on :8989,
//   - a WireGuard server at 10.99.0.1 serving HTTP on :8096, with a client
//     config ready to paste into the app.
//
// It is test infrastructure, not part of the app.
package fakelab

import (
	"context"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httptest"
	"os"

	"golang.org/x/crypto/curve25519"
	"tailscale.com/derp/derpserver"
	"tailscale.com/ipn/store/mem"
	"tailscale.com/net/netns"
	"tailscale.com/tailcfg"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/tsnet"
	"tailscale.com/types/key"
	"tailscale.com/types/logger"

	"github.com/soloa715/labrador/core/wg"
)

// MagicDNS is the fake tailnet's MagicDNS suffix.
const MagicDNS = "tail-lab.ts.net"

// Lab is a running fake lab.
type Lab struct {
	ControlURL string
	SonarrIP   string
	// WireGuardClientConfig is a wg-quick config for the app.
	WireGuardClientConfig string
	closers               []func()
}

// Close stops everything.
func (l *Lab) Close() {
	for i := len(l.closers) - 1; i >= 0; i-- {
		l.closers[i]()
	}
}

// Start brings the lab up on 127.0.0.1.
func Start(ctx context.Context, logf logger.Logf) (*Lab, error) {
	if logf == nil {
		logf = logger.Discard
	}
	l := &Lab{}
	netns.SetEnabled(false)

	// DERP relay. Peers use it to find each other; direct UDP on loopback
	// usually takes over right after.
	d := derpserver.New(key.NewNode(), logger.Discard)
	derp := httptest.NewUnstartedServer(derpserver.Handler(d))
	derp.Config.ErrorLog = log.New(io.Discard, "", 0)
	derp.Config.TLSNextProto = map[string]func(*http.Server, *tls.Conn, http.Handler){}
	derp.StartTLS()
	l.closers = append(l.closers, derp.Close)
	derpPort := derp.Listener.Addr().(*net.TCPAddr).Port

	control := &testcontrol.Server{
		DERPMap: &tailcfg.DERPMap{Regions: map[tailcfg.DERPRegionID]*tailcfg.DERPRegion{
			1: {RegionID: 1, RegionCode: "lab", Nodes: []*tailcfg.DERPNode{{
				Name: "1", RegionID: 1, HostName: "127.0.0.1", IPv4: "127.0.0.1", IPv6: "none",
				DERPPort: derpPort, STUNPort: -1, InsecureForTests: true,
			}}},
		}},
		DNSConfig:      &tailcfg.DNSConfig{Proxied: true},
		MagicDNSDomain: MagicDNS,
		Logf:           logger.Discard,
	}
	control.HTTPTestServer = httptest.NewUnstartedServer(control)
	control.HTTPTestServer.Start()
	l.closers = append(l.closers, control.HTTPTestServer.Close)
	l.ControlURL = control.HTTPTestServer.URL

	dir, err := os.MkdirTemp("", "fakelab-*")
	if err != nil {
		l.Close()
		return nil, err
	}
	l.closers = append(l.closers, func() { os.RemoveAll(dir) })
	s := &tsnet.Server{Dir: dir, ControlURL: l.ControlURL, Hostname: "sonarr", Store: new(mem.Store), Ephemeral: true, Logf: logger.Discard, UserLogf: logf}
	st, err := s.Up(ctx)
	if err != nil {
		l.Close()
		return nil, fmt.Errorf("fakelab: sonarr node: %w", err)
	}
	l.closers = append(l.closers, func() { s.Close() })
	l.SonarrIP = st.TailscaleIPs[0].String()
	ln, err := s.Listen("tcp", ":8989")
	if err != nil {
		l.Close()
		return nil, err
	}
	go http.Serve(ln, page("Sonarr (fake) over the tailnet"))

	// WireGuard "router" with a service behind it.
	srvPriv, srvPub := keypair()
	cliPriv, cliPub := keypair()
	udp, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		l.Close()
		return nil, err
	}
	port := udp.LocalAddr().(*net.UDPAddr).Port
	udp.Close()
	home, err := wg.Parse(fmt.Sprintf("[Interface]\nPrivateKey = %s\nAddress = 10.99.0.1/32\n[Peer]\nPublicKey = %s\nAllowedIPs = 10.99.0.2/32\n", srvPriv, cliPub))
	if err != nil {
		l.Close()
		return nil, err
	}
	ht, err := wg.StartListening(home, port, logf)
	if err != nil {
		l.Close()
		return nil, err
	}
	l.closers = append(l.closers, func() { ht.Close() })
	wln, err := ht.Net().ListenTCP(&net.TCPAddr{Port: 8096})
	if err != nil {
		l.Close()
		return nil, err
	}
	go http.Serve(wln, page("Jellyfin (fake) over WireGuard"))
	l.WireGuardClientConfig = fmt.Sprintf("[Interface]\nPrivateKey = %s\nAddress = 10.99.0.2/32\n\n[Peer]\nPublicKey = %s\nAllowedIPs = 10.99.0.0/24\nEndpoint = 127.0.0.1:%d\nPersistentKeepalive = 25\n", cliPriv, srvPub, port)
	return l, nil
}

func page(title string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Server", "fakelab")
		fmt.Fprintf(w, `<!doctype html><title>%s</title><body style="font-family:sans-serif;background:#0e1014;color:#e8eaf0;padding:2rem"><h1>%s</h1><p>Host: %s · Path: %s</p></body>`, title, title, r.Host, r.URL.Path)
	})
}

func keypair() (priv, pub string) {
	var k [32]byte
	rand.Read(k[:])
	k[0] &= 248
	k[31] = (k[31] & 127) | 64
	p, _ := curve25519.X25519(k[:], curve25519.Basepoint)
	return base64.StdEncoding.EncodeToString(k[:]), base64.StdEncoding.EncodeToString(p)
}
