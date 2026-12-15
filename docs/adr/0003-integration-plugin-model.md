# ADR 0003: Integrations as Dart plugins with capability levels

Status: Proposed · 2026-12-15

## Context
"Most if not all" self-hosted apps is a long tail of hundreds of services with different APIs and auth. We need a model that ships breadth early and depth where it matters.

## Decision
- Each service is a Dart package implementing `Integration` (manifest, health, tiles, actions, optional native screens and search providers).
- Capability levels L0 Link → L1 Health → L2 Dashboard → L3 Control → L4 Native. Every reachable HTTP service gets L0 (web UI tab over the tailnet) for free.
- API clients are generated from OpenAPI where published; handwritten otherwise.
- Generic integrations (HTTP JSON tile, Prometheus tile, config import from Homepage/Homarr/Dashy) cover services without a plugin.
- Each plugin ships contract fixtures recorded against a real container.

- **Declarative integrations**: a JSON/YAML definition (endpoints, auth, tile fields, simple actions) loaded at runtime as data, never code. A public `labrador-integrations` catalogue with a signed index lets the community add apps between releases.

## Consequences
- Community contributions have a clear, small surface: a definition file for most apps, a Dart plugin for deep native screens.
- Code plugins are compiled in (no runtime code loading), which keeps App Store review simple; declarative definitions are data and update without an app release.
- Priorities follow survey data on what self-hosters run (see PLAN section 4), refreshed yearly.
