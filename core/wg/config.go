// Package wg runs a userspace WireGuard tunnel (wireguard-go on a gVisor
// netstack) from a wg-quick style config, so Labrador can reach labs that use
// plain WireGuard (wg-easy, PiVPN, router exports) without a system VPN.
package wg

import (
	"bufio"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"net/netip"
	"strconv"
	"strings"
)

// Config is the subset of a wg-quick config Labrador uses.
type Config struct {
	PrivateKey string // base64
	Addresses  []netip.Prefix
	DNS        []netip.Addr
	Search     []string // non-IP entries on the DNS line are search domains
	MTU        int
	Peers      []Peer
}

// Peer is one [Peer] section.
type Peer struct {
	PublicKey           string // base64
	PresharedKey        string // base64, optional
	Endpoint            string // host:port
	AllowedIPs          []netip.Prefix
	PersistentKeepalive int
}

// Parse reads a wg-quick config. Keys that only matter to wg-quick on a real
// interface (PostUp, Table, SaveConfig…) are ignored.
func Parse(text string) (*Config, error) {
	c := &Config{MTU: 1280}
	var peer *Peer
	section := ""
	sc := bufio.NewScanner(strings.NewReader(text))
	line := 0
	for sc.Scan() {
		line++
		s := sc.Text()
		if i := strings.IndexByte(s, '#'); i >= 0 {
			s = s[:i]
		}
		s = strings.TrimSpace(s)
		if s == "" {
			continue
		}
		if strings.HasPrefix(s, "[") && strings.HasSuffix(s, "]") {
			section = strings.ToLower(strings.TrimSpace(s[1 : len(s)-1]))
			switch section {
			case "interface":
			case "peer":
				c.Peers = append(c.Peers, Peer{})
				peer = &c.Peers[len(c.Peers)-1]
			default:
				return nil, fmt.Errorf("line %d: unknown section [%s]", line, section)
			}
			continue
		}
		k, v, ok := strings.Cut(s, "=")
		if !ok {
			return nil, fmt.Errorf("line %d: expected key = value", line)
		}
		k = strings.ToLower(strings.TrimSpace(k))
		v = strings.TrimSpace(v)
		var err error
		switch section {
		case "interface":
			err = c.setInterface(k, v)
		case "peer":
			err = peer.set(k, v)
		default:
			err = fmt.Errorf("key outside a section")
		}
		if err != nil {
			return nil, fmt.Errorf("line %d: %s: %w", line, k, err)
		}
	}
	if err := sc.Err(); err != nil {
		return nil, err
	}
	if c.PrivateKey == "" {
		return nil, fmt.Errorf("missing [Interface] PrivateKey")
	}
	if len(c.Addresses) == 0 {
		return nil, fmt.Errorf("missing [Interface] Address")
	}
	if len(c.Peers) == 0 {
		return nil, fmt.Errorf("no [Peer] sections")
	}
	for i, p := range c.Peers {
		if p.PublicKey == "" {
			return nil, fmt.Errorf("peer %d: missing PublicKey", i+1)
		}
	}
	return c, nil
}

func (c *Config) setInterface(k, v string) error {
	switch k {
	case "privatekey":
		if _, err := keyHex(v); err != nil {
			return err
		}
		c.PrivateKey = v
	case "address":
		for _, a := range splitList(v) {
			p, err := parsePrefix(a)
			if err != nil {
				return err
			}
			c.Addresses = append(c.Addresses, p)
		}
	case "dns":
		for _, a := range splitList(v) {
			if ip, err := netip.ParseAddr(a); err == nil {
				c.DNS = append(c.DNS, ip)
			} else {
				c.Search = append(c.Search, a)
			}
		}
	case "mtu":
		n, err := strconv.Atoi(v)
		if err != nil || n < 576 || n > 65535 {
			return fmt.Errorf("bad MTU %q", v)
		}
		c.MTU = n
	}
	return nil
}

func (p *Peer) set(k, v string) error {
	switch k {
	case "publickey":
		if _, err := keyHex(v); err != nil {
			return err
		}
		p.PublicKey = v
	case "presharedkey":
		if _, err := keyHex(v); err != nil {
			return err
		}
		p.PresharedKey = v
	case "endpoint":
		p.Endpoint = v
	case "allowedips":
		for _, a := range splitList(v) {
			pr, err := parsePrefix(a)
			if err != nil {
				return err
			}
			p.AllowedIPs = append(p.AllowedIPs, pr)
		}
	case "persistentkeepalive":
		if v == "off" {
			return nil
		}
		n, err := strconv.Atoi(v)
		if err != nil {
			return err
		}
		p.PersistentKeepalive = n
	}
	return nil
}

func splitList(v string) []string {
	var out []string
	for _, s := range strings.Split(v, ",") {
		if s = strings.TrimSpace(s); s != "" {
			out = append(out, s)
		}
	}
	return out
}

func parsePrefix(s string) (netip.Prefix, error) {
	if strings.Contains(s, "/") {
		p, err := netip.ParsePrefix(s)
		return p.Masked(), err
	}
	ip, err := netip.ParseAddr(s)
	if err != nil {
		return netip.Prefix{}, err
	}
	return netip.PrefixFrom(ip, ip.BitLen()), nil
}

func keyHex(b64 string) (string, error) {
	b, err := base64.StdEncoding.DecodeString(b64)
	if err != nil || len(b) != 32 {
		return "", fmt.Errorf("not a WireGuard key")
	}
	return hex.EncodeToString(b), nil
}
