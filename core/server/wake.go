package server

import (
	"fmt"
	"net"
	"net/http"
	"strconv"
	"time"
)

// MagicPacket is a Wake-on-LAN packet: six 0xFF bytes, then the MAC
// address sixteen times.
func MagicPacket(mac net.HardwareAddr) []byte {
	p := make([]byte, 0, 102)
	for range 6 {
		p = append(p, 0xff)
	}
	for range 16 {
		p = append(p, mac...)
	}
	return p
}

// SendWake broadcasts a magic packet for mac to addr (host:port).
func SendWake(mac net.HardwareAddr, addr string) error {
	ua, err := net.ResolveUDPAddr("udp4", addr)
	if err != nil {
		return err
	}
	c, err := net.DialUDP("udp4", nil, ua)
	if err != nil {
		return err
	}
	defer c.Close()
	_ = c.SetWriteDeadline(time.Now().Add(5 * time.Second))
	_, err = c.Write(MagicPacket(mac))
	return err
}

type wakeRequest struct {
	MAC       string `json:"mac"`
	Broadcast string `json:"broadcast"`
	Port      int    `json:"port"`
}

// wake sends a Wake-on-LAN packet from the server's own network, so a
// member away from home can wake a PC that sleeps on the home LAN.
func (s *Server) wake(w http.ResponseWriter, r *http.Request) {
	if memberOf(r).Role == RoleViewer {
		fail(w, http.StatusForbidden, "Viewers can look but not change anything, so they can't wake devices.")
		return
	}
	var req wakeRequest
	if !decode(w, r, &req) {
		return
	}
	mac, err := net.ParseMAC(req.MAC)
	if err != nil || len(mac) != 6 {
		fail(w, http.StatusBadRequest, fmt.Sprintf("%q isn't a MAC address like 00:11:22:33:44:55.", req.MAC))
		return
	}
	host := req.Broadcast
	if host == "" {
		host = "255.255.255.255"
	}
	if ip := net.ParseIP(host); ip == nil || ip.To4() == nil {
		fail(w, http.StatusBadRequest, fmt.Sprintf("%q isn't an IPv4 broadcast address like 192.168.1.255.", host))
		return
	}
	port := req.Port
	if port == 0 {
		port = 9
	}
	if port < 1 || port > 65535 {
		fail(w, http.StatusBadRequest, "The port must be between 1 and 65535.")
		return
	}
	if err := SendWake(mac, net.JoinHostPort(host, strconv.Itoa(port))); err != nil {
		fail(w, http.StatusBadGateway, "The server couldn't send the wake packet: "+err.Error())
		return
	}
	s.Logf("wake %s via %s:%d by %s", mac, host, port, memberOf(r).Name)
	w.WriteHeader(http.StatusNoContent)
}
