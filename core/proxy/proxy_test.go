package proxy

import (
	"context"
	"crypto/tls"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	xproxy "golang.org/x/net/proxy"
)

var direct = (&net.Dialer{}).DialContext

func hello(t *testing.T, tlsOn bool) *httptest.Server {
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Proxy-Authorization") != "" {
			t.Errorf("proxy credentials leaked to upstream")
		}
		io.WriteString(w, "hello "+r.URL.Path)
	})
	var s *httptest.Server
	if tlsOn {
		s = httptest.NewTLSServer(h)
	} else {
		s = httptest.NewServer(h)
	}
	t.Cleanup(s.Close)
	return s
}

func get(t *testing.T, c *http.Client, u string) (int, string) {
	t.Helper()
	resp, err := c.Get(u)
	if err != nil {
		t.Fatalf("GET %s: %v", u, err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(b)
}

func listen(t *testing.T) *Server {
	p, err := Listen(direct, NewToken(), t.Logf)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { p.Close() })
	return p
}

func TestHTTPForward(t *testing.T) {
	up := hello(t, false)
	p := listen(t)
	pu, _ := url.Parse(p.HTTPURL())
	c := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
	for i := 0; i < 3; i++ { // keep-alive reuse
		code, body := get(t, c, up.URL+"/x")
		if code != 200 || body != "hello /x" {
			t.Fatalf("got %d %q", code, body)
		}
	}
}

func TestHTTPConnect(t *testing.T) {
	up := hello(t, true)
	p := listen(t)
	pu, _ := url.Parse(p.HTTPURL())
	c := &http.Client{Transport: &http.Transport{
		Proxy:           http.ProxyURL(pu),
		TLSClientConfig: &tls.Config{InsecureSkipVerify: true},
	}}
	code, body := get(t, c, up.URL+"/secure")
	if code != 200 || body != "hello /secure" {
		t.Fatalf("got %d %q", code, body)
	}
}

func TestSOCKS5(t *testing.T) {
	up := hello(t, false)
	p := listen(t)
	d, err := xproxy.SOCKS5("tcp", p.Addr(), &xproxy.Auth{User: User, Password: p.Token()}, xproxy.Direct)
	if err != nil {
		t.Fatal(err)
	}
	c := &http.Client{Transport: &http.Transport{
		DialContext: func(ctx context.Context, n, a string) (net.Conn, error) {
			return d.(xproxy.ContextDialer).DialContext(ctx, n, a)
		},
	}}
	code, body := get(t, c, up.URL+"/socks")
	if code != 200 || body != "hello /socks" {
		t.Fatalf("got %d %q", code, body)
	}
}

func TestRejectsWithoutToken(t *testing.T) {
	up := hello(t, false)
	p := listen(t)
	pu, _ := url.Parse("http://" + p.Addr())
	c := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
	code, _ := get(t, c, up.URL)
	if code != http.StatusProxyAuthRequired {
		t.Fatalf("no token: got %d, want 407", code)
	}
	pu, _ = url.Parse("http://labrador:wrong@" + p.Addr())
	c = &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
	code, _ = get(t, c, up.URL)
	if code != http.StatusProxyAuthRequired {
		t.Fatalf("bad token: got %d, want 407", code)
	}

	d, _ := xproxy.SOCKS5("tcp", p.Addr(), &xproxy.Auth{User: User, Password: "wrong"}, xproxy.Direct)
	if _, err := d.Dial("tcp", strings.TrimPrefix(up.URL, "http://")); err == nil {
		t.Fatal("SOCKS with bad token succeeded")
	}
}

func TestBadGateway(t *testing.T) {
	p, err := Listen(func(context.Context, string, string) (net.Conn, error) {
		return nil, io.EOF
	}, NewToken(), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	pu, _ := url.Parse(p.HTTPURL())
	c := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(pu)}}
	code, _ := get(t, c, "http://nowhere.invalid/")
	if code != http.StatusBadGateway {
		t.Fatalf("got %d, want 502", code)
	}
}
