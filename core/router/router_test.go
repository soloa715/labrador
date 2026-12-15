package router

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"strings"
	"testing"
)

type fake struct {
	name   string
	prefix netip.Prefix
	suffix string
	dns    map[string][]string
	dialed []string
}

func (f *fake) Name() string                { return f.name }
func (f *fake) ClaimsIP(ip netip.Addr) bool { return f.prefix.Contains(ip) }
func (f *fake) ClaimsName(h string) bool    { return f.suffix != "" && strings.HasSuffix(h, f.suffix) }
func (f *fake) DialContext(_ context.Context, _, addr string) (net.Conn, error) {
	f.dialed = append(f.dialed, addr)
	return nil, errors.New("fake")
}

type resolvingFake struct{ *fake }

func (r resolvingFake) LookupHost(_ context.Context, h string) ([]string, error) {
	if a, ok := r.dns[h]; ok {
		return a, nil
	}
	return nil, errors.New("nxdomain")
}

func TestRoutes(t *testing.T) {
	ctx := context.Background()
	r := New()
	ts := &fake{name: "tailnet", prefix: netip.MustParsePrefix("100.64.0.0/10"), suffix: ".tail1.ts.net"}
	wg := resolvingFake{&fake{name: "wireguard", prefix: netip.MustParsePrefix("192.168.1.0/24"),
		dns: map[string][]string{"nas.home.arpa": {"192.168.1.10"}}}}
	r.Set(ts)
	r.Set(wg)

	cases := map[string]string{
		"100.101.102.103:8989":    "tailnet",
		"sonarr.tail1.ts.net:443": "tailnet",
		"192.168.1.20:80":         "wireguard",
		"nas.home.arpa:5000":      "wireguard",
		"10.0.0.1:80":             Direct,
		"127.0.0.1:80":            Direct,
	}
	for addr, want := range cases {
		if got := r.Route(ctx, addr); got != want {
			t.Errorf("Route(%s) = %s, want %s", addr, got, want)
		}
	}

	// Names resolved through the tunnel's DNS are dialled by IP.
	r.DialContext(ctx, "tcp", "nas.home.arpa:5000")
	if len(wg.dialed) != 1 || wg.dialed[0] != "192.168.1.10:5000" {
		t.Errorf("wireguard dialled %v", wg.dialed)
	}

	r.Remove("wireguard")
	if got := r.Route(ctx, "192.168.1.20:80"); got != Direct {
		t.Errorf("after Remove: %s", got)
	}
}
