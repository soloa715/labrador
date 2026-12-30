// Package proxy runs the loopback proxy that the Flutter app and its web
// views use to reach the lab.
//
// One listener on 127.0.0.1 speaks both HTTP proxy (CONNECT and
// absolute-URI requests) and SOCKS5, told apart by the first byte. Every
// request must carry the per-launch token, as the password of HTTP Basic
// proxy auth or of SOCKS5 username/password auth, so other apps on the
// device can't borrow the tunnel.
package proxy

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

// DialFunc opens a connection to address (host:port).
type DialFunc func(ctx context.Context, network, address string) (net.Conn, error)

// User is the username clients send with the token. Any username is
// accepted; this one is what ProxyURL advertises.
const User = "labrador"

// Server is a running loopback proxy.
type Server struct {
	token string
	dial  DialFunc
	ln    net.Listener
	tr    *http.Transport
	logf  func(string, ...any)

	mu     sync.Mutex
	conns  map[net.Conn]struct{}
	closed bool
	wg     sync.WaitGroup
}

// NewToken returns a random 128-bit token in hex.
func NewToken() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b[:])
}

// Listen starts a proxy on 127.0.0.1 with a random port. An empty token
// disables authentication (tests only).
func Listen(dial DialFunc, token string, logf func(string, ...any)) (*Server, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	if logf == nil {
		logf = func(string, ...any) {}
	}
	s := &Server{
		token: token,
		dial:  dial,
		ln:    ln,
		logf:  logf,
		conns: map[net.Conn]struct{}{},
		tr: &http.Transport{
			DialContext:           dial,
			Proxy:                 nil,
			ForceAttemptHTTP2:     false,
			MaxIdleConnsPerHost:   4,
			IdleConnTimeout:       60 * time.Second,
			ResponseHeaderTimeout: 60 * time.Second,
		},
	}
	s.wg.Add(1)
	go s.serve()
	return s, nil
}

// Addr is the proxy's listen address, 127.0.0.1:port.
func (s *Server) Addr() string { return s.ln.Addr().String() }

// Port is the proxy's TCP port.
func (s *Server) Port() int { return s.ln.Addr().(*net.TCPAddr).Port }

// Token is the per-launch secret.
func (s *Server) Token() string { return s.token }

// HTTPURL is the proxy as an http:// URL with credentials.
func (s *Server) HTTPURL() string {
	if s.token == "" {
		return "http://" + s.Addr()
	}
	return fmt.Sprintf("http://%s:%s@%s", User, s.token, s.Addr())
}

// SOCKSURL is the proxy as a socks5:// URL with credentials.
func (s *Server) SOCKSURL() string {
	if s.token == "" {
		return "socks5://" + s.Addr()
	}
	return fmt.Sprintf("socks5://%s:%s@%s", User, s.token, s.Addr())
}

// Close stops the listener and every open connection.
func (s *Server) Close() error {
	s.mu.Lock()
	s.closed = true
	for c := range s.conns {
		c.Close()
	}
	s.mu.Unlock()
	err := s.ln.Close()
	s.tr.CloseIdleConnections()
	s.wg.Wait()
	return err
}

func (s *Server) track(c net.Conn, add bool) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if add {
		if s.closed {
			return false
		}
		s.conns[c] = struct{}{}
	} else {
		delete(s.conns, c)
	}
	return true
}

func (s *Server) serve() {
	defer s.wg.Done()
	for {
		c, err := s.ln.Accept()
		if err != nil {
			return
		}
		if !s.track(c, true) {
			c.Close()
			return
		}
		s.wg.Add(1)
		go func() {
			defer s.wg.Done()
			defer s.track(c, false)
			defer c.Close()
			s.handle(c)
		}()
	}
}

func (s *Server) handle(c net.Conn) {
	br := bufio.NewReader(c)
	c.SetReadDeadline(time.Now().Add(30 * time.Second))
	first, err := br.Peek(1)
	if err != nil {
		return
	}
	if first[0] == 0x05 {
		s.handleSOCKS(c, br)
		return
	}
	s.handleHTTP(c, br)
}

func (s *Server) tokenOK(password string) bool {
	if s.token == "" {
		return true
	}
	return subtle.ConstantTimeCompare([]byte(password), []byte(s.token)) == 1
}

