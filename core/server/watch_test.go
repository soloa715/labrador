package server

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeApps pretends to be Sonarr, qBittorrent and SABnzbd at once, with
// lists the test can add to and a switch to take them down.
type fakeApps struct {
	mu       sync.Mutex
	down     bool
	sonarr   []map[string]any
	torrents []map[string]any
	sab      []map[string]any
	logins   int
}

func (f *fakeApps) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.down {
		w.WriteHeader(http.StatusBadGateway)
		return
	}
	switch {
	case r.URL.Path == "/ping" || r.URL.Path == "/" || r.URL.Path == "/sab/":
		_, _ = io.WriteString(w, "OK")
	case r.URL.Path == "/api/v3/history":
		if r.Header.Get("X-Api-Key") != "k3y" || r.URL.Query().Get("eventType") != "3" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"records": f.sonarr})
	case r.URL.Path == "/api/v2/auth/login":
		_ = r.ParseForm()
		if r.PostForm.Get("password") != "pw" {
			_, _ = io.WriteString(w, "Fails.")
			return
		}
		f.logins++
		http.SetCookie(w, &http.Cookie{Name: "SID", Value: "s1", Path: "/"})
		w.WriteHeader(http.StatusNoContent)
	case r.URL.Path == "/api/v2/torrents/info":
		if c, err := r.Cookie("SID"); err != nil || c.Value != "s1" {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		_ = json.NewEncoder(w).Encode(f.torrents)
	case r.URL.Path == "/sab/api":
		if r.URL.Query().Get("apikey") != "sabkey" || r.URL.Query().Get("mode") != "history" {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"history": map[string]any{"slots": f.sab}})
	default:
		w.WriteHeader(http.StatusNotFound)
	}
}

// catcher records what notifiers and push endpoints receive.
type catcher struct {
	mu   sync.Mutex
	got  []*http.Request
	body []string
	code int
	hit  chan struct{}
}

func newCatcher(t *testing.T) (*catcher, *httptest.Server) {
	c := &catcher{hit: make(chan struct{}, 100)}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		c.mu.Lock()
		c.got = append(c.got, r)
		c.body = append(c.body, string(b))
		code := c.code
		c.mu.Unlock()
		if code != 0 {
			w.WriteHeader(code)
		}
		c.hit <- struct{}{}
	}))
	t.Cleanup(srv.Close)
	return c, srv
}

func (c *catcher) wait(t *testing.T, n int) {
	t.Helper()
	for range n {
		select {
		case <-c.hit:
		case <-time.After(5 * time.Second):
			t.Fatalf("waited for %d deliveries", n)
		}
	}
}

func (c *catcher) none(t *testing.T) {
	t.Helper()
	select {
	case <-c.hit:
		c.mu.Lock()
		defer c.mu.Unlock()
		t.Fatalf("unexpected delivery: %s", c.body[len(c.body)-1])
	case <-time.After(200 * time.Millisecond):
	}
}

type watchLab struct {
	*lab
	server *Server
	apps   *fakeApps
	admin  string
}

func newWatchLab(t *testing.T) *watchLab {
	t.Helper()
	apps := &fakeApps{}
	appSrv := httptest.NewServer(apps)
	t.Cleanup(appSrv.Close)
	store, code, err := Open(t.TempDir(), "Test lab", "")
	if err != nil {
		t.Fatal(err)
	}
	s := &Server{Store: store, Logf: t.Logf}
	l := &lab{t: t, store: store, setup: code}
	l.srv = httptest.NewServer(s)
	t.Cleanup(l.srv.Close)
	w := &watchLab{lab: l, server: s, apps: apps}
	w.admin = l.admin()
	st, out, _ := l.do("PUT", "/api/services", w.admin, map[string]any{
		"services": []Service{
			{ID: "s1", IntegrationID: "sonarr", Name: "Sonarr", Addresses: []Address{{URL: appSrv.URL}}},
			{ID: "q1", IntegrationID: "qbittorrent", Name: "qBittorrent", Addresses: []Address{{URL: appSrv.URL}}},
			{ID: "n1", IntegrationID: "sabnzbd", Name: "SABnzbd", Addresses: []Address{{URL: appSrv.URL + "/sab"}}},
		},
		"credentials": map[string]Credentials{
			"s1": {Headers: map[string]string{"X-Api-Key": "k3y"}},
			"q1": {Login: &Login{Path: "/api/v2/auth/login", Fields: map[string]string{"username": "admin", "password": "pw"}}},
			"n1": {Query: map[string]string{"apikey": "sabkey"}},
		},
	})
	if st != 200 {
		t.Fatalf("share: %d %v", st, out)
	}
	return w
}

