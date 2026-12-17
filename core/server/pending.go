package server

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// Admin recovery without the network. `labrador-server invite` and
// `labrador-server token` drop a small file in <data>/pending; the running
// server folds it into its state the next time someone signs in or joins
// (and a stopped server does so when it starts). The command never writes
// labrador-server.json itself, so it can't race the server's own saves,
// and it stores only hashes, like the API does.

const pendingDirName = "pending"

type pendingEntry struct {
	Member *Member `json:"member,omitempty"`
	Invite *Invite `json:"invite,omitempty"`
}

// ParseRole accepts admin, member and viewer (or view).
func ParseRole(s string) (Role, error) {
	r := Role(strings.ToLower(strings.TrimSpace(s)))
	if r == "view" {
		r = RoleViewer
	}
	if !r.valid() {
		return "", fmt.Errorf("unknown role %q: use admin, member or viewer", s)
	}
	return r, nil
}

// OfflineInvite makes an invite for the server whose data is in dir and
// returns its code, which is never stored in plain text.
func OfflineInvite(dir string, role Role, uses int, ttl time.Duration, note string) (Invite, string, error) {
	if !role.valid() {
		return Invite{}, "", errors.New("unknown role")
	}
	if uses <= 0 {
		uses = 1
	}
	if ttl <= 0 || ttl > 30*24*time.Hour {
		ttl = 7 * 24 * time.Hour
	}
	code := newCode()
	now := time.Now()
	inv := &Invite{
		ID: randomString(9), CodeHash: hash(normCode(code)), Role: role, Note: note,
		Created: now, Expires: now.Add(ttl), Uses: uses,
	}
	if err := writePending(dir, pendingEntry{Invite: inv}); err != nil {
		return Invite{}, "", err
	}
	cp := *inv
	cp.CodeHash = ""
	return cp, code, nil
}

// OfflineAdminToken adds an admin device and returns its token, once.
func OfflineAdminToken(dir, name string) (Member, string, error) {
	name = strings.TrimSpace(name)
	if name == "" {
		name = "Recovery token"
	}
	if len(name) > 80 {
		name = name[:80]
	}
	token := "lbr_" + randomString(32)
	m := &Member{ID: randomString(9), Name: name, Role: RoleAdmin, Created: time.Now(), TokenHash: hash(token)}
	if err := writePending(dir, pendingEntry{Member: m}); err != nil {
		return Member{}, "", err
	}
	cp := *m
	cp.TokenHash = ""
	return cp, token, nil
}

func writePending(dir string, e pendingEntry) error {
	if _, err := os.Stat(filepath.Join(dir, "labrador-server.json")); err != nil {
		return fmt.Errorf("%s doesn't hold a Labrador server's data (start the server once, or pass -data): %w", dir, err)
	}
	pd := filepath.Join(dir, pendingDirName)
	if err := os.MkdirAll(pd, 0o700); err != nil {
		return err
	}
	b, err := json.Marshal(e)
	if err != nil {
		return err
	}
	name := randomString(12)
	tmp := filepath.Join(pd, "."+name+".tmp")
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, filepath.Join(pd, name+".json"))
}

// mergePendingLocked folds files from the pending directory into the
// state. It is cheap when nothing changed: one stat of the directory.
func (s *Store) mergePendingLocked() {
	pd := filepath.Join(filepath.Dir(s.path), pendingDirName)
	fi, err := os.Stat(pd)
	if err != nil || fi.ModTime().Equal(s.pendingMod) {
		return
	}
	ents, err := os.ReadDir(pd)
	if err != nil {
		return
	}
	var done []string
	for _, de := range ents {
		n := de.Name()
		if de.IsDir() || !strings.HasSuffix(n, ".json") || strings.HasPrefix(n, ".") {
			continue
		}
		p := filepath.Join(pd, n)
		b, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		var e pendingEntry
		if err := json.Unmarshal(b, &e); err != nil {
			done = append(done, p) // unreadable: drop it rather than retry forever
			continue
		}
		if m := e.Member; m != nil && m.TokenHash != "" && m.Role.valid() && s.memberLocked(m.ID) == nil {
			s.st.Members = append(s.st.Members, m)
			s.st.SetupHash = ""
		}
		if inv := e.Invite; inv != nil && inv.CodeHash != "" && inv.Role.valid() && !s.hasInviteLocked(inv.ID) {
			s.st.Invites = append(s.st.Invites, inv)
		}
		done = append(done, p)
	}
	if len(done) > 0 {
		if err := s.save(); err != nil {
			return // try again next time
		}
		for _, p := range done {
			_ = os.Remove(p)
		}
	}
	// The mtime from before the read: a file that lands meanwhile changes
	// it again, so it is picked up next time. Our own removals cost one
	// extra (empty) read.
	s.pendingMod = fi.ModTime()
}

func (s *Store) hasInviteLocked(id string) bool {
	for _, i := range s.st.Invites {
		if i.ID == id {
			return true
		}
	}
	return false
}
