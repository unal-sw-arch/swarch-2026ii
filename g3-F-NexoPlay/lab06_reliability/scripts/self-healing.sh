#!/usr/bin/env bash
# Part A self-healing test: with the probe calling the Service, delete one live
# Streaming Pod and time how long the Deployment takes to have 2 ready replicas
# again. Output: evidence/self-healing-<timestamp>/
# FORCE=1 deletes with --grace-period=0 --force: no preStop drain and no
# graceful shutdown, closer to an abrupt failure of the replica.
source "$(dirname "$0")/common.sh"

mode=graceful; delete_flags=(--wait=false)
[[ "${FORCE:-0}" == 1 ]] && { mode=forced; delete_flags=(--grace-period=0 --force); }
out="$EVIDENCE_DIR/self-healing-$mode-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out"
exec > >(tee "$out/run.log") 2>&1

desired=$(kc get deployment $APP -o jsonpath='{.spec.replicas}')
log "desired replicas: $desired"
kc get nodes -o wide --context "$CONTEXT" > "$out/nodes.txt"
kc get deployment,replicaset,pods,service,endpointslice -o wide > "$out/before.txt"
cat "$out/before.txt"

"$(dirname "$0")/probe.sh" start
sleep 10   # baseline traffic with both replicas

before_pods=$(kc get pods -l app=$APP -o jsonpath='{.items[*].metadata.name}')
victim=$(echo "$before_pods" | tr ' ' '\n' | head -1)
log "deleting pod ($mode) $victim (node $(kc get pod "$victim" -o jsonpath='{.spec.nodeName}'))"
t0=$(now_ms); fault=$(now)
kc delete pod "$victim" "${delete_flags[@]}"

created="" ; ready=""
while true; do
  t=$(now_ms)
  pods=$(kc get pods -l app=$APP -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.phase}{" "}{.status.containerStatuses[0].ready}{"\n"}{end}')
  echo "[$(now)] $(echo "$pods" | tr '\n' ';')" >> "$out/watch.txt"
  new=$(echo "$pods" | awk -v old=" $before_pods " 'index(old, " " $1 " ") == 0 {print $1}' | head -1)
  if [[ -n "$new" && -z "$created" ]]; then created=$((t - t0)); log "replacement pod $new created (+${created} ms)"; fi
  ready_count=$(kc get deployment $APP -o jsonpath='{.status.readyReplicas}')
  if [[ -n "$new" ]] && echo "$pods" | grep -q "^$new Running true" && [[ "${ready_count:-0}" == "$desired" ]]; then
    ready=$((t - t0)); log "replacement $new ready, deployment ${ready_count}/${desired} ready (+${ready} ms)"; break
  fi
  (( t - t0 > 120000 )) && { log "TIMEOUT waiting for recovery"; break; }
  sleep 0.2
done

sleep 15   # traffic after recovery
"$(dirname "$0")/probe.sh" logs > "$out/probe.jsonl"
"$(dirname "$0")/probe.sh" stop
kc get deployment,replicaset,pods,endpointslice -o wide > "$out/after.txt"
cat "$out/after.txt"
kc get events --sort-by=.lastTimestamp | tail -25 > "$out/events.txt"

{
  echo "mode: $mode"
  echo "fault (pod deletion): $fault"
  echo "victim: $victim"
  echo "replacement created after: ${created:-n/a} ms"
  echo "deployment back to $desired/$desired ready after: ${ready:-n/a} ms"
  python3 "$(dirname "$0")/summarize_probe.py" "$out/probe.jsonl" "$fault"
} | tee "$out/summary.txt"
