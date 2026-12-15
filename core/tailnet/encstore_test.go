package tailnet

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"tailscale.com/ipn"
)

func key(b byte) []byte { return bytes.Repeat([]byte{b}, 32) }

func TestEncryptedStoreRoundTrip(t *testing.T) {
	dir := t.TempDir()
	s, err := NewEncryptedStore(dir, key(1))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.ReadState("_machinekey"); !errors.Is(err, ipn.ErrStateNotExist) {
		t.Fatalf("empty store: %v", err)
	}
	secret := []byte("privkey:0123456789abcdef")
	if err := s.WriteState("_machinekey", secret); err != nil {
		t.Fatal(err)
	}
	raw, _ := os.ReadFile(filepath.Join(dir, StateFile))
	if bytes.Contains(raw, secret) || bytes.Contains(raw, []byte("machinekey")) {
		t.Fatal("state file holds plaintext")
	}
	s2, err := NewEncryptedStore(dir, key(1))
	if err != nil {
		t.Fatal(err)
	}
	got, err := s2.ReadState("_machinekey")
	if err != nil || !bytes.Equal(got, secret) {
		t.Fatalf("reopen: %q %v", got, err)
	}
	if err := s2.WriteState("_machinekey", nil); err != nil {
		t.Fatal(err)
	}
	if _, err := s2.ReadState("_machinekey"); !errors.Is(err, ipn.ErrStateNotExist) {
		t.Fatalf("after delete: %v", err)
	}
}

func TestEncryptedStoreWrongKey(t *testing.T) {
	dir := t.TempDir()
	s, _ := NewEncryptedStore(dir, key(1))
	s.WriteState("k", []byte("v"))
	if _, err := NewEncryptedStore(dir, key(2)); !errors.Is(err, ErrWrongKey) {
		t.Fatalf("want ErrWrongKey, got %v", err)
	}
	if _, err := NewEncryptedStore(dir, []byte("short")); err == nil {
		t.Fatal("short key accepted")
	}
}

func TestEncryptedStoreImportsPlainState(t *testing.T) {
	dir := t.TempDir()
	// tsnet's FileStore format: JSON object of key -> base64 bytes.
	plain := `{"_machinekey":"c2VjcmV0"}`
	if err := os.WriteFile(filepath.Join(dir, plainStateFile), []byte(plain), 0o600); err != nil {
		t.Fatal(err)
	}
	s, err := NewEncryptedStore(dir, key(3))
	if err != nil {
		t.Fatal(err)
	}
	got, err := s.ReadState("_machinekey")
	if err != nil || string(got) != "secret" {
		t.Fatalf("import: %q %v", got, err)
	}
	if _, err := os.Stat(filepath.Join(dir, plainStateFile)); !os.IsNotExist(err) {
		t.Fatal("plain state file left behind")
	}
}
