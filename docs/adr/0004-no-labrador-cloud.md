# ADR 0004: No Labrador cloud

Status: Proposed · 2026-12-15

## Context
The app holds API keys and admin access to a user's whole home network. Users in this space distrust third-party clouds.

## Decision
Labrador runs no servers that see user data. Config lives on devices (SQLite + OS keychain). Cross-device sync and push notifications go through the optional self-hosted `labrador-agent`, end-to-end encrypted. The only third-party services involved are the user's chosen control server (Tailscale or Headscale) and, for push, APNs/FCM carrying only opaque wake-ups.

## Consequences
- No accounts, no backend to run or secure.
- Sync and push require the agent; without it, devices are configured independently (with QR/encrypted-file hand-off).
