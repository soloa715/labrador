# ADR 0005: Labrador server holds shared keys and relays requests

Status: Accepted · 2026-12-16

## Context
Kareem asked for a server-side Labrador that an admin configures once, so that anyone who joins from the app gets every service set up. The plan already had an optional self-hosted agent for phase 3 (push, sync). The question was whether members' devices should receive the API keys or only reach services through the server.

## Decision
Kareem chose that the server keeps the keys. `labrador-server` (Go, in `core/`) stores the shared services and their credentials, and relays members' requests at `/proxy/<service>/…`, adding the credential. Members authenticate with a per-device token from a single-use invite code. Roles: admin, member, view-only (reads only). The admin's app computes each service's credentials (header, query parameter or sign-in form) from the integration catalogue, so the server has no per-app code.

## Consequences
- Removing a member or making them view-only takes effect immediately; no key ever needs rotating because a phone was lost.
- Members don't need Tailscale if the server is published at an HTTPS address.
- The server is a high-value target: one file holds every shared key. It must run on trusted hardware and be backed up as a secret.
- Web UIs (L0) still connect directly to services; relaying arbitrary web UIs under a path prefix breaks most of them.
- This is the first piece of the phase 3 agent; push and sync can build on the same server and device tokens.
- ADR 0004 still holds: there is no Labrador cloud. The server is the user's own.
