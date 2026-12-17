package server

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

// The MCP endpoint lets an AI agent (Claude, or any MCP client) run the
// homelab through this server. An agent signs in like any device: it joins
// with an invite code and sends the token it gets back, as
// "Authorization: Bearer <token>" or X-Labrador-Token. Every tool goes
// through the same handlers and role checks as the app, so an agent can do
// exactly what its member role allows and no more, and API keys never
// leave the server.

const (
	mcpPath = "/mcp"
	// mcpMaxBody caps what one tool call returns to the agent.
	mcpMaxBody = 256 << 10
	// mcpTimeout bounds one call into the server or a relayed app.
	mcpTimeout = 90 * time.Second
)

const mcpInstructions = `This is a Labrador server: it holds the API keys of the self-hosted apps in a homelab (Sonarr, Radarr, Jellyfin, Home Assistant, qBittorrent, Pi-hole, Docker and more) and relays requests to them.

Start with list_services to see the apps and their ids, then call_service to use an app's own HTTP API (for example GET /api/v3/series on Sonarr). Credentials are added by the server, so never send API keys. labrador_api manages the server itself (members, invites, notifications, shared services). wake_device sends Wake-on-LAN from the home network.

What you can change depends on this token's role: viewers can only read, members can use apps, admins can also manage the server. Ask the person before anything destructive, such as deleting media, removing a member or stopping a container.`

// labradorAPIHelp lists the server endpoints labrador_api can reach.
const labradorAPIHelp = `Endpoints (role needed in brackets):
GET /api/info, GET /api/me, GET /api/integrations, GET /api/services [viewer]
PUT /api/services {services, credentials} replaces the shared services [admin]
GET /api/members; PATCH /api/members/{id} {role}; DELETE /api/members/{id} [admin]
GET /api/invites; POST /api/invites {role, uses, hours, note}; DELETE /api/invites/{id} [admin]
GET /api/events?after=N recent notifications [viewer]
GET /api/notifiers; PUT /api/notifiers; POST /api/notify/test [admin / viewer]
POST /api/wake {mac, broadcast, port} [member]
DELETE /api/me makes this token leave the server.`

func (s *Server) mcpHandler() http.Handler {
	srv := mcp.NewServer(&mcp.Implementation{
		Name:    "labrador",
		Title:   "Labrador homelab",
		Version: Version,
	}, &mcp.ServerOptions{Instructions: mcpInstructions})

	yes, no := true, false
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "list_services",
		Description: "Lists the homelab apps this server shares: id, integration (sonarr, jellyfin, homeassistant, docker…), name and addresses. Use the id with call_service.",
		Annotations: &mcp.ToolAnnotations{Title: "List services", ReadOnlyHint: true, IdempotentHint: true, OpenWorldHint: &no},
	}, s.mcpListServices)
	mcp.AddTool(srv, &mcp.Tool{
		Name: "call_service",
		Description: "Sends an HTTP request to one app's own API through the server, which adds the app's credentials. " +
			"path is the app's API path, e.g. /api/v3/series (Sonarr), /Items (Jellyfin), /api/states (Home Assistant), /api/v2/torrents/info (qBittorrent), /containers/json (Docker). " +
			"Returns the status and the body (JSON or text, cut at 256 KB).",
		Annotations: &mcp.ToolAnnotations{Title: "Call an app's API", DestructiveHint: &yes, OpenWorldHint: &yes},
	}, s.mcpCallService)
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "labrador_api",
		Description: "Calls the Labrador server's own API to manage the server itself.\n" + labradorAPIHelp,
		Annotations: &mcp.ToolAnnotations{Title: "Manage the Labrador server", DestructiveHint: &yes, OpenWorldHint: &no},
	}, s.mcpLabradorAPI)
	mcp.AddTool(srv, &mcp.Tool{
		Name:        "wake_device",
		Description: "Sends a Wake-on-LAN packet from the server's network to wake a sleeping computer.",
		Annotations: &mcp.ToolAnnotations{Title: "Wake a device", DestructiveHint: &no, IdempotentHint: true, OpenWorldHint: &yes},
	}, s.mcpWake)

	h := mcp.NewStreamableHTTPHandler(func(*http.Request) *mcp.Server { return srv }, &mcp.StreamableHTTPOptions{
		Stateless:    true,
		JSONResponse: true,
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, ok := s.Store.Authenticate(mcpToken(r.Header)); !ok {
			w.Header().Set("WWW-Authenticate", `Bearer realm="labrador"`)
			fail(w, http.StatusUnauthorized, "Send a Labrador member token as \"Authorization: Bearer <token>\". Get one by joining with an invite code (POST /api/join).")
			return
		}
		h.ServeHTTP(w, r)
	})
}

