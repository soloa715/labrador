package server

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

type lab struct {
	t        *testing.T
	srv      *httptest.Server
	app      *httptest.Server // a pretend homelab app
	store    *Store
	setup    string
	lastSeen *http.Request
	body     string
}

func newLab(t *testing.T) *lab {
	t.Helper()
	l := &lab{t: t}
	l.app = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		l.lastSeen = r
		b, _ := io.ReadAll(r.Body)
		l.body = string(b)
		switch r.URL.Path {
		case "/api/v2/auth/login":
			http.SetCookie(w, &http.Cookie{Name: "SID", Value: "s1"})
			w.WriteHeader(http.StatusNoContent)
		case "/api/v3/system/status":
			if r.Header.Get("X-Api-Key") != "k3y" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			_, _ = io.WriteString(w, `{"version":"4.0"}`)
		default:
			_, _ = io.WriteString(w, r.Method+" "+r.URL.EscapedPath()+"?"+r.URL.RawQuery)
		}
	}))
	t.Cleanup(l.app.Close)
	store, code, err := Open(t.TempDir(), "Test lab", "")
	if err != nil {
		t.Fatal(err)
	}
	l.store, l.setup = store, code
	l.srv = httptest.NewServer(&Server{Store: store, Logf: t.Logf})
	t.Cleanup(l.srv.Close)
	return l
}

