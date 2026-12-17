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

	f, err := Forward(target, direct, NewToken(), nil)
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

// A Labrador server's relay: the forwarder's root maps to /proxy/<id>, and
// the device token goes with every request, which a web view can't send.
func TestForwarderUnderAPathWithHeaders(t *testing.T) {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Labrador-Token") != "lbr_t" {
			http.Error(w, "not signed in", 401)
			return
		}
		switch r.URL.Path {
		case "/proxy/s1/":
			http.Redirect(w, r, "/login", http.StatusFound) // the app's own redirect
		case "/proxy/s1/login":
			io.WriteString(w, "login page")
		case "/proxy/s1/Content/styles.css":
			io.WriteString(w, "css")
		case "/proxy/s1/moved":
			http.Redirect(w, r, "http://"+r.Host+"/proxy/s1/login", http.StatusFound)
		default:
			http.Error(w, "unexpected "+r.URL.Path, 404)
		}
	}))
	defer up.Close()
	target, _ := url.Parse(up.URL + "/proxy/s1")

	f, err := Forward(target, direct, NewToken(), map[string]string{"X-Labrador-Token": "lbr_t"})
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	jar, _ := cookiejar.New(nil)
	c := &http.Client{Jar: jar}
	if code, body := get(t, c, f.URL()); code != 200 || body != "login page" {
		t.Fatalf("root: %d %q", code, body)
	}
	base := strings.SplitN(f.URL(), "?", 2)[0]
	if code, body := get(t, c, base+"Content/styles.css"); code != 200 || body != "css" {
		t.Fatalf("absolute asset path: %d %q", code, body)
	}
	if code, body := get(t, c, base+"moved"); code != 200 || body != "login page" {
		t.Fatalf("absolute redirect under the path: %d %q", code, body)
	}
}
