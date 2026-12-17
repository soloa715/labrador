package proxy

import (
	"crypto/subtle"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"
	"time"
)

// Forwarder serves one lab service on its own 127.0.0.1 port, for web views
// that can't be pointed at a proxy (WebKitGTK, older iOS) and for handing a
// page to the system browser on desktop.
//
// The first request must carry ?labrador_token=<token>; the forwarder answers
// with a cookie and a redirect to the clean URL, and later requests need that
// cookie. Other apps on the device can't use the port without the token.
type Forwarder struct {
	target *url.URL
	token  string
	ln     net.Listener
	srv    *http.Server
	once   sync.Once
}

const (
	fwdQuery  = "labrador_token"
	fwdCookie = "__labrador_fwd"
)

// Forward starts a forwarder for target whose traffic is dialled with dial.
// target is scheme://host[:port], optionally with a path the forwarder's
// root maps to (a Labrador server's /proxy/<service>). headers are added
// to every request: a web view can't send them itself.
func Forward(target *url.URL, dial DialFunc, token string, headers map[string]string) (*Forwarder, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	f := &Forwarder{target: target, token: token, ln: ln}
	local := "http://" + ln.Addr().String()
	origin := target.Scheme + "://" + target.Host
	base := strings.TrimSuffix(target.Path, "/")
	rp := &httputil.ReverseProxy{
		Transport: &http.Transport{
			DialContext:         dial,
			Proxy:               nil,
			ForceAttemptHTTP2:   true,
			MaxIdleConnsPerHost: 8,
			IdleConnTimeout:     60 * time.Second,
		},
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.SetURL(target)
			pr.Out.Host = target.Host
			for k, v := range headers {
				pr.Out.Header.Set(k, v)
			}
			// Don't leak the forwarder's cookie to the service.
			stripCookie(pr.Out, fwdCookie)
			if o := pr.Out.Header.Get("Origin"); o == local {
				pr.Out.Header.Set("Origin", origin)
			}
			if ref := pr.Out.Header.Get("Referer"); strings.HasPrefix(ref, local) {
				pr.Out.Header.Set("Referer", origin+base+strings.TrimPrefix(ref, local))
			}
		},
		ModifyResponse: func(r *http.Response) error {
			// Keep absolute redirects inside the forwarder.
			if loc := r.Header.Get("Location"); loc != "" {
				switch {
				case base != "" && (loc == origin+base || strings.HasPrefix(loc, origin+base+"/")):
					r.Header.Set("Location", local+"/"+strings.TrimPrefix(strings.TrimPrefix(loc, origin+base), "/"))
				case base != "" && (loc == base || strings.HasPrefix(loc, base+"/")):
					r.Header.Set("Location", "/"+strings.TrimPrefix(strings.TrimPrefix(loc, base), "/"))
				case strings.HasPrefix(loc, origin):
					r.Header.Set("Location", local+strings.TrimPrefix(loc, origin))
				}
			}
			// Cookies set for the service's domain must stick to 127.0.0.1.
			if cs := r.Header.Values("Set-Cookie"); len(cs) > 0 {
				r.Header.Del("Set-Cookie")
				for _, c := range cs {
					r.Header.Add("Set-Cookie", rewriteCookie(c))
				}
			}
			return nil
		},
	}
	f.srv = &http.Server{Handler: f.guard(rp), ReadHeaderTimeout: 30 * time.Second}
	go f.srv.Serve(ln)
	return f, nil
}

// URL is the address to open, including the one-time token.
func (f *Forwarder) URL() string {
	u := "http://" + f.ln.Addr().String() + "/"
	if f.token != "" {
		u += "?" + fwdQuery + "=" + f.token
	}
	return u
}

// Target is the service this forwarder reaches.
func (f *Forwarder) Target() string { return f.target.String() }

// Close stops the forwarder.
func (f *Forwarder) Close() error {
	var err error
	f.once.Do(func() { err = f.srv.Close() })
	return err
}

func (f *Forwarder) guard(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if f.token == "" {
			next.ServeHTTP(w, r)
			return
		}
		if q := r.URL.Query().Get(fwdQuery); q != "" {
			if subtle.ConstantTimeCompare([]byte(q), []byte(f.token)) != 1 {
				http.Error(w, "forbidden", http.StatusForbidden)
				return
			}
			http.SetCookie(w, &http.Cookie{Name: fwdCookie, Value: f.token, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode})
			clean := *r.URL
			qs := clean.Query()
			qs.Del(fwdQuery)
			clean.RawQuery = qs.Encode()
			http.Redirect(w, r, clean.RequestURI(), http.StatusFound)
			return
		}
		c, err := r.Cookie(fwdCookie)
		if err != nil || subtle.ConstantTimeCompare([]byte(c.Value), []byte(f.token)) != 1 {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func stripCookie(r *http.Request, name string) {
	cs := r.Cookies()
	if len(cs) == 0 {
		return
	}
	r.Header.Del("Cookie")
	for _, c := range cs {
		if c.Name != name {
			r.AddCookie(c)
		}
	}
}

// rewriteCookie drops Domain and Secure so the browser keeps a service's
// cookie for http://127.0.0.1:<port>.
func rewriteCookie(c string) string {
	parts := strings.Split(c, ";")
	out := parts[:1]
	for _, p := range parts[1:] {
		k := strings.ToLower(strings.TrimSpace(strings.SplitN(p, "=", 2)[0]))
		if k == "domain" || k == "secure" {
			continue
		}
		if k == "samesite" && strings.Contains(strings.ToLower(p), "none") {
			// SameSite=None requires Secure; fall back to Lax.
			out = append(out, " SameSite=Lax")
			continue
		}
		out = append(out, p)
	}
	return strings.Join(out, ";")
}