func (s *Server) httpAuthOK(h http.Header) bool {
	if s.token == "" {
		return true
	}
	v := h.Get("Proxy-Authorization")
	scheme, rest, ok := strings.Cut(v, " ")
	if !ok {
		return false
	}
	switch strings.ToLower(scheme) {
	case "basic":
		raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(rest))
		if err != nil {
			return false
		}
		_, pass, ok := strings.Cut(string(raw), ":")
		return ok && s.tokenOK(pass)
	case "bearer":
		return s.tokenOK(strings.TrimSpace(rest))
	}
	return false
}

var hopHeaders = []string{
	"Connection", "Proxy-Connection", "Keep-Alive", "Proxy-Authenticate",
	"Proxy-Authorization", "Te", "Trailer", "Transfer-Encoding", "Upgrade",
}

func (s *Server) handleHTTP(c net.Conn, br *bufio.Reader) {
	for {
		c.SetReadDeadline(time.Now().Add(120 * time.Second))
		req, err := http.ReadRequest(br)
		if err != nil {
			return
		}
		c.SetReadDeadline(time.Time{})
		if !s.httpAuthOK(req.Header) {
			io.Copy(io.Discard, req.Body)
			writeStatus(c, http.StatusProxyAuthRequired, `Proxy-Authenticate: Basic realm="labrador"`)
			continue
		}
		if req.Method == http.MethodConnect {
			s.handleConnect(c, br, req)
			return
		}
		if req.URL.Host == "" || (req.URL.Scheme != "http" && req.URL.Scheme != "") {
			writeStatus(c, http.StatusBadRequest, "")
			return
		}
		if strings.EqualFold(req.Header.Get("Upgrade"), "websocket") {
			s.handleUpgrade(c, br, req)
			return
		}
		if !s.forward(c, req) {
			return
		}
	}
}

func writeStatus(w io.Writer, code int, extraHeader string) {
	fmt.Fprintf(w, "HTTP/1.1 %d %s\r\n", code, http.StatusText(code))
	if extraHeader != "" {
		fmt.Fprintf(w, "%s\r\n", extraHeader)
	}
	io.WriteString(w, "Content-Length: 0\r\n\r\n")
}

func (s *Server) handleConnect(c net.Conn, br *bufio.Reader, req *http.Request) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	up, err := s.dial(ctx, "tcp", req.Host)
	cancel()
	if err != nil {
		s.logf("proxy: CONNECT %s: %v", req.Host, err)
		writeStatus(c, http.StatusBadGateway, "")
		return
	}
	defer up.Close()
	io.WriteString(c, "HTTP/1.1 200 Connection established\r\n\r\n")
	splice(c, br, up)
}

