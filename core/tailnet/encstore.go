package tailnet

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sync"

	"tailscale.com/ipn"
	"tailscale.com/ipn/store"
)

// StateFile is the encrypted node-state file inside Config.StateDir.
const StateFile = "labrador-node.state"

// plainStateFile is where tsnet keeps state when no Store is set. Phase 0
// builds wrote it; EncryptedStore imports it once and removes it.
const plainStateFile = "tailscaled.state"

// encMagic starts every encrypted state file, so a wrong key or a foreign
// file is reported clearly instead of as a JSON error.
var encMagic = []byte("LBRS1")

// ErrWrongKey means the state file exists but can't be opened with the key
// the app passed (the keychain entry was lost or replaced).
var ErrWrongKey = errors.New("tailnet: node state can't be decrypted with this key")

// EncryptedStore is an ipn.StateStore that keeps the node's keys in one
// AES-256-GCM encrypted file. The 32-byte key lives in the OS keychain on
// the app side and is handed to the core for the life of the node, so the
// machine key is never on disk in the clear.
type EncryptedStore struct {
	path string
	aead cipher.AEAD

	mu    sync.Mutex
	cache map[ipn.StateKey][]byte
}

// NewEncryptedStore opens (or creates) the store in dir with key. A plain
// tsnet state file in dir is imported and deleted.
func NewEncryptedStore(dir string, key []byte) (*EncryptedStore, error) {
	if len(key) != 32 {
		return nil, fmt.Errorf("tailnet: state key must be 32 bytes, got %d", len(key))
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	s := &EncryptedStore{path: filepath.Join(dir, StateFile), aead: aead, cache: map[ipn.StateKey][]byte{}}
	b, err := os.ReadFile(s.path)
	switch {
	case err == nil:
		if err := s.decode(b); err != nil {
			return nil, err
		}
	case errors.Is(err, os.ErrNotExist):
		if err := s.importPlain(dir); err != nil {
			return nil, err
		}
	default:
		return nil, err
	}
	return s, nil
}

func (s *EncryptedStore) importPlain(dir string) error {
	plain := filepath.Join(dir, plainStateFile)
	if _, err := os.Stat(plain); err != nil {
		return nil
	}
	fs, err := store.NewFileStore(func(string, ...any) {}, plain)
	if err != nil {
		return fmt.Errorf("tailnet: import old state: %w", err)
	}
	b, err := os.ReadFile(plain)
	if err != nil {
		return err
	}
	var m map[ipn.StateKey][]byte
	if err := json.Unmarshal(b, &m); err != nil {
		return fmt.Errorf("tailnet: import old state: %w", err)
	}
	for k := range m {
		v, err := fs.ReadState(k)
		if err == nil {
			s.cache[k] = v
		}
	}
	if err := s.flushLocked(); err != nil {
		return err
	}
	return os.Remove(plain)
}

func (s *EncryptedStore) decode(b []byte) error {
	n := len(encMagic) + s.aead.NonceSize()
	if len(b) < n || string(b[:len(encMagic)]) != string(encMagic) {
		return ErrWrongKey
	}
	nonce := b[len(encMagic):n]
	plain, err := s.aead.Open(nil, nonce, b[n:], encMagic)
	if err != nil {
		return ErrWrongKey
	}
	return json.Unmarshal(plain, &s.cache)
}

// String implements fmt.Stringer (tsnet logs it).
func (s *EncryptedStore) String() string { return "EncryptedStore(" + s.path + ")" }

// ReadState implements ipn.StateStore.
func (s *EncryptedStore) ReadState(id ipn.StateKey) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	v, ok := s.cache[id]
	if !ok {
		return nil, ipn.ErrStateNotExist
	}
	return append([]byte(nil), v...), nil
}

// WriteState implements ipn.StateStore.
func (s *EncryptedStore) WriteState(id ipn.StateKey, bs []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if bs == nil {
		delete(s.cache, id)
	} else {
		s.cache[id] = append([]byte(nil), bs...)
	}
	return s.flushLocked()
}

func (s *EncryptedStore) flushLocked() error {
	plain, err := json.Marshal(s.cache)
	if err != nil {
		return err
	}
	nonce := make([]byte, s.aead.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return err
	}
	out := append(append([]byte(nil), encMagic...), nonce...)
	out = s.aead.Seal(out, nonce, plain, encMagic)
	tmp := s.path + ".tmp"
	if err := os.WriteFile(tmp, out, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}
