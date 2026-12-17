#!/usr/bin/env bash
# Part B failover test. With a write workload (writer) and the catalog probe
# (GET /videos through Streaming) running, it freezes the node of the current
# Metadata DB primary (docker pause: the host hangs, its processes stop
# answering) and records detection, promotion, rerouting and restoration of the
# user flow. Then it checks the written rows on the new primary and unfreezes
# the node, showing that the fenced old primary does not come back.
# Output: evidence/failover-<timestamp>/   BASELINE_S (20) AFTER_S (25)
source "$(dirname "$0")/common.sh"
BASELINE_S="${BASELINE_S:-20}"; AFTER_S="${AFTER_S:-25}"
run_id=$(date -u +%H%M%S)
out="$EVIDENCE_DIR/failover-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out"
exec > >(tee "$out/run.log") 2>&1

sql() { kc exec "$1-0" -c postgres -- sh -c 'psql -X -At -F " | " -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "$0"' "$2"; }
primary=$(kc get configmap metadata-db-state -o jsonpath='{.data.primary}')
standby=$(kc get configmap metadata-db-state -o jsonpath='{.data.standby}')
[[ -n "$standby" ]] || { log "no standby registered: run scripts/rejoin.sh first"; exit 1; }
node=$(kc get pod "$primary-0" -o jsonpath='{.spec.nodeName}')
log "run $run_id: primary=$primary (node $node) standby=$standby"

snapshot() {  # $1 = file
  {
    echo "### $(now)"
    kubectl --context "$CONTEXT" get nodes -o wide
    kc get statefulset,pods -o wide
    kc get endpointslice -l kubernetes.io/service-name=metadata-db -o wide
    echo "--- metadata-db-state"; kc get configmap metadata-db-state -o jsonpath='{.data}'; echo
  } > "$1" 2>&1
}
snapshot "$out/before.txt"
{
  echo "### primary $primary: replication (pg_stat_replication)"
  sql "$primary" "SELECT application_name, client_addr, state, sync_state, sent_lsn, replay_lsn, replay_lag FROM pg_stat_replication"
  echo "### primary $primary: client sessions (application traffic)"
  sql "$primary" "SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend' AND pid <> pg_backend_pid()"
  echo "### standby $standby: in recovery, WAL receiver, client sessions"
  sql "$standby" "SELECT pg_is_in_recovery(), (SELECT status FROM pg_stat_wal_receiver), pg_last_wal_replay_lsn(), (SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend' AND pid <> pg_backend_pid())"
} > "$out/roles-before.txt" 2>&1
cat "$out/before.txt" "$out/roles-before.txt"

# Workload Pods on the control-plane node, away from the node that will fail.
set -a; source "$ROOT_DIR/.env"; set +a
kc create configmap failover-tools --from-file="$LAB_DIR/failover/writer.mjs" --from-file="$LAB_DIR/scripts/probe.mjs" \
  --dry-run=client -o yaml | kc apply -f - >/dev/null
kc delete pod writer probe --ignore-not-found --wait=true >/dev/null
for pod in writer probe; do
  script=$([[ $pod == writer ]] && echo writer.mjs || echo probe.mjs)
  kc apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata: { name: $pod, namespace: $NS, labels: { role: client } }
spec:
  restartPolicy: Never
  nodeSelector: { node-role.kubernetes.io/control-plane: "" }
  tolerations: [{ key: node-role.kubernetes.io/control-plane, operator: Exists, effect: NoSchedule }]
  containers:
    - name: $pod
      image: $IMAGE
      imagePullPolicy: Never
      command: ["node", "/tools/$script"]
      env:
        - { name: RUN_ID, value: "$run_id" }
        - { name: TARGET, value: "http://streaming-service.nexoplay.svc.cluster.local/videos?limit=1" }
        - { name: TIMEOUT_MS, value: "3000" }
        - { name: CONCURRENT, value: "1" }
        - { name: POSTGRES_USER, valueFrom: { secretKeyRef: { name: metadata-db-credentials, key: POSTGRES_USER } } }
        - { name: POSTGRES_PASSWORD, valueFrom: { secretKeyRef: { name: metadata-db-credentials, key: POSTGRES_PASSWORD } } }
      volumeMounts: [{ name: tools, mountPath: /tools }]
  volumes: [{ name: tools, configMap: { name: failover-tools } }]
