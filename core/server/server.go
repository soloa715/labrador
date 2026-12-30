package server

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"
	"time"
)

// Version is reported by /api/info; release builds set it with
// -ldflags "-X github.com/soloa715/labrador/core/server.Version=…".
var Version = "dev"

// TokenHeader carries a member's device token. It is separate from
// Authorization, which many apps use themselves.
const TokenHeader = "X-Labrador-Token"

// Server is the HTTP API and relay.
type Server struct {
	Store *Store
	// Dial reaches services; nil uses the host network. Set it to a
	// tailnet node's DialContext to reach services over Tailscale.
	Dial func(ctx context.Context, network, addr string) (net.Conn, error)
	Logf func(string, ...any)
	// Tailnet, when set, says how to reach this server over its tailnet
	// (empty URL while the node is still starting). Invites can carry it
	// so members' devices fall back to the tailnet away from home.
	Tailnet func() TailnetInfo
	// DockerSocket, when set, shares the host's Docker engine as a
	// service ("Docker on <name>"), passing on only safe calls.
	DockerSocket string

	once     sync.Once
	mux      *http.ServeMux
	plain    http.RoundTripper
	insecure http.RoundTripper

	mu     sync.Mutex
	good   map[string]string            // service id -> address that answered last
	gated  map[string]http.RoundTripper // client-certificate transports
	watch  map[string]*watched          // service id -> watcher state
	docker http.RoundTripper

	feed events

	limiter *limiter
}

func (s *Server) init() {
	s.once.Do(func() {
		if s.Logf == nil {
			s.Logf = log.Printf
		}
		dial := s.Dial
		if dial == nil {
			dial = (&net.Dialer{Timeout: 10 * time.Second}).DialContext
		}
		mk := func(insecure bool) http.RoundTripper {
			return &http.Transport{
				DialContext:           dial,
				TLSClientConfig:       &tls.Config{InsecureSkipVerify: insecure}, //nolint:gosec // per-service opt-in for self-signed certs
				ForceAttemptHTTP2:     true,
				MaxIdleConnsPerHost:   8,
				IdleConnTimeout:       90 * time.Second,
				TLSHandshakeTimeout:   10 * time.Second,
				ResponseHeaderTimeout: 2 * time.Minute,
			}
		}
		s.plain, s.insecure = mk(false), mk(true)
		s.good = map[string]string{}
		s.gated = map[string]http.RoundTripper{}
		s.watch = map[string]*watched{}
		s.limiter = newLimiter(10, time.Minute)
		m := http.NewServeMux()
		m.HandleFunc("GET /api/info", s.info)
		m.HandleFunc("GET /api/integrations", func(w http.ResponseWriter, _ *http.Request) {
			reply(w, http.StatusOK, map[string]any{"integrations": Catalog()})
		})
		m.HandleFunc("POST /api/setup", s.claim)
		m.HandleFunc("POST /api/join", s.join)
		m.HandleFunc("GET /api/me", s.auth(RoleViewer, s.me))
		m.HandleFunc("GET /api/services", s.auth(RoleViewer, s.services))
		m.HandleFunc("PUT /api/services", s.auth(RoleAdmin, s.publish))
		m.HandleFunc("PUT /api/services/{id}", s.auth(RoleAdmin, s.putService))
		m.HandleFunc("DELETE /api/services/{id}", s.auth(RoleAdmin, s.deleteService))
		m.HandleFunc("GET /api/members", s.auth(RoleAdmin, s.members))
		m.HandleFunc("PATCH /api/members/{id}", s.auth(RoleAdmin, s.setRole))
		m.HandleFunc("DELETE /api/members/{id}", s.auth(RoleAdmin, s.removeMember))
		m.HandleFunc("DELETE /api/me", s.auth(RoleViewer, s.leave))
		m.HandleFunc("GET /api/invites", s.auth(RoleAdmin, s.invites))
		m.HandleFunc("POST /api/invites", s.auth(RoleAdmin, s.createInvite))
		m.HandleFunc("DELETE /api/invites/{id}", s.auth(RoleAdmin, s.revokeInvite))
		m.HandleFunc("POST /api/wake", s.auth(RoleViewer, s.wake))
		m.HandleFunc("GET /api/events", s.auth(RoleViewer, s.eventsFeed))
		m.HandleFunc("PUT /api/push", s.auth(RoleViewer, s.setPush))
		m.HandleFunc("DELETE /api/push", s.auth(RoleViewer, s.removePush))
		m.HandleFunc("GET /api/notifiers", s.auth(RoleAdmin, s.notifiers))
		m.HandleFunc("PUT /api/notifiers", s.auth(RoleAdmin, s.setNotifiers))
		m.HandleFunc("POST /api/notify/test", s.auth(RoleViewer, s.testNotify))
		m.HandleFunc("GET /api/sync", s.auth(RoleViewer, s.syncInfo))
		m.HandleFunc("GET /api/sync/{id}", s.auth(RoleViewer, s.getSync))
		m.HandleFunc("PUT /api/sync/{id}", s.auth(RoleViewer, s.putSync))
		m.HandleFunc("DELETE /api/sync/{id}", s.auth(RoleViewer, s.deleteSync))
		m.HandleFunc("/proxy/{id}/{path...}", s.auth(RoleViewer, s.relay))
		m.HandleFunc("/proxy/{id}", s.auth(RoleViewer, s.relay))
		m.Handle(mcpPath, s.mcpHandler())
		s.mux = m
	})
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.init()
	s.mux.ServeHTTP(w, r)
}

