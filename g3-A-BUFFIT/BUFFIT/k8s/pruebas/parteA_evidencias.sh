#!/usr/bin/env bash
# Lab 6 - Parte A: evidencias del Cluster Pattern sobre gestor-pedidos.
# Uso (Git Bash):  bash BUFFIT/k8s/pruebas/parteA_evidencias.sh
# Requiere el stack desplegado (kubectl apply -f BUFFIT/k8s/) y el usuario lab6_smoke@unal.edu.co creado.
set -u
NS=buffit
APP=gestor-pedidos
OUT="$(dirname "$0")/../evidencias"
mkdir -p "$OUT"
B=${BASE:-http://localhost:30800}
ts() { date -u +"%Y-%m-%dT%H:%M:%S.%3NZ"; }
k() { kubectl -n "$NS" "$@"; }

# Cliente: pide "Mis pedidos" por el API Gateway cada 0.25 s y registra el código HTTP.
TOKEN=$(curl -s -X POST "$B/users/login" -H 'Content-Type: application/json' \
  -d '{"email":"lab6_smoke@unal.edu.co","password":"Password123!"}' | tr -d '\n ' | sed -n 's/.*"token":"\([^"]*\)".*/\1/p')
USER_ID=$(curl -s -X POST "$B/users/login" -H 'Content-Type: application/json' \
  -d '{"email":"lab6_smoke@unal.edu.co","password":"Password123!"}' | tr -d '\n ' | sed -n 's/.*"user":{[^}]*"id":"\?\([0-9]*\).*/\1/p')
client_loop() {  # $1 = archivo, $2 = segundos
  local end=$((SECONDS + $2))
  while [ $SECONDS -lt $end ]; do
    echo "$(ts) $(curl -s -o /dev/null -m 5 -w '%{http_code} %{time_total}s' "$B/pedidos/user/$USER_ID" -H "Authorization: Bearer $TOKEN")" >> "$1"
    sleep 0.25
  done
}

{
echo "=== 1. Clúster y nodos ($(ts))"
kubectl config current-context
kubectl get nodes -o wide
kubectl cluster-info | head -2
echo
echo "=== 2. Estado normal: Deployment, ReplicaSet, Pods y Service ($(ts))"
k get deployment,replicaset -l app=$APP -o wide
k get pods -l app=$APP -o wide
k get svc $APP -o wide
k get endpointslice -l kubernetes.io/service-name=$APP
echo
echo "=== 3. Prueba de ruteo: 20 peticiones al Service desde otro Pod (api-gateway) ($(ts))"
k exec deploy/api-gateway -- python -c "
import httpx
for i in range(20):
    httpx.get(f'http://$APP:8004/health?ruteo=lab6-{i}', timeout=5)
print('20 peticiones enviadas a http://$APP:8004 (una conexión nueva por petición)')"
sleep 1
for p in $(k get pods -l app=$APP -o name); do
  echo "$p atendió $(k logs "$p" --since=60s | grep -c 'ruteo=lab6-') peticiones"
done
} | tee "$OUT/parteA-1-estado-y-ruteo.txt"

{
echo "=== 4. Auto-recuperación: se borra un Pod mientras un cliente usa el sistema"
VICTIM=$(k get pods -l app=$APP -o jsonpath='{.items[0].metadata.name}')
CLIENT_LOG="$OUT/parteA-cliente-durante-borrado.log"; : > "$CLIENT_LOG"
client_loop "$CLIENT_LOG" 25 &
CPID=$!
sleep 3
echo "$(ts) Pods antes:"; k get pods -l app=$APP -o wide
T0=$(date +%s.%N)
echo "$(ts) kubectl delete pod $VICTIM"
k delete pod "$VICTIM" --wait=false
k get pods -l app=$APP -o wide
# Espera a que haya 2 Pods listos que no estén terminando (el reemplazo ya atiende)
ready_live() { k get pods -l app=$APP -o jsonpath='{range .items[*]}{.metadata.name} {.metadata.deletionTimestamp} {.status.containerStatuses[0].ready}{"\n"}{end}' | grep -cE '^[^ ]+  true$'; }
sleep 0.5
until [ "$(ready_live)" = "2" ]; do sleep 0.5; done
T1=$(date +%s.%N)
echo "$(ts) De nuevo 2/2 réplicas listas. Tiempo de recuperación: $(awk "BEGIN{printf \"%.1f\", $T1-$T0}") s"
k get pods -l app=$APP -o wide
k get deployment $APP
wait $CPID
echo
echo "Peticiones del cliente durante el borrado (código HTTP):"
awk '{print $2}' "$CLIENT_LOG" | sort | uniq -c
echo "Eventos del ReplicaSet:"
k get events --sort-by=.lastTimestamp --field-selector involvedObject.kind=ReplicaSet | grep $APP | tail -4
} | tee "$OUT/parteA-2-autorecuperacion.txt"

{
echo "=== 5. Escalado a 4 réplicas ($(ts))"
k scale deployment/$APP --replicas=4
k rollout status deployment/$APP --timeout=120s
echo "$(ts)"; k get pods -l app=$APP -o wide
k get endpointslice -l kubernetes.io/service-name=$APP
echo
echo "=== 6. Regreso al estado normal: 2 réplicas ($(ts))"
k scale deployment/$APP --replicas=2
k rollout status deployment/$APP --timeout=120s
sleep 3
echo "$(ts)"; k get pods -l app=$APP -o wide
k get deployment $APP
} | tee "$OUT/parteA-3-escalado.txt"
