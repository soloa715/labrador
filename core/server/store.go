// Package server is the Labrador home server: one place where an admin
// sets up a homelab's services once, and every household member's app
// gets them by joining with an invite code. API keys stay on the server;
// members' requests are relayed to each app with the keys added.
package server

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Role decides what a member may do.
type Role string

const (
	// RoleAdmin manages services, invites and members, and controls apps.
	RoleAdmin Role = "admin"
	// RoleMember uses and controls the shared apps.
	RoleMember Role = "member"
	// RoleViewer only reads: requests other than GET and HEAD are refused.
	RoleViewer Role = "viewer"
)

func (r Role) valid() bool { return r == RoleAdmin || r == RoleMember || r == RoleViewer }

// Address is one way to reach a service, as the app stores it.
type Address struct {
	URL  string `json:"url"`
	Kind string `json:"kind,omitempty"`
}

// Service is a shared service, in the app's own JSON shape, without keys.
type Service struct {
	ID              string         `json:"id"`
	IntegrationID   string         `json:"integration"`
	Name            string         `json:"name"`
	Addresses       []Address      `json:"addresses"`
	TrustSelfSigned bool           `json:"trustSelfSigned,omitempty"`
	Options         map[string]any `json:"options,omitempty"`
}

// Credentials is how the server signs in to a service on members' behalf.
// The admin's app works these out from the integration (it knows each
// app's scheme), so the server needs no per-app code.
type Credentials struct {
	// Headers are added to every request (X-Api-Key, Authorization…).
	Headers map[string]string `json:"headers,omitempty"`
	// Query parameters are added to every request (SABnzbd's apikey).
	Query map[string]string `json:"query,omitempty"`
	// Login replaces the form fields of sign-in requests (qBittorrent).
	Login *Login `json:"login,omitempty"`
	// Gate gets past a public URL's front door (Cloudflare Access, mTLS).
	Gate *Gate `json:"gate,omitempty"`

	// Key and Username are the plain form: the server works out the
	// headers, query or sign-in form from the integration. Never stored.
	Key      string `json:"key,omitempty"`
	Username string `json:"username,omitempty"`
}

// Login is a form sign-in whose fields the server fills in.
type Login struct {
	Path   string            `json:"path"`
	Fields map[string]string `json:"fields"`
	// JSON sends the fields as a JSON object instead of a form (Pi-hole).
	JSON bool `json:"json,omitempty"`
}

// Member is a device that joined (or the admin's own).
type Member struct {
	ID        string    `json:"id"`
	Name      string    `json:"name"`
	Role      Role      `json:"role"`
	Created   time.Time `json:"created"`
	LastSeen  time.Time `json:"lastSeen,omitzero"`
	TokenHash string    `json:"tokenHash,omitempty"`
}

// Invite lets someone join with a short code.
type Invite struct {
	ID       string    `json:"id"`
	CodeHash string    `json:"codeHash,omitempty"`
	Role     Role      `json:"role"`
	Note     string    `json:"note,omitempty"`
	Created  time.Time `json:"created"`
	Expires  time.Time `json:"expires"`
	// Uses left; 0 means used up.
	Uses int `json:"uses"`
}

type state struct {
	Name        string                 `json:"name"`
	SetupHash   string                 `json:"setupHash,omitempty"`
	Members     []*Member              `json:"members"`
	Invites     []*Invite              `json:"invites"`
	Services    []Service              `json:"services"`
	Credentials map[string]Credentials `json:"credentials"`
	// Push maps member ids to their devices' push endpoints.
	Push      map[string][]PushEndpoint `json:"push,omitempty"`
	Notifiers []Notifier                `json:"notifiers,omitempty"`
	// SyncSalt makes sync ids and keys particular to this server.
	SyncSalt string `json:"syncSalt,omitempty"`
}

// Store keeps the server's state in one JSON file readable only by its
// owner. Every change is written before it is acknowledged.
type Store struct {
	path string
	mu   sync.Mutex
	st   state
	now  func() time.Time

	pendingMod time.Time // pending directory's mtime when last merged
}

var errNotFound = errors.New("not found")

// Open loads (or creates) the store in dir. setupCode, when the server has
// no admin yet, is the one-time code the first admin claims it with; an
// empty one makes a random code, returned so it can be printed.
func Open(dir, name, setupCode string) (*Store, string, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, "", err
	}
	s := &Store{path: filepath.Join(dir, "labrador-server.json"), now: time.Now}
	b, err := os.ReadFile(s.path)
	switch {
	case errors.Is(err, os.ErrNotExist):
	case err != nil:
		return nil, "", err
	default:
		if err := json.Unmarshal(b, &s.st); err != nil {
			return nil, "", err
		}
	}
	if s.st.Credentials == nil {
		s.st.Credentials = map[string]Credentials{}
	}
	if name != "" {
		s.st.Name = name
	}
	if s.st.Name == "" {
		s.st.Name = "Home"
	}
	s.mergePendingLocked()
	code := ""
	if !s.hasAdmin() {
		code = setupCode
		if code == "" {
			code = newCode()
		}
		s.st.SetupHash = hash(normCode(code))
	}
	return s, code, s.save()
}

