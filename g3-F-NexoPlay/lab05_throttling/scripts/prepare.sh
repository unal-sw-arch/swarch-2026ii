#!/bin/bash
# Seeds synthetic load-test data and signs one JWT per seeded user.
# Requires the Compose stack running. Writes work/seed.json, work/tokens.json and
# work/tokens.csv (ignored by Git: tokens are valid credentials for the local stack).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
work="$here/../work"
mkdir -p "$work"
compose() { docker compose -f "$root/compose.yaml" "$@"; }

reco="$(compose ps -q recommendation-service)"
gateway="$(compose ps -q api-gateway)"

docker cp "$here/seed.mjs" "$reco:/tmp/seed.mjs"
docker exec -w /app "$reco" node /tmp/seed.mjs > "$work/seed.json"
docker cp "$here/tokens.mjs" "$gateway:/tmp/tokens.mjs"
docker exec -i -w /app "$gateway" node /tmp/tokens.mjs < "$work/seed.json" > "$work/tokens.json"
docker exec "$reco" rm -f /tmp/seed.mjs
docker exec "$gateway" rm -f /tmp/tokens.mjs

# JMeter reads one token per line (CSV Data Set Config).
node -e 'require(process.argv[1]).forEach((t) => console.log(t))' "$work/tokens.json" > "$work/tokens.csv"

node -e '
const s = require(process.argv[1]), t = require(process.argv[2]);
console.log(`seeded ${s.videoIds.length} videos, ${s.userIds.length} users, ${t.length} tokens`);
' "$work/seed.json" "$work/tokens.json"
