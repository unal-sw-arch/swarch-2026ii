#!/usr/bin/env bash
# Restores the normal Catalog DB pair after a failover test: catalog-db-a active, catalog-db-b warm standby.
# There is no automatic failback: this rebuilds both copies from the init data.
# Run it from the "codigo" folder: ./k8s/restablecer-bd.sh
set -e
cd "$(dirname "$0")/.."
docker start kanasta-worker3 >/dev/null 2>&1 || true
kubectl -n kanasta scale deployment/catalog-db-monitor --replicas=0
kubectl delete -f k8s/catalog-db.yaml --ignore-not-found --wait=true
kubectl -n kanasta delete pvc data-catalog-db-a-0 data-catalog-db-b-0 --ignore-not-found --wait=true
kubectl wait --for=condition=Ready node --all --timeout=120s
kubectl apply -f k8s/catalog-db.yaml
kubectl -n kanasta rollout status statefulset/catalog-db-a --timeout=180s
kubectl -n kanasta rollout status statefulset/catalog-db-b --timeout=180s
kubectl -n kanasta scale deployment/catalog-db-monitor --replicas=1
kubectl -n kanasta rollout status deployment/catalog-db-monitor --timeout=120s
kubectl -n kanasta rollout restart deployment/catalog-service
kubectl -n kanasta rollout status deployment/catalog-service --timeout=180s
sleep 5
kubectl -n kanasta get pods -l app=catalog-db -L active -o wide
