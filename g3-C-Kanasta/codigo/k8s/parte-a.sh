#!/usr/bin/env bash
# Part A evidence: cluster, Service routing, self-healing after deleting a Pod and scaling 2 -> 4 -> 2.
# Run it from the "codigo" folder after ./k8s/desplegar.sh: ./k8s/parte-a.sh
cd "$(dirname "$0")/.."
OUT=../documentacion/lab06-confiabilidad/evidencias/parte-a
mkdir -p "$OUT"
NS="-n kanasta"
ts() { date +%H:%M:%S.%3N; }
ready() { kubectl $NS get deployment catalog-service -o jsonpath='{.status.readyReplicas}'; }

wait_ready() {
  until [ "$(ready)" = "$1" ] && [ "$(kubectl $NS get pods -l app=catalog-service --no-headers | wc -l)" = "$1" ]; do sleep 0.2; done
}

{
  echo "== Clúster ($(ts))"
  kubectl cluster-info | sed 's/\x1b\[[0-9;]*m//g'
  kubectl get nodes -o wide
  echo
  echo "== Estado normal: Deployment, ReplicaSet, Pods y Service"
  kubectl $NS get deployment,replicaset,pods,services -l 'app in (catalog-service)' -o wide
  kubectl $NS get service catalog-service -o wide
  kubectl $NS get endpointslice -l kubernetes.io/service-name=catalog-service
  echo
  echo "== Prueba de la ruta: 10 peticiones al Service por el NodePort 30081 (cliente externo)"
  for i in $(seq 1 10); do
    curl -s -o /dev/null -D - http://localhost:30081/api/catalog/products/1 | tr -d '\r' | awk '/^HTTP/{s=$2} /^x-served-by/{p=$2} END{print "  HTTP " s "  atendió " p}'
  done
  echo "  Salud: $(curl -s http://localhost:30081/health/ready)"
} | tee "$OUT/01-cluster-y-servicio.txt"

# Self-healing with a customer sending requests during the whole test.
python3 k8s/cliente.py "$OUT/02-cliente-autorreparacion.csv" 40 &
CLIENT=$!
sleep 5
{
  echo "== Autorreparación"
  kubectl $NS get pods -l app=catalog-service -o wide
  VICTIM=$(kubectl $NS get pods -l app=catalog-service -o jsonpath='{.items[0].metadata.name}')
  START=$(date +%s.%N)
  echo "$(ts)  se borra el Pod $VICTIM"
  kubectl $NS delete pod "$VICTIM" --wait=false
  kubectl $NS get pods -l app=catalog-service -o wide
  sleep 1
  wait_ready 2
  END=$(date +%s.%N)
  echo "$(ts)  el Deployment vuelve a 2 réplicas listas"
  kubectl $NS get pods -l app=catalog-service -o wide
  kubectl $NS get deployment catalog-service
  printf "Tiempo hasta volver a 2 réplicas listas: %.1f s\n" "$(echo "$END - $START" | bc)"
  echo
  echo "== Eventos del ReplicaSet"
  kubectl $NS get events --field-selector involvedObject.kind=ReplicaSet --sort-by=.lastTimestamp | tail -4
} | tee "$OUT/02-autorreparacion.txt"
wait $CLIENT
python3 - "$OUT/02-cliente-autorreparacion.csv" <<'PY' | tee -a "$OUT/02-autorreparacion.txt"
import csv, sys, collections
rows = list(csv.DictReader(open(sys.argv[1])))
failed = [r for r in rows if r["status"] != "200"]
pods = collections.Counter(r["served_by"] for r in rows if r["status"] == "200")
print(f"Cliente durante la prueba: {len(rows)} peticiones, {len(failed)} fallidas")
for pod, count in pods.items():
    print(f"  {pod}: {count}")
PY

{
  echo "== Escalamiento a 4 réplicas"
  START=$(date +%s.%N)
  echo "$(ts)  kubectl scale deployment/catalog-service --replicas=4"
  kubectl $NS scale deployment/catalog-service --replicas=4
  kubectl $NS rollout status deployment/catalog-service --timeout=120s
  wait_ready 4
  END=$(date +%s.%N)
  printf "%s  4 réplicas listas en %.1f s\n" "$(ts)" "$(echo "$END - $START" | bc)"
  kubectl $NS get pods -l app=catalog-service -o wide
  kubectl $NS get endpointslice -l kubernetes.io/service-name=catalog-service
  echo
  echo "Reparto de 40 peticiones entre las 4 réplicas:"
  for i in $(seq 1 40); do
    curl -s -o /dev/null -D - http://localhost:30081/api/catalog/products/1 | tr -d '\r' | awk '/^x-served-by/{print $2}'
  done | sort | uniq -c
  echo
  echo "== Regreso al estado normal (2 réplicas)"
  START=$(date +%s.%N)
  echo "$(ts)  kubectl scale deployment/catalog-service --replicas=2"
  kubectl $NS scale deployment/catalog-service --replicas=2
  wait_ready 2
  END=$(date +%s.%N)
  printf "%s  2 réplicas en %.1f s\n" "$(ts)" "$(echo "$END - $START" | bc)"
  kubectl $NS get deployment catalog-service
  kubectl $NS get pods -l app=catalog-service -o wide
} | tee "$OUT/03-escalamiento.txt"
