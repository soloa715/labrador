#!/usr/bin/env bash
# Checks the labrador-server image the way people run it:
#  1. a brand-new named volume starts and listens (nonroot can write /data),
#  2. the offline recovery commands work through `docker exec`,
#  3. an agent can use /mcp with a token from `labrador-server token`,
#  4. a bind mount owned by root prints the actionable fix and exits.
# Usage: tools/server-image-test.sh [image]   (default: builds core/ as labrador-server:ci)
set -euo pipefail
img=${1:-}
if [ -z "$img" ]; then
  img=labrador-server:ci
  docker build -t "$img" -f core/cmd/labrador-server/Dockerfile core
fi
vol=labrador-ci-$RANDOM
name=labrador-ci-$RANDOM
cleanup() { docker rm -f "$name" >/dev/null 2>&1 || true; docker volume rm -f "$vol" >/dev/null 2>&1 || true; }
trap cleanup EXIT

docker run -d --name "$name" -p 127.0.0.1:18470:8470 -e LABRADOR_DOCKER= -v "$vol:/data" "$img" >/dev/null
for _ in $(seq 1 30); do
  docker logs "$name" 2>&1 | grep -q "listening on" && break
  sleep 1
done
docker logs "$name" 2>&1 | grep -q "listening on" || { docker logs "$name"; echo "FAIL: fresh volume didn't start"; exit 1; }
echo "ok: starts on a fresh named volume"

docker exec "$name" /labrador-server invite -role admin | grep -Eq '[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}' || { echo "FAIL: invite"; exit 1; }
tok=$(docker exec "$name" /labrador-server token -name ci | grep -o 'lbr_[A-Za-z0-9_-]*')
curl -fsS -H "X-Labrador-Token: $tok" http://127.0.0.1:18470/api/me | grep -q '"role":"admin"' || { echo "FAIL: token"; exit 1; }
echo "ok: offline invite and admin token"

curl -fsS http://127.0.0.1:18470/mcp -H "Authorization: Bearer $tok" \
  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"ci","version":"1"}}}' \
  | grep -q '"name":"labrador"' || { echo "FAIL: mcp initialize"; exit 1; }
curl -fsS http://127.0.0.1:18470/mcp -H "Authorization: Bearer $tok" \
  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' -H 'Mcp-Protocol-Version: 2025-06-18' \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  | grep -q '"call_service"' || { echo "FAIL: mcp tools/list"; exit 1; }
echo "ok: MCP endpoint"

dir=$(mktemp -d)
sudo chown 0:0 "$dir" && sudo chmod 755 "$dir"
set +e
out=$(timeout 30 docker run --rm -e LABRADOR_DOCKER= -v "$dir:/data" "$img" 2>&1)
code=$?
set -e
echo "$out" | grep -q "chown" && [ "$code" -ne 0 ] || { echo "$out"; echo "FAIL: no actionable message for an unwritable bind mount (exit $code)"; exit 1; }
echo "ok: unwritable bind mount says how to fix it"
