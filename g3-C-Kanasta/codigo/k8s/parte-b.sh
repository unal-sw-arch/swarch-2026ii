#!/usr/bin/env bash
# Part B evidence: host failure of the active Catalog DB while customers read and write; the warm spare takes over.
# Run it from the "codigo" folder with the normal pair running: ./k8s/parte-b.sh <run number>
# Afterwards, restore the normal pair with ./k8s/restablecer-bd.sh
cd "$(dirname "$0")/.."
RUN=${1:-1}
OUT=../documentacion/lab06-confiabilidad/evidencias/parte-b/corrida-$RUN
mkdir -p "$OUT"
NS="-n kanasta"
FIRST_USER=$((RUN * 100000))
ts() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
sql() { kubectl $NS exec "$1" -c postgres -- psql -U kanasta -d catalog -tAc "$2"; }
clients="SELECT count(*) FROM pg_stat_activity WHERE datname = 'catalog' AND backend_type = 'client backend' AND client_addr IS NOT NULL AND application_name = 'catalog-service'"
tests="SELECT count(*) FROM reviews WHERE product_id = 1 AND user_id >= $FIRST_USER"

START=$(ts)
python3 k8s/cliente.py "$OUT/cliente.csv" 75 --writes $FIRST_USER &
CLIENT=$!
sleep 18
{
  echo "== Antes de la falla ($(ts))"
  kubectl get nodes
  kubectl $NS get pods -l app=catalog-db -L member,active -o wide
  kubectl $NS get endpointslice -l kubernetes.io/service-name=catalog-db
  echo
  echo "catalog-db-a-0: en recuperación (réplica)? $(sql catalog-db-a-0 'SELECT pg_is_in_recovery()')  | conexiones de la aplicación: $(sql catalog-db-a-0 "$clients")"
  echo "catalog-db-b-0: en recuperación (réplica)? $(sql catalog-db-b-0 'SELECT pg_is_in_recovery()')  | conexiones de la aplicación: $(sql catalog-db-b-0 "$clients")"
  echo
  echo "Replicación vista desde catalog-db-a-0:"
  sql catalog-db-a-0 "SELECT application_name, state, sync_state, sent_lsn, replay_lsn, pg_wal_lsn_diff(sent_lsn, replay_lsn) AS lag_bytes FROM pg_stat_replication"
  for i in 1 2 3; do
    echo "$(ts)  opiniones de prueba en a: $(sql catalog-db-a-0 "$tests")  en b: $(sql catalog-db-b-0 "$tests")  (b recibe los cambios sin atender clientes)"
    sleep 1
  done
  echo "Memoria usada por la réplica en espera: $(( $(kubectl $NS exec catalog-db-b-0 -c postgres -- cat /sys/fs/cgroup/memory.current) / 1048576 )) MiB"
} | tee "$OUT/01-antes.txt"

FAULT=$(ts)
echo "$FAULT  FALLA: se apaga el nodo kanasta-worker3, que aloja catalog-db-a-0 (docker stop)" | tee "$OUT/02-falla.txt"
docker stop kanasta-worker3 >/dev/null
echo "$(ts)  nodo apagado" | tee -a "$OUT/02-falla.txt"

wait $CLIENT
{
  echo "== Después de la falla ($(ts))"
  kubectl get nodes
  kubectl $NS get statefulset
  kubectl $NS get pods -l app=catalog-db -L member,active -o wide
  kubectl $NS get endpointslice -l kubernetes.io/service-name=catalog-db
  echo "catalog-db-b-0: en recuperación? $(sql catalog-db-b-0 'SELECT pg_is_in_recovery()')  | conexiones de la aplicación: $(sql catalog-db-b-0 "$clients")"
} | tee "$OUT/03-despues.txt"

kubectl $NS logs deployment/catalog-db-monitor --since-time="$START" > "$OUT/monitor.log"
sql catalog-db-b-0 "SELECT user_id FROM reviews WHERE product_id = 1 AND user_id >= $FIRST_USER ORDER BY user_id" > "$OUT/opiniones-en-bd.txt"
python3 k8s/analizar-failover.py "$OUT" "$FAULT" | tee "$OUT/resumen.txt"
