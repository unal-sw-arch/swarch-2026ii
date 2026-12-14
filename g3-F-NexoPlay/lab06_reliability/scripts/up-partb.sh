#!/usr/bin/env bash
# Part B setup (run after up.sh): Metadata DB primary + warm standby on the two
# data nodes, the failover controller, and Streaming switched to that database.
source "$(dirname "$0")/common.sh"

# The data nodes pull the public PostgreSQL image themselves (kind load fails
# with multi-platform images under Docker Desktop's containerd image store).
for node in $(kind get nodes --name "$CLUSTER" | grep -E 'worker[34]$'); do
  docker exec "$node" crictl pull docker.io/library/postgres:16-alpine >/dev/null
done

# Database credentials from the local .env (not in git). The replication
# password is generated once and kept inside the cluster only.
set -a; source "$ROOT_DIR/.env"; set +a
if ! kc get secret metadata-db-credentials >/dev/null 2>&1; then
  kc create secret generic metadata-db-credentials \
    --from-literal=POSTGRES_USER="$POSTGRES_USER" \
    --from-literal=POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
    --from-literal=REPLICATION_PASSWORD="$(openssl rand -hex 16)"
fi

kc create configmap metadata-db-scripts --from-file=entrypoint.sh="$LAB_DIR/failover/db-entrypoint.sh" \
  --dry-run=client -o yaml | kc apply -f -
# Schema: the project's own migration for the catalog table.
kc create configmap metadata-db-initdb \
  --from-file=10-replication.sh="$LAB_DIR/failover/10-replication.sh" \
  --from-file=20-schema.sql="$ROOT_DIR/processing_service/migrations/001_reset_video_metadata.sql" \
  --dry-run=client -o yaml | kc apply -f -
kc create configmap failover-controller --from-file=controller.mjs="$LAB_DIR/failover/controller.mjs" \
  --dry-run=client -o yaml | kc apply -f -
# Initial roles; never overwritten here, the controller owns them afterwards.
kc get configmap metadata-db-state >/dev/null 2>&1 || kc create configmap metadata-db-state \
  --from-literal=primary=metadata-db-a --from-literal=standby=metadata-db-b --from-literal=epoch=1

kc apply -f "$K8S_DIR/partb/metadata-db.yaml"
kc rollout status statefulset/metadata-db-a --timeout=180s
kc rollout status statefulset/metadata-db-b --timeout=300s
kc apply -f "$K8S_DIR/partb/failover-controller.yaml"
kc rollout restart deployment/metadata-db-failover   # picks up controller.mjs changes
kc rollout status deployment/metadata-db-failover --timeout=120s

kc apply -f "$K8S_DIR/partb/streaming-config.yaml"
kc rollout restart deployment/$APP
kc rollout status deployment/$APP --timeout=180s
kc get statefulset,deployment,pods,service,endpointslice -o wide
