# labrador-core

Labrador's in-app network: an embedded Tailscale node (`tsnet`), a userspace WireGuard tunnel, a router that picks between them and the device's own network, and a token-guarded loopback proxy for the app and its web views. See [`docs/spikes/phase0.md`](../docs/spikes/phase0.md).

```
router/      picks a transport per destination
proxy/       loopback HTTP/CONNECT/SOCKS5 proxy and web-tab forwarders
tailnet/     tsnet node (Tailscale or Headscale)
wg/          wg-quick config parser and wireguard-go tunnel
hostnet/     Android interface list fed from Dart
engine/      ties it together; Dispatch is the JSON API
ffi/         C ABI (c-shared) used by the Flutter app
fakelab/     a pretend homelab for tests
cmd/         labrador-core (CLI), labrador-fakelab
```

Always build with `-tags ts_omit_logtail` so nothing is uploaded to Tailscale's log service.

```sh
go test -race ./...
go run -tags ts_omit_logtail ./cmd/labrador-fakelab          # a lab to test against
go run -tags ts_omit_logtail ./cmd/labrador-core -control-url http://127.0.0.1:PORT -probe http://sonarr:8989
```
