package server

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Event is something worth telling the household about.
type Event struct {
	ID          int64     `json:"id"`
	Time        time.Time `json:"time"`
	Kind        string    `json:"kind"`
	Service     string    `json:"service,omitempty"`
	ServiceName string    `json:"serviceName,omitempty"`
	Title       string    `json:"title"`
	Body        string    `json:"body,omitempty"`
}

const keepEvents = 200

// events is the recent-events feed members' apps read.
type events struct {
	mu      sync.Mutex
	list    []Event
	next    int64
	changed chan struct{}
}

func (e *events) add(ev Event) Event {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.next++
	ev.ID = e.next
	if ev.Time.IsZero() {
		ev.Time = time.Now()
	}
	e.list = append(e.list, ev)
	if len(e.list) > keepEvents {
		e.list = e.list[len(e.list)-keepEvents:]
	}
	if e.changed != nil {
		close(e.changed)
	}
	e.changed = make(chan struct{})
	return ev
}

// after returns events newer than id (the last 50 for id < 0), and a
// channel closed when another arrives.
func (e *events) after(id int64) ([]Event, int64, <-chan struct{}) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.changed == nil {
		e.changed = make(chan struct{})
	}
	var out []Event
	if id < 0 {
		out = e.list[max(0, len(e.list)-50):]
	} else {
		for _, ev := range e.list {
			if ev.ID > id {
				out = append(out, ev)
			}
		}
	}
	return append([]Event(nil), out...), e.next, e.changed
}

// Emit records an event and sends it to every notifier and device that
// wants it. Delivery runs in the background.
func (s *Server) Emit(ev Event) Event {
	s.init()
	// Short enough for one push message.
	ev.Title, ev.Body = clip(ev.Title, 200), clip(ev.Body, 1000)
	ev = s.feed.add(ev)
	s.Logf("labrador-server: %s: %s", ev.Kind, ev.Title)
	go s.deliver(ev)
	return ev
}

// GET /api/events?after=<id>&wait=<seconds>: long-polls the feed.
func (s *Server) eventsFeed(w http.ResponseWriter, r *http.Request) {
	after := int64(-1)
	if v := r.URL.Query().Get("after"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			fail(w, http.StatusBadRequest, "after must be a number")
			return
		}
		after = n
	}
	wait, _ := strconv.Atoi(r.URL.Query().Get("wait"))
	wait = min(max(wait, 0), 55)
	list, last, changed := s.feed.after(after)
	if after > last {
		// The server restarted since the app last asked: all of it is new.
		list, last, changed = s.feed.after(0)
	}
	if len(list) == 0 && wait > 0 && after >= 0 {
		select {
		case <-changed:
			list, last, _ = s.feed.after(after)
		case <-time.After(time.Duration(wait) * time.Second):
		case <-r.Context().Done():
			return
		}
	}
	if list == nil {
		list = []Event{}
	}
	reply(w, http.StatusOK, map[string]any{"events": list, "last": last})
}

// ---- watching services ----

type watched struct {
	fails    int
	down     bool
	baseline map[string]bool // source -> first poll done
	seen     map[string]map[string]bool
	client   *http.Client
}

// Watch checks every shared service each interval until ctx ends: down
// and back up, and what the media and download apps finished. Run it in
// a goroutine.
func (s *Server) Watch(ctx context.Context, every time.Duration) {
	s.init()
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		s.WatchOnce(ctx)
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// WatchOnce runs one round of checks (Watch's loop; tests call it).
func (s *Server) WatchOnce(ctx context.Context) {
	s.init()
	list, _ := s.Store.Services()
	if d, ok := s.dockerService(); ok {
		list = append(list, d)
	}
	var wg sync.WaitGroup
	sem := make(chan struct{}, 4)
	for _, sv := range list {
		s.mu.Lock()
		st := s.watch[sv.ID]
		if st == nil {
			jar, _ := cookiejar.New(nil)
			st = &watched{
				baseline: map[string]bool{},
				seen:     map[string]map[string]bool{},
				client:   &http.Client{Jar: jar, Transport: inproc{s, sv.ID}, Timeout: 30 * time.Second},
			}
			s.watch[sv.ID] = st
		}
		s.mu.Unlock()
		wg.Add(1)
		sem <- struct{}{}
		go func() {
			defer wg.Done()
			defer func() { <-sem }()
			s.check(ctx, sv, st)
		}()
	}
	wg.Wait()
}

// inproc sends requests to the relay in-process, as an admin, so the
// watcher signs in to each app exactly the way members' requests do.
type inproc struct {
	s  *Server
	id string
}

var watcherMember = &Member{ID: "labrador-watcher", Name: "Labrador server", Role: RoleAdmin}

func (t inproc) RoundTrip(r *http.Request) (*http.Response, error) {
	rec := httptest.NewRecorder()
	r = r.Clone(context.WithValue(r.Context(), ctxKey{}, watcherMember))
	r.SetPathValue("id", t.id)
	t.s.relay(rec, r)
	res := rec.Result()
	res.Request = r
	return res, nil
}

func (st *watched) get(ctx context.Context, id, path string) (*http.Response, []byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "http://labrador.internal/proxy/"+url.PathEscape(id)+path, nil)
	if err != nil {
		return nil, nil, err
	}
	req.Header.Set("Accept", "application/json")
	res, err := st.client.Do(req)
	if err != nil {
		return nil, nil, err
	}
	defer res.Body.Close()
	b, err := io.ReadAll(io.LimitReader(res.Body, 4<<20))
	return res, b, err
}

