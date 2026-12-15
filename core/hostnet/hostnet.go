// Package hostnet feeds the host's network interfaces to Tailscale's network
// monitor on Android.
//
// Go's net.Interfaces uses netlink calls that Android 11+ denies to apps, so
// tsnet can't see the device's interfaces by itself. The app lists them with
// dart:io (which uses getifaddrs and is allowed) and passes the snapshot in
// with Set whenever connectivity changes. The same approach is used by the
// MIT-licensed tailscale Dart package (danReynolds/tailscale_dart).
package hostnet

import (
	"encoding/json"
	"net"
	"net/netip"
	"runtime"
	"sort"
	"strings"
	"sync"

	"tailscale.com/net/netmon"
)

// Interface is one interface as reported by the app.
type Interface struct {
	Name      string   `json:"name"`
	Index     int      `json:"index"`
	Addresses []string `json:"addresses"`
}

var (
	mu       sync.RWMutex
	current  []netmon.Interface
	register sync.Once
)

// Applies reports whether Set has any effect on this platform.
func Applies() bool { return runtime.GOOS == "android" }

// Set replaces the interface snapshot (JSON array of Interface). On other
// platforms it does nothing.
func Set(raw []byte) error {
	if !Applies() {
		return nil
	}
	var in []Interface
	if err := json.Unmarshal(raw, &in); err != nil {
		return err
	}
	ifs := convert(in)
	mu.Lock()
	current = ifs
	mu.Unlock()
	register.Do(func() {
		netmon.RegisterInterfaceGetter(func() ([]netmon.Interface, error) {
			mu.RLock()
			defer mu.RUnlock()
			return append([]netmon.Interface(nil), current...), nil
		})
	})
	return nil
}

func convert(in []Interface) []netmon.Interface {
	var out []netmon.Interface
	for i, src := range in {
		name := strings.TrimSpace(src.Name)
		if name == "" {
			continue
		}
		var addrs []net.Addr
		loop := strings.HasPrefix(name, "lo")
		for _, s := range src.Addresses {
			ip, err := netip.ParseAddr(strings.TrimSpace(s))
			if err != nil {
				continue
			}
			ip = ip.WithZone("")
			if ip.IsLoopback() {
				loop = true
			}
			addrs = append(addrs, &net.IPNet{IP: ip.AsSlice(), Mask: net.CIDRMask(ip.BitLen(), ip.BitLen())})
		}
		if len(addrs) == 0 {
			continue
		}
		idx := src.Index
		if idx <= 0 {
			idx = i + 1
		}
		flags := net.FlagUp | net.FlagMulticast
		mtu := 1500
		if loop {
			flags |= net.FlagLoopback
			mtu = 65536
		} else {
			flags |= net.FlagBroadcast
		}
		out = append(out, netmon.Interface{
			Interface: &net.Interface{Index: idx, MTU: mtu, Name: name, Flags: flags},
			AltAddrs:  addrs,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}
