// Package engine ties labrador-core together: one Router, the loopback
// proxy, an optional tailnet node, an optional WireGuard tunnel and web-tab
// forwarders. The FFI layer and the CLI both drive an Engine.
package engine

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"runtime"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/soloa715/labrador/core/proxy"
	"github.com/soloa715/labrador/core/router"
	"github.com/soloa715/labrador/core/tailnet"
	"github.com/soloa715/labrador/core/wg"
)

// Version of labrador-core.
const Version = "0.1.0"

// Engine is the process-wide core.
type Engine struct {
	mu      sync.Mutex
	router  *router.Router
	proxy   *proxy.Server
	tailnet *tailnet.Node
	wg      *wg.Tunnel
	fwds    map[string]*proxy.Forwarder
	logs    *ring
	started time.Time
}

// New returns a stopped engine.
func New() *Engine {
	return &Engine{router: router.New(), fwds: map[string]*proxy.Forwarder{}, logs: newRing(200)}
}

// Logf records a line in the engine's in-memory log (never uploaded).
func (e *Engine) Logf(format string, a ...any) { e.logs.add(fmt.Sprintf(format, a...)) }

// Router exposes the router (tests and CLI).
func (e *Engine) Router() *router.Router { return e.router }

// ProxyInfo tells the app how to reach the loopback proxy.
type ProxyInfo struct {
	Host     string `json:"host"`
	Port     int    `json:"port"`
	User     string `json:"user"`
	Token    string `json:"token"`
	HTTPURL  string `json:"httpURL"`
	SOCKSURL string `json:"socksURL"`
}

// Start opens the loopback proxy. It is idempotent.
func (e *Engine) Start() (ProxyInfo, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.proxy == nil {
		p, err := proxy.Listen(e.router.DialContext, proxy.NewToken(), e.Logf)
		if err != nil {
			return ProxyInfo{}, err
		}
		e.proxy = p
		e.started = time.Now()
		e.Logf("core %s: proxy on %s", Version, p.Addr())
	}
	return e.proxyInfoLocked(), nil
}

func (e *Engine) proxyInfoLocked() ProxyInfo {
	p := e.proxy
	return ProxyInfo{Host: "127.0.0.1", Port: p.Port(), User: proxy.User, Token: p.Token(), HTTPURL: p.HTTPURL(), SOCKSURL: p.SOCKSURL()}
}

// Stop closes everything.
func (e *Engine) Stop() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	var errs []error
	for k, f := range e.fwds {
		f.Close()
		delete(e.fwds, k)
	}
	if e.tailnet != nil {
		e.router.Remove(tailnet.Name)
		errs = append(errs, e.tailnet.Close())
		e.tailnet = nil
	}
	if e.wg != nil {
		e.router.Remove(wg.Name)
		errs = append(errs, e.wg.Close())
		e.wg = nil
	}
	if e.proxy != nil {
		errs = append(errs, e.proxy.Close())
		e.proxy = nil
	}
	return errors.Join(errs...)
}

// TailnetUp starts the embedded node (replacing a running one).
func (e *Engine) TailnetUp(cfg tailnet.Config) error {
	e.mu.Lock()
	old := e.tailnet
	e.tailnet = nil
	e.mu.Unlock()
	if old != nil {
		e.router.Remove(tailnet.Name)
		old.Close()
	}
	cfg.Logf = e.Logf
	n, err := tailnet.Start(cfg)
	if err != nil {
		return err
	}
	e.mu.Lock()
	e.tailnet = n
	e.mu.Unlock()
	e.router.Set(n)
	e.Logf("tailnet: starting (control %q)", cfg.ControlURL)
	return nil
}

// TailnetDown stops the node; logout also forgets its keys.
func (e *Engine) TailnetDown(logout bool) error {
	e.mu.Lock()
	n := e.tailnet
	e.tailnet = nil
	e.mu.Unlock()
	if n == nil {
		return nil
	}
	e.router.Remove(tailnet.Name)
	if logout {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		if err := n.Logout(ctx); err != nil {
			e.Logf("tailnet: logout: %v", err)
		}
		cancel()
	}
	return n.Close()
}

// Tailnet returns the running node, if any.
func (e *Engine) Tailnet() *tailnet.Node {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.tailnet
}

// WireGuardUp starts a tunnel from wg-quick config text.
func (e *Engine) WireGuardUp(conf string) error {
	cfg, err := wg.Parse(conf)
	if err != nil {
		return err
	}
	t, err := wg.Start(cfg, e.Logf)
	if err != nil {
		return err
	}
	e.mu.Lock()
	old := e.wg
	e.wg = t
	e.mu.Unlock()
	e.router.Set(t)
	if old != nil {
		old.Close()
	}
	e.Logf("wireguard: up with %d peer(s)", len(cfg.Peers))
	return nil
}

// WireGuardDown stops the tunnel.
func (e *Engine) WireGuardDown() error {
	e.mu.Lock()
	t := e.wg
	e.wg = nil
	e.mu.Unlock()
	if t == nil {
		return nil
	}
	e.router.Remove(wg.Name)
	return t.Close()
}

// Status is everything the app shows about connectivity.
type Status struct {
	Version   string          `json:"version"`
	Proxy     *ProxyInfo      `json:"proxy,omitempty"`
	Tailnet   *tailnet.Status `json:"tailnet,omitempty"`
	WireGuard *wg.Status      `json:"wireguard,omitempty"`
	Forwards  []ForwardInfo   `json:"forwards"`
	Runtime   RuntimeStats    `json:"runtime"`
	Telemetry bool            `json:"telemetryCompiledIn"`
}

