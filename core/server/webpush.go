package server

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"strings"
)

// Web Push message encryption (RFC 8291, aes128gcm from RFC 8188), so the
// push service a device uses (ntfy.sh, say) only ever relays ciphertext.
// UnifiedPush apps give their keys with the endpoint and decrypt.

func b64(s string) ([]byte, error) {
	s = strings.TrimRight(s, "=")
	if b, err := base64.RawURLEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	return base64.RawStdEncoding.DecodeString(s)
}

// checkPushKeys validates a device's public key and auth secret: both
// or neither.
func checkPushKeys(p256dh, auth string) error {
	if p256dh == "" && auth == "" {
		return nil
	}
	pub, err := b64(p256dh)
	if err != nil {
		return errors.New("the push key isn't base64")
	}
	if _, err := ecdh.P256().NewPublicKey(pub); err != nil {
		return errors.New("the push key isn't a P-256 public key")
	}
	if a, err := b64(auth); err != nil || len(a) != 16 {
		return errors.New("the push auth secret must be 16 bytes")
	}
	return nil
}

// encryptPush encrypts one message for a device's keys.
func encryptPush(p256dh, auth string, msg []byte) ([]byte, error) {
	uaRaw, err := b64(p256dh)
	if err != nil {
		return nil, err
	}
	secret, err := b64(auth)
	if err != nil {
		return nil, err
	}
	ua, err := ecdh.P256().NewPublicKey(uaRaw)
	if err != nil {
		return nil, err
	}
	as, err := ecdh.P256().GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	shared, err := as.ECDH(ua)
	if err != nil {
		return nil, err
	}
	asPub := as.PublicKey().Bytes()
	prkKey, err := hkdf.Extract(sha256.New, shared, secret)
	if err != nil {
		return nil, err
	}
	keyInfo := "WebPush: info\x00" + string(uaRaw) + string(asPub)
	ikm, err := hkdf.Expand(sha256.New, prkKey, keyInfo, 32)
	if err != nil {
		return nil, err
	}
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return nil, err
	}
	prk, err := hkdf.Extract(sha256.New, ikm, salt)
	if err != nil {
		return nil, err
	}
	cek, err := hkdf.Expand(sha256.New, prk, "Content-Encoding: aes128gcm\x00", 16)
	if err != nil {
		return nil, err
	}
	nonce, err := hkdf.Expand(sha256.New, prk, "Content-Encoding: nonce\x00", 12)
	if err != nil {
		return nil, err
	}
	block, err := aes.NewCipher(cek)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	const rs = 4096
	if len(msg)+1+gcm.Overhead() > rs {
		return nil, errors.New("push message too long")
	}
	var out bytes.Buffer
	out.Write(salt)
	_ = binary.Write(&out, binary.BigEndian, uint32(rs))
	out.WriteByte(byte(len(asPub)))
	out.Write(asPub)
	plain := append(append([]byte(nil), msg...), 0x02) // last (only) record
	out.Write(gcm.Seal(nil, nonce, plain, nil))
	return out.Bytes(), nil
}
