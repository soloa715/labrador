package server

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"strings"
	"testing"
)

func TestSyncBlobs(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	phone := l.joinAs(l.invite(admin, "viewer"), "Phone")
	_, info, _ := l.do("GET", "/api/sync", phone, nil)
	salt, _ := info["salt"].(string)
	if len(salt) < 16 {
		t.Fatalf("salt: %v", info)
	}
	if _, again, _ := l.do("GET", "/api/sync", admin, nil); again["salt"] != salt {
		t.Fatal("the salt must stay the same")
	}
	id := strings.Repeat("ab", 32)
	if st, _, _ := l.do("GET", "/api/sync/"+id, phone, nil); st != 404 {
		t.Fatalf("empty: %d", st)
	}
	if st, _, _ := l.do("PUT", "/api/sync/not-hex", phone, map[string]any{"data": "x"}); st != 400 {
		t.Fatalf("bad id: %d", st)
	}
	if st, _, _ := l.do("PUT", "/api/sync/"+id, phone, map[string]any{"data": strings.Repeat("x", maxSyncBlob+1)}); st != 400 {
		t.Fatalf("too big: %d", st)
	}
	st, out, _ := l.do("PUT", "/api/sync/"+id, phone, map[string]any{"data": "v1"})
	if st != 200 {
		t.Fatalf("put: %d %v", st, out)
	}
	first := out["updated"].(string)
	// Another device (any member who knows the passphrase) reads it.
	st, out, _ = l.do("GET", "/api/sync/"+id, admin, nil)
	if st != 200 || out["data"] != "v1" || out["updated"] != first {
		t.Fatalf("get: %d %v", st, out)
	}
	st, out, _ = l.do("PUT", "/api/sync/"+id, admin, map[string]any{"data": "v2", "base": first})
	if st != 200 || out["updated"] == first {
		t.Fatalf("update: %d %v", st, out)
	}
	// The phone still thinks v1 is the latest: refused, told the newer time.
	st, out, _ = l.do("PUT", "/api/sync/"+id, phone, map[string]any{"data": "v3", "base": first})
	if st != 409 || out["updated"] == first {
		t.Fatalf("conflict: %d %v", st, out)
	}
	if _, out, _ = l.do("GET", "/api/sync/"+id, phone, nil); out["data"] != "v2" {
		t.Fatalf("after conflict: %v", out)
	}
	if st, _, _ := l.do("DELETE", "/api/sync/"+id, phone, nil); st != 204 {
		t.Fatalf("delete: %d", st)
	}
	if st, _, _ := l.do("GET", "/api/sync/"+id, phone, nil); st != 404 {
		t.Fatalf("after delete: %d", st)
	}
	if st, _, _ := l.do("GET", "/api/sync/"+id, "", nil); st != 401 {
		t.Fatalf("no token: %d", st)
	}
}

// decryptPush is the device side of RFC 8291, to check the server's.
func decryptPush(t *testing.T, priv *ecdh.PrivateKey, auth, body []byte) []byte {
	t.Helper()
	salt, rs, idlen := body[:16], binary.BigEndian.Uint32(body[16:20]), int(body[20])
	if rs != 4096 || idlen != 65 {
		t.Fatalf("header: rs %d idlen %d", rs, idlen)
	}
	asPub, ct := body[21:21+idlen], body[21+idlen:]
	as, err := ecdh.P256().NewPublicKey(asPub)
	if err != nil {
		t.Fatal(err)
	}
	shared, _ := priv.ECDH(as)
	prkKey, _ := hkdf.Extract(sha256.New, shared, auth)
	ikm, _ := hkdf.Expand(sha256.New, prkKey, "WebPush: info\x00"+string(priv.PublicKey().Bytes())+string(asPub), 32)
	prk, _ := hkdf.Extract(sha256.New, ikm, salt)
	cek, _ := hkdf.Expand(sha256.New, prk, "Content-Encoding: aes128gcm\x00", 16)
	nonce, _ := hkdf.Expand(sha256.New, prk, "Content-Encoding: nonce\x00", 12)
	block, _ := aes.NewCipher(cek)
	gcm, _ := cipher.NewGCM(block)
	plain, err := gcm.Open(nil, nonce, ct, nil)
	if err != nil {
		t.Fatal("decrypt:", err)
	}
	if plain[len(plain)-1] != 0x02 {
		t.Fatalf("padding delimiter %x", plain[len(plain)-1])
	}
	return plain[:len(plain)-1]
}

func TestEncryptedPush(t *testing.T) {
	w := newWatchLab(t)
	c, push := newCatcher(t)
	priv, _ := ecdh.P256().GenerateKey(rand.Reader)
	auth := make([]byte, 16)
	_, _ = rand.Read(auth)
	enc := base64.RawURLEncoding.EncodeToString
	if st, _, _ := w.do("PUT", "/api/push", w.admin, map[string]any{"url": push.URL, "p256dh": "bad", "auth": enc(auth)}); st != 400 {
		t.Fatalf("bad key: %d", st)
	}
	if st, out, _ := w.do("PUT", "/api/push", w.admin, map[string]any{"url": push.URL, "p256dh": enc(priv.PublicKey().Bytes()), "auth": enc(auth)}); st != 204 {
		t.Fatalf("set: %d %v", st, out)
	}
	w.server.Emit(Event{Kind: KindDown, Title: "Plex is down", Body: strings.Repeat("long ", 500)})
	c.wait(t, 1)
	c.mu.Lock()
	r, body := c.got[0], []byte(c.body[0])
	c.mu.Unlock()
	if r.Header.Get("Content-Encoding") != "aes128gcm" || r.Header.Get("TTL") == "" || r.Header.Get("Urgency") != "high" {
		t.Fatalf("headers: %v", r.Header)
	}
	if strings.Contains(string(body), "Plex") {
		t.Fatal("the push service could read the message")
	}
	var ev Event
	if err := json.Unmarshal(decryptPush(t, priv, auth, body), &ev); err != nil {
		t.Fatal(err)
	}
	if ev.Title != "Plex is down" || len([]rune(ev.Body)) != 1000 || !strings.HasSuffix(ev.Body, "…") {
		t.Fatalf("event: %q (%d)", ev.Title, len(ev.Body))
	}
}
