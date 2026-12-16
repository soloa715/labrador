package server

import (
	_ "embed"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
)

// integrations.json is generated from the app's catalogue by
// app/test/tools/server_catalog_test.dart, which fails when it is stale.
//
//go:embed integrations.json
var catalogJSON []byte

// Integration is what the server knows about an app: enough to sign in to
// it from a plain key, and to tell a person (or an agent) where the key is.
type Integration struct {
	ID            string `json:"id"`
	Name          string `json:"name"`
	Category      string `json:"category"`
	Ports         []int  `json:"ports"`
	HTTPS         bool   `json:"https"`
	HealthPath    string `json:"healthPath"`
	Auth          string `json:"auth"`
	SecretLabel   string `json:"secretLabel,omitempty"`
	UsernameLabel string `json:"usernameLabel,omitempty"`
	LoginPath     string `json:"loginPath,omitempty"`
	AuthHeader    string `json:"authHeader,omitempty"`
	AuthPrefix    string `json:"authPrefix,omitempty"`
	AuthQuery     string `json:"authQuery,omitempty"`
	Where         string `json:"where,omitempty"`
	NativeScreens bool   `json:"nativeScreens"`
}

var catalog = func() map[string]Integration {
	var list []Integration
	if err := json.Unmarshal(catalogJSON, &list); err != nil {
		panic(err)
	}
	m := map[string]Integration{}
	for _, i := range list {
		m[i.ID] = i
	}
	return m
}()

// Catalog lists every integration, in the app's order.
func Catalog() []Integration {
	var list []Integration
	_ = json.Unmarshal(catalogJSON, &list)
	return list
}

// derive turns a plain key (and user name) into how the app expects it,
// mirroring the app's authHeaders and serverCredentials.
func derive(integration, key, username string) (*Credentials, error) {
	in, ok := catalog[integration]
	if !ok {
		// A web app or one the server doesn't know: send it as X-Api-Key,
		// the most common scheme, rather than drop it.
		return &Credentials{Headers: map[string]string{"X-Api-Key": key}}, nil
	}
	switch in.Auth {
	case "none":
		return nil, nil
	case "apiKeyHeader":
		return &Credentials{Headers: map[string]string{"X-Api-Key": key}}, nil
	case "bearer":
		return &Credentials{Headers: map[string]string{"Authorization": "Bearer " + key}}, nil
	case "mediaBrowser":
		return &Credentials{Headers: map[string]string{"Authorization": `MediaBrowser Client="Labrador", Device="Labrador", DeviceId="labrador", Version="0.2.0", Token="` + key + `"`}}, nil
	case "apiKeyQuery":
		name := in.AuthQuery
		if name == "" {
			name = "apikey"
		}
		return &Credentials{Query: map[string]string{name: key}}, nil
	case "header":
		return &Credentials{Headers: map[string]string{in.AuthHeader: in.AuthPrefix + key}}, nil
	case "login":
		if username == "" {
			return nil, fmt.Errorf("%s signs in with a user name and password: give username too", in.Name)
		}
		return &Credentials{Login: &Login{Path: in.LoginPath, Fields: map[string]string{"username": username, "password": key}}}, nil
	case "jsonLogin":
		return &Credentials{Login: &Login{Path: in.LoginPath, Fields: map[string]string{"password": key}, JSON: true}}, nil
	case "basic":
		if in.UsernameLabel != "" && username == "" {
			return nil, fmt.Errorf("%s signs in with a user name and password: give username too", in.Name)
		}
		return &Credentials{Headers: map[string]string{"Authorization": "Basic " + base64.StdEncoding.EncodeToString([]byte(username+":"+key))}}, nil
	case "subsonic":
		if username == "" {
			return nil, fmt.Errorf("%s signs in with a user name and password: give username too", in.Name)
		}
		return &Credentials{Query: map[string]string{
			"u": username, "p": "enc:" + hex.EncodeToString([]byte(key)),
			"v": "1.16.1", "c": "Labrador", "f": "json",
		}}, nil
	case "plexToken":
		return &Credentials{Headers: map[string]string{"X-Plex-Token": key}}, nil
	case "proxmoxToken":
		if username == "" {
			return nil, fmt.Errorf("%s needs the token ID (user@realm!name) as username", in.Name)
		}
		return &Credentials{Headers: map[string]string{"Authorization": "PVEAPIToken=" + username + "=" + key}}, nil
	}
	return nil, fmt.Errorf("%s: unknown sign-in scheme %q", in.Name, in.Auth)
}