func (s *Store) hasAdmin() bool {
	for _, m := range s.st.Members {
		if m.Role == RoleAdmin {
			return true
		}
	}
	return false
}

func (s *Store) save() error {
	b, err := json.MarshalIndent(s.st, "", "  ")
	if err != nil {
		return err
	}
	tmp := s.path + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

// Name is the server's display name.
func (s *Store) Name() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.st.Name
}

// NeedsSetup reports whether no admin has claimed the server yet.
func (s *Store) NeedsSetup() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.mergePendingLocked()
	return !s.hasAdmin()
}

// Claim makes the first admin with the setup code; returns their token.
func (s *Store) Claim(code, device string) (*Member, string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.hasAdmin() || s.st.SetupHash == "" ||
		!equalHash(s.st.SetupHash, hash(normCode(code))) {
		return nil, "", errBadCode
	}
	s.st.SetupHash = ""
	return s.addMemberLocked(device, RoleAdmin)
}

var errBadCode = errors.New("that code isn't valid, or has been used or has expired")

// Join redeems an invite code.
func (s *Store) Join(code, device string) (*Member, string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.mergePendingLocked()
	h := hash(normCode(code))
	for _, inv := range s.st.Invites {
		if !equalHash(inv.CodeHash, h) {
			continue
		}
		if inv.Uses <= 0 || s.now().After(inv.Expires) {
			return nil, "", errBadCode
		}
		inv.Uses--
		return s.addMemberLocked(device, inv.Role)
	}
	return nil, "", errBadCode
}

func (s *Store) addMemberLocked(device string, role Role) (*Member, string, error) {
	device = strings.TrimSpace(device)
	if device == "" {
		device = "Device"
	}
	if len(device) > 80 {
		device = device[:80]
	}
	token := "lbr_" + randomString(32)
	m := &Member{ID: randomString(9), Name: device, Role: role, Created: s.now(), TokenHash: hash(token)}
	s.st.Members = append(s.st.Members, m)
	if err := s.save(); err != nil {
		s.st.Members = s.st.Members[:len(s.st.Members)-1]
		return nil, "", err
	}
	cp := *m
	return &cp, token, nil
}

// Authenticate finds the member a device token belongs to.
func (s *Store) Authenticate(token string) (*Member, bool) {
	if !strings.HasPrefix(token, "lbr_") {
		return nil, false
	}
	h := hash(token)
	s.mu.Lock()
	defer s.mu.Unlock()
	s.mergePendingLocked()
	for _, m := range s.st.Members {
		if equalHash(m.TokenHash, h) {
			// Last seen, to the minute, without a write per request.
			if now := s.now(); now.Sub(m.LastSeen) > time.Minute {
				m.LastSeen = now
				_ = s.save()
			}
			cp := *m
			return &cp, true
		}
	}
	return nil, false
}

// Members lists everyone, without token hashes.
func (s *Store) Members() []Member {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.mergePendingLocked()
	out := make([]Member, 0, len(s.st.Members))
	for _, m := range s.st.Members {
		cp := *m
		cp.TokenHash = ""
		out = append(out, cp)
	}
	return out
}

var errLastAdmin = errors.New("the server needs at least one admin")

