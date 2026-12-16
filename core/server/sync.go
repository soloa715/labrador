package server

import (
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"time"
)

// End-to-end encrypted sync. A member's apps encrypt their setup with a
// key made from a passphrase only they know, and keep it here under an
// id made from the same passphrase. The server never sees either: it
// keeps opaque blobs, one file each, next to its state file.

const (
	maxSyncBlob  = 2 << 20 // bytes of (base64) ciphertext
	maxSyncBlobs = 500
)

var syncID = regexp.MustCompile(`^[0-9a-f]{64}$`)

// SyncBlob is one encrypted setup.
type SyncBlob struct {
	Data    string    `json:"data"`
	Updated time.Time `json:"updated"`
}

var errSyncConflict = errors.New("changed since")

func (s *Store) syncDir() string { return filepath.Join(filepath.Dir(s.path), "sync") }

// SyncSalt returns this server's sync salt, made on first use.
func (s *Store) SyncSalt() (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.st.SyncSalt == "" {
		s.st.SyncSalt = randomString(16)
		if err := s.save(); err != nil {
			s.st.SyncSalt = ""
			return "", err
		}
	}
	return s.st.SyncSalt, nil
}

// GetSync returns a blob, or errNotFound.
func (s *Store) GetSync(id string) (SyncBlob, error) {
	if !syncID.MatchString(id) {
		return SyncBlob{}, errNotFound
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	b, err := os.ReadFile(filepath.Join(s.syncDir(), id+".json"))
	if errors.Is(err, os.ErrNotExist) {
		return SyncBlob{}, errNotFound
	}
	if err != nil {
		return SyncBlob{}, err
	}
	var blob SyncBlob
	return blob, json.Unmarshal(b, &blob)
}

// PutSync stores a blob. With base set, only if the stored one is still
// the one updated at base (errSyncConflict otherwise).
func (s *Store) PutSync(id, data string, base *time.Time) (SyncBlob, error) {
	switch {
	case !syncID.MatchString(id):
		return SyncBlob{}, errors.New("a sync id is 64 hex characters")
	case data == "":
		return SyncBlob{}, errors.New("nothing to keep")
	case len(data) > maxSyncBlob:
		return SyncBlob{}, errors.New("that setup is too big to sync (2 MB at most)")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	dir := s.syncDir()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return SyncBlob{}, err
	}
	path := filepath.Join(dir, id+".json")
	var old SyncBlob
	if b, err := os.ReadFile(path); err == nil {
		_ = json.Unmarshal(b, &old)
	} else if errors.Is(err, os.ErrNotExist) {
		if entries, _ := os.ReadDir(dir); len(entries) >= maxSyncBlobs {
			return SyncBlob{}, errors.New("this Labrador server keeps enough synced setups already")
		}
	} else {
		return SyncBlob{}, err
	}
	if base != nil && !old.Updated.Equal(*base) {
		return old, errSyncConflict
	}
	blob := SyncBlob{Data: data, Updated: s.now().UTC().Truncate(time.Millisecond)}
	if !blob.Updated.After(old.Updated) {
		blob.Updated = old.Updated.Add(time.Millisecond)
	}
	b, _ := json.Marshal(blob)
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return SyncBlob{}, err
	}
	return blob, os.Rename(tmp, path)
}

// DeleteSync forgets a blob.
func (s *Store) DeleteSync(id string) error {
	if !syncID.MatchString(id) {
		return errNotFound
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	err := os.Remove(filepath.Join(s.syncDir(), id+".json"))
	if errors.Is(err, os.ErrNotExist) {
		return errNotFound
	}
	return err
}

// GET /api/sync: the salt apps mix into the passphrase.
func (s *Server) syncInfo(w http.ResponseWriter, _ *http.Request) {
	salt, err := s.Store.SyncSalt()
	if err != nil {
		fail(w, http.StatusInternalServerError, err.Error())
		return
	}
	reply(w, http.StatusOK, map[string]any{"salt": salt, "maxBytes": maxSyncBlob})
}

func (s *Server) getSync(w http.ResponseWriter, r *http.Request) {
	blob, err := s.Store.GetSync(r.PathValue("id"))
	if errors.Is(err, errNotFound) {
		fail(w, http.StatusNotFound, "Nothing is synced with that passphrase on this server yet.")
		return
	}
	if err != nil {
		fail(w, http.StatusInternalServerError, err.Error())
		return
	}
	reply(w, http.StatusOK, blob)
}

// PUT /api/sync/{id} {"data", "base"}: base is the "updated" of the
// blob this one replaces, so two devices don't overwrite each other
// unseen (409 with the stored one's time when they would).
func (s *Server) putSync(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Data string     `json:"data"`
		Base *time.Time `json:"base"`
	}
	if !decode(w, r, &req) {
		return
	}
	blob, err := s.Store.PutSync(r.PathValue("id"), req.Data, req.Base)
	if errors.Is(err, errSyncConflict) {
		reply(w, http.StatusConflict, map[string]any{"message": "Another device synced a newer setup. Download it first.", "updated": blob.Updated})
		return
	}
	if err != nil {
		fail(w, http.StatusBadRequest, err.Error())
		return
	}
	reply(w, http.StatusOK, map[string]any{"updated": blob.Updated})
}

func (s *Server) deleteSync(w http.ResponseWriter, r *http.Request) {
	if err := s.Store.DeleteSync(r.PathValue("id")); err != nil {
		storeFail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
