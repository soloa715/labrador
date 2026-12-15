// Package tailnet runs Labrador's embedded Tailscale node with tsnet. The
// node lives in the app's process and uses a userspace network stack, so it
// needs no VPN permission on any platform and only carries Labrador's own
// traffic. It works with Tailscale and with Headscale (set ControlURL).
package tailnet

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"sort"
	"strings"
	"sync"
	"time"

	"tailscale.com/client/local"
	"tailscale.com/feature/buildfeatures"
	"tailscale.com/ipn"
	"tailscale.com/ipn/store/mem"
	"tailscale.com/tsnet"
)

// Name is the router transport name for the tailnet.
const Name = "tailnet"

// Config starts a node.
type Config struct {
	// ControlURL is the coordination server; empty means Tailscale's.
	// Set it to a Headscale URL for Headscale.
	ControlURL string
	// AuthKey is an optional pre-auth key. Without one the node asks for
	// interactive login and Status reports the URL to open.
	AuthKey string
	// Hostname is the node's name on the tailnet.
	Hostname string
	// StateDir holds node state (machine and node keys). Empty keeps state
	// in memory only, which makes the node forget its login on restart.
	StateDir string
	// StateKey, when set (32 bytes), encrypts the node state in StateDir
	// with AES-256-GCM. The app keeps the key in the OS keychain.
	StateKey []byte
	// Ephemeral nodes are removed from the tailnet when they go offline.
	Ephemeral bool
	Logf      func(string, ...any)
}

// Node is a running embedded tailnet node.
type Node struct {
	srv *tsnet.Server
	lc  *local.Client

	ctx    context.Context
	cancel context.CancelFunc

	mu        sync.Mutex
	state     string
	loginURL  string
	errMsg    string
	suffix    string
	shortName map[string]bool // peer host labels, for bare names like "nas"
	asked     bool
}

var (
	cgnat     = netip.MustParsePrefix("100.64.0.0/10")
	tsULA     = netip.MustParsePrefix("fd7a:115c:a1e0::/48")
	errClosed = errors.New("tailnet: node closed")
)

// TelemetryCompiledIn reports whether this binary can upload logs to
// Tailscale's log service. Labrador release builds use the ts_omit_logtail
// tag so it is false.
const TelemetryCompiledIn = buildfeatures.HasLogTail

