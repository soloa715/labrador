package wg

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

// Name is the router transport name for WireGuard.
const Name = "wireguard"

// Tunnel is a running userspace WireGuard interface.
type Tunnel struct {
	cfg  *Config
	dev  *device.Device
	tnet *netstack.Net
	once sync.Once

	// Prefixes routed into the tunnel. A full-tunnel config (0.0.0.0/0)
	// claims every address that no earlier transport claimed.
	routes []netip.Prefix
	self   []netip.Prefix

	lastErr atomic.Value // string
}

// Start brings the tunnel up. It doesn't wait for a handshake; WireGuard is
// connectionless and handshakes on first packet.
func Start(cfg *Config, logf func(string, ...any)) (*Tunnel, error) {
	if logf == nil {
		logf = func(string, ...any) {}
	}
	var local []netip.Addr
	for _, p := range cfg.Addresses {
		local = append(local, p.Addr())
	}
	tdev, tnet, err := netstack.CreateNetTUN(local, cfg.DNS, cfg.MTU)
	if err != nil {
		return nil, fmt.Errorf("wireguard: netstack: %w", err)
	}
	t := &Tunnel{cfg: cfg, tnet: tnet, self: cfg.Addresses}
	lg := &device.Logger{
		Verbosef: func(string, ...any) {},
		Errorf: func(f string, a ...any) {
			msg := fmt.Sprintf(f, a...)
			t.lastErr.Store(msg)
			logf("wireguard: %s", msg)
		},
	}
	t.dev = device.NewDevice(tdev, conn.NewDefaultBind(), lg)
	ipc, err := cfg.uapi()
	if err != nil {
		t.dev.Close()
		return nil, err
	}
	if err := t.dev.IpcSet(ipc); err != nil {
		t.dev.Close()
		return nil, fmt.Errorf("wireguard: config: %w", err)
	}
	if err := t.dev.Up(); err != nil {
		t.dev.Close()
		return nil, fmt.Errorf("wireguard: up: %w", err)
	}
	for _, p := range cfg.Peers {
		t.routes = append(t.routes, p.AllowedIPs...)
	}
	return t, nil
}

func (c *Config) uapi() (string, error) {
	var b strings.Builder
	k, _ := keyHex(c.PrivateKey)
	fmt.Fprintf(&b, "private_key=%s\nreplace_peers=true\n", k)
	for _, p := range c.Peers {
		pk, _ := keyHex(p.PublicKey)
		fmt.Fprintf(&b, "public_key=%s\n", pk)
		if p.PresharedKey != "" {
			psk, _ := keyHex(p.PresharedKey)
			fmt.Fprintf(&b, "preshared_key=%s\n", psk)
		}
		if p.Endpoint != "" {
			ep, err := resolveEndpoint(p.Endpoint)
			if err != nil {
				return "", err
			}
			fmt.Fprintf(&b, "endpoint=%s\n", ep)
		}
		if p.PersistentKeepalive > 0 {
			fmt.Fprintf(&b, "persistent_keepalive_interval=%d\n", p.PersistentKeepalive)
		}
		b.WriteString("replace_allowed_ips=true\n")
		for _, a := range p.AllowedIPs {
			fmt.Fprintf(&b, "allowed_ip=%s\n", a)
		}
	}
	return b.String(), nil
}

