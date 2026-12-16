package server

import (
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestDockerThroughServerOnlySafeCalls(t *testing.T) {
	sock := filepath.Join(t.TempDir(), "docker.sock")
	ln, err := net.Listen("unix", sock)
	if err != nil {
		t.Skip("no unix sockets here:", err)
	}
	var mu sync.Mutex
	var seen []string
	engine := &httptest.Server{Listener: ln, Config: &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		r.URL.Path, _ = dockerAllowed("GET", r.URL.Path) // drop the API version
		mu.Lock()
		seen = append(seen, r.Method+" "+r.URL.Path+"?"+r.URL.RawQuery+" "+string(b)+r.Header.Get(TokenHeader)+r.Header.Get("X-Registry-Auth"))
		mu.Unlock()
		switch r.URL.Path {
		case "/_ping":
			_, _ = io.WriteString(w, "OK")
		case "/containers/json":
			_, _ = io.WriteString(w, `[{"Id":"abc123abc123","Names":["/plex"],"State":"running"}]`)
		default:
			w.WriteHeader(http.StatusNoContent)
		}
	})}}
	engine.Start()
	t.Cleanup(engine.Close)

	store, code, err := Open(t.TempDir(), "Home", "")
	if err != nil {
		t.Fatal(err)
	}
	s := &Server{Store: store, Logf: t.Logf, DockerSocket: sock}
	l := &lab{t: t, store: store, setup: code}
	l.srv = httptest.NewServer(s)
	t.Cleanup(l.srv.Close)
	admin := l.admin()
	viewer := l.joinAs(l.invite(admin, "viewer"), "Guest")

	_, out, _ := l.do("GET", "/api/services", viewer, nil)
	list := out["services"].([]any)
	if len(list) != 1 {
		t.Fatalf("services: %v", out)
	}
	d := list[0].(map[string]any)
	if d["id"] != DockerServiceID || d["integration"] != "docker" || d["name"] != "Docker on Home" {
		t.Fatalf("docker service: %v", d)
	}

	if st, out, _ := l.do("GET", "/proxy/labrador-docker/v1.47/containers/json?all=1", viewer, nil); st != 200 || !strings.Contains(out["raw"].(string), "plex") {
		t.Fatalf("list: %d %v", st, out)
	}
	if st, _, _ := l.do("GET", "/proxy/labrador-docker/containers/plex/logs?stdout=1&follow=1&tail=10", viewer, nil); st != 204 {
		t.Fatalf("logs: %d", st)
	}
	if st, _, _ := l.do("POST", "/proxy/labrador-docker/containers/plex/restart", viewer, nil); st != 403 {
		t.Fatalf("viewer restart: %d", st)
	}
	if st, _, _ := l.do("POST", "/proxy/labrador-docker/v1.47/containers/plex/restart?t=5&signal=SIGKILL", admin, map[string]string{"x": "y"}); st != 204 {
		t.Fatalf("admin restart: %d", st)
	}
	for _, bad := range []struct{ method, path string }{
		{"POST", "/containers/create"},
		{"POST", "/containers/plex/exec"},
		{"POST", "/images/create?fromImage=evil"},
		{"DELETE", "/containers/plex"},
		{"GET", "/containers/../secrets"},
		{"POST", "/v1.47/swarm/init"},
		{"GET", "/containers/plex/archive?path=/etc/shadow"},
		{"POST", "/containers/plex/start/../../create"},
	} {
		if st, _, _ := l.do(bad.method, "/proxy/labrador-docker"+bad.path, admin, nil); st != 403 {
			t.Errorf("%s %s: %d, want 403", bad.method, bad.path, st)
		}
	}
	if st, _, _ := l.do("PUT", "/api/services", admin, map[string]any{"services": []Service{{ID: DockerServiceID, IntegrationID: "docker", Name: "x", Addresses: []Address{{URL: "http://x"}}}}}); st != 400 {
		t.Fatalf("publishing the reserved id: %d", st)
	}

	mu.Lock()
	defer mu.Unlock()
	got := strings.Join(seen, "\n")
	for _, want := range []string{
		"GET /containers/json?all=1 ",
		"GET /containers/plex/logs?stdout=1&tail=10 ",
		"POST /containers/plex/restart?t=5 ",
	} {
		if !strings.Contains(got, want) {
			t.Errorf("engine didn't see %q in:\n%s", want, got)
		}
	}
	if strings.Contains(got, "follow") || strings.Contains(got, "SIGKILL") || strings.Contains(got, `"x"`) || len(seen) != 3 {
		t.Errorf("engine saw more than it should:\n%s", got)
	}
}