// RuntimeStats are for the Phase 0 battery and memory measurements.
type RuntimeStats struct {
	UptimeSec    int64  `json:"uptimeSec"`
	HeapAlloc    uint64 `json:"heapAllocBytes"`
	Sys          uint64 `json:"sysBytes"`
	NumGoroutine int    `json:"goroutines"`
	NumGC        uint32 `json:"gcCycles"`
	GOOS         string `json:"goos"`
	GOARCH       string `json:"goarch"`
}

// Status collects a snapshot.
func (e *Engine) Status(ctx context.Context) Status {
	e.mu.Lock()
	st := Status{Version: Version, Forwards: []ForwardInfo{}, Telemetry: tailnet.TelemetryCompiledIn}
	if e.proxy != nil {
		pi := e.proxyInfoLocked()
		st.Proxy = &pi
	}
	n, t := e.tailnet, e.wg
	for _, f := range e.fwds {
		st.Forwards = append(st.Forwards, ForwardInfo{Target: f.Target(), URL: f.URL()})
	}
	started := e.started
	e.mu.Unlock()

	if n != nil {
		ts, err := n.Status(ctx)
		if err != nil {
			ts = tailnet.Status{State: "Error", Error: err.Error()}
		}
		st.Tailnet = &ts
	}
	if t != nil {
		ws := t.Status()
		st.WireGuard = &ws
	}
	var ms runtime.MemStats
	runtime.ReadMemStats(&ms)
	st.Runtime = RuntimeStats{HeapAlloc: ms.HeapAlloc, Sys: ms.Sys, NumGoroutine: runtime.NumGoroutine(), NumGC: ms.NumGC, GOOS: runtime.GOOS, GOARCH: runtime.GOARCH}
	if !started.IsZero() {
		st.Runtime.UptimeSec = int64(time.Since(started).Seconds())
	}
	return st
}

// ForwardInfo describes a web-tab forwarder.
type ForwardInfo struct {
	Target string `json:"target"`
	URL    string `json:"url"`
}

// Forward returns a loopback URL that serves target (scheme://host:port,
// or with a path such as a Labrador server's /proxy/<service>) through the
// router, adding headers to every request, and reuses an existing
// forwarder for the same target and headers.
func (e *Engine) Forward(target string, headers map[string]string) (ForwardInfo, error) {
	u, err := url.Parse(target)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return ForwardInfo{}, fmt.Errorf("forward: need an http(s) URL, got %q", target)
	}
	base := strings.TrimSuffix(u.EscapedPath(), "/")
	t := &url.URL{Scheme: u.Scheme, Host: u.Host}
	if base != "" {
		t.Path, _ = url.PathUnescape(base)
		t.RawPath = base
	}
	key := t.String()
	if len(headers) > 0 {
		ks := make([]string, 0, len(headers))
		for k, v := range headers {
			ks = append(ks, k+"\x00"+v)
		}
		sort.Strings(ks)
		sum := sha256.Sum256([]byte(strings.Join(ks, "\x00")))
		key += "#" + hex.EncodeToString(sum[:8])
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if f, ok := e.fwds[key]; ok {
		return ForwardInfo{Target: f.Target(), URL: f.URL()}, nil
	}
	f, err := proxy.Forward(t, e.router.DialContext, proxy.NewToken(), headers)
	if err != nil {
		return ForwardInfo{}, err
	}
	e.fwds[key] = f
	return ForwardInfo{Target: f.Target(), URL: f.URL()}, nil
}

// ProbeResult is a connectivity check of one URL.
type ProbeResult struct {
	URL       string `json:"url"`
	Route     string `json:"route"`
	Status    int    `json:"status,omitempty"`
	Server    string `json:"server,omitempty"`
	Bytes     int64  `json:"bytes"`
	ElapsedMs int64  `json:"elapsedMs"`
	Error     string `json:"error,omitempty"`
}

// Probe fetches rawURL through the router (not the proxy) and reports the
// route taken and timing. It's the "can I reach it?" button.
func (e *Engine) Probe(ctx context.Context, rawURL string) ProbeResult {
	res := ProbeResult{URL: rawURL}
	u, err := url.Parse(rawURL)
	if err != nil || u.Host == "" {
		res.Error = "not a URL"
		return res
	}
	port := u.Port()
	if port == "" {
		port = map[string]string{"http": "80", "https": "443"}[u.Scheme]
	}
	res.Route = e.router.Route(ctx, net.JoinHostPort(u.Hostname(), port))
	c := &http.Client{
		Transport: &http.Transport{DialContext: e.router.DialContext, Proxy: nil},
		Timeout:   20 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	start := time.Now()
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	resp, err := c.Do(req)
	if err != nil {
		res.ElapsedMs = time.Since(start).Milliseconds()
		res.Error = err.Error()
		return res
	}
	defer resp.Body.Close()
	res.Bytes, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<20))
	res.ElapsedMs = time.Since(start).Milliseconds()
	res.Status = resp.StatusCode
	res.Server = resp.Header.Get("Server")
	return res
}

// Logs returns recent log lines, oldest first.
func (e *Engine) Logs() []string { return e.logs.all() }

type ring struct {
	mu   sync.Mutex
	buf  []string
	next int
	full bool
}

func newRing(n int) *ring { return &ring{buf: make([]string, n)} }

func (r *ring) add(s string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.buf[r.next] = time.Now().UTC().Format("15:04:05 ") + s
	r.next = (r.next + 1) % len(r.buf)
	if r.next == 0 {
		r.full = true
	}
}

func (r *ring) all() []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	if !r.full {
		return append([]string(nil), r.buf[:r.next]...)
	}
	return append(append([]string(nil), r.buf[r.next:]...), r.buf[:r.next]...)
}