// handleUpgrade passes a plain-HTTP WebSocket handshake on and then copies
// bytes both ways (wss:// comes in as CONNECT instead).
func (s *Server) handleUpgrade(c net.Conn, br *bufio.Reader, req *http.Request) {
	host := req.URL.Host
	if req.URL.Port() == "" {
		host = net.JoinHostPort(req.URL.Hostname(), "80")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	up, err := s.dial(ctx, "tcp", host)
	cancel()
	if err != nil {
		s.logf("proxy: websocket %s: %v", host, err)
		writeStatus(c, http.StatusBadGateway, "")
		return
	}
	defer up.Close()
	for _, h := range hopHeaders {
		if h != "Upgrade" {
			req.Header.Del(h)
		}
	}
	req.Header.Set("Connection", "Upgrade")
	if err := req.Write(up); err != nil {
		writeStatus(c, http.StatusBadGateway, "")
		return
	}
	splice(c, br, up)
}

// forward handles one plain-HTTP proxied request. It reports whether the
// client connection can be reused.
func (s *Server) forward(c net.Conn, req *http.Request) bool {
	keepAlive := !req.Close
	for _, h := range hopHeaders {
		req.Header.Del(h)
	}
	req.RequestURI = ""
	if req.URL.Scheme == "" {
		req.URL.Scheme = "http"
	}
	resp, err := s.tr.RoundTrip(req)
	if err != nil {
		s.logf("proxy: %s %s: %v", req.Method, req.URL.Host, err)
		writeStatus(c, http.StatusBadGateway, "")
		return keepAlive
	}
	defer resp.Body.Close()
	for _, h := range hopHeaders {
		if h != "Transfer-Encoding" && h != "Trailer" {
			resp.Header.Del(h)
		}
	}
	resp.Close = !keepAlive
	if err := resp.Write(c); err != nil {
		return false
	}
	return keepAlive && !resp.Close
}

// splice copies both ways until either side closes.
func splice(client net.Conn, br *bufio.Reader, up net.Conn) {
	done := make(chan struct{}, 2)
	go func() {
		// Flush anything the client sent after the handshake.
		if n := br.Buffered(); n > 0 {
			b, _ := br.Peek(n)
			up.Write(b)
			br.Discard(n)
		}
		io.Copy(up, client)
		closeWrite(up)
		done <- struct{}{}
	}()
	go func() {
		io.Copy(client, up)
		closeWrite(client)
		done <- struct{}{}
	}()
	<-done
	<-done
}

func closeWrite(c net.Conn) {
	if cw, ok := c.(interface{ CloseWrite() error }); ok {
		cw.CloseWrite()
		return
	}
	c.Close()
}

// SOCKS5, RFC 1928 and RFC 1929 (username/password).
func (s *Server) handleSOCKS(c net.Conn, br *bufio.Reader) {
	hdr := make([]byte, 2)
	if _, err := io.ReadFull(br, hdr); err != nil {
		return
	}
	methods := make([]byte, hdr[1])
	if _, err := io.ReadFull(br, methods); err != nil {
		return
	}
	want := byte(0x02) // username/password
	if s.token == "" {
		want = 0x00
	}
	found := false
	for _, m := range methods {
		if m == want {
			found = true
		}
	}
	if !found {
		c.Write([]byte{0x05, 0xff})
		return
	}
	c.Write([]byte{0x05, want})
	if want == 0x02 {
		if err := s.socksAuth(c, br); err != nil {
			return
		}
	}

	req := make([]byte, 4)
	if _, err := io.ReadFull(br, req); err != nil {
		return
	}
	if req[0] != 0x05 {
		return
	}
	host, err := readSOCKSAddr(br, req[3])
	if err != nil {
		socksReply(c, 0x08)
		return
	}
	portb := make([]byte, 2)
	if _, err := io.ReadFull(br, portb); err != nil {
		return
	}
	if req[1] != 0x01 { // CONNECT only
		socksReply(c, 0x07)
		return
	}
	addr := net.JoinHostPort(host, fmt.Sprint(int(portb[0])<<8|int(portb[1])))
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	up, err := s.dial(ctx, "tcp", addr)
	cancel()
	if err != nil {
		s.logf("proxy: SOCKS %s: %v", addr, err)
		socksReply(c, 0x05)
		return
	}
	defer up.Close()
	socksReply(c, 0x00)
	c.SetReadDeadline(time.Time{})
	splice(c, br, up)
}

func (s *Server) socksAuth(c net.Conn, br *bufio.Reader) error {
	ver, err := br.ReadByte()
	if err != nil || ver != 0x01 {
		return errors.New("bad auth version")
	}
	ulen, err := br.ReadByte()
	if err != nil {
		return err
	}
	if _, err := br.Discard(int(ulen)); err != nil {
		return err
	}
	plen, err := br.ReadByte()
	if err != nil {
		return err
	}
	pass := make([]byte, plen)
	if _, err := io.ReadFull(br, pass); err != nil {
		return err
	}
	if !s.tokenOK(string(pass)) {
		c.Write([]byte{0x01, 0x01})
		return errors.New("bad token")
	}
	_, err = c.Write([]byte{0x01, 0x00})
	return err
}

func readSOCKSAddr(br *bufio.Reader, typ byte) (string, error) {
	switch typ {
	case 0x01:
		b := make([]byte, 4)
		if _, err := io.ReadFull(br, b); err != nil {
			return "", err
		}
		return net.IP(b).String(), nil
	case 0x04:
		b := make([]byte, 16)
		if _, err := io.ReadFull(br, b); err != nil {
			return "", err
		}
		return net.IP(b).String(), nil
	case 0x03:
		n, err := br.ReadByte()
		if err != nil {
			return "", err
		}
		b := make([]byte, n)
		if _, err := io.ReadFull(br, b); err != nil {
			return "", err
		}
		return string(b), nil
	}
	return "", errors.New("unsupported address type")
}

func socksReply(c net.Conn, code byte) {
	c.Write([]byte{0x05, code, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
}