func (st *watched) post(ctx context.Context, id, path string) {
	req, _ := http.NewRequestWithContext(ctx, http.MethodPost, "http://labrador.internal/proxy/"+url.PathEscape(id)+path, strings.NewReader(""))
	if res, err := st.client.Do(req); err == nil {
		_, _ = io.Copy(io.Discard, res.Body)
		res.Body.Close()
	}
}

func (s *Server) check(ctx context.Context, sv Service, st *watched) {
	in := catalog[sv.IntegrationID]
	health := in.HealthPath
	if health == "" {
		health = "/"
	}
	res, _, err := st.get(ctx, sv.ID, health)
	up := err == nil && res.StatusCode < 500
	if up {
		st.fails = 0
		if st.down {
			st.down = false
			s.Emit(Event{Kind: KindUp, Service: sv.ID, ServiceName: sv.Name, Title: sv.Name + " is back"})
		}
	} else {
		st.fails++
		// Two misses in a row, so a restart doesn't page anyone.
		if st.fails == 2 && !st.down {
			st.down = true
			why := "it stopped answering"
			if err == nil {
				why = fmt.Sprintf("it answered %d", res.StatusCode)
			}
			s.Emit(Event{Kind: KindDown, Service: sv.ID, ServiceName: sv.Name, Title: sv.Name + " is down", Body: "The Labrador server can't reach it: " + why + "."})
		}
		return
	}
	for _, src := range sources[sv.IntegrationID] {
		items, err := src.poll(ctx, st, sv)
		if err != nil {
			continue
		}
		seen := st.seen[src.name]
		if seen == nil {
			seen = map[string]bool{}
			st.seen[src.name] = seen
		}
		first := !st.baseline[src.name]
		st.baseline[src.name] = true
		for _, it := range items {
			if seen[it.key] {
				continue
			}
			seen[it.key] = true
			if !first {
				s.Emit(Event{Kind: it.kind, Service: sv.ID, ServiceName: sv.Name, Title: it.title, Body: it.body})
			}
		}
		if len(seen) > 2000 {
			// Forget old keys; the app only lists recent items anyway.
			keep := map[string]bool{}
			for _, it := range items {
				keep[it.key] = true
			}
			st.seen[src.name] = keep
		}
	}
}

type found struct{ key, kind, title, body string }

type source struct {
	name string
	poll func(ctx context.Context, st *watched, sv Service) ([]found, error)
}

var sources = map[string][]source{
	"sonarr": {arrHistory("v3", 3, "&includeSeries=true&includeEpisode=true", func(r map[string]any) (string, string) {
		series := str(r, "series", "title")
		ep := fmt.Sprintf("S%02dE%02d", num(r, "episode", "seasonNumber"), num(r, "episode", "episodeNumber"))
		if series == "" {
			return str(r, "sourceTitle") + " is ready", ""
		}
		return series + " " + ep + " is ready", str(r, "episode", "title")
	})},
	"radarr": {arrHistory("v3", 3, "&includeMovie=true", func(r map[string]any) (string, string) {
		title := str(r, "movie", "title")
		if title == "" {
			return str(r, "sourceTitle") + " is ready", ""
		}
		if y := num(r, "movie", "year"); y > 0 {
			title += fmt.Sprintf(" (%d)", y)
		}
		return title + " is ready", ""
	})},
	"lidarr": {arrHistory("v1", 8, "&includeArtist=true&includeAlbum=true", func(r map[string]any) (string, string) {
		album, artist := str(r, "album", "title"), str(r, "artist", "artistName")
		if album == "" {
			return str(r, "sourceTitle") + " is ready", ""
		}
		return album + " is ready", artist
	})},
	"qbittorrent": {{name: "completed", poll: qbitCompleted}},
	"sabnzbd":     {{name: "history", poll: sabHistory}},
}

