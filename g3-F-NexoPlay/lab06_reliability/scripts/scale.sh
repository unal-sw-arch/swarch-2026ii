#!/usr/bin/env bash
# Part A scaling test: scale the Deployment to N replicas (default 4), time
# until all are ready, show placement and routing, then scale back to 2.
# Output: evidence/scale-<timestamp>/
source "$(dirname "$0")/common.sh"
target="${1:-4}"
normal=2

out="$EVIDENCE_DIR/scale-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out"
exec > >(tee "$out/run.log") 2>&1

wait_ready() {  # $1 = replica count; prints elapsed ms
  local t0; t0=$(now_ms)
  until [[ "$(kc get deployment $APP -o jsonpath='{.status.readyReplicas}/{.status.replicas}')" == "$1/$1" ]]; do
    (( $(now_ms) - t0 > 180000 )) && { echo timeout; return; }
    sleep 0.2
  done
  echo $(( $(now_ms) - t0 ))
}

kc get deployment,pods -o wide | tee "$out/before.txt"
"$(dirname "$0")/probe.sh" start

log "kubectl scale deployment/$APP --replicas=$target"
up_at=$(now); kc scale deployment/$APP --replicas="$target"
up_ms=$(wait_ready "$target")
log "$target/$target ready after $up_ms ms"
kc get deployment,pods -o wide | tee "$out/scaled.txt"
kc get endpointslice -l kubernetes.io/service-name=$APP -o wide | tee -a "$out/scaled.txt"
sleep 10   # traffic with $target replicas
"$(dirname "$0")/probe.sh" logs > "$out/probe-scaled.jsonl"

log "kubectl scale deployment/$APP --replicas=$normal"
down_at=$(now); kc scale deployment/$APP --replicas=$normal
down_ms=$(wait_ready "$normal")
until [[ $(kc get pods -l app=$APP --no-headers | wc -l | tr -d ' ') == "$normal" ]]; do sleep 0.5; done
log "back to $normal/$normal after $down_ms ms (terminated Pods gone at $(now))"
sleep 5
"$(dirname "$0")/probe.sh" logs > "$out/probe.jsonl"
"$(dirname "$0")/probe.sh" stop
kc get deployment,pods -o wide | tee "$out/after.txt"

{
  echo "scale up to $target at $up_at: all ready after $up_ms ms"
  echo "scale down to $normal at $down_at: ready count reached after $down_ms ms"
  echo "--- traffic while scaled to $target"
  python3 "$(dirname "$0")/summarize_probe.py" "$out/probe-scaled.jsonl" "$up_at"
  echo "--- whole test (up and down)"
  python3 "$(dirname "$0")/summarize_probe.py" "$out/probe.jsonl" "$down_at"
} | tee "$out/summary.txt"
