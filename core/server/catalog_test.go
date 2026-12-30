package server

import "testing"

func TestPostsThatOnlyRead(t *testing.T) {
	gql := Integration{GraphQLPath: "/graphql"}
	reads := Integration{ReadPath: "/read/"}
	for _, c := range []struct {
		in         Integration
		path, body string
		writes     bool
	}{
		{gql, "/graphql", `{"query":"query Q($q: String) { titles(query: $q) { id } }","variables":{"q":"the mutation"}}`, false},
		{gql, "/graphql", `{"query":"mutation { pause }"}`, true},
		{gql, "/graphql", `{"query":"query { a } mutation M { pause }","operationName":"M"}`, true},
		{gql, "/graphql", `{"query":"{ a }","query":"mutation { pause }"}`, true},
		{gql, "/graphql", `{"query":"mutation { pause }","Query":"{ a }"}`, true},
		{gql, "/graphql", `{"query":"{ a }","\u0071uery":"mutation { pause }"}`, true},
		{gql, "/graphql", `{"query":"{ a }"}{"query":"mutation { pause }"}`, true},
		{gql, "/graphql", `[{"query":"mutation { pause }"}]`, true},
		{gql, "/graphql", ``, true},
		{gql, "/other", `{"query":"{ a }"}`, true},
		{reads, "/read/ListServers", `{}`, false},
		{reads, "/read/../execute/StopStack", `{}`, true},
		{reads, "/execute/StopStack", `{}`, true},
		{Integration{}, "/graphql", `{"query":"{ a }"}`, true},
	} {
		if got := c.in.writes(c.path, []byte(c.body)); got != c.writes {
			t.Errorf("%s %s: writes = %v", c.path, c.body, got)
		}
	}
}

func TestLoginFields(t *testing.T) {
	in := Integration{Auth: "login", LoginUserField: "account", LoginSecretField: "passwd", LoginExtra: map[string]string{"api": "SYNO.API.Auth"}}
	f := in.loginFields("pw", "me")
	if len(f) != 3 || f["account"] != "me" || f["passwd"] != "pw" || f["api"] != "SYNO.API.Auth" {
		t.Fatal(f)
	}
	if f := (Integration{Auth: "jsonLogin"}).loginFields("pw", ""); len(f) != 1 || f["password"] != "pw" {
		t.Fatal(f)
	}
}
