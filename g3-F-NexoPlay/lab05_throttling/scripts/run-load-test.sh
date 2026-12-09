#!/bin/bash
# Runs the JMeter plan once against the deployment currently serving the
# Gateway, and stores the raw evidence of that run in its own directory:
#   performance_lab05_throttling/data/raw/<run_id>/
#     run.json             manifest: phase, users, timing, commits, images, limits, plan hashes
#     results.jtl.gz       raw JMeter samples (CSV, gzip), never edited
#     jmeter.log           JMeter log
#     resources.csv        CPU/memory per container and PostgreSQL connections
#     gateway-before.json  Gateway /health before the run (throttle and WAF counters)
#     gateway-after.json   Gateway /health after the run
#
# usage: scripts/run-load-test.sh <before|after> <users> [ramp_seconds] [steady_seconds] [repeat]
# The phase is a label checked against the running Gateway: "before" requires a
# Gateway without the throttle (main), "after" requires it enabled.
set -euo pipefail
phase="$1"; users="$2"; ramp="${3:-30}"; steady="${4:-120}"; repeat="${5:-1}"
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
raw="$root/performance_lab05_throttling/data/raw"
plan_dir="$root/lab05_throttling/jmeter"
tokens="$root/lab05_throttling/work/tokens.csv"
gateway_url="http://localhost:${API_GATEWAY_HOST_PORT:-6767}"
image="nexoplay-lab05-jmeter:local"

[[ "$phase" == before || "$phase" == after ]] || { echo "phase must be before or after" >&2; exit 2; }
[[ -s "$tokens" ]] || { echo "missing $tokens: run scripts/prepare.sh first" >&2; exit 2; }

health="$(curl -sf "$gateway_url/health")" || { echo "Gateway not reachable at $gateway_url" >&2; exit 2; }
throttle_state="$(node -e '
const h = JSON.parse(process.argv[1]);
console.log(!h.throttle ? "absent" : h.throttle.config.enabled ? "enabled" : "disabled");
' "$health")"
if [[ "$phase" == before && "$throttle_state" == enabled ]]; then
  echo "phase=before but the running Gateway has the throttle enabled" >&2; exit 2
fi
if [[ "$phase" == after && "$throttle_state" != enabled ]]; then
  echo "phase=after but the running Gateway has no enabled throttle ($throttle_state)" >&2; exit 2
fi

run_id="${phase}-${users}-r${repeat}-$(date -u +%Y%m%dT%H%M%SZ)"
dir="$raw/$run_id"
mkdir -p "$dir"
echo "$health" > "$dir/gateway-before.json"

container() { docker ps --filter "label=com.docker.compose.service=$1" --format '{{.ID}}' | head -1; }
gw="$(container api-gateway)"; reco="$(container recommendation-service)"
node -e '
const [phase, users, ramp, steady, repeat, runId, throttle, gwImage, gwCpus, recoImage, recoCpus, featureHead, mainHead, status, plan] = process.argv.slice(1);
const manifest = {
  run_id: runId, phase, condition: phase === "before" ? "sin-throttle" : "throttle",
  users_target: +users, ramp_seconds: +ramp, steady_seconds: +steady, repeat: +repeat,
  pacing_requests_per_minute_per_user: 60,
  created_utc: new Date().toISOString(),
  throttle_state: throttle,
  deployment: {
    api_gateway: { image_id: gwImage, cpus: +gwCpus / 1e9 },
    recommendation_service: { image_id: recoImage, cpus: +recoCpus / 1e9 },
  },
  git: { checkout_head: featureHead, main_head: mainHead, working_tree_status: status.split("\n").filter(Boolean) },
  generator: "nexoplay-lab05-jmeter:local (JMeter 5.6.3), docker --cpus 2 --memory 2g, Docker network metadataba_public_zone, same host as the stack",
  plan_files: JSON.parse(plan),
};
process.stdout.write(JSON.stringify(manifest, null, 2));
' "$phase" "$users" "$ramp" "$steady" "$repeat" "$run_id" "$throttle_state" \
  "$(docker inspect --format '{{.Image}}' "$gw")" "$(docker inspect --format '{{.HostConfig.NanoCpus}}' "$gw")" \
  "$(docker inspect --format '{{.Image}}' "$reco")" "$(docker inspect --format '{{.HostConfig.NanoCpus}}' "$reco")" \
  "$(git -C "$root" rev-parse HEAD)" "$(git -C "$root" rev-parse main)" "$(git -C "$root" status --porcelain=v1)" \
  "$(cd "$plan_dir" && for f in *; do printf '{"file":"%s","sha256":"%s"}\n' "$f" "$(shasum -a 256 "$f" | cut -d' ' -f1)"; done | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(JSON.stringify(s.trim().split("\n").map(JSON.parse))))')" \
  > "$dir/run.json"

"$here/stats.sh" "$dir/resources.csv" &
stats_pid=$!
trap 'kill -TERM $stats_pid 2>/dev/null || true' EXIT

rel="${dir#"$root"/}"
docker run --rm --name "lab05-jmeter-$run_id" --cpus 2 --memory 2g -e HEAP="-Xms512m -Xmx1536m" \
  --network metadataba_public_zone --mount "type=bind,source=$root,target=/work" "$image" \
  -n -t lab05_throttling/jmeter/recommendations.jmx -q lab05_throttling/jmeter/lab05.properties \
  -Jhost=api-gateway -Jport=6767 -Jusers="$users" -Jramp_seconds="$ramp" -Jsteady_seconds="$steady" \
  -Jrequests_per_minute=60 -Jtokens_file=lab05_throttling/work/tokens.csv -Jrun_id="$run_id" \
  -l "$rel/results.jtl" -j "$rel/jmeter.log" > "$dir/jmeter-console.log" 2>&1

curl -sf "$gateway_url/health" > "$dir/gateway-after.json" || true
gzip -9 "$dir/results.jtl"   # versioned compressed; analysis.py reads results.jtl.gz
echo "$run_id"