// mcpToken reads a member token from the bearer header or Labrador's own.
func mcpToken(h http.Header) string {
	if t := h.Get(TokenHeader); t != "" {
		return t
	}
	a := h.Get("Authorization")
	if len(a) > 7 && strings.EqualFold(a[:7], "bearer ") {
		return strings.TrimSpace(a[7:])
	}
	return ""
}

type mcpCallIn struct {
	Service string            `json:"service" jsonschema:"the service id from list_services"`
	Method  string            `json:"method,omitempty" jsonschema:"HTTP method, default GET"`
	Path    string            `json:"path" jsonschema:"the app's API path, starting with /"`
	Query   map[string]string `json:"query,omitempty" jsonschema:"query parameters"`
	Body    any               `json:"body,omitempty" jsonschema:"JSON body, or a string sent as is"`
	Headers map[string]string `json:"headers,omitempty" jsonschema:"extra request headers, e.g. Content-Type for a form body"`
}

type mcpAPIIn struct {
	Method string `json:"method,omitempty" jsonschema:"HTTP method, default GET"`
	Path   string `json:"path" jsonschema:"a server path starting with /api/"`
	Body   any    `json:"body,omitempty" jsonschema:"JSON body"`
}

type mcpWakeIn struct {
	MAC       string `json:"mac" jsonschema:"MAC address like 00:11:22:33:44:55"`
	Broadcast string `json:"broadcast,omitempty" jsonschema:"IPv4 broadcast address, default 255.255.255.255"`
	Port      int    `json:"port,omitempty" jsonschema:"UDP port, default 9"`
}

// mcpOut is what a call returned.
type mcpOut struct {
	Status   int    `json:"status"`
	Body     any    `json:"body,omitempty"`
	Encoding string `json:"encoding,omitempty"`
	Cut      bool   `json:"truncated,omitempty"`
}

func (s *Server) mcpListServices(ctx context.Context, req *mcp.CallToolRequest, _ struct{}) (*mcp.CallToolResult, mcpOut, error) {
	return s.mcpDo(ctx, req, http.MethodGet, "/api/services", nil, nil)
}

func (s *Server) mcpCallService(ctx context.Context, req *mcp.CallToolRequest, in mcpCallIn) (*mcp.CallToolResult, mcpOut, error) {
	if in.Service == "" || strings.ContainsAny(in.Service, "/?#") {
		return nil, mcpOut{}, fmt.Errorf("service must be an id from list_services")
	}
	if !strings.HasPrefix(in.Path, "/") {
		in.Path = "/" + in.Path
	}
	p := "/proxy/" + url.PathEscape(in.Service) + in.Path
	if len(in.Query) > 0 {
		q := url.Values{}
		for k, v := range in.Query {
			q.Set(k, v)
		}
		sep := "?"
		if strings.Contains(p, "?") {
			sep = "&"
		}
		p += sep + q.Encode()
	}
	return s.mcpDo(ctx, req, in.Method, p, in.Body, in.Headers)
}

func (s *Server) mcpLabradorAPI(ctx context.Context, req *mcp.CallToolRequest, in mcpAPIIn) (*mcp.CallToolResult, mcpOut, error) {
	u, err := url.Parse(in.Path)
	if err != nil || !strings.HasPrefix(u.Path, "/api/") || strings.Contains(u.Path, "..") {
		return nil, mcpOut{}, fmt.Errorf("path must start with /api/; use call_service for an app")
	}
	switch u.Path {
	case "/api/setup", "/api/join":
		return nil, mcpOut{}, fmt.Errorf("%s is for signing a device in, not for agents", u.Path)
	}
	return s.mcpDo(ctx, req, in.Method, in.Path, in.Body, nil)
}

