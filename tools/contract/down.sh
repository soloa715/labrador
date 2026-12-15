#!/usr/bin/env bash
# Stops the contract lab and deletes its data.
set -euo pipefail
cd "$(dirname "$0")"
docker compose down -v --remove-orphans
rm -rf media ha lab.json
