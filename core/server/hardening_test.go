package server

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestOfflineInviteJoinsTheRunningServer(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	dir := filepath.Dir(l.store.path)

	inv, code, err := OfflineInvite(dir, RoleAdmin, 1, time.Hour, "lost my phone")
	if err != nil {
		t.Fatal(err)
	}
	if inv.Role != RoleAdmin || inv.CodeHash != "" {
		t.Fatalf("invite: %+v", inv)
	}
	b, _ := os.ReadFile(l.store.path)
	if strings.Contains(string(b), code) || strings.Contains(string(b), normCode(code)) {
		t.Fatal("code stored in plain text")
	}
	tok := l.joinAs(code, "New phone")
	st, out, _ := l.do("GET", "/api/me", tok, nil)
	if st != 200 || out["member"].(map[string]any)["role"] != "admin" {
		t.Fatalf("me: %d %v", st, out)
	}
	// Used up.
	if st, _, _ := l.do("POST", "/api/join", "", map[string]string{"code": code, "device": "Again"}); st != 403 {
		t.Fatalf("second use: %d", st)
	}
	// The server's own saves keep the merged invite and member.
	l.invite(admin, "member")
	b, _ = os.ReadFile(l.store.path)
	if !strings.Contains(string(b), "New phone") {
		t.Fatal("merged member lost on the next save")
	}
	if ents, _ := os.ReadDir(filepath.Join(dir, pendingDirName)); len(ents) != 0 {
		t.Fatalf("pending files left: %d", len(ents))
	}
}

func TestOfflineInviteRoleAndExpiry(t *testing.T) {
	l := newLab(t)
	l.admin()
	dir := filepath.Dir(l.store.path)
	_, code, err := OfflineInvite(dir, RoleViewer, 1, time.Hour, "")
	if err != nil {
		t.Fatal(err)
	}
	tok := l.joinAs(code, "Guest")
	if st, _, _ := l.do("GET", "/api/members", tok, nil); st != 403 {
		t.Fatalf("viewer from offline invite listed members: %d", st)
	}

	_, code, _ = OfflineInvite(dir, RoleAdmin, 1, time.Hour, "")
	l.store.now = func() time.Time { return time.Now().Add(2 * time.Hour) }
	if st, _, _ := l.do("POST", "/api/join", "", map[string]string{"code": code, "device": "Late"}); st != 403 {
		t.Fatalf("expired offline invite joined: %d", st)
	}
	if _, err := ParseRole("view"); err != nil {
		t.Fatal(err)
	}
	if _, err := ParseRole("owner"); err == nil {
		t.Fatal("owner accepted as a role")
	}
}

func TestOfflineTokenWhileStoppedAndRunning(t *testing.T) {
	dir := t.TempDir()
	store, setup, err := Open(dir, "Lab", "")
	if err != nil || setup == "" {
		t.Fatal(err)
	}
	_ = store
	// Stopped: the token is picked up when the server starts, and the
	// setup code is no longer needed.
	_, tok, err := OfflineAdminToken(dir, "Recovery")
	if err != nil {
		t.Fatal(err)
	}
	store, setup, err = Open(dir, "", "")
	if err != nil {
		t.Fatal(err)
	}
	if setup != "" {
		t.Fatal("still asks for a setup code after an offline admin token")
	}
	if m, ok := store.Authenticate(tok); !ok || m.Role != RoleAdmin {
		t.Fatalf("token after restart: %v %v", m, ok)
	}

	// Running.
	_, tok2, err := OfflineAdminToken(dir, "Second")
	if err != nil {
		t.Fatal(err)
	}
	if m, ok := store.Authenticate(tok2); !ok || m.Name != "Second" {
		t.Fatalf("token while running: %v %v", m, ok)
	}
	if _, _, err := OfflineAdminToken(t.TempDir(), "x"); err == nil {
		t.Fatal("token written to a directory without server data")
	}
}

func TestPerServiceAddUpdateDelete(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	l.share(admin)

	// Add one without touching the others' credentials.
	st, out, _ := l.do("PUT", "/api/services/r1", admin, map[string]any{
		"service":     Service{IntegrationID: "radarr", Name: "Radarr", Addresses: []Address{{URL: l.app.URL}}},
		"credentials": map[string]string{"key": "rkey"},
	})
	if st != 200 || len(out["services"].([]any)) != 4 {
		t.Fatalf("add: %d %v", st, out)
	}
	if _, c, _ := l.store.Service("s1"); c.Headers["X-Api-Key"] != "k3y" {
		t.Fatalf("sonarr key lost: %+v", c)
	}
	if _, c, _ := l.store.Service("r1"); c.Headers["X-Api-Key"] != "rkey" {
		t.Fatalf("radarr key not derived: %+v", c)
	}

	// Update without credentials keeps them.
	st, _, _ = l.do("PUT", "/api/services/s1", admin, map[string]any{
		"service": Service{ID: "s1", IntegrationID: "sonarr", Name: "Sonarr 4K", Addresses: []Address{{URL: l.app.URL}}},
	})
	sv, c, _ := l.store.Service("s1")
	if st != 200 || sv.Name != "Sonarr 4K" || c.Headers["X-Api-Key"] != "k3y" {
		t.Fatalf("update: %d %+v %+v", st, sv, c)
	}
	if st, out, _ := l.do("GET", "/proxy/s1/api/v3/system/status", admin, nil); st != 200 || out["version"] != "4.0" {
		t.Fatalf("relay after update: %d %v", st, out)
	}

	// Bad input.
	for name, body := range map[string]map[string]any{
		"mismatched id":  {"service": Service{ID: "other", IntegrationID: "sonarr", Name: "X"}},
		"bad address":    {"service": Service{IntegrationID: "sonarr", Name: "X", Addresses: []Address{{URL: "ftp://x"}}}},
		"no integration": {"service": Service{Name: "X"}},
	} {
		if st, _, _ := l.do("PUT", "/api/services/s1", admin, body); st != 400 {
			t.Fatalf("%s: %d", name, st)
		}
	}
	if st, _, _ := l.do("PUT", "/api/services/"+DockerServiceID, admin, map[string]any{"service": Service{IntegrationID: "docker", Name: "D"}}); st != 400 {
		t.Fatalf("docker id accepted: %d", st)
	}

	// Delete removes the service and its credentials.
	if st, _, _ := l.do("DELETE", "/api/services/r1", admin, nil); st != 200 {
		t.Fatalf("delete: %d", st)
	}
	if _, _, ok := l.store.Service("r1"); ok {
		t.Fatal("service still there")
	}
	l.store.mu.Lock()
	_, hasCred := l.store.st.Credentials["r1"]
	l.store.mu.Unlock()
	if hasCred {
		t.Fatal("credentials kept after delete")
	}
	if st, _, _ := l.do("DELETE", "/api/services/r1", admin, nil); st != 404 {
		t.Fatalf("delete twice: %d", st)
	}

	// Only admins.
	for _, role := range []string{"member", "viewer"} {
		tok := l.joinAs(l.invite(admin, role), role)
		if st, _, _ := l.do("PUT", "/api/services/x1", tok, map[string]any{"service": Service{IntegrationID: "sonarr", Name: "X"}}); st != 403 {
			t.Fatalf("%s added a service: %d", role, st)
		}
		if st, _, _ := l.do("DELETE", "/api/services/s1", tok, nil); st != 403 {
			t.Fatalf("%s deleted a service: %d", role, st)
		}
	}
}
