#!/usr/bin/env bash
# Runs the app's end-to-end connectivity test on Linux against a fake lab.
# Needs Go, Flutter and (headless) xvfb-run.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
env_file="$(mktemp)"
(cd "$root/core" && go build -tags ts_omit_logtail -o "$env_file.bin" ./cmd/labrador-fakelab)
"$env_file.bin" -env "$env_file" >/dev/null 2>&1 &
lab=$!
trap 'kill $lab 2>/dev/null; rm -f "$env_file" "$env_file.bin"' EXIT
for _ in $(seq 1 120); do [ -s "$env_file" ] && break; sleep 0.5; done
# shellcheck disable=SC1090
source "$env_file"
wg_b64="$(printf '%b' "$WG_CONFIG" | base64 -w0)"
cd "$root/app"
run=(flutter test integration_test -d linux --dart-define=CONTROL_URL="$CONTROL_URL" --dart-define=WG_CONFIG_B64="$wg_b64")
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null; then
  xvfb-run -a -s "-screen 0 1280x860x24" "${run[@]}"
else
  "${run[@]}"
fi
