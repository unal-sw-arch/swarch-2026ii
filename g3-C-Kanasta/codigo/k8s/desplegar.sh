#!/usr/bin/env bash
# Creates the local cluster and deploys the Catalog Service, the Catalog DB pair and its monitor.
# Run it from the "codigo" folder: ./k8s/desplegar.sh
set -e
cd "$(dirname "$0")/.."

if ! kind get clusters | grep -qx kanasta; then
  kind create cluster --config k8s/kind-cluster.yaml
fi

docker build -t kanasta/catalog-service:lab06 ./catalog-service
docker build -t kanasta/catalog-db-monitor:lab06 ./catalog-db-monitor
docker pull -q postgres:16-alpine
kind load docker-image --name kanasta kanasta/catalog-service:lab06 kanasta/catalog-db-monitor:lab06 postgres:16-alpine

kubectl apply -f k8s/00-namespace.yaml

# Credentials are generated here and never stored in the repository.
if ! kubectl -n kanasta get secret catalog-db-credentials >/dev/null 2>&1; then
  kubectl -n kanasta create secret generic catalog-db-credentials \
    --from-literal=user=kanasta \
    --from-literal=password="$(openssl rand -hex 16)" \
    --from-literal=replication-password="$(openssl rand -hex 16)"
fi
kubectl -n kanasta create configmap catalog-db-init \
  --from-file=00-replication.sh=k8s/catalog-db-replication.sh \
  --from-file=init.sql=catalog-service/db/init.sql \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -f k8s/catalog-db.yaml
kubectl -n kanasta rollout status statefulset/catalog-db-a --timeout=180s
kubectl -n kanasta rollout status statefulset/catalog-db-b --timeout=180s
kubectl apply -f k8s/catalog-db-monitor.yaml
kubectl apply -f k8s/catalog-service.yaml
kubectl -n kanasta rollout status deployment/catalog-db-monitor --timeout=120s
kubectl -n kanasta rollout status deployment/catalog-service --timeout=180s

kubectl get nodes -o wide
kubectl -n kanasta get deployment,statefulset,pods,services -o wide
echo
echo "Catalog Service desde fuera del clúster: http://localhost:30081/api/catalog/products"
