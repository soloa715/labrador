package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/soloa715/labrador/core/hostnet"
	"github.com/soloa715/labrador/core/tailnet"
)

// Dispatch runs one JSON call. It is the whole surface the app sees, used
// by the C ABI (core/ffi) and by tests.
//
// Methods:
//
//	version                                  -> {"version"}
//	start                                    -> ProxyInfo
//	stop                                     -> {}
//	status                                   -> Status
//	tailnet.up   {controlURL,authKey,hostname,stateDir,stateKey,ephemeral} -> {}
//	tailnet.down {logout}                    -> {}
//	wireguard.up {config}                    -> {}
//	wireguard.down                           -> {}
//	forward      {target, headers}           -> ForwardInfo
//	probe        {url}                       -> ProbeResult
//	scan         {targets,timeoutMs}         -> {"open":[host:port…]}
//	route        {address}                   -> {"route"}
//	logs                                     -> {"lines":[…]}
//	hostnet.set  [{name,index,addresses}]    -> {"applied":bool}
func Dispatch(e *Engine, method string, args []byte) []byte {
	res, err := dispatch(e, method, args)
	var env map[string]any
	if err != nil {
		env = map[string]any{"ok": false, "error": err.Error()}
	} else {
		env = map[string]any{"ok": true, "result": res}
	}
	b, err := json.Marshal(env)
	if err != nil {
		b, _ = json.Marshal(map[string]any{"ok": false, "error": "encode: " + err.Error()})
	}
	return b
}

type empty struct{}

func dispatch(e *Engine, method string, args []byte) (any, error) {
	if len(args) == 0 {
		args = []byte("{}")
	}
	switch method {
	case "version":
		return map[string]string{"version": Version}, nil
	case "start":
		return e.Start()
	case "stop":
		return empty{}, e.Stop()
	case "status":
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		return e.Status(ctx), nil
	case "tailnet.up":
		var a struct {
			ControlURL string `json:"controlURL"`
			AuthKey    string `json:"authKey"`
			Hostname   string `json:"hostname"`
			StateDir   string `json:"stateDir"`
			StateKey   []byte `json:"stateKey"` // base64 in JSON
			Ephemeral  bool   `json:"ephemeral"`
		}
		if err := json.Unmarshal(args, &a); err != nil {
			return nil, err
		}
		return empty{}, e.TailnetUp(tailnet.Config{ControlURL: a.ControlURL, AuthKey: a.AuthKey, Hostname: a.Hostname, StateDir: a.StateDir, StateKey: a.StateKey, Ephemeral: a.Ephemeral})
	case "tailnet.down":
		var a struct {
			Logout bool `json:"logout"`
		}
		if err := json.Unmarshal(args, &a); err != nil {
			return nil, err
		}
		return empty{}, e.TailnetDown(a.Logout)
	case "wireguard.up":
		var a struct {
			Config string `json:"config"`
		}
		if err := json.Unmarshal(args, &a); err != nil {
			return nil, err
		}
		return empty{}, e.WireGuardUp(a.Config)
	case "wireguard.down":
		return empty{}, e.WireGuardDown()
	case "forward":
		var a struct {
			Target  string            `json:"target"`
			Headers map[string]string `json:"headers"`
		}
		if err := json.Unmarshal(args, &a); err != nil {
			return nil, err
		}
		return e.Forward(a.Target, a.Headers)
	case "probe":
		var a struct {
			URL string `json:"url"`
		}
		if err := json.Unmarshal(args, &a); err != nil {
			return nil, err
		}
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		return e.Probe(ctx, a.URL), nil
	case "scan":
		var a struct {
			Targets   []string `json:"targets"`
			TimeoutMs int      `json:"timeoutMs"`
		}
		if err := json.Unmarshal(args, &a); err != nil {
			return nil, err
		}
		t := time.Duration(a.TimeoutMs) * time.Millisecond
		if t <= 0 {
			t = 1500 * time.Millisecond
		}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
		defer cancel()
		return map[string]any{"open": e.Scan(ctx, a.Targets, t)}, nil
	case "route":
		var a struct {
			Address string `json:"address"`
		}
		if err := json.Unmarshal(args, &a); err != nil {
			return nil, err
		}
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		return map[string]string{"route": e.router.Route(ctx, a.Address)}, nil
	case "logs":
		return map[string]any{"lines": e.Logs()}, nil
	case "hostnet.set":
		if err := hostnet.Set(args); err != nil {
			return nil, err
		}
		return map[string]bool{"applied": hostnet.Applies()}, nil
	}
	return nil, fmt.Errorf("unknown method %q", method)
}