func (w *watchLab) events(token string, after int64, wait int) ([]Event, int64) {
	w.t.Helper()
	path := "/api/events"
	if after >= 0 {
		path += fmt.Sprintf("?after=%d&wait=%d", after, wait)
	}
	req, _ := http.NewRequest("GET", w.srv.URL+path, nil)
	req.Header.Set(TokenHeader, token)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		w.t.Fatal(err)
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		w.t.Fatalf("events: %d", res.StatusCode)
	}
	var out struct {
		Events []Event `json:"events"`
		Last   int64   `json:"last"`
	}
	if err := json.NewDecoder(res.Body).Decode(&out); err != nil {
		w.t.Fatal(err)
	}
	return out.Events, out.Last
}

func titles(list []Event) string {
	var t []string
	for _, e := range list {
		t = append(t, e.Kind+": "+e.Title)
	}
	return strings.Join(t, " | ")
}

func TestWatchFirstPollIsBaselineThenNewItems(t *testing.T) {
	w := newWatchLab(t)
	ctx := context.Background()
	w.apps.sonarr = []map[string]any{{"id": 1, "sourceTitle": "Old.Show.S01E01"}}
	w.apps.torrents = []map[string]any{{"hash": "aaa", "name": "Old torrent"}}
	w.apps.sab = []map[string]any{{"nzo_id": "n1", "name": "Old nzb", "status": "Completed"}}
	w.server.WatchOnce(ctx)
	if list, _ := w.events(w.admin, -1, 0); len(list) != 0 {
		t.Fatalf("first poll should only remember what's there: %s", titles(list))
	}
	if w.apps.logins != 1 {
		t.Fatalf("watcher should sign in to qBittorrent once, got %d", w.apps.logins)
	}

	w.apps.mu.Lock()
	w.apps.sonarr = append([]map[string]any{{"id": 2, "series": map[string]any{"title": "Severance"}, "episode": map[string]any{"seasonNumber": 2, "episodeNumber": 3, "title": "Who Is Alive?"}}}, w.apps.sonarr...)
	w.apps.torrents = append(w.apps.torrents, map[string]any{"hash": "bbb", "name": "Debian 13 ISO"})
	w.apps.sab = append(w.apps.sab, map[string]any{"nzo_id": "n2", "name": "Broken nzb", "status": "Failed", "fail_message": "CRC error"})
	w.apps.mu.Unlock()
	w.server.WatchOnce(ctx)
	list, last := w.events(w.admin, -1, 0)
	got := titles(list)
	for _, want := range []string{
		"imported: Severance S02E03 is ready",
		"downloaded: Downloaded Debian 13 ISO",
		"failed: Download failed: Broken nzb",
	} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %q in %s", want, got)
		}
	}
	if len(list) != 3 || last != 3 {
		t.Fatalf("want 3 events, got %d (last %d): %s", len(list), last, got)
	}
	// Nothing new: nothing more.
	w.server.WatchOnce(ctx)
	if list, _ := w.events(w.admin, last, 0); len(list) != 0 {
		t.Fatalf("repeat: %s", titles(list))
	}
	if w.apps.logins != 1 {
		t.Fatalf("watcher should keep its qBittorrent session, signed in %d times", w.apps.logins)
	}
}

func TestWatchDownAfterTwoMissesThenUp(t *testing.T) {
	w := newWatchLab(t)
	ctx := context.Background()
	w.server.WatchOnce(ctx)
	w.apps.mu.Lock()
	w.apps.down = true
	w.apps.mu.Unlock()
	w.server.WatchOnce(ctx)
	if list, _ := w.events(w.admin, -1, 0); len(list) != 0 {
		t.Fatalf("one miss is not down yet: %s", titles(list))
	}
	w.server.WatchOnce(ctx)
	w.server.WatchOnce(ctx)
	list, last := w.events(w.admin, -1, 0)
	if len(list) != 3 {
		t.Fatalf("want 3 down events (once each), got %s", titles(list))
	}
	for _, e := range list {
		if e.Kind != KindDown || !strings.HasSuffix(e.Title, " is down") || !strings.Contains(e.Body, "answered 502") {
			t.Fatalf("bad down event: %+v", e)
		}
	}
	w.apps.mu.Lock()
	w.apps.down = false
	w.apps.mu.Unlock()
	w.server.WatchOnce(ctx)
	list, _ = w.events(w.admin, last, 0)
	if len(list) != 3 || list[0].Kind != KindUp || !strings.HasSuffix(list[0].Title, " is back") {
		t.Fatalf("want 3 up events: %s", titles(list))
	}
}

