#!/bin/bash
# Runs one load profile from inside the Docker public network, so requests do
# not cross Docker Desktop's host port forwarding, and samples container
# resources while it runs.
#
# usage: calibration/run.sh <name> <profile>
#   profile: comma-separated "rps:seconds" stages, e.g. "100:30,600:90,100:60"
# output:  work/<name>.report.json, .samples.json, .stats.csv, .progress.log
set -euo pipefail
name="$1"; profile="$2"
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
work="$here/../work"
mkdir -p "$work"
cp "$here/loadgen.mjs" "$work/loadgen.mjs"
stats="$here/../scripts/stats.sh"

gateway="$(docker compose -f "$root/compose.yaml" ps -q api-gateway)"
image="$(docker inspect --format '{{.Config.Image}}' "$gateway")"

"$stats" "$work/$name.stats.csv" &
stats_pid=$!
trap 'kill -TERM $stats_pid 2>/dev/null || true' EXIT

# The Gateway image already contains Node.js; no extra image is pulled.
docker run --rm --name "throttle-loadgen-$name" --network metadataba_public_zone \
  --ulimit nofile=65536:65536 -v "$work":/w -w /w \
  -e GATEWAY=http://api-gateway:6767 -e STREAMING=http://streaming-service:8082 \
  --entrypoint node "$image" loadgen.mjs tokens.json "$name" "$profile" \
  > /dev/null 2> "$work/$name.progress.log"

curl -s "http://localhost:${API_GATEWAY_HOST_PORT:-6767}/health" > "$work/$name.gateway-health.json" || true
node "$here/summarize.mjs" "$work/$name"
