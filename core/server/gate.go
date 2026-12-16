package server

import (
	"crypto/sha256"
	"crypto/tls"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"net/http"
	"strings"

	pkcs12 "software.sslmate.com/src/go-pkcs12"
)

// Gate is what a public URL's front door asks for before the app sees a
// request: Cloudflare Access service-token headers and/or a client
// certificate (mutual TLS). Used only for https addresses.
type Gate struct {
	Headers map[string]string `json:"headers,omitempty"`
	// Cert is base64 of a PKCS#12 file (.p12/.pfx), or of PEM text with
	// the certificate and an unencrypted private key.
	Cert     string `json:"cert,omitempty"`
	Password string `json:"password,omitempty"`
}

// certificate opens Cert.
func (g *Gate) certificate() (*tls.Certificate, error) {
	if g == nil || g.Cert == "" {
		return nil, nil
	}
	raw, err := base64.StdEncoding.DecodeString(g.Cert)
	if err != nil {
		return nil, errors.New("the client certificate isn't valid base64")
	}
	if strings.Contains(string(raw), "-----BEGIN") {
		c, err := tls.X509KeyPair(raw, raw)
		if err != nil {
			return nil, errors.New("the client certificate PEM needs the certificate and its unencrypted private key: " + err.Error())
		}
		return &c, nil
	}
	key, leaf, chain, err := pkcs12.DecodeChain(raw, g.Password)
	if err != nil {
		return nil, errors.New("the client certificate file can't be opened (wrong password?): " + err.Error())
	}
	c := tls.Certificate{PrivateKey: key, Leaf: leaf, Certificate: [][]byte{leaf.Raw}}
	for _, ca := range chain {
		c.Certificate = append(c.Certificate, ca.Raw)
	}
	return &c, nil
}

// fingerprint tells cached transports apart when a gate changes.
func (g *Gate) fingerprint() string {
	h := sha256.Sum256([]byte(g.Cert + "\x00" + g.Password))
	return hex.EncodeToString(h[:8])
}

// gateTransport is the transport for an https service with a client
// certificate, made once per service and certificate.
func (s *Server) gateTransport(id string, insecure bool, g *Gate) (http.RoundTripper, error) {
	key := id + "/" + g.fingerprint()
	if insecure {
		key += "/insecure"
	}
	s.mu.Lock()
	rt, ok := s.gated[key]
	s.mu.Unlock()
	if ok {
		return rt, nil
	}
	cert, err := g.certificate()
	if err != nil {
		return nil, err
	}
	base := s.plain
	if insecure {
		base = s.insecure
	}
	t := base.(*http.Transport).Clone()
	t.TLSClientConfig = t.TLSClientConfig.Clone()
	t.TLSClientConfig.Certificates = []tls.Certificate{*cert}
	s.mu.Lock()
	s.gated[key] = t
	s.mu.Unlock()
	return t, nil
}
