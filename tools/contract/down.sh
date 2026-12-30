#!/usr/bin/env bash
# Stops the contract lab and deletes its data.
set -euo pipefail
cd "$(dirname "$0")"
[ -f labrador-server.pid ] && kill "$(cat labrador-server.pid)" 2>/dev/null || true
docker compose down -v --remove-orphans
docker rm -f labrador-lab-one >/dev/null 2>&1 || true
docker compose -f compose.servers.yaml --profile agent down -v --remove-orphans
rm -rf media ha lab.json server-data labrador-server labrador-server.pid labrador-server.log