func TestEventsLongPollAndRights(t *testing.T) {
	w := newWatchLab(t)
	viewer := w.joinAs(w.invite(w.admin, "viewer"), "Guest phone")
	_, last := w.events(viewer, -1, 0)
	start := time.Now()
	done := make(chan []Event)
	go func() {
		list, _ := w.events(viewer, last, 10)
		done <- list
	}()
	time.Sleep(150 * time.Millisecond)
	w.server.Emit(Event{Kind: KindUp, Title: "Plex is back"})
	select {
	case list := <-done:
		if len(list) != 1 || list[0].Title != "Plex is back" {
			t.Fatalf("long poll: %s", titles(list))
		}
		if time.Since(start) > 5*time.Second {
			t.Fatal("long poll should answer as soon as something happens")
		}
	case <-time.After(8 * time.Second):
		t.Fatal("long poll never answered")
	}
	// Waits are capped and an empty wait answers with nothing.
	list, _ := w.events(viewer, last+1, 1)
	if len(list) != 0 {
		t.Fatalf("empty wait: %s", titles(list))
	}
	// After a restart ids start again: an app ahead of the server gets
	// everything at once instead of waiting.
	if list, _ := w.events(viewer, last+100, 10); len(list) != 1 {
		t.Fatalf("after a restart: %s", titles(list))
	}
	if st, _, _ := w.do("GET", "/api/events?after=x", viewer, nil); st != 400 {
		t.Fatalf("bad after: %d", st)
	}
	if st, _, _ := w.do("GET", "/api/events", "", nil); st != 401 {
		t.Fatalf("no token: %d", st)
	}
	// Viewers can't see or change the server-wide notifiers.
	if st, _, _ := w.do("GET", "/api/notifiers", viewer, nil); st != 403 {
		t.Fatalf("viewer notifiers: %d", st)
	}
	if st, _, _ := w.do("PUT", "/api/notifiers", viewer, map[string]any{"notifiers": []Notifier{}}); st != 403 {
		t.Fatalf("viewer set notifiers: %d", st)
	}
}

func TestPushEndpoints(t *testing.T) {
	w := newWatchLab(t)
	c, push := newCatcher(t)
	member := w.joinAs(w.invite(w.admin, "member"), "Phone")
	if st, out, _ := w.do("PUT", "/api/push", member, map[string]any{"url": "ftp://nope"}); st != 400 {
		t.Fatalf("bad url: %d %v", st, out)
	}
	if st, out, _ := w.do("PUT", "/api/push", member, map[string]any{"url": push.URL + "/up/1", "kinds": []string{"nope"}}); st != 400 {
		t.Fatalf("bad kind: %d %v", st, out)
	}
	if st, out, _ := w.do("PUT", "/api/push", member, map[string]any{"url": push.URL + "/up/1", "kinds": []string{KindDown, KindImported}}); st != 204 {
		t.Fatalf("set push: %d %v", st, out)
	}
	w.server.Emit(Event{Kind: KindDownloaded, Title: "Not wanted"})
	c.none(t)
	w.server.Emit(Event{Kind: KindDown, Service: "s1", Title: "Sonarr is down"})
	c.wait(t, 1)
	var ev Event
	c.mu.Lock()
	_ = json.Unmarshal([]byte(c.body[0]), &ev)
	path := c.got[0].URL.Path
	c.mu.Unlock()
	if ev.Title != "Sonarr is down" || ev.Kind != KindDown || ev.ID == 0 || path != "/up/1" {
		t.Fatalf("pushed %+v to %s", ev, path)
	}

	// The test button reaches this device even for kinds it filtered out.
	st, out, _ := w.do("POST", "/api/notify/test", member, nil)
	if st != 200 || out["problems"] != nil {
		t.Fatalf("test: %d %v", st, out)
	}
	c.wait(t, 1)

	// A distributor that says the endpoint is gone gets forgotten.
	c.mu.Lock()
	c.code = http.StatusGone
	c.mu.Unlock()
	w.server.Emit(Event{Kind: KindImported, Title: "Dune is ready"})
	c.wait(t, 1)
	deadline := time.Now().Add(3 * time.Second)
	for len(w.store.PushesOf(memberIDOf(t, w, member))) != 0 {
		if time.Now().After(deadline) {
			t.Fatal("gone endpoint was kept")
		}
		time.Sleep(20 * time.Millisecond)
	}

	// And a device can unregister itself.
	w.do("PUT", "/api/push", member, map[string]any{"url": push.URL + "/up/2"})
	if st, _, _ := w.do("DELETE", "/api/push?url="+push.URL+"/up/2", member, nil); st != 204 {
		t.Fatalf("delete push: %d", st)
	}
	if n := len(w.store.PushesOf(memberIDOf(t, w, member))); n != 0 {
		t.Fatalf("still %d endpoints", n)
	}
}

