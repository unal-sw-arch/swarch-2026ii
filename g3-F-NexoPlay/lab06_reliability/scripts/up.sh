#!/usr/bin/env bash
# Creates the kind cluster (if missing), connects it to the Compose data zone,
# builds and loads the real Streaming image and deploys it with 2 replicas.
# Requires the Compose stack to be running (docker compose up -d).
source "$(dirname "$0")/common.sh"

if ! kind get clusters | grep -qx "$CLUSTER"; then
  log "Creating kind cluster $CLUSTER"
  kind create cluster --config "$K8S_DIR/kind-cluster.yaml"
fi
kubectl --context "$CONTEXT" wait --for=condition=Ready nodes --all --timeout=180s

docker network inspect "$DATA_NETWORK" >/dev/null 2>&1 || {
  echo "Network $DATA_NETWORK not found: start the Compose stack first (docker compose up -d)." >&2; exit 1; }
for node in $(kind get nodes --name "$CLUSTER"); do
  docker network connect "$DATA_NETWORK" "$node" 2>/dev/null || true
done

log "Building $IMAGE from streaming_service/"
docker build -q -t "$IMAGE" "$ROOT_DIR/streaming_service"
kind load docker-image "$IMAGE" --name "$CLUSTER"

kubectl --context "$CONTEXT" apply -f "$K8S_DIR/namespace.yaml"

# Credentials come from the local .env and never enter the repository.
set -a; source "$ROOT_DIR/.env"; set +a
kc create secret generic streaming-credentials \
  --from-literal=POSTGRES_USER="$POSTGRES_USER" \
  --from-literal=POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
  --from-literal=MINIO_ROOT_USER="$MINIO_ROOT_USER" \
  --from-literal=MINIO_ROOT_PASSWORD="$MINIO_ROOT_PASSWORD" \
  --dry-run=client -o yaml | kc apply -f -

kc apply -f "$K8S_DIR/configmap.yaml" -f "$K8S_DIR/deployment.yaml" -f "$K8S_DIR/service.yaml"
kc rollout status deployment/$APP --timeout=180s
kc get deployment,replicaset,pods,service -o wide