type ctxKey struct{}

func memberOf(r *http.Request) *Member { return r.Context().Value(ctxKey{}).(*Member) }

func (s *Server) auth(min Role, h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		tok := r.Header.Get(TokenHeader)
		m, ok := s.Store.Authenticate(tok)
		if !ok {
			fail(w, http.StatusUnauthorized, "This device isn't signed in to the Labrador server, or was removed. Join again with an invite code.")
			return
		}
		if min == RoleAdmin && m.Role != RoleAdmin {
			fail(w, http.StatusForbidden, "Only an admin of this Labrador server can do that.")
			return
		}
		h(w, r.WithContext(context.WithValue(r.Context(), ctxKey{}, m)))
	}
}

func reply(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// fail answers with the server's own error. The X-Labrador-Server header
// tells the app the error is the server's, not the relayed app's.
func fail(w http.ResponseWriter, status int, msg string) {
	w.Header().Set("X-Labrador-Server", Version)
	reply(w, status, map[string]string{"message": msg})
}

func decode(w http.ResponseWriter, r *http.Request, v any) bool {
	if err := json.NewDecoder(io.LimitReader(r.Body, 8<<20)).Decode(v); err != nil {
		fail(w, http.StatusBadRequest, "Bad request: "+err.Error())
		return false
	}
	return true
}

// TailnetInfo is the server's address on its tailnet.
type TailnetInfo struct {
	URL string `json:"url"`
	// ControlURL is the Headscale server; empty means Tailscale.
	ControlURL string `json:"controlUrl,omitempty"`
}

func (s *Server) info(w http.ResponseWriter, _ *http.Request) {
	out := map[string]any{
		"app": "labrador-server", "name": s.Store.Name(), "version": Version,
		"needsSetup": s.Store.NeedsSetup(),
	}
	if s.Tailnet != nil {
		if t := s.Tailnet(); t.URL != "" {
			out["tailnet"] = t
		}
	}
	reply(w, http.StatusOK, out)
}

type joinReq struct {
	Code   string `json:"code"`
	Device string `json:"device"`
}

func (s *Server) joined(w http.ResponseWriter, m *Member, token string) {
	m.TokenHash = ""
	reply(w, http.StatusOK, map[string]any{"token": token, "member": m, "name": s.Store.Name()})
}

func (s *Server) claim(w http.ResponseWriter, r *http.Request) {
	var req joinReq
	if !decode(w, r, &req) {
		return
	}
	if !s.limiter.allow(clientIP(r)) {
		fail(w, http.StatusTooManyRequests, "Too many tries. Wait a minute and try again.")
		return
	}
	m, tok, err := s.Store.Claim(req.Code, req.Device)
	if err != nil {
		fail(w, http.StatusForbidden, "That setup code isn't right, or the server already has an admin.")
		return
	}
	s.Logf("labrador-server: %q claimed the server as admin", m.Name)
	s.joined(w, m, tok)
}

func (s *Server) join(w http.ResponseWriter, r *http.Request) {
	var req joinReq
	if !decode(w, r, &req) {
		return
	}
	if !s.limiter.allow(clientIP(r)) {
		fail(w, http.StatusTooManyRequests, "Too many tries. Wait a minute and try again.")
		return
	}
	m, tok, err := s.Store.Join(req.Code, req.Device)
	if err != nil {
		fail(w, http.StatusForbidden, "That invite code isn't valid, or it has been used or has expired. Ask for a new one.")
		return
	}
	s.Logf("labrador-server: %q joined as %s", m.Name, m.Role)
	s.joined(w, m, tok)
}

func (s *Server) me(w http.ResponseWriter, r *http.Request) {
	m := memberOf(r)
	m.TokenHash = ""
	reply(w, http.StatusOK, map[string]any{"member": m, "name": s.Store.Name()})
}

func (s *Server) leave(w http.ResponseWriter, r *http.Request) {
	if err := s.Store.Remove(memberOf(r).ID); err != nil {
		fail(w, http.StatusConflict, err.Error())
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) services(w http.ResponseWriter, _ *http.Request) {
	list, has := s.Store.Services()
	type item struct {
		Service
		HasCredentials bool `json:"hasCredentials"`
	}
	out := make([]item, 0, len(list))
	for _, sv := range list {
		out = append(out, item{sv, has[sv.ID]})
	}
	if d, ok := s.dockerService(); ok {
		out = append(out, item{d, false})
	}
	reply(w, http.StatusOK, map[string]any{"services": out})
}

func (s *Server) publish(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Services    []Service               `json:"services"`
		Credentials map[string]*Credentials `json:"credentials"`
	}
	if !decode(w, r, &req) {
		return
	}
	if req.Credentials == nil {
		req.Credentials = map[string]*Credentials{}
	}
	if err := prepareServices(req.Services, req.Credentials); err != nil {
		fail(w, http.StatusBadRequest, err.Error())
		return
	}
	if err := s.Store.Publish(req.Services, req.Credentials); err != nil {
		fail(w, http.StatusBadRequest, err.Error())
		return
	}
	s.mu.Lock()
	s.good = map[string]string{}
	s.gated = map[string]http.RoundTripper{}
	s.watch = map[string]*watched{}
	s.mu.Unlock()
	s.Logf("labrador-server: %q shared %d services", memberOf(r).Name, len(req.Services))
	s.services(w, r)
}

// prepareServices checks services and turns plain keys in creds into how
// each app expects them. A credentials entry that ends up with nothing to
// store is removed, so the service keeps the credentials it had.
func prepareServices(services []Service, creds map[string]*Credentials) error {
	for _, sv := range services {
		if sv.ID == DockerServiceID {
			return errors.New(sv.Name + ": that id is the server's own Docker")
		}
		for _, a := range sv.Addresses {
			if u, err := url.Parse(a.URL); err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
				return errors.New(sv.Name + ": " + a.URL + " isn't an http(s) address")
			}
		}
	}
	byID := map[string]Service{}
	for _, sv := range services {
		byID[sv.ID] = sv
	}
	for id, c := range creds {
		if c == nil {
			continue
		}
		if _, err := c.Gate.certificate(); err != nil {
			return errors.New(byID[id].Name + ": " + err.Error())
		}
		if c.Key == "" {
			continue
		}
		sv, ok := byID[id]
		if !ok {
			continue
		}
		d, err := derive(sv.IntegrationID, c.Key, c.Username)
		if err != nil {
			return err
		}
		if d == nil {
			if c.Gate == nil {
				delete(creds, id)
				continue
			}
			d = &Credentials{}
		}
		d.Gate = c.Gate
		creds[id] = d
	}
	return nil
}