func memberIDOf(t *testing.T, w *watchLab, token string) string {
	t.Helper()
	st, out, _ := w.do("GET", "/api/me", token, nil)
	if st != 200 {
		t.Fatalf("me: %d", st)
	}
	if m, ok := out["member"].(map[string]any); ok {
		return m["id"].(string)
	}
	return out["id"].(string)
}

func TestNotifierFormats(t *testing.T) {
	w := newWatchLab(t)
	c, hook := newCatcher(t)
	st, out, _ := w.do("PUT", "/api/notifiers", w.admin, map[string]any{"notifiers": []Notifier{
		{Type: "ntfy", URL: hook.URL + "/my-lab", Token: "tk_1"},
		{Type: "gotify", URL: hook.URL + "/gotify/", Token: "app-token", Kinds: []string{KindDown}},
		{Type: "webhook", URL: hook.URL + "/hook", Kinds: []string{KindImported}},
	}})
	if st != 200 || len(out["notifiers"].([]any)) != 3 || len(out["kinds"].([]any)) != len(allKinds) {
		t.Fatalf("set notifiers: %d %v", st, out)
	}
	if st, _, _ := w.do("PUT", "/api/notifiers", w.admin, map[string]any{"notifiers": []Notifier{{Type: "email", URL: hook.URL}}}); st != 400 {
		t.Fatalf("unknown type: %d", st)
	}

	w.server.Emit(Event{Kind: KindDown, Title: "Sonarr is down", Body: "It stopped answering."})
	c.wait(t, 2) // ntfy and gotify
	c.mu.Lock()
	byPath := map[string]int{}
	for i, r := range c.got {
		byPath[r.URL.Path] = i
	}
	ntfy, gotify := c.got[byPath["/my-lab"]], byPath["/gotify/message"]
	if ntfy.Header.Get("Title") != "Sonarr is down" || ntfy.Header.Get("Priority") != "high" || ntfy.Header.Get("Authorization") != "Bearer tk_1" || ntfy.Header.Get("Tags") != "warning" || c.body[byPath["/my-lab"]] != "It stopped answering." {
		t.Errorf("ntfy: %v %q", ntfy.Header, c.body[byPath["/my-lab"]])
	}
	var g map[string]any
	_ = json.Unmarshal([]byte(c.body[gotify]), &g)
	if c.got[gotify].Header.Get("X-Gotify-Key") != "app-token" || g["title"] != "Sonarr is down" || g["priority"] != float64(8) {
		t.Errorf("gotify: %v %v", c.got[gotify].Header, g)
	}
	c.got, c.body = nil, nil
	c.mu.Unlock()

	w.server.Emit(Event{Kind: KindImported, Title: "Dune (2021) is ready"})
	c.wait(t, 2) // ntfy and webhook
	c.mu.Lock()
	for i, r := range c.got {
		if r.URL.Path == "/hook" {
			var h struct {
				Event Event  `json:"event"`
				Text  string `json:"text"`
			}
			_ = json.Unmarshal([]byte(c.body[i]), &h)
			if h.Text != "Dune (2021) is ready" || h.Event.Kind != KindImported {
				t.Errorf("webhook: %s", c.body[i])
			}
		}
	}
	c.mu.Unlock()
	c.none(t)

	// The test button reports a notifier that fails.
	c.mu.Lock()
	c.code = http.StatusUnauthorized
	c.mu.Unlock()
	st, out, _ = w.do("POST", "/api/notify/test", w.admin, nil)
	if st != 200 || len(out["problems"].([]any)) != 3 {
		t.Fatalf("test: %d %v", st, out)
	}
	c.wait(t, 3)
}