// SetRole changes a member's role.
func (s *Store) SetRole(id string, role Role) error {
	if !role.valid() {
		return errors.New("unknown role")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	m := s.memberLocked(id)
	if m == nil {
		return errNotFound
	}
	if m.Role == RoleAdmin && role != RoleAdmin && s.adminsLocked() == 1 {
		return errLastAdmin
	}
	m.Role = role
	return s.save()
}

// Remove signs a member out for good.
func (s *Store) Remove(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, m := range s.st.Members {
		if m.ID != id {
			continue
		}
		if m.Role == RoleAdmin && s.adminsLocked() == 1 {
			return errLastAdmin
		}
		s.st.Members = append(s.st.Members[:i], s.st.Members[i+1:]...)
		delete(s.st.Push, id)
		return s.save()
	}
	return errNotFound
}

func (s *Store) memberLocked(id string) *Member {
	for _, m := range s.st.Members {
		if m.ID == id {
			return m
		}
	}
	return nil
}

func (s *Store) adminsLocked() int {
	n := 0
	for _, m := range s.st.Members {
		if m.Role == RoleAdmin {
			n++
		}
	}
	return n
}

// CreateInvite makes a code for [uses] people within [ttl].
func (s *Store) CreateInvite(role Role, uses int, ttl time.Duration, note string) (Invite, string, error) {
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
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	inv := &Invite{
		ID: randomString(9), CodeHash: hash(normCode(code)), Role: role, Note: note,
		Created: now, Expires: now.Add(ttl), Uses: uses,
	}
	// Drop spent and expired ones while we're here.
	live := s.st.Invites[:0]
	for _, i := range s.st.Invites {
		if i.Uses > 0 && now.Before(i.Expires) {
			live = append(live, i)
		}
	}
	s.st.Invites = append(live, inv)
	if err := s.save(); err != nil {
		return Invite{}, "", err
	}
	cp := *inv
	cp.CodeHash = ""
	return cp, code, nil
}

// Invites lists the invites that can still be used.
func (s *Store) Invites() []Invite {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.mergePendingLocked()
	now := s.now()
	out := []Invite{}
	for _, i := range s.st.Invites {
		if i.Uses > 0 && now.Before(i.Expires) {
			cp := *i
			cp.CodeHash = ""
			out = append(out, cp)
		}
	}
	return out
}

// RevokeInvite deletes an invite.
func (s *Store) RevokeInvite(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, inv := range s.st.Invites {
		if inv.ID == id {
			s.st.Invites = append(s.st.Invites[:i], s.st.Invites[i+1:]...)
			return s.save()
		}
	}
	return errNotFound
}

// Services lists the shared services and which have credentials.
func (s *Store) Services() ([]Service, map[string]bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := append([]Service(nil), s.st.Services...)
	has := map[string]bool{}
	for id := range s.st.Credentials {
		has[id] = true
	}
	return out, has
}

// Service finds one shared service and its credentials.
func (s *Store) Service(id string) (Service, Credentials, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, sv := range s.st.Services {
		if sv.ID == id {
			return sv, s.st.Credentials[id], true
		}
	}
	return Service{}, Credentials{}, false
}

// Publish replaces the shared services. Credentials given replace a
// service's old ones; a service without an entry keeps what it had, so an
// admin device that lacks a key doesn't wipe it. Removed services lose
// their credentials.
func (s *Store) Publish(services []Service, creds map[string]*Credentials) error {
	ids := map[string]bool{}
	for _, sv := range services {
		if sv.ID == "" || sv.IntegrationID == "" {
			return errors.New("every service needs an id and an integration")
		}
		if ids[sv.ID] {
			return errors.New("duplicate service id " + sv.ID)
		}
		ids[sv.ID] = true
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	next := map[string]Credentials{}
	for id, c := range s.st.Credentials {
		if ids[id] {
			next[id] = c
		}
	}
	for id, c := range creds {
		if !ids[id] {
			continue
		}
		if c == nil {
			delete(next, id)
		} else {
			next[id] = *c
		}
	}
	s.st.Services = append([]Service(nil), services...)
	s.st.Credentials = next
	return s.save()
}

// UpsertService adds a service or replaces the one with its id. A nil
// cred keeps the stored credentials. It reports whether the service is new.
func (s *Store) UpsertService(sv Service, cred *Credentials) (bool, error) {
	if sv.ID == "" || sv.IntegrationID == "" {
		return false, errors.New("a service needs an id and an integration")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	prevServices := append([]Service(nil), s.st.Services...)
	prevCred, hadCred := s.st.Credentials[sv.ID]
	created := true
	for i := range s.st.Services {
		if s.st.Services[i].ID == sv.ID {
			s.st.Services[i] = sv
			created = false
			break
		}
	}
	if created {
		s.st.Services = append(s.st.Services, sv)
	}
	if cred != nil {
		s.st.Credentials[sv.ID] = *cred
	}
	if err := s.save(); err != nil {
		s.st.Services = prevServices
		if hadCred {
			s.st.Credentials[sv.ID] = prevCred
		} else {
			delete(s.st.Credentials, sv.ID)
		}
		return false, err
	}
	return created, nil
}

// DeleteService removes a service and its credentials.
func (s *Store) DeleteService(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, sv := range s.st.Services {
		if sv.ID != id {
			continue
		}
		prevServices := append([]Service(nil), s.st.Services...)
		prevCred, hadCred := s.st.Credentials[id]
		s.st.Services = append(s.st.Services[:i:i], s.st.Services[i+1:]...)
		delete(s.st.Credentials, id)
		if err := s.save(); err != nil {
			s.st.Services = prevServices
			if hadCred {
				s.st.Credentials[id] = prevCred
			}
			return err
		}
		return nil
	}
	return errNotFound
}

func hash(s string) string {
	h := sha256.Sum256([]byte(s))
	return hex.EncodeToString(h[:])
}

func equalHash(a, b string) bool { return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1 }

func randomString(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return base64.RawURLEncoding.EncodeToString(b)
}

// codeAlphabet has no 0/O, 1/I/L, so codes survive being read aloud.
const codeAlphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"

// newCode is 12 characters (about 59 bits) shown as XXXX-XXXX-XXXX.
func newCode() string {
	b := make([]byte, 12)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	var sb strings.Builder
	for i, c := range b {
		if i > 0 && i%4 == 0 {
			sb.WriteByte('-')
		}
		sb.WriteByte(codeAlphabet[int(c)%len(codeAlphabet)])
	}
	return sb.String()
}

// normCode ignores case, spaces and dashes.
func normCode(c string) string {
	c = strings.ToUpper(c)
	return strings.Map(func(r rune) rune {
		if r == '-' || r == ' ' {
			return -1
		}
		return r
	}, c)
}
