// Package router decides which connection carries each dial.
//
// Labrador can be connected to a lab several ways at once (a tailnet, a
// WireGuard tunnel, the LAN or a public URL). Every outbound connection made
// by the app goes through one Router, which picks a transport per
// destination: the tailnet for 100.x addresses and MagicDNS names, WireGuard
// for addresses inside its AllowedIPs, and the device's own network for
// everything else.
package router

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"sync"
)

// Transport is one way of reaching hosts, such as a tailnet node or a
// WireGuard tunnel.
type Transport interface {
	// Name identifies the transport in status output ("tailnet", "wireguard").
	Name() string
	// ClaimsIP reports whether traffic to ip should use this transport.
	ClaimsIP(ip netip.Addr) bool
	// ClaimsName reports whether this transport resolves and dials host
	// itself (for example a MagicDNS name). Transports that return false
	// for every name still get traffic for names that resolve to an IP
	// they claim.
	ClaimsName(host string) bool
	DialContext(ctx context.Context, network, address string) (net.Conn, error)
}

// Resolver is implemented by transports that carry their own DNS servers,
// such as a WireGuard config with a DNS line pointing at a home resolver.
type Resolver interface {
	LookupHost(ctx context.Context, host string) ([]string, error)
}

// Direct is the route name used for the device's own network.
const Direct = "direct"

// Router picks a transport per destination. The zero value is not usable;
// call New.
type Router struct {
	mu         sync.RWMutex
	transports []Transport
	direct     net.Dialer
	resolver   *net.Resolver
}

// New returns a Router with no transports, which dials everything directly.
func New() *Router {
	return &Router{resolver: net.DefaultResolver}
}

// Set installs or replaces the transport with t's name. Transports are
// consulted in the order they were first added.
func (r *Router) Set(t Transport) {
	r.mu.Lock()
	defer r.mu.Unlock()
	for i, old := range r.transports {
		if old.Name() == t.Name() {
			r.transports[i] = t
			return
		}
	}
	r.transports = append(r.transports, t)
}

// Remove drops the transport called name, if present.
func (r *Router) Remove(name string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	out := r.transports[:0]
	for _, t := range r.transports {
		if t.Name() != name {
			out = append(out, t)
		}
	}
	r.transports = out
}

func (r *Router) snapshot() []Transport {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return append([]Transport(nil), r.transports...)
}

// Plan describes how a dial to host would be routed.
type Plan struct {
	Route string // transport name, or Direct
	Addr  string // host:port actually dialled (may be a resolved IP)
}

// Resolve works out the route for address (host:port) without dialling.
func (r *Router) Resolve(ctx context.Context, address string) ([]Plan, error) {
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return nil, err
	}
	ts := r.snapshot()

	if ip, err := netip.ParseAddr(host); err == nil {
		return []Plan{{Route: pickIP(ts, ip.Unmap()), Addr: address}}, nil
	}
	for _, t := range ts {
		if t.ClaimsName(host) {
			return []Plan{{Route: t.Name(), Addr: address}}, nil
		}
	}

	// Ask transports with their own DNS first (a home resolver reached
	// through WireGuard knows names the public DNS doesn't), then the system.
	var addrs []string
	for _, t := range ts {
		if res, ok := t.(Resolver); ok {
			if a, err := res.LookupHost(ctx, host); err == nil && len(a) > 0 {
				addrs = a
				break
			}
		}
	}
	if addrs == nil {
		// Keep the name for direct dials so the OS resolver (and Happy
		// Eyeballs) handles it, unless some transport claims one of its IPs.
		a, err := r.resolver.LookupHost(ctx, host)
		if err != nil {
			return nil, err
		}
		claimed := false
		for _, s := range a {
			if ip, err := netip.ParseAddr(s); err == nil && pickIP(ts, ip.Unmap()) != Direct {
				claimed = true
			}
		}
		if !claimed {
			return []Plan{{Route: Direct, Addr: address}}, nil
		}
		addrs = a
	}
	var plans []Plan
	for _, s := range addrs {
		ip, err := netip.ParseAddr(s)
		if err != nil {
			continue
		}
		plans = append(plans, Plan{Route: pickIP(ts, ip.Unmap()), Addr: net.JoinHostPort(ip.Unmap().String(), port)})
	}
	if len(plans) == 0 {
		return nil, fmt.Errorf("router: no usable address for %q", host)
	}
	return plans, nil
}

func pickIP(ts []Transport, ip netip.Addr) string {
	for _, t := range ts {
		if t.ClaimsIP(ip) {
			return t.Name()
		}
	}
	return Direct
}

func (r *Router) transport(name string) Transport {
	for _, t := range r.snapshot() {
		if t.Name() == name {
			return t
		}
	}
	return nil
}

// DialContext dials address over the transport chosen for it.
func (r *Router) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	plans, err := r.Resolve(ctx, address)
	if err != nil {
		return nil, err
	}
	var errs []error
	for _, p := range plans {
		var c net.Conn
		if p.Route == Direct {
			c, err = r.direct.DialContext(ctx, network, p.Addr)
		} else if t := r.transport(p.Route); t != nil {
			c, err = t.DialContext(ctx, network, p.Addr)
		} else {
			err = fmt.Errorf("transport %q went away", p.Route)
		}
		if err == nil {
			return c, nil
		}
		errs = append(errs, fmt.Errorf("%s via %s: %w", p.Addr, p.Route, err))
	}
	return nil, errors.Join(errs...)
}

// Route returns the transport name that a dial to address would use.
func (r *Router) Route(ctx context.Context, address string) string {
	plans, err := r.Resolve(ctx, address)
	if err != nil || len(plans) == 0 {
		return Direct
	}
	return plans[0].Route
}