// putService adds or updates one service. Credentials left out keep the
// stored ones; credentials sent replace them.
func (s *Server) putService(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var req struct {
		Service     Service      `json:"service"`
		Credentials *Credentials `json:"credentials"`
	}
	if !decode(w, r, &req) {
		return
	}
	if req.Service.ID == "" {
		req.Service.ID = id
	}
	if req.Service.ID != id {
		fail(w, http.StatusBadRequest, "The service id in the body doesn't match the one in the path.")
		return
	}
	creds := map[string]*Credentials{}
	if req.Credentials != nil {
		creds[id] = req.Credentials
	}
	if err := prepareServices([]Service{req.Service}, creds); err != nil {
		fail(w, http.StatusBadRequest, err.Error())
		return
	}
	created, err := s.Store.UpsertService(req.Service, creds[id])
	if err != nil {
		fail(w, http.StatusBadRequest, err.Error())
		return
	}
	s.resetService(id)
	verb := "updated"
	if created {
		verb = "added"
	}
	s.Logf("labrador-server: %q %s %s", memberOf(r).Name, verb, req.Service.Name)
	s.services(w, r)
}

func (s *Server) deleteService(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if id == DockerServiceID {
		fail(w, http.StatusBadRequest, "The server's own Docker isn't a shared service; set LABRADOR_DOCKER to empty to stop sharing it.")
		return
	}
	if err := s.Store.DeleteService(id); err != nil {
		storeFail(w, err)
		return
	}
	s.resetService(id)
	s.Logf("labrador-server: %q removed service %s", memberOf(r).Name, id)
	s.services(w, r)
}

