package server

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/pem"
	"io"
	"math/big"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	pkcs12 "software.sslmate.com/src/go-pkcs12"
)

func clientCert(t *testing.T) (*x509.Certificate, *ecdsa.PrivateKey) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: "labrador-test-client"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	c, _ := x509.ParseCertificate(der)
	return c, key
}

func TestGatedServicesGetTokenAndClientCertificate(t *testing.T) {
	cert, key := clientCert(t)
	pool := x509.NewCertPool()
	pool.AddCert(cert)

	var seen *http.Request
	app := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seen = r
		_, _ = io.WriteString(w, "ok "+r.TLS.PeerCertificates[0].Subject.CommonName)
	}))
	app.TLS = &tls.Config{ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: pool}
	app.StartTLS()
	defer app.Close()

	keyDER, _ := x509.MarshalPKCS8PrivateKey(key)
	pemBoth := append(
		pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: cert.Raw}),
		pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: keyDER})...)
	p12, err := pkcs12.Modern.Encode(key, cert, nil, "s3cret")
	if err != nil {
		t.Fatal(err)
	}

	l := newLab(t)
	admin := l.admin()
	cf := map[string]string{"CF-Access-Client-Id": "id.access", "CF-Access-Client-Secret": "shh"}
	for _, tc := range []struct {
		name string
		gate Gate
	}{
		{"pem", Gate{Headers: cf, Cert: base64.StdEncoding.EncodeToString(pemBoth)}},
		{"p12", Gate{Headers: cf, Cert: base64.StdEncoding.EncodeToString(p12), Password: "s3cret"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			g := tc.gate
			st, out, _ := l.do("PUT", "/api/services", admin, map[string]any{
				"services": []Service{
					{ID: "g1", IntegrationID: "sonarr", Name: "Sonarr", Addresses: []Address{{URL: app.URL}}, TrustSelfSigned: true},
					{ID: "p1", IntegrationID: "sonarr", Name: "Plain", Addresses: []Address{{URL: l.app.URL}}},
				},
				"credentials": map[string]Credentials{
					"g1": {Key: "k3y", Gate: &g},
					"p1": {Key: "k3y", Gate: &Gate{Headers: cf}},
				},
			})
			if st != 200 {
				t.Fatalf("share: %d %v", st, out)
			}
			code, out, _ := l.do("GET", "/proxy/g1/api/v3/system/status", admin, nil)
			if body, _ := out["raw"].(string); code != 200 || body != "ok labrador-test-client" {
				t.Fatalf("gated: %d %v", code, out)
			}
			if seen.Header.Get("CF-Access-Client-Id") != "id.access" || seen.Header.Get("CF-Access-Client-Secret") != "shh" || seen.Header.Get("X-Api-Key") != "k3y" {
				t.Fatalf("headers: %v", seen.Header)
			}
			// Plain http addresses never get the gate's secrets.
			if code, _, _ := l.do("GET", "/proxy/p1/x", admin, nil); code != 200 {
				t.Fatalf("plain: %d", code)
			}
			if l.lastSeen.Header.Get("CF-Access-Client-Secret") != "" {
				t.Fatal("gate headers sent over http")
			}
		})
	}

	// A wrong password is refused when sharing, not on first use.
	bad := Gate{Cert: base64.StdEncoding.EncodeToString(p12), Password: "nope"}
	st, _, _ := l.do("PUT", "/api/services", admin, map[string]any{
		"services":    []Service{{ID: "g1", IntegrationID: "sonarr", Name: "Sonarr", Addresses: []Address{{URL: app.URL}}}},
		"credentials": map[string]Credentials{"g1": {Gate: &bad}},
	})
	if st != 400 {
		t.Fatalf("bad password: %d", st)
	}
}