// Start brings up a node and returns immediately. Watch Status for
// NeedsLogin (with a login URL) and Running.
func Start(cfg Config) (*Node, error) {
	logf := cfg.Logf
	if logf == nil {
		logf = func(string, ...any) {}
	}
	hostname := cfg.Hostname
	if hostname == "" {
		hostname = "labrador"
	}
	srv := &tsnet.Server{
		Hostname:   hostname,
		ControlURL: cfg.ControlURL,
		AuthKey:    cfg.AuthKey,
		Ephemeral:  cfg.Ephemeral,
		Logf:       func(string, ...any) {},
		UserLogf:   logf,
	}
	if cfg.StateDir != "" {
		if err := os.MkdirAll(cfg.StateDir, 0o700); err != nil {
			return nil, err
		}
		srv.Dir = cfg.StateDir
		if len(cfg.StateKey) > 0 {
			st, err := NewEncryptedStore(cfg.StateDir, cfg.StateKey)
			if err != nil {
				return nil, err
			}
			srv.Store = st
		}
	} else {
		dir, err := os.MkdirTemp("", "labrador-tsnet-*")
		if err != nil {
			return nil, err
		}
		srv.Dir = dir
		srv.Store = new(mem.Store)
	}
	if err := srv.Start(); err != nil {
		return nil, fmt.Errorf("tailnet: start: %w", err)
	}
	lc, err := srv.LocalClient()
	if err != nil {
		srv.Close()
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	n := &Node{srv: srv, lc: lc, ctx: ctx, cancel: cancel, state: "Starting", shortName: map[string]bool{}}
	go n.watch(logf)
	return n, nil
}

func (n *Node) watch(logf func(string, ...any)) {
	for n.ctx.Err() == nil {
		w, err := n.lc.WatchIPNBus(n.ctx, ipn.NotifyInitialState)
		if err != nil {
			select {
			case <-n.ctx.Done():
				return
			case <-time.After(time.Second):
				continue
			}
		}
		for {
			not, err := w.Next()
			if err != nil {
				w.Close()
				break
			}
			n.mu.Lock()
			if not.State != nil {
				n.state = not.State.String()
			}
			if not.BrowseToURL != nil && *not.BrowseToURL != "" {
				n.loginURL = *not.BrowseToURL
			}
			if not.ErrMessage != nil {
				n.errMsg = *not.ErrMessage
			}
			needLogin := n.state == ipn.NeedsLogin.String() && n.loginURL == "" && !n.asked
			if needLogin {
				n.asked = true
			}
			if n.state == ipn.Running.String() {
				n.loginURL = ""
			}
			n.mu.Unlock()
			if needLogin {
				go func() {
					if err := n.lc.StartLoginInteractive(n.ctx); err != nil {
						logf("tailnet: start login: %v", err)
					}
				}()
			}
		}
	}
}

// Peer is one machine on the tailnet.
type Peer struct {
	Name    string   `json:"name"`    // short host label, e.g. "nas"
	DNSName string   `json:"dnsName"` // FQDN without trailing dot
	IPs     []string `json:"ips"`
	OS      string   `json:"os,omitempty"`
	Online  bool     `json:"online"`
	// Path is "direct <ip:port>", "derp <region>", "peer-relay" or "" when
	// no traffic has flowed yet.
	Path string `json:"path,omitempty"`
}

// Status is the node's state for the app.
type Status struct {
	State          string `json:"state"` // NoState, NeedsLogin, Starting, Running, Stopped…
	LoginURL       string `json:"loginURL,omitempty"`
	Error          string `json:"error,omitempty"`
	Self           *Peer  `json:"self,omitempty"`
	MagicDNSSuffix string `json:"magicDNSSuffix,omitempty"`
	Peers          []Peer `json:"peers"`
}

// Status asks the node for its current state and peer list.
func (n *Node) Status(ctx context.Context) (Status, error) {
	if n.ctx.Err() != nil {
		return Status{}, errClosed
	}
	st, err := n.lc.Status(ctx)
	if err != nil {
		return Status{}, err
	}
	out := Status{State: st.BackendState, Peers: []Peer{}}
	n.mu.Lock()
	out.LoginURL = n.loginURL
	out.Error = n.errMsg
	n.mu.Unlock()
	if out.LoginURL == "" && st.AuthURL != "" && st.BackendState != ipn.Running.String() {
		out.LoginURL = st.AuthURL
	}
	if st.CurrentTailnet != nil {
		out.MagicDNSSuffix = st.CurrentTailnet.MagicDNSSuffix
	}
	short := map[string]bool{}
	if st.Self != nil && len(st.Self.TailscaleIPs) > 0 {
		p := peerOf(st.Self.DNSName, st.Self.HostName, st.Self.OS, st.Self.TailscaleIPs, true, "")
		out.Self = &p
	}
	for _, ps := range st.Peer {
		path := ""
		switch {
		case ps.CurAddr != "":
			path = "direct " + ps.CurAddr
		case ps.PeerRelay != "":
			path = "peer-relay"
		case ps.Relay != "" && ps.Active:
			path = "derp " + ps.Relay
		}
		p := peerOf(ps.DNSName, ps.HostName, ps.OS, ps.TailscaleIPs, ps.Online, path)
		out.Peers = append(out.Peers, p)
		if p.Name != "" {
			short[strings.ToLower(p.Name)] = true
		}
	}
	sort.Slice(out.Peers, func(i, j int) bool { return out.Peers[i].Name < out.Peers[j].Name })
	// Keep the last known names when a status read comes back without
	// them (for example mid-reconnect), so routing doesn't flap to direct.
	n.mu.Lock()
	if out.MagicDNSSuffix != "" {
		n.suffix = strings.ToLower(out.MagicDNSSuffix)
	}
	if len(short) > 0 {
		n.shortName = short
	}
	n.mu.Unlock()
	return out, nil
}

func peerOf(dnsName, hostName, os string, ips []netip.Addr, online bool, path string) Peer {
	fqdn := strings.TrimSuffix(dnsName, ".")
	name, _, _ := strings.Cut(fqdn, ".")
	if name == "" {
		name = hostName
	}
	p := Peer{Name: name, DNSName: fqdn, OS: os, Online: online, Path: path}
	for _, ip := range ips {
		p.IPs = append(p.IPs, ip.String())
	}
	return p
}

// Name implements router.Transport.
func (n *Node) Name() string { return Name }

// ClaimsIP implements router.Transport: Tailscale's CGNAT and ULA ranges.
func (n *Node) ClaimsIP(ip netip.Addr) bool {
	return cgnat.Contains(ip) || tsULA.Contains(ip)
}

// ClaimsName implements router.Transport: MagicDNS names (FQDN or bare peer
// names such as "nas") go to the node, which resolves them itself.
func (n *Node) ClaimsName(host string) bool {
	h := strings.ToLower(strings.TrimSuffix(host, "."))
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.suffix != "" && strings.HasSuffix(h, "."+n.suffix) {
		return true
	}
	if !strings.Contains(h, ".") && n.shortName[h] {
		return true
	}
	return false
}

// DialContext implements router.Transport.
func (n *Node) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	return n.srv.Dial(ctx, network, address)
}

// Listen exposes a port on the node (tests and the optional agent).
func (n *Node) Listen(network, addr string) (net.Listener, error) {
	return n.srv.Listen(network, addr)
}

// Logout removes the node from the tailnet and forgets its keys.
func (n *Node) Logout(ctx context.Context) error {
	return n.lc.Logout(ctx)
}

// Close stops the node. Its state stays on disk for the next Start.
func (n *Node) Close() error {
	n.cancel()
	return n.srv.Close()
}