func arrHistory(version string, eventType int, include string, describe func(map[string]any) (string, string)) source {
	return source{name: "history", poll: func(ctx context.Context, st *watched, sv Service) ([]found, error) {
		_, b, err := st.get(ctx, sv.ID, fmt.Sprintf("/api/%s/history?page=1&pageSize=30&sortKey=date&sortDirection=descending&eventType=%d%s", version, eventType, include))
		if err != nil {
			return nil, err
		}
		var page struct {
			Records []map[string]any `json:"records"`
		}
		if err := json.Unmarshal(b, &page); err != nil {
			return nil, err
		}
		var out []found
		for _, r := range page.Records {
			title, body := describe(r)
			out = append(out, found{key: fmt.Sprint(r["id"]), kind: KindImported, title: title, body: body})
		}
		return out, nil
	}}
}

func qbitCompleted(ctx context.Context, st *watched, sv Service) ([]found, error) {
	path := "/api/v2/torrents/info?filter=completed&sort=completion_on&reverse=true&limit=30"
	res, b, err := st.get(ctx, sv.ID, path)
	if err == nil && res.StatusCode == http.StatusForbidden {
		st.post(ctx, sv.ID, "/api/v2/auth/login")
		res, b, err = st.get(ctx, sv.ID, path)
	}
	if err != nil {
		return nil, err
	}
	if res.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("qBittorrent answered %d", res.StatusCode)
	}
	var list []map[string]any
	if err := json.Unmarshal(b, &list); err != nil {
		return nil, err
	}
	var out []found
	for _, t := range list {
		out = append(out, found{key: str(t, "hash"), kind: KindDownloaded, title: "Downloaded " + str(t, "name")})
	}
	return out, nil
}

func sabHistory(ctx context.Context, st *watched, sv Service) ([]found, error) {
	_, b, err := st.get(ctx, sv.ID, "/api?mode=history&limit=30&output=json")
	if err != nil {
		return nil, err
	}
	var h struct {
		History struct {
			Slots []map[string]any `json:"slots"`
		} `json:"history"`
	}
	if err := json.Unmarshal(b, &h); err != nil {
		return nil, err
	}
	var out []found
	for _, sl := range h.History.Slots {
		switch str(sl, "status") {
		case "Completed":
			out = append(out, found{key: str(sl, "nzo_id"), kind: KindDownloaded, title: "Downloaded " + str(sl, "name")})
		case "Failed":
			out = append(out, found{key: str(sl, "nzo_id"), kind: KindFailed, title: "Download failed: " + str(sl, "name"), body: str(sl, "fail_message")})
		}
	}
	return out, nil
}

func clip(s string, n int) string {
	if r := []rune(s); len(r) > n {
		return string(r[:n-1]) + "…"
	}
	return s
}

func dig(m map[string]any, path []string) any {
	var cur any = m
	for _, p := range path {
		mm, ok := cur.(map[string]any)
		if !ok {
			return nil
		}
		cur = mm[p]
	}
	return cur
}

func str(m map[string]any, path ...string) string {
	if v, ok := dig(m, path).(string); ok {
		return v
	}
	return ""
}

func num(m map[string]any, path ...string) int {
	if v, ok := dig(m, path).(float64); ok {
		return int(v)
	}
	return 0
}

// ---- delivery ----

var deliveryClient = &http.Client{Timeout: 15 * time.Second}

func (s *Server) deliver(ev Event) {
	if ev.Kind == KindTest {
		return // tests are sent by testNotify, to the asker only
	}
	for _, n := range s.Store.Notifiers() {
		if wants(n.Kinds, ev.Kind) {
			if err := sendNotifier(n, ev); err != nil {
				s.Logf("labrador-server: %s notifier: %v", n.Type, err)
			}
		}
	}
	for member, list := range s.Store.Pushes() {
		for _, p := range list {
			if wants(p.Kinds, ev.Kind) {
				s.push(member, p, ev)
			}
		}
	}
}

// push sends the event as JSON to a UnifiedPush endpoint. One the
// distributor says is gone (404, 410) is forgotten.
func (s *Server) push(member string, p PushEndpoint, ev Event) {
	b, _ := json.Marshal(ev)
	req, _ := http.NewRequest(http.MethodPost, p.URL, nil)
	req.Header.Set("TTL", "86400")
	if ev.Kind == KindDown || ev.Kind == KindFailed {
		req.Header.Set("Urgency", "high")
	}
	if p.P256DH != "" {
		enc, err := encryptPush(p.P256DH, p.Auth, b)
		if err != nil {
			s.Logf("labrador-server: push: %v", err)
			return
		}
		b = enc
		req.Header.Set("Content-Encoding", "aes128gcm")
		req.Header.Set("Content-Type", "application/octet-stream")
	} else {
		req.Header.Set("Content-Type", "application/json")
	}
	req.Body = io.NopCloser(bytes.NewReader(b))
	req.ContentLength = int64(len(b))
	res, err := deliveryClient.Do(req)
	if err != nil {
		s.Logf("labrador-server: push: %v", err)
		return
	}
	_, _ = io.Copy(io.Discard, res.Body)
	res.Body.Close()
	if res.StatusCode == http.StatusNotFound || res.StatusCode == http.StatusGone {
		_ = s.Store.RemovePush(member, p.URL)
	}
}