// resetService forgets cached state for one service.
func (s *Server) resetService(id string) {
	s.mu.Lock()
	delete(s.good, id)
	delete(s.gated, id)
	delete(s.watch, id)
	s.mu.Unlock()
}

func (s *Server) members(w http.ResponseWriter, _ *http.Request) {
	reply(w, http.StatusOK, map[string]any{"members": s.Store.Members()})
}

func (s *Server) setRole(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Role Role `json:"role"`
	}
	if !decode(w, r, &req) {
		return
	}
	if err := s.Store.SetRole(r.PathValue("id"), req.Role); err != nil {
		storeFail(w, err)
		return
	}
	s.members(w, r)
}

func (s *Server) removeMember(w http.ResponseWriter, r *http.Request) {
	if err := s.Store.Remove(r.PathValue("id")); err != nil {
		storeFail(w, err)
		return
	}
	s.members(w, r)
}

func storeFail(w http.ResponseWriter, err error) {
	if errors.Is(err, errNotFound) {
		fail(w, http.StatusNotFound, "Not found")
		return
	}
	fail(w, http.StatusConflict, err.Error())
}

func (s *Server) invites(w http.ResponseWriter, _ *http.Request) {
	reply(w, http.StatusOK, map[string]any{"invites": s.Store.Invites()})
}

func (s *Server) createInvite(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Role  Role    `json:"role"`
		Uses  int     `json:"uses"`
		Hours float64 `json:"hours"`
		Note  string  `json:"note"`
	}
	if !decode(w, r, &req) {
		return
	}
	if req.Role == "" {
		req.Role = RoleMember
	}
	inv, code, err := s.Store.CreateInvite(req.Role, req.Uses, time.Duration(req.Hours*float64(time.Hour)), req.Note)
	if err != nil {
		fail(w, http.StatusBadRequest, err.Error())
		return
	}
	reply(w, http.StatusOK, map[string]any{"invite": inv, "code": code})
}

func (s *Server) revokeInvite(w http.ResponseWriter, r *http.Request) {
	if err := s.Store.RevokeInvite(r.PathValue("id")); err != nil {
		storeFail(w, err)
		return
	}
	s.invites(w, r)
}

