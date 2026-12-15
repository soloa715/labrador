package wg

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"testing"
	"time"

	"golang.org/x/crypto/curve25519"
)

func keypair(t *testing.T) (priv, pub string) {
	var k [32]byte
	if _, err := rand.Read(k[:]); err != nil {
		t.Fatal(err)
	}
	k[0] &= 248
	k[31] = (k[31] & 127) | 64
	p, err := curve25519.X25519(k[:], curve25519.Basepoint)
	if err != nil {
		t.Fatal(err)
	}
	return base64.StdEncoding.EncodeToString(k[:]), base64.StdEncoding.EncodeToString(p)
}

func freeUDPPort(t *testing.T) int {
	c, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	return c.LocalAddr().(*net.UDPAddr).Port
}

func TestParse(t *testing.T) {
	priv, pub := keypair(t)
	_, psk := keypair(t)
	c, err := Parse(fmt.Sprintf(`
# exported by wg-easy
[Interface]
PrivateKey = %s
Address = 10.8.0.2/24, fd00::2/64
DNS = 10.8.0.1, home.arpa
MTU = 1420
PostUp = iptables -A FORWARD   # ignored

[Peer]
PublicKey = %s
PresharedKey = %s
AllowedIPs = 10.8.0.0/24, 192.168.1.0/24
Endpoint = vpn.example.com:51820
PersistentKeepalive = 25
`, priv, pub, psk))
	if err != nil {
		t.Fatal(err)
	}
	if len(c.Addresses) != 2 || c.Addresses[0] != netip.MustParsePrefix("10.8.0.0/24") {
		t.Errorf("addresses: %v", c.Addresses)
	}
	if len(c.DNS) != 1 || len(c.Search) != 1 || c.Search[0] != "home.arpa" {
		t.Errorf("dns %v search %v", c.DNS, c.Search)
	}
	if c.MTU != 1420 || len(c.Peers) != 1 || c.Peers[0].PersistentKeepalive != 25 || len(c.Peers[0].AllowedIPs) != 2 {
		t.Errorf("parsed %+v", c)
	}

	for _, bad := range []string{
		"",
		"[Interface]\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = " + pub,
		"[Interface]\nPrivateKey = nope\nAddress=10.0.0.2/32\n[Peer]\nPublicKey = " + pub,
		"[Interface]\nPrivateKey = " + priv + "\nAddress=10.0.0.2/32",
	} {
		if _, err := Parse(bad); err == nil {
			t.Errorf("Parse(%q) succeeded", bad)
		}
	}
}

// TestTunnel brings up two userspace WireGuard peers on loopback UDP and
// fetches a page from an HTTP server that only exists inside the tunnel.
func TestTunnel(t *testing.T) {
	srvPriv, srvPub := keypair(t)
	cliPriv, cliPub := keypair(t)
	srvPort, cliPort := freeUDPPort(t), freeUDPPort(t)

	// The "home" side: in a real lab this is wg-easy or a router.
	home, err := Parse(fmt.Sprintf(`[Interface]
PrivateKey = %s
Address = 10.99.0.1/32
[Peer]
PublicKey = %s
AllowedIPs = 10.99.0.2/32
Endpoint = 127.0.0.1:%d
`, srvPriv, cliPub, cliPort))
	if err != nil {
		t.Fatal(err)
	}
	ht, err := startOnPort(home, srvPort, t.Logf)
	if err != nil {
		t.Fatal(err)
	}
	defer ht.Close()
	ln, err := ht.Net().ListenTCP(&net.TCPAddr{Port: 8989})
	if err != nil {
		t.Fatal(err)
	}
	go http.Serve(ln, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, "sonarr says hi")
	}))

	// Labrador's side.
	phone, err := Parse(fmt.Sprintf(`[Interface]
PrivateKey = %s
Address = 10.99.0.2/32
[Peer]
PublicKey = %s
AllowedIPs = 10.99.0.0/24
Endpoint = 127.0.0.1:%d
`, cliPriv, srvPub, srvPort))
	if err != nil {
		t.Fatal(err)
	}
	pt, err := startOnPort(phone, cliPort, t.Logf)
	if err != nil {
		t.Fatal(err)
	}
	defer pt.Close()

	if !pt.ClaimsIP(netip.MustParseAddr("10.99.0.1")) || pt.ClaimsIP(netip.MustParseAddr("192.168.1.1")) {
		t.Fatal("ClaimsIP wrong")
	}
	c := &http.Client{Transport: &http.Transport{DialContext: pt.DialContext}, Timeout: 10 * time.Second}
	resp, err := c.Get("http://10.99.0.1:8989/")
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if string(b) != "sonarr says hi" {
		t.Fatalf("got %q", b)
	}
	st := pt.Status()
	if st.Peers[0].LastHandshake.IsZero() || st.Peers[0].RxBytes == 0 {
		t.Errorf("status after traffic: %+v", st.Peers[0])
	}
	_ = context.Background
}

// startOnPort is Start with a fixed listen port so the two test peers can
// find each other.
func startOnPort(cfg *Config, port int, logf func(string, ...any)) (*Tunnel, error) {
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