func resolveEndpoint(ep string) (string, error) {
	host, port, err := net.SplitHostPort(ep)
	if err != nil {
		return "", fmt.Errorf("wireguard: endpoint %q: %w", ep, err)
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		return netip.AddrPortFrom(ip, mustPort(port)).String(), nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	ips, err := net.DefaultResolver.LookupNetIP(ctx, "ip", host)
	if err != nil || len(ips) == 0 {
		return "", fmt.Errorf("wireguard: resolve endpoint %q: %v", host, err)
	}
	// Prefer IPv4: many home connections still lack working IPv6.
	best := ips[0]
	for _, ip := range ips {
		if ip.Unmap().Is4() {
			best = ip.Unmap()
			break
		}
	}
	return netip.AddrPortFrom(best, mustPort(port)).String(), nil
}

func mustPort(s string) uint16 {
	var n uint16
	fmt.Sscan(s, &n)
	return n
}

// StartListening is Start with a fixed UDP listen port, for the server side
// of a tunnel (tests and the fake lab).
func StartListening(cfg *Config, port int, logf func(string, ...any)) (*Tunnel, error) {
	t, err := Start(cfg, logf)
	if err != nil {
		return nil, err
	}
	if err := t.dev.IpcSet(fmt.Sprintf("listen_port=%d\n", port)); err != nil {
		t.Close()
		return nil, err
	}
	return t, nil
}

// Name implements router.Transport.
func (t *Tunnel) Name() string { return Name }

// ClaimsIP implements router.Transport.
func (t *Tunnel) ClaimsIP(ip netip.Addr) bool {
	for _, p := range t.routes {
		if p.Contains(ip) {
			return true
		}
	}
	return false
}

// ClaimsName implements router.Transport. WireGuard has no names of its own;
// names reach it through LookupHost or the system resolver.
func (t *Tunnel) ClaimsName(string) bool { return false }

// LookupHost resolves host with the config's DNS servers, through the
// tunnel. It fails fast when the config has no DNS line.
func (t *Tunnel) LookupHost(ctx context.Context, host string) ([]string, error) {
	if len(t.cfg.DNS) == 0 {
		return nil, fmt.Errorf("wireguard: no DNS configured")
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	names := []string{host}
	if !strings.Contains(host, ".") {
		for _, s := range t.cfg.Search {
			names = append(names, host+"."+s)
		}
	}
	var lastErr error
	for _, n := range names {
		a, err := t.tnet.LookupContextHost(ctx, n)
		if err == nil && len(a) > 0 {
			return a, nil
		}
		lastErr = err
	}
	return nil, lastErr
}

// DialContext implements router.Transport.
func (t *Tunnel) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	return t.tnet.DialContext(ctx, network, address)
}

// Net exposes the tunnel's network stack (tests and diagnostics).
func (t *Tunnel) Net() *netstack.Net { return t.tnet }

// Status summarises the tunnel for the app.
type Status struct {
	Addresses []string     `json:"addresses"`
	DNS       []string     `json:"dns,omitempty"`
	Peers     []PeerStatus `json:"peers"`
	LastError string       `json:"lastError,omitempty"`
}

// PeerStatus is one peer's live state.
type PeerStatus struct {
	PublicKey     string    `json:"publicKey"`
	Endpoint      string    `json:"endpoint,omitempty"`
	AllowedIPs    []string  `json:"allowedIPs"`
	LastHandshake time.Time `json:"lastHandshake,omitzero"`
	RxBytes       int64     `json:"rxBytes"`
	TxBytes       int64     `json:"txBytes"`
}

// Status reads live counters from the device.
func (t *Tunnel) Status() Status {
	st := Status{}
	for _, a := range t.cfg.Addresses {
		st.Addresses = append(st.Addresses, a.String())
	}
	for _, d := range t.cfg.DNS {
		st.DNS = append(st.DNS, d.String())
	}
	if v, ok := t.lastErr.Load().(string); ok {
		st.LastError = v
	}
	live := map[string]*PeerStatus{}
	for _, p := range t.cfg.Peers {
		ps := PeerStatus{PublicKey: p.PublicKey, Endpoint: p.Endpoint}
		for _, a := range p.AllowedIPs {
			ps.AllowedIPs = append(ps.AllowedIPs, a.String())
		}
		st.Peers = append(st.Peers, ps)
		hk, _ := keyHex(p.PublicKey)
		live[hk] = &st.Peers[len(st.Peers)-1]
	}
	raw, err := t.dev.IpcGet()
	if err != nil {
		return st
	}
	var cur *PeerStatus
	var sec int64
	for _, line := range strings.Split(raw, "\n") {
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		switch k {
		case "public_key":
			cur = live[v]
		case "last_handshake_time_sec":
			fmt.Sscan(v, &sec)
			if cur != nil && sec > 0 {
				cur.LastHandshake = time.Unix(sec, 0).UTC()
			}
		case "rx_bytes":
			if cur != nil {
				fmt.Sscan(v, &cur.RxBytes)
			}
		case "tx_bytes":
			if cur != nil {
				fmt.Sscan(v, &cur.TxBytes)
			}
		}
	}
	return st
}

// Close tears the tunnel down.
func (t *Tunnel) Close() error {
	t.once.Do(func() { t.dev.Close() })
	return nil
}
