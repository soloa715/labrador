#!/usr/bin/env bash
# Stops the contract lab and deletes its data.
set -euo pipefail
cd "$(dirname "$0")"
[ -f labrador-server.pid ] && kill "$(cat labrador-server.pid)" 2>/dev/null || true
docker compose down -v --remove-orphans
rm -rf media ha lab.json server-data labrador-server labrador-server.pid labrador-server.log
