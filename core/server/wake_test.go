package server

import (
	"bytes"
	"net"
	"testing"
	"time"
)

func TestMagicPacket(t *testing.T) {
	mac, _ := net.ParseMAC("00:11:22:aa:bb:cc")
	p := MagicPacket(mac)
	if len(p) != 102 || !bytes.Equal(p[:6], []byte{255, 255, 255, 255, 255, 255}) {
		t.Fatalf("header: %x", p[:6])
	}
	for i := range 16 {
		if !bytes.Equal(p[6+i*6:12+i*6], mac) {
			t.Fatalf("copy %d: %x", i, p[6+i*6:12+i*6])
		}
	}
}

func TestMembersWakeDevicesFromTheServer(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	member := l.joinAs(l.invite(admin, "member"), "Phone")
	viewer := l.joinAs(l.invite(admin, "viewer"), "Tablet")

	pc, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer pc.Close()
	port := pc.LocalAddr().(*net.UDPAddr).Port
	req := map[string]any{"mac": "00-11-22-AA-BB-CC", "broadcast": "127.0.0.1", "port": port}

	if st, _, _ := l.do("POST", "/api/wake", viewer, req); st != 403 {
		t.Fatalf("viewer woke: %d", st)
	}
	if st, out, _ := l.do("POST", "/api/wake", member, req); st != 204 {
		t.Fatalf("member wake: %d %v", st, out)
	}
	buf := make([]byte, 200)
	_ = pc.SetReadDeadline(time.Now().Add(3 * time.Second))
	n, _, err := pc.ReadFromUDP(buf)
	if err != nil {
		t.Fatal(err)
	}
	mac, _ := net.ParseMAC("00:11:22:aa:bb:cc")
	if !bytes.Equal(buf[:n], MagicPacket(mac)) {
		t.Fatalf("packet: %x", buf[:n])
	}

	for _, bad := range []map[string]any{
		{"mac": "nope"},
		{"mac": "00:11:22:aa:bb:cc", "broadcast": "lab.local"},
		{"mac": "00:11:22:aa:bb:cc", "port": 70000},
	} {
		if st, _, _ := l.do("POST", "/api/wake", admin, bad); st != 400 {
			t.Fatalf("%v: %d", bad, st)
		}
	}
}
