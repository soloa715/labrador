package server

import (
	"context"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"regexp"
	"strings"
	"time"
)

// DockerServiceID is the shared service for the Docker engine on the
// server's own host, when its socket is mounted (Server.DockerSocket).
const DockerServiceID = "labrador-docker"

// Docker calls members may make through the server. Everything else
// (exec, create, pull, volumes and networks changes, the swarm…) is
// refused: the socket is root on the host, so only looking and starting,
// stopping and restarting existing containers get through.
var (
	dockerVersion = regexp.MustCompile(`^/v[0-9]+\.[0-9]+(/|$)`)
	dockerReads   = []*regexp.Regexp{
		regexp.MustCompile(`^/_ping$`),
		regexp.MustCompile(`^/version$`),
		regexp.MustCompile(`^/info$`),
		regexp.MustCompile(`^/system/df$`),
		regexp.MustCompile(`^/containers/json$`),
		regexp.MustCompile(`^/containers/[A-Za-z0-9][A-Za-z0-9_.-]*/(json|logs|stats|top)$`),
		regexp.MustCompile(`^/images/json$`),
		regexp.MustCompile(`^/networks$`),
		regexp.MustCompile(`^/volumes$`),
	}
	dockerActions = regexp.MustCompile(`^/containers/[A-Za-z0-9][A-Za-z0-9_.-]*/(start|stop|restart)$`)
)

func (s *Server) dockerService() (Service, bool) {
	if s.DockerSocket == "" {
		return Service{}, false
	}
	return Service{
		ID:            DockerServiceID,
		IntegrationID: "docker",
		Name:          "Docker on " + s.Store.Name(),
		Addresses:     []Address{{URL: "http://docker"}},
	}, true
}

// dockerAllowed says whether a call may go to the Docker socket, and the
// path without its API version.
func dockerAllowed(method, path string) (string, bool) {
	if m := dockerVersion.FindString(path); m != "" {
		path = "/" + strings.TrimPrefix(path[len(m):], "/")
	}
	switch method {
	case http.MethodGet, http.MethodHead:
		for _, re := range dockerReads {
			if re.MatchString(path) {
				return path, true
			}
		}
	case http.MethodPost:
		return path, dockerActions.MatchString(path)
	}
	return path, false
}

func (s *Server) dockerRelay(w http.ResponseWriter, r *http.Request) {
	m := memberOf(r)
	rawPath := strings.TrimPrefix(r.URL.EscapedPath(), "/proxy/"+DockerServiceID)
	path, err := url.PathUnescape(rawPath)
	if err != nil || path == "" {
		path = "/"
	}
	clean, ok := dockerAllowed(r.Method, path)
	if !ok {
		fail(w, http.StatusForbidden, "The Labrador server only passes on safe Docker calls: listing containers, their logs and stats, and starting, stopping and restarting them.")
		return
	}
	if m.Role == RoleViewer && r.Method == http.MethodPost {
		fail(w, http.StatusForbidden, "You can look but not change things on this Labrador server. Ask an admin for more access.")
		return
	}
	q := r.URL.Query()
	if strings.HasSuffix(clean, "/logs") {
		q.Del("follow") // a snapshot, never an endless stream
	}
	if strings.HasSuffix(clean, "/stats") {
		q.Set("stream", "false")
	}
	if strings.HasSuffix(clean, "/stop") || strings.HasSuffix(clean, "/restart") {
		// Only the grace period; signal names stay the default.
		for k := range q {
			if k != "t" {
				q.Del(k)
			}
		}
	}
	rp := &httputil.ReverseProxy{
		Transport:     s.dockerTransport(),
		FlushInterval: -1,
		Rewrite: func(pr *httputil.ProxyRequest) {
			out := pr.Out
			out.URL.Scheme, out.URL.Host, out.Host = "http", "docker", "docker"
			out.URL.Path, out.URL.RawPath = path, ""
			out.URL.RawQuery = q.Encode()
			out.Body, out.ContentLength = http.NoBody, 0
			out.Header = http.Header{"Accept": out.Header["Accept"]}
		},
		ErrorHandler: func(w http.ResponseWriter, _ *http.Request, err error) {
			fail(w, http.StatusBadGateway, "The Labrador server can't reach Docker: "+err.Error())
		},
	}
	rp.ServeHTTP(w, r)
}

func (s *Server) dockerTransport() http.RoundTripper {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.docker == nil {
		sock := s.DockerSocket
		s.docker = &http.Transport{
			DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
				return (&net.Dialer{Timeout: 5 * time.Second}).DialContext(ctx, "unix", sock)
			},
			MaxIdleConnsPerHost:   4,
			IdleConnTimeout:       90 * time.Second,
			ResponseHeaderTimeout: 2 * time.Minute,
		}
	}
	return s.docker
}
