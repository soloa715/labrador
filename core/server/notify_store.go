package server

import (
	"errors"
	"net/url"
	"slices"
	"time"
)

// Event kinds a notification can be about.
const (
	KindDown       = "down"       // a service stopped answering
	KindUp         = "up"         // and came back
	KindImported   = "imported"   // Sonarr, Radarr or Lidarr imported something
	KindDownloaded = "downloaded" // a download client finished something
	KindFailed     = "failed"     // a download failed
	KindTest       = "test"
)

var allKinds = []string{KindDown, KindUp, KindImported, KindDownloaded, KindFailed}

// PushEndpoint is where one device wants its notifications: a
// UnifiedPush endpoint (for example from the ntfy app on Android).
type PushEndpoint struct {
	URL   string    `json:"url"`
	Kinds []string  `json:"kinds,omitempty"` // empty: everything
	Added time.Time `json:"added"`
	// The device's Web Push keys (base64url). With them messages are
	// encrypted end to end; without them they go as plain JSON.
	P256DH string `json:"p256dh,omitempty"`
	Auth   string `json:"auth,omitempty"`
}

// Notifier is a server-wide target the admin sets up: an ntfy topic, a
// Gotify app, or a webhook that gets the event as JSON.
type Notifier struct {
	Type  string   `json:"type"` // ntfy, gotify, webhook
	URL   string   `json:"url"`
	Token string   `json:"token,omitempty"`
	Kinds []string `json:"kinds,omitempty"` // empty: everything
}

func wants(kinds []string, kind string) bool {
	return kind == KindTest || len(kinds) == 0 || slices.Contains(kinds, kind)
}

func checkKinds(kinds []string) error {
	for _, k := range kinds {
		if !slices.Contains(allKinds, k) {
			return errors.New("unknown notification kind " + k)
		}
	}
	return nil
}

func checkURL(raw string) error {
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return errors.New(raw + " isn't an http(s) address")
	}
	return nil
}

// SetPush adds or updates a device's push endpoint.
func (s *Store) SetPush(memberID string, p PushEndpoint) error {
	if err := checkURL(p.URL); err != nil {
		return err
	}
	if err := checkKinds(p.Kinds); err != nil {
		return err
	}
	if err := checkPushKeys(p.P256DH, p.Auth); err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.memberLocked(memberID) == nil {
		return errNotFound
	}
	if s.st.Push == nil {
		s.st.Push = map[string][]PushEndpoint{}
	}
	list := slices.DeleteFunc(s.st.Push[memberID], func(e PushEndpoint) bool { return e.URL == p.URL })
	p.Added = s.now()
	s.st.Push[memberID] = append(list, p)
	return s.save()
}

// RemovePush forgets an endpoint (or all of a member's, with "").
func (s *Store) RemovePush(memberID, endpoint string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if endpoint == "" {
		delete(s.st.Push, memberID)
	} else {
		s.st.Push[memberID] = slices.DeleteFunc(s.st.Push[memberID], func(e PushEndpoint) bool { return e.URL == endpoint })
		if len(s.st.Push[memberID]) == 0 {
			delete(s.st.Push, memberID)
		}
	}
	return s.save()
}

// Pushes returns every member's endpoints.
func (s *Store) Pushes() map[string][]PushEndpoint {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string][]PushEndpoint{}
	for id, l := range s.st.Push {
		out[id] = slices.Clone(l)
	}
	return out
}

// PushesOf returns one member's endpoints.
func (s *Store) PushesOf(memberID string) []PushEndpoint {
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.st.Push[memberID])
}

// Notifiers returns the server-wide targets.
func (s *Store) Notifiers() []Notifier {
	s.mu.Lock()
	defer s.mu.Unlock()
	return slices.Clone(s.st.Notifiers)
}

// SetNotifiers replaces the server-wide targets.
func (s *Store) SetNotifiers(list []Notifier) error {
	for _, n := range list {
		if n.Type != "ntfy" && n.Type != "gotify" && n.Type != "webhook" {
			return errors.New("a notifier is ntfy, gotify or webhook, not " + n.Type)
		}
		if err := checkURL(n.URL); err != nil {
			return err
		}
		if err := checkKinds(n.Kinds); err != nil {
			return err
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.st.Notifiers = slices.Clone(list)
	return s.save()
}