YAML
done
kc wait --for=condition=Ready pod/writer pod/probe --timeout=60s >/dev/null
test_start=$(now)
log "writer and probe running (run $run_id)"

# Baseline: the standby replays every write while it receives no clients.
for _ in $(seq 1 $((BASELINE_S / 2))); do
  {
    echo "[$(now)] primary rows=$(sql "$primary" "SELECT count(*) FROM video_metadata WHERE title LIKE 'lab06-$run_id-%'") \
lsn=$(sql "$primary" "SELECT pg_current_wal_lsn()") repl=[$(sql "$primary" "SELECT application_name || ' ' || state || ' lag_bytes=' || pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) || ' replay_lag=' || coalesce(replay_lag::text, '0') FROM pg_stat_replication")]"
    echo "[$(now)] standby rows=$(sql "$standby" "SELECT count(*) FROM video_metadata WHERE title LIKE 'lab06-$run_id-%'") \
replay_lsn=$(sql "$standby" "SELECT pg_last_wal_replay_lsn()") recovery=$(sql "$standby" "SELECT pg_is_in_recovery()") \
client_sessions=$(sql "$standby" "SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend' AND pid <> pg_backend_pid()")"
  } | tee -a "$out/replication-before.txt"
  sleep 1
done

fault=$(now)
log "FAULT: docker pause $node (host of primary $primary)"
docker pause "$node"
echo "$fault" > "$out/fault.txt"

t0=$(now_ms)
until kc logs deploy/metadata-db-failover --since-time="$fault" 2>/dev/null | grep -q failover_completed; do
  (( $(now_ms) - t0 > 120000 )) && { log "TIMEOUT: no failover_completed"; break; }
  sleep 0.5
done
log "controller reports failover_completed; observing the restored flow for ${AFTER_S}s"
sleep "$AFTER_S"

kc logs writer > "$out/writer.jsonl"
kc logs probe > "$out/probe.jsonl"
kc delete pod writer probe --wait=false >/dev/null
kc logs deploy/metadata-db-failover --since-time="$test_start" > "$out/controller.jsonl"
new_primary=$(kc get configmap metadata-db-state -o jsonpath='{.data.primary}')
snapshot "$out/after.txt"
{
  echo "### new primary $new_primary"
  sql "$new_primary" "SELECT pg_is_in_recovery() AS in_recovery, pg_current_wal_lsn()"
  sql "$new_primary" "SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend' AND pid <> pg_backend_pid()"
} > "$out/roles-after.txt" 2>&1
sql "$new_primary" "SELECT title, count(*) FROM video_metadata WHERE title LIKE 'lab06-$run_id-%' GROUP BY title ORDER BY title" > "$out/rows-new-primary.txt"
cat "$out/after.txt" "$out/roles-after.txt"

# Restore the failed host. The old primary was fenced (StatefulSet at 0
# replicas), so its kubelet terminates it instead of letting it serve again.
log "RESTORE: docker unpause $node"
docker unpause "$node"
until [[ "$(kubectl --context "$CONTEXT" get node "$node" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" == True ]]; do sleep 1; done
log "node $node Ready"
t0=$(now_ms)
while kc get pod "$primary-0" >/dev/null 2>&1; do (( $(now_ms) - t0 > 120000 )) && break; sleep 0.5; done
log "old primary pod $primary-0 present after restore: $(kc get pod "$primary-0" --no-headers 2>/dev/null || echo 'no (terminated by fencing)')"
snapshot "$out/restored.txt"
kc get events --sort-by=.lastTimestamp | tail -40 > "$out/events.txt"

python3 "$(dirname "$0")/summarize_failover.py" "$out" | tee "$out/summary.txt"