// readsOnly reports whether a POST only reads, for the apps whose APIs
// read that way. It leaves the body as it was.
func (s *Server) readsOnly(w http.ResponseWriter, r *http.Request, sv Service, path string) bool {
	in := catalog[sv.IntegrationID]
	if r.Method != http.MethodPost || r.URL.RawQuery != "" || (in.GraphQLPath == "" && in.ReadPath == "") {
		return false
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
	if err != nil {
		return false
	}
	r.Body = io.NopCloser(bytes.NewReader(body))
	return !in.writes(path, body)
}

// relay forwards /proxy/<id>/<path> to the service with its credentials.
func (s *Server) relay(w http.ResponseWriter, r *http.Request) {
	m := memberOf(r)
	if r.PathValue("id") == DockerServiceID && s.DockerSocket != "" {
		s.dockerRelay(w, r)
		return
	}
	sv, cred, ok := s.Store.Service(r.PathValue("id"))
	if !ok {
		fail(w, http.StatusNotFound, "This service isn't shared on the Labrador server any more.")
		return
	}
	// Keep the path exactly as sent (encoded slashes and all).
	rawPath := strings.TrimPrefix(r.URL.EscapedPath(), "/proxy/"+url.PathEscape(sv.ID))
	if rawPath == "" {
		rawPath = "/"
	}
	path, err := url.PathUnescape(rawPath)
	if err != nil {
		fail(w, http.StatusBadRequest, "Bad path")
		return
	}
	isLogin := cred.Login != nil && r.Method == http.MethodPost && path == cred.Login.Path
	if m.Role == RoleViewer && r.Method != http.MethodGet && r.Method != http.MethodHead && !isLogin && !s.readsOnly(w, r, sv, path) {
		fail(w, http.StatusForbidden, "You can look but not change things on this Labrador server. Ask an admin for more access.")
		return
	}
	base, err := s.pick(r.Context(), sv)
	if err != nil {
		fail(w, http.StatusBadGateway, "The Labrador server can't reach "+sv.Name+": "+err.Error())
		return
	}
	target, _ := url.Parse(base)
	if isLogin {
		var body, ctype string
		if cred.Login.JSON {
			b, _ := json.Marshal(cred.Login.Fields)
			body, ctype = string(b), "application/json"
		} else {
			form := url.Values{}
			for k, v := range cred.Login.Fields {
				form.Set(k, v)
			}
			body, ctype = form.Encode(), "application/x-www-form-urlencoded"
		}
		r.Body = io.NopCloser(strings.NewReader(body))
		r.ContentLength = int64(len(body))
		r.Header.Set("Content-Type", ctype)
	}
	rt := s.plain
	if sv.TrustSelfSigned {
		rt = s.insecure
	}
	gate := cred.Gate
	if target.Scheme != "https" {
		gate = nil
	}
	if gate != nil && gate.Cert != "" {
		if rt, err = s.gateTransport(sv.ID, sv.TrustSelfSigned, gate); err != nil {
			fail(w, http.StatusBadGateway, sv.Name+": "+err.Error())
			return
		}
	}
	rp := &httputil.ReverseProxy{
		Transport:     rt,
		FlushInterval: -1,
		Rewrite: func(pr *httputil.ProxyRequest) {
			out := pr.Out
			out.URL.Scheme = target.Scheme
			out.URL.Host = target.Host
			out.URL.Path = strings.TrimSuffix(target.Path, "/") + path
			out.URL.RawPath = strings.TrimSuffix(target.EscapedPath(), "/") + rawPath
			// Only rebuild the query when adding to it: re-encoding turns
			// %20 into +, which some apps (Seerr) refuse.
			if len(cred.Query) > 0 {
				q := out.URL.Query()
				for k, v := range cred.Query {
					q.Set(k, v)
				}
				out.URL.RawQuery = q.Encode()
			}
			out.Host = target.Host
			out.Header.Del(TokenHeader)
			if gate != nil {
				for k, v := range gate.Headers {
					out.Header.Set(k, v)
				}
			}
			for k, v := range cred.Headers {
				out.Header.Set(k, v)
			}
			// Apps that check where a request came from (qBittorrent)
			// see their own address.
			origin := target.Scheme + "://" + target.Host
			if out.Header.Get("Origin") != "" {
				out.Header.Set("Origin", origin)
			}
			if out.Header.Get("Referer") != "" {
				out.Header.Set("Referer", origin+"/")
			}
		},
		ErrorHandler: func(w http.ResponseWriter, _ *http.Request, err error) {
			s.forget(sv.ID)
			fail(w, http.StatusBadGateway, "The Labrador server can't reach "+sv.Name+": "+err.Error())
		},
	}
	rp.ServeHTTP(w, r)
}

// pick returns the first of a service's addresses that accepts a
// connection, remembering it until a request through it fails.
func (s *Server) pick(ctx context.Context, sv Service) (string, error) {
	s.mu.Lock()
	good, ok := s.good[sv.ID]
	s.mu.Unlock()
	if ok {
		return good, nil
	}
	if len(sv.Addresses) == 0 {
		return "", errors.New("it has no address")
	}
	if len(sv.Addresses) == 1 {
		return sv.Addresses[0].URL, nil
	}
	dial := s.Dial
	if dial == nil {
		dial = (&net.Dialer{}).DialContext
	}
	var lastErr error
	for _, a := range sv.Addresses {
		u, err := url.Parse(a.URL)
		if err != nil {
			lastErr = err
			continue
		}
		host := u.Host
		if u.Port() == "" {
			port := "80"
			if u.Scheme == "https" {
				port = "443"
			}
			host = net.JoinHostPort(u.Hostname(), port)
		}
		c, cancel := context.WithTimeout(ctx, 3*time.Second)
		conn, err := dial(c, "tcp", host)
		cancel()
		if err != nil {
			lastErr = err
			continue
		}
		conn.Close()
		s.mu.Lock()
		s.good[sv.ID] = a.URL
		s.mu.Unlock()
		return a.URL, nil
	}
	return "", lastErr
}

func (s *Server) forget(id string) {
	s.mu.Lock()
	delete(s.good, id)
	s.mu.Unlock()
}

func clientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

// limiter allows n tries per window per address, for code guessing.
type limiter struct {
	n      int
	window time.Duration
	mu     sync.Mutex
	seen   map[string][]time.Time
}

func newLimiter(n int, window time.Duration) *limiter {
	return &limiter{n: n, window: window, seen: map[string][]time.Time{}}
}

func (l *limiter) allow(key string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	keep := l.seen[key][:0]
	for _, t := range l.seen[key] {
		if now.Sub(t) < l.window {
			keep = append(keep, t)
		}
	}
	if len(keep) >= l.n {
		l.seen[key] = keep
		return false
	}
	l.seen[key] = append(keep, now)
	return true
}
