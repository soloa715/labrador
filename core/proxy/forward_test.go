package proxy

import (
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func TestForwarder(t *testing.T) {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := r.Cookie(fwdCookie); err == nil {
			t.Errorf("forwarder cookie leaked upstream")
		}
		switch r.URL.Path {
		case "/":
			http.Redirect(w, r, "http://"+r.Host+"/web/index.html", http.StatusFound)
		case "/web/index.html":
			http.SetCookie(w, &http.Cookie{Name: "sid", Value: "1", Domain: "nas.example", Secure: true, Path: "/"})
			io.WriteString(w, "service ui host="+r.Host)
		case "/api":
			c, err := r.Cookie("sid")
			if err != nil {
				http.Error(w, "no session", 401)
				return
			}
			io.WriteString(w, "api sid="+c.Value)
		}
	}))
	defer up.Close()
	target, _ := url.Parse(up.URL)

	f, err := Forward(target, direct, NewToken())
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()

	jar, _ := cookiejar.New(nil)
	c := &http.Client{Jar: jar}
	code, body := get(t, c, f.URL())
	if code != 200 || !strings.HasPrefix(body, "service ui host="+target.Host) {
		t.Fatalf("got %d %q", code, body)
	}
	base := strings.SplitN(f.URL(), "?", 2)[0]
	code, body = get(t, c, base+"api")
	if code != 200 || body != "api sid=1" {
		t.Fatalf("service cookie not kept: %d %q", code, body)
	}

	// Without the cookie or token, refuse.
	code, _ = get(t, &http.Client{}, base+"api")
	if code != http.StatusForbidden {
		t.Fatalf("unauthenticated: got %d, want 403", code)
	}
	code, _ = get(t, &http.Client{}, base+"?labrador_token=nope")
	if code != http.StatusForbidden {
		t.Fatalf("bad token: got %d, want 403", code)
	}
}