func sendNotifier(n Notifier, ev Event) error {
	var req *http.Request
	var err error
	text := ev.Title
	if ev.Body != "" {
		text += "\n" + ev.Body
	}
	switch n.Type {
	case "ntfy":
		// The URL includes the topic: https://ntfy.sh/my-lab
		body := ev.Body
		if body == "" {
			body = ev.Title
		}
		req, err = http.NewRequest(http.MethodPost, n.URL, strings.NewReader(body))
		if err == nil {
			req.Header.Set("Title", ev.Title)
			req.Header.Set("Tags", map[string]string{KindDown: "warning", KindUp: "white_check_mark", KindImported: "tv", KindDownloaded: "inbox_tray", KindFailed: "x", KindTest: "dog"}[ev.Kind])
			if ev.Kind == KindDown || ev.Kind == KindFailed {
				req.Header.Set("Priority", "high")
			}
			if n.Token != "" {
				req.Header.Set("Authorization", "Bearer "+n.Token)
			}
		}
	case "gotify":
		b, _ := json.Marshal(map[string]any{"title": ev.Title, "message": strings.TrimSpace(ev.Body + " "), "priority": map[bool]int{true: 8, false: 5}[ev.Kind == KindDown || ev.Kind == KindFailed]})
		u := strings.TrimSuffix(n.URL, "/") + "/message"
		req, err = http.NewRequest(http.MethodPost, u, bytes.NewReader(b))
		if err == nil {
			req.Header.Set("Content-Type", "application/json")
			req.Header.Set("X-Gotify-Key", n.Token)
		}
	default: // webhook
		b, _ := json.Marshal(map[string]any{"event": ev, "text": text})
		req, err = http.NewRequest(http.MethodPost, n.URL, bytes.NewReader(b))
		if err == nil {
			req.Header.Set("Content-Type", "application/json")
			if n.Token != "" {
				req.Header.Set("Authorization", "Bearer "+n.Token)
			}
		}
	}
	if err != nil {
		return err
	}
	res, err := deliveryClient.Do(req)
	if err != nil {
		return err
	}
	_, _ = io.Copy(io.Discard, res.Body)
	res.Body.Close()
	if res.StatusCode >= 300 {
		return fmt.Errorf("%s answered %d", n.URL, res.StatusCode)
	}
	return nil
}

// ---- API ----

// PUT /api/push {"url", "kinds"}: this device's UnifiedPush endpoint.
func (s *Server) setPush(w http.ResponseWriter, r *http.Request) {
	var p PushEndpoint
	if !decode(w, r, &p) {
		return
	}
	if err := s.Store.SetPush(memberOf(r).ID, p); err != nil {
		fail(w, http.StatusBadRequest, err.Error())
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// DELETE /api/push?url=…: stop pushing to one endpoint.
func (s *Server) removePush(w http.ResponseWriter, r *http.Request) {
	if err := s.Store.RemovePush(memberOf(r).ID, r.URL.Query().Get("url")); err != nil {
		storeFail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) notifiers(w http.ResponseWriter, _ *http.Request) {
	reply(w, http.StatusOK, map[string]any{"notifiers": s.Store.Notifiers(), "kinds": allKinds})
}

func (s *Server) setNotifiers(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Notifiers []Notifier `json:"notifiers"`
	}
	if !decode(w, r, &req) {
		return
	}
	if err := s.Store.SetNotifiers(req.Notifiers); err != nil {
		fail(w, http.StatusBadRequest, err.Error())
		return
	}
	s.notifiers(w, r)
}

// POST /api/notify/test: a test notification to every server-wide
// notifier (admins) and to the asking device's push endpoints. Answers
// with what failed.
func (s *Server) testNotify(w http.ResponseWriter, r *http.Request) {
	m := memberOf(r)
	ev := s.feed.add(Event{Kind: KindTest, Title: "Labrador test notification", Body: "Notifications from " + s.Store.Name() + " work."})
	var problems []string
	if m.Role == RoleAdmin {
		for _, n := range s.Store.Notifiers() {
			if err := sendNotifier(n, ev); err != nil {
				problems = append(problems, n.Type+": "+err.Error())
			}
		}
	}
	for _, p := range s.Store.PushesOf(m.ID) {
		s.push(m.ID, p, ev)
	}
	reply(w, http.StatusOK, map[string]any{"event": ev, "problems": problems})
}
