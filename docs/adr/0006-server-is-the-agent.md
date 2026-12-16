# 6. The Labrador server takes the agent's role

Date: 2026-12-16. Status: accepted.

## Context

The plan (section 3.5) foresaw an optional `labrador-agent` container for Phase 3: push notifications, scheduled checks, Docker without exposing the socket, Wake-on-LAN from inside the LAN, and the encrypted sync store. Since then the Labrador server (ADR 0005) shipped: it runs 24/7 at home, holds every shared service's credentials, reaches them, already sends Wake-on-LAN, and every household member's app already talks to it.

## Decision

Build the agent's features into the Labrador server instead of a second program: a watcher and events feed, UnifiedPush and ntfy/Gotify/webhook delivery, a Docker relay with an allowlist, and an opaque store for end-to-end encrypted sync blobs.

## Consequences

- One container to install, update and back up; members get notifications without any extra setup.
- Notifications cover shared services only. A person without a Labrador server gets none (the app can't watch while a phone sleeps).
- The server's state grows (push endpoints, notifier targets); sync blobs live in separate files so the state file stays small.
- If a feature ever needs to run somewhere the server can't (another site), a thin agent can still be added later speaking the same API.
