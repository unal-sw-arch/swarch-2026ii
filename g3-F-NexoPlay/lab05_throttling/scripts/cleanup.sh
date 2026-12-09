#!/bin/bash
# Removes only the synthetic data created by prepare.sh (tagged LOADTEST).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
reco="$(docker compose -f "$here/../../compose.yaml" ps -q recommendation-service)"
docker cp "$here/cleanup.mjs" "$reco:/tmp/cleanup.mjs"
docker exec -w /app "$reco" node /tmp/cleanup.mjs
docker exec "$reco" rm -f /tmp/cleanup.mjs
