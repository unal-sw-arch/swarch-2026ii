#!/usr/bin/env bash
# Part B, after a failover: rebuild the fenced old primary as the new warm
# standby of the promoted instance (manual step; there is no automatic
# failback). Its old data diverged from the new timeline, so it is discarded
# and cloned again with pg_basebackup.
source "$(dirname "$0")/common.sh"
out="$EVIDENCE_DIR/rejoin-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out"
exec > >(tee "$out/run.log") 2>&1

primary=$(kc get configmap metadata-db-state -o jsonpath='{.data.primary}')
old=$(kc get configmap metadata-db-state -o jsonpath='{.data.previous_primary}')
[[ -n "$old" ]] || { log "no previous primary recorded"; exit 1; }
log "primary=$primary; rebuilding $old as its warm standby"
kc scale statefulset/"$old" --replicas=0
kc wait --for=delete pod/"$old-0" --timeout=120s 2>/dev/null || true
kc delete pvc "data-$old-0" --wait=true
kc set env statefulset/"$old" BOOTSTRAP=standby UPSTREAM_HOST="$primary-0.$primary.$NS.svc.cluster.local"
t0=$(now_ms)
kc scale statefulset/"$old" --replicas=1
kc rollout status statefulset/"$old" --timeout=300s
log "$old ready as standby after $(( $(now_ms) - t0 )) ms"
kc patch configmap metadata-db-state --type merge -p "{\"data\":{\"standby\":\"$old\",\"previous_primary\":\"\"}}"
sleep 6
{
  kc get statefulset,pods -o wide
  kc get configmap metadata-db-state -o jsonpath='{.data}'; echo
  kc exec "$primary-0" -c postgres -- sh -c 'psql -X -At -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT application_name, state, replay_lsn, pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS lag_bytes FROM pg_stat_replication"'
  kc logs "$old-0" -c postgres | head -20
  kc logs deploy/metadata-db-failover --since=10s | tail -3
} | tee "$out/after.txt"