func (l *lab) do(method, path, token string, body any) (int, map[string]any, http.Header) {
	l.t.Helper()
	var rd io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	req, _ := http.NewRequest(method, l.srv.URL+path, rd)
	if token != "" {
		req.Header.Set(TokenHeader, token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		l.t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	var out map[string]any
	if json.Unmarshal(b, &out) != nil {
		out = map[string]any{"raw": string(b)}
	}
	return resp.StatusCode, out, resp.Header
}

func (l *lab) admin() string {
	l.t.Helper()
	st, out, _ := l.do("POST", "/api/setup", "", map[string]string{"code": l.setup, "device": "Kareem's laptop"})
	if st != 200 {
		l.t.Fatalf("setup: %d %v", st, out)
	}
	return out["token"].(string)
}

func (l *lab) invite(admin, role string) string {
	l.t.Helper()
	st, out, _ := l.do("POST", "/api/invites", admin, map[string]any{"role": role, "uses": 1})
	if st != 200 {
		l.t.Fatalf("invite: %d %v", st, out)
	}
	return out["code"].(string)
}

func (l *lab) joinAs(code, device string) string {
	l.t.Helper()
	st, out, _ := l.do("POST", "/api/join", "", map[string]string{"code": code, "device": device})
	if st != 200 {
		l.t.Fatalf("join: %d %v", st, out)
	}
	return out["token"].(string)
}

func (l *lab) share(admin string) {
	l.t.Helper()
	st, out, _ := l.do("PUT", "/api/services", admin, map[string]any{
		"services": []Service{
			{ID: "s1", IntegrationID: "sonarr", Name: "Sonarr", Addresses: []Address{{URL: "http://127.0.0.1:1"}, {URL: l.app.URL}}},
			{ID: "q1", IntegrationID: "qbittorrent", Name: "qBittorrent", Addresses: []Address{{URL: l.app.URL}}, Options: map[string]any{"username": "admin"}},
			{ID: "n1", IntegrationID: "sabnzbd", Name: "SABnzbd", Addresses: []Address{{URL: l.app.URL + "/sab"}}},
		},
		"credentials": map[string]Credentials{
			"s1": {Headers: map[string]string{"X-Api-Key": "k3y"}},
			"q1": {Login: &Login{Path: "/api/v2/auth/login", Fields: map[string]string{"username": "admin", "password": "pw"}}},
			"n1": {Query: map[string]string{"apikey": "sabkey"}},
		},
	})
	if st != 200 {
		l.t.Fatalf("share: %d %v", st, out)
	}
}

func TestSetupOnceThenInvites(t *testing.T) {
	l := newLab(t)
	_, info, _ := l.do("GET", "/api/info", "", nil)
	if info["needsSetup"] != true || info["name"] != "Test lab" || info["tailnet"] != nil {
		t.Fatalf("info: %v", info)
	}
	if st, _, _ := l.do("POST", "/api/setup", "", map[string]string{"code": "WRONG-CODE"}); st != 403 {
		t.Fatalf("wrong setup code: %d", st)
	}
	// Codes ignore case and dashes.
	l.setup = strings.ToLower(strings.ReplaceAll(l.setup, "-", ""))
	admin := l.admin()
	if st, _, _ := l.do("POST", "/api/setup", "", map[string]string{"code": l.setup}); st != 403 {
		t.Fatalf("second claim: %d", st)
	}
	_, info, _ = l.do("GET", "/api/info", "", nil)
	if info["needsSetup"] != false {
		t.Fatal("still needs setup")
	}

	code := l.invite(admin, "member")
	member := l.joinAs(code, "Mum's phone")
	if st, _, _ := l.do("POST", "/api/join", "", map[string]string{"code": code}); st != 403 {
		t.Fatalf("single-use invite used twice: %d", st)
	}
	_, me, _ := l.do("GET", "/api/me", member, nil)
	if m := me["member"].(map[string]any); m["role"] != "member" || m["name"] != "Mum's phone" || m["tokenHash"] != nil {
		t.Fatalf("me: %v", me)
	}
	if st, _, _ := l.do("POST", "/api/invites", member, map[string]any{}); st != 403 {
		t.Fatalf("member made an invite: %d", st)
	}
	if st, _, _ := l.do("GET", "/api/me", "lbr_nope", nil); st != 401 {
		t.Fatalf("bad token: %d", st)
	}
}

func TestMembersSeeServicesWithoutKeys(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	l.share(admin)
	member := l.joinAs(l.invite(admin, "member"), "Phone")
	_, out, _ := l.do("GET", "/api/services", member, nil)
	b, _ := json.Marshal(out)
	if strings.Contains(string(b), "k3y") || strings.Contains(string(b), "sabkey") || strings.Contains(string(b), `"pw"`) {
		t.Fatalf("keys leaked to a member: %s", b)
	}
	list := out["services"].([]any)
	if len(list) != 3 || list[0].(map[string]any)["hasCredentials"] != true {
		t.Fatalf("services: %v", list)
	}
}

func TestRelayAddsCredentials(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	l.share(admin)
	member := l.joinAs(l.invite(admin, "member"), "Phone")

	// Header key; the first address is down, so the second is used.
	st, out, _ := l.do("GET", "/proxy/s1/api/v3/system/status", member, nil)
	if st != 200 || out["version"] != "4.0" {
		t.Fatalf("sonarr through relay: %d %v", st, out)
	}
	if l.lastSeen.Header.Get(TokenHeader) != "" {
		t.Fatal("device token forwarded to the app")
	}

	// Query key, base path kept, encoded path kept.
	_, out, _ = l.do("GET", "/proxy/n1/api?mode=queue&x=a%2Fb", member, nil)
	raw := out["raw"].(string)
	u, _ := url.Parse("http://x" + strings.TrimPrefix(raw, "GET "))
	if u.Path != "/sab/api" || u.Query().Get("apikey") != "sabkey" || u.Query().Get("mode") != "queue" || u.Query().Get("x") != "a/b" {
		t.Fatalf("sab through relay: %s", raw)
	}
	_, out, _ = l.do("GET", "/proxy/s1/a%2Fb/c", member, nil)
	if !strings.HasPrefix(out["raw"].(string), "GET /a%2Fb/c") {
		t.Fatalf("encoded path: %v", out)
	}

	// Form login gets the stored user name and password; cookie comes back.
	req, _ := http.NewRequest("POST", l.srv.URL+"/proxy/q1/api/v2/auth/login", strings.NewReader("username=&password="))
	req.Header.Set(TokenHeader, member)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Referer", l.srv.URL)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 204 || !strings.Contains(resp.Header.Get("Set-Cookie"), "SID=s1") {
		t.Fatalf("login: %d %v", resp.StatusCode, resp.Header)
	}
	if l.body != "password=pw&username=admin" {
		t.Fatalf("login body: %q", l.body)
	}
	if l.lastSeen.Header.Get("Referer") != l.app.URL+"/" {
		t.Fatalf("referer not rewritten: %q", l.lastSeen.Header.Get("Referer"))
	}
}

func TestViewersOnlyRead(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	l.share(admin)
	viewer := l.joinAs(l.invite(admin, "viewer"), "Guest tablet")
	if st, _, _ := l.do("GET", "/proxy/s1/api/v3/queue", viewer, nil); st != 200 {
		t.Fatalf("viewer read: %d", st)
	}
	if st, _, _ := l.do("POST", "/proxy/s1/api/v3/command", viewer, map[string]string{"name": "RssSync"}); st != 403 {
		t.Fatalf("viewer wrote: %d", st)
	}
	// Signing in is allowed, so viewers can read cookie-session apps.
	if st, _, _ := l.do("POST", "/proxy/q1/api/v2/auth/login", viewer, nil); st != 204 {
		t.Fatalf("viewer login: %d", st)
	}
}

func TestRemoveMemberAndKeepAnAdmin(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	member := l.joinAs(l.invite(admin, "member"), "Phone")
	_, out, _ := l.do("GET", "/api/members", admin, nil)
	var phoneID, adminID string
	for _, m := range out["members"].([]any) {
		mm := m.(map[string]any)
		if mm["name"] == "Phone" {
			phoneID = mm["id"].(string)
		} else {
			adminID = mm["id"].(string)
		}
	}
	if st, _, _ := l.do("PATCH", "/api/members/"+adminID, admin, map[string]string{"role": "member"}); st != 409 {
		t.Fatalf("demoted the last admin: %d", st)
	}
	if st, _, _ := l.do("DELETE", "/api/members/"+phoneID, admin, nil); st != 200 {
		t.Fatalf("remove: %d", st)
	}
	if st, _, _ := l.do("GET", "/api/me", member, nil); st != 401 {
		t.Fatalf("removed member still in: %d", st)
	}
}

func TestPublishKeepsKeysTheAdminDidntSend(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	l.share(admin)
	// Same services, no credentials: keys stay. Drop n1: its key goes.
	st, _, _ := l.do("PUT", "/api/services", admin, map[string]any{
		"services": []Service{
			{ID: "s1", IntegrationID: "sonarr", Name: "Sonarr", Addresses: []Address{{URL: l.app.URL}}},
		},
	})
	if st != 200 {
		t.Fatal(st)
	}
	if _, c, _ := l.store.Service("s1"); c.Headers["X-Api-Key"] != "k3y" {
		t.Fatal("key lost")
	}
	if _, _, ok := l.store.Service("n1"); ok {
		t.Fatal("removed service still shared")
	}
	if len(l.store.st.Credentials) != 1 {
		t.Fatalf("credentials of removed services kept: %v", l.store.st.Credentials)
	}
	if st, _, _ := l.do("PUT", "/api/services", admin, map[string]any{
		"services": []Service{{ID: "x", IntegrationID: "x", Name: "x", Addresses: []Address{{URL: "file:///etc/passwd"}}}},
	}); st != 400 {
		t.Fatalf("non-http address accepted: %d", st)
	}
}

func TestStateSurvivesRestartAndExpiry(t *testing.T) {
	dir := t.TempDir()
	s, code, _ := Open(dir, "", "AAAA-BBBB-CCCC")
	if code != "AAAA-BBBB-CCCC" {
		t.Fatal(code)
	}
	_, tok, err := s.Claim("aaaabbbbcccc", "laptop")
	if err != nil {
		t.Fatal(err)
	}
	_, inviteCode, _ := s.CreateInvite(RoleMember, 5, time.Hour, "")
	s2, code2, err := Open(dir, "", "")
	if err != nil || code2 != "" {
		t.Fatalf("reopen: %v %q", err, code2)
	}
	if _, ok := s2.Authenticate(tok); !ok {
		t.Fatal("admin token lost on restart")
	}
	s2.now = func() time.Time { return time.Now().Add(2 * time.Hour) }
	if _, _, err := s2.Join(inviteCode, "late"); err == nil {
		t.Fatal("expired invite worked")
	}
}

func TestJoinIsRateLimited(t *testing.T) {
	l := newLab(t)
	var st int
	for range 11 {
		st, _, _ = l.do("POST", "/api/join", "", map[string]string{"code": "XXXX-XXXX-XXXX"})
	}
	if st != 429 {
		t.Fatalf("11th try: %d", st)
	}
}

func TestPlainKeysAreTurnedIntoEachAppsScheme(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	st, out, _ := l.do("PUT", "/api/services", admin, map[string]any{
		"services": []Service{
			{ID: "a", IntegrationID: "sonarr", Name: "Sonarr", Addresses: []Address{{URL: l.app.URL}}},
			{ID: "b", IntegrationID: "jellyfin", Name: "Jellyfin", Addresses: []Address{{URL: l.app.URL}}},
			{ID: "c", IntegrationID: "sabnzbd", Name: "SABnzbd", Addresses: []Address{{URL: l.app.URL}}},
			{ID: "d", IntegrationID: "qbittorrent", Name: "qBittorrent", Addresses: []Address{{URL: l.app.URL}}},
			{ID: "e", IntegrationID: "proxmox", Name: "Proxmox", Addresses: []Address{{URL: l.app.URL}}},
			{ID: "f", IntegrationID: "docker", Name: "Docker", Addresses: []Address{{URL: l.app.URL}}},
		},
		"credentials": map[string]Credentials{
			"a": {Key: "k3y"},
			"b": {Key: "jf"},
			"c": {Key: "sab"},
			"d": {Key: "pw", Username: "admin"},
			"e": {Key: "s3c", Username: "root@pam!lab"},
			"f": {Key: "nothing"},
		},
	})
	if st != 200 {
		t.Fatalf("%d %v", st, out)
	}
	get := func(id string) Credentials { _, c, _ := l.store.Service(id); return c }
	if get("a").Headers["X-Api-Key"] != "k3y" || get("a").Key != "" {
		t.Fatalf("sonarr: %+v", get("a"))
	}
	if !strings.Contains(get("b").Headers["Authorization"], `Token="jf"`) {
		t.Fatalf("jellyfin: %+v", get("b"))
	}
	if get("c").Query["apikey"] != "sab" {
		t.Fatalf("sab: %+v", get("c"))
	}
	if c := get("d"); c.Login == nil || c.Login.Path != "/api/v2/auth/login" || c.Login.Fields["password"] != "pw" {
		t.Fatalf("qbit: %+v", c)
	}
	if get("e").Headers["Authorization"] != "PVEAPIToken=root@pam!lab=s3c" {
		t.Fatalf("proxmox: %+v", get("e"))
	}
	if _, has := l.store.st.Credentials["f"]; has {
		t.Fatal("docker needs no key but one was stored")
	}
	if b, _ := json.Marshal(l.store.st); strings.Contains(string(b), `"key"`) {
		t.Fatal("plain key stored")
	}
	st, out, _ = l.do("PUT", "/api/services", admin, map[string]any{
		"services":    []Service{{ID: "d", IntegrationID: "qbittorrent", Name: "q", Addresses: []Address{{URL: l.app.URL}}}},
		"credentials": map[string]Credentials{"d": {Key: "pw"}},
	})
	if st != 400 || !strings.Contains(out["message"].(string), "username") {
		t.Fatalf("missing username: %d %v", st, out)
	}
	_, out, _ = l.do("GET", "/api/integrations", "", nil)
	if len(out["integrations"].([]any)) < 15 {
		t.Fatalf("catalog: %v", out)
	}
}

func TestJSONSignInBasicAuthAndPlexTokens(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	st, out, _ := l.do("PUT", "/api/services", admin, map[string]any{
		"services": []Service{
			{ID: "p", IntegrationID: "pihole", Name: "Pi-hole", Addresses: []Address{{URL: l.app.URL}}},
			{ID: "g", IntegrationID: "adguard-home", Name: "AdGuard", Addresses: []Address{{URL: l.app.URL}}},
			{ID: "x", IntegrationID: "plex", Name: "Plex", Addresses: []Address{{URL: l.app.URL}}},
			{ID: "n", IntegrationID: "navidrome", Name: "Navidrome", Addresses: []Address{{URL: l.app.URL}}},
		},
		"credentials": map[string]Credentials{
			"p": {Key: "ph-pw"},
			"g": {Key: "ag-pw", Username: "admin"},
			"x": {Key: "plx"},
			"n": {Key: "pw", Username: "mum"},
		},
	})
	if st != 200 {
		t.Fatalf("%d %v", st, out)
	}
	viewer := l.joinAs(l.invite(admin, "viewer"), "phone")

	// The member's app signs in with no password; the server sends it, as JSON.
	st, _, _ = l.do("POST", "/proxy/p/api/auth", viewer, map[string]string{"password": ""})
	if st != 200 || l.lastSeen.Header.Get("Content-Type") != "application/json" || l.body != `{"password":"ph-pw"}` {
		t.Fatalf("pi-hole sign-in: %d %q %q", st, l.lastSeen.Header.Get("Content-Type"), l.body)
	}
	l.do("GET", "/proxy/g/control/status", viewer, nil)
	if u, p, ok := l.lastSeen.BasicAuth(); !ok || u != "admin" || p != "ag-pw" {
		t.Fatalf("adguard basic auth: %q %q %v", u, p, ok)
	}
	l.do("GET", "/proxy/x/library/sections", viewer, nil)
	if l.lastSeen.Header.Get("X-Plex-Token") != "plx" {
		t.Fatalf("plex token: %v", l.lastSeen.Header)
	}
	// Subsonic: user and hex-encoded password join the app's own query.
	l.do("GET", "/proxy/n/rest/getAlbumList2?type=newest&size=8", viewer, nil)
	q := l.lastSeen.URL.Query()
	if q.Get("u") != "mum" || q.Get("p") != "enc:7077" || q.Get("f") != "json" || q.Get("type") != "newest" {
		t.Fatalf("navidrome query: %v", q)
	}
}

func TestInfoSaysWhereTheTailnetIs(t *testing.T) {
	store, _, err := Open(t.TempDir(), "Lab", "")
	if err != nil {
		t.Fatal(err)
	}
	var ready atomic.Bool
	srv := httptest.NewServer(&Server{Store: store, Logf: t.Logf, Tailnet: func() TailnetInfo {
		if !ready.Load() {
			return TailnetInfo{}
		}
		return TailnetInfo{URL: "http://100.64.0.7", ControlURL: "https://hs.example"}
	}})
	defer srv.Close()
	get := func() map[string]any {
		r, err := http.Get(srv.URL + "/api/info")
		if err != nil {
			t.Fatal(err)
		}
		defer r.Body.Close()
		var m map[string]any
		if err := json.NewDecoder(r.Body).Decode(&m); err != nil {
			t.Fatal(err)
		}
		return m
	}
	if m := get(); m["tailnet"] != nil {
		t.Fatalf("tailnet before the node is up: %v", m)
	}
	ready.Store(true)
	tn, _ := get()["tailnet"].(map[string]any)
	if tn["url"] != "http://100.64.0.7" || tn["controlUrl"] != "https://hs.example" {
		t.Fatalf("tailnet: %v", tn)
	}
}
