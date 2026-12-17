package server

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type bearer struct {
	token string
	next  http.RoundTripper
}

func (b bearer) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	r.Header.Set("Authorization", "Bearer "+b.token)
	return b.next.RoundTrip(r)
}

func (l *lab) agent(token string) *mcp.ClientSession {
	l.t.Helper()
	c := mcp.NewClient(&mcp.Implementation{Name: "test-agent", Version: "1"}, nil)
	cs, err := c.Connect(context.Background(), &mcp.StreamableClientTransport{
		Endpoint:   l.srv.URL + "/mcp",
		HTTPClient: &http.Client{Transport: bearer{token, http.DefaultTransport}},
	}, nil)
	if err != nil {
		l.t.Fatalf("connect: %v", err)
	}
	l.t.Cleanup(func() { cs.Close() })
	return cs
}

func call(t *testing.T, cs *mcp.ClientSession, tool string, args map[string]any) (mcpOut, bool) {
	t.Helper()
	res, err := cs.CallTool(context.Background(), &mcp.CallToolParams{Name: tool, Arguments: args})
	if err != nil {
		t.Fatalf("%s: %v", tool, err)
	}
	var out mcpOut
	b, _ := json.Marshal(res.StructuredContent)
	if res.StructuredContent == nil && len(res.Content) == 1 {
		if tc, ok := res.Content[0].(*mcp.TextContent); ok {
			b = []byte(tc.Text)
		}
	}
	_ = json.Unmarshal(b, &out)
	if res.IsError && out.Status == 0 {
		t.Logf("%s error: %v", tool, res.Content)
	}
	return out, res.IsError
}

func TestMCPNeedsAToken(t *testing.T) {
	l := newLab(t)
	l.admin()
	req, _ := http.NewRequest("POST", l.srv.URL+"/mcp", strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"tools/list"}`))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer nope")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 401 || !strings.Contains(resp.Header.Get("WWW-Authenticate"), "Bearer") {
		t.Fatalf("no token: %d %v", resp.StatusCode, resp.Header)
	}
}

func TestMCPAgentControlsTheLab(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	l.share(admin)
	cs := l.agent(admin)

	tools, err := cs.ListTools(context.Background(), nil)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, tl := range tools.Tools {
		names = append(names, tl.Name)
	}
	if got := strings.Join(names, ","); !strings.Contains(got, "call_service") || !strings.Contains(got, "labrador_api") || !strings.Contains(got, "list_services") || !strings.Contains(got, "wake_device") {
		t.Fatalf("tools: %s", got)
	}

	out, isErr := call(t, cs, "list_services", nil)
	if isErr || out.Status != 200 || !strings.Contains(mustJSON(out.Body), `"Sonarr"`) || strings.Contains(mustJSON(out.Body), "k3y") {
		t.Fatalf("list_services: %+v", out)
	}

	// The server adds Sonarr's key; the agent never sees it.
	out, isErr = call(t, cs, "call_service", map[string]any{"service": "s1", "path": "/api/v3/system/status"})
	if isErr || out.Status != 200 || mustJSON(out.Body) != `{"version":"4.0"}` {
		t.Fatalf("call_service: %+v", out)
	}
	if l.lastSeen.Header.Get("Authorization") != "" || l.lastSeen.Header.Get(TokenHeader) != "" {
		t.Fatal("agent token forwarded to the app")
	}

	// Query, method and body reach the app; base path and key are kept.
	out, _ = call(t, cs, "call_service", map[string]any{"service": "n1", "method": "post", "path": "/api", "query": map[string]string{"mode": "pause"}, "body": map[string]any{"a": 1}})
	if s, _ := out.Body.(string); !strings.HasPrefix(s, "POST /sab/api?") || !strings.Contains(s, "mode=pause") || !strings.Contains(s, "apikey=sabkey") || l.body != `{"a":1}` {
		t.Fatalf("call_service post: %+v body %q", out, l.body)
	}

	// Server management goes through the same admin checks.
	out, isErr = call(t, cs, "labrador_api", map[string]any{"method": "POST", "path": "/api/invites", "body": map[string]any{"role": "viewer", "uses": 1}})
	if isErr || out.Status != 200 || !strings.Contains(mustJSON(out.Body), `"code"`) {
		t.Fatalf("create invite: %+v", out)
	}
	if _, isErr = call(t, cs, "labrador_api", map[string]any{"path": "/api/join"}); !isErr {
		t.Fatal("agent reached /api/join")
	}
	if _, isErr = call(t, cs, "labrador_api", map[string]any{"path": "/proxy/s1/x"}); !isErr {
		t.Fatal("labrador_api reached a service")
	}
}

func TestMCPAgentKeepsItsRole(t *testing.T) {
	l := newLab(t)
	admin := l.admin()
	l.share(admin)
	viewer := l.joinAs(l.invite(admin, "viewer"), "Read-only agent")
	cs := l.agent(viewer)

	if out, isErr := call(t, cs, "call_service", map[string]any{"service": "s1", "path": "/api/v3/queue"}); isErr || out.Status != 200 {
		t.Fatalf("viewer read: %+v", out)
	}
	if out, isErr := call(t, cs, "call_service", map[string]any{"service": "s1", "method": "POST", "path": "/api/v3/command", "body": map[string]string{"name": "RssSync"}}); !isErr || out.Status != 403 {
		t.Fatalf("viewer wrote: %+v", out)
	}
	if out, isErr := call(t, cs, "labrador_api", map[string]any{"path": "/api/members"}); !isErr || out.Status != 403 {
		t.Fatalf("viewer listed members: %+v", out)
	}
	if out, isErr := call(t, cs, "wake_device", map[string]any{"mac": "00:11:22:33:44:55"}); !isErr || out.Status != 403 {
		t.Fatalf("viewer woke a device: %+v", out)
	}
}

func mustJSON(v any) string {
	b, _ := json.Marshal(v)
	return string(b)
}