func (s *Server) mcpWake(ctx context.Context, req *mcp.CallToolRequest, in mcpWakeIn) (*mcp.CallToolResult, mcpOut, error) {
	return s.mcpDo(ctx, req, http.MethodPost, "/api/wake", wakeRequest(in), nil)
}

// mcpDo runs one request through the server's own handlers as the member
// whose token came with the tool call, so role checks stay in one place.
func (s *Server) mcpDo(ctx context.Context, req *mcp.CallToolRequest, method, target string, body any, headers map[string]string) (*mcp.CallToolResult, mcpOut, error) {
	var tok string
	if req != nil && req.Extra != nil {
		tok = mcpToken(req.Extra.Header)
	}
	if _, ok := s.Store.Authenticate(tok); !ok {
		return nil, mcpOut{}, fmt.Errorf("this token was removed from the Labrador server")
	}
	if method == "" {
		method = http.MethodGet
	}
	method = strings.ToUpper(method)
	var rd io.Reader
	ctype := ""
	switch b := body.(type) {
	case nil:
	case string:
		rd = strings.NewReader(b)
		ctype = "text/plain; charset=utf-8"
	default:
		j, err := json.Marshal(b)
		if err != nil {
			return nil, mcpOut{}, err
		}
		rd = bytes.NewReader(j)
		ctype = "application/json"
	}
	ctx, cancel := context.WithTimeout(ctx, mcpTimeout)
	defer cancel()
	r, err := http.NewRequestWithContext(ctx, method, "http://labrador.internal"+target, rd)
	if err != nil {
		return nil, mcpOut{}, err
	}
	r.RemoteAddr = "127.0.0.1:0"
	r.Header.Set("Accept", "application/json, */*")
	if ctype != "" {
		r.Header.Set("Content-Type", ctype)
	}
	for k, v := range headers {
		if strings.EqualFold(k, TokenHeader) || strings.EqualFold(k, "Host") {
			continue
		}
		r.Header.Set(k, v)
	}
	r.Header.Set(TokenHeader, tok)
	rec := newCapture()
	s.mux.ServeHTTP(rec, r)

	if rec.status == 0 {
		rec.status = http.StatusOK
	}
	out := mcpOut{Status: rec.status, Cut: rec.cut}
	raw := rec.buf.Bytes()
	switch {
	case len(raw) == 0:
	case !rec.cut && json.Valid(raw):
		out.Body = json.RawMessage(raw)
	case utf8.Valid(raw):
		out.Body = string(raw)
	default:
		out.Body = base64.StdEncoding.EncodeToString(raw)
		out.Encoding = "base64"
	}
	if rec.status >= 400 {
		// The SDK leaves an error result's content to us.
		b, _ := json.Marshal(out)
		return &mcp.CallToolResult{IsError: true, Content: []mcp.Content{&mcp.TextContent{Text: string(b)}}}, out, nil
	}
	return nil, out, nil
}

// capture is a ResponseWriter that keeps the first mcpMaxBody bytes.
type capture struct {
	hdr    http.Header
	status int
	buf    bytes.Buffer
	cut    bool
}

func newCapture() *capture { return &capture{hdr: http.Header{}} }

func (c *capture) Header() http.Header { return c.hdr }

func (c *capture) WriteHeader(code int) {
	if c.status == 0 {
		c.status = code
	}
}

func (c *capture) Write(p []byte) (int, error) {
	if c.status == 0 {
		c.status = http.StatusOK
	}
	if room := mcpMaxBody - c.buf.Len(); room < len(p) {
		c.buf.Write(p[:max(room, 0)])
		c.cut = true
		return len(p), nil
	}
	return c.buf.Write(p)
}

func (c *capture) Flush() {}
