#!/usr/bin/env bash
# Restauración después de un failover (NO es automática, a propósito).
# Reconstruye el miembro caído como RÉPLICA de la primaria actual, para que el sistema vuelva a
# tener respaldo. La primaria actual se queda como primaria (no hay "failback" de roles).
# Uso: bash BUFFIT/k8s/pruebas/restaurar_replica.sh
set -e
cd "$(dirname "$0")/.."
NS=buffit
PRIMARY=$(kubectl -n $NS get svc db-pedidos -o jsonpath='{.spec.selector.member}')
if [ "$PRIMARY" = "a" ]; then OLD=b; else OLD=a; fi
echo "$(date -u +%FT%T.%3NZ) primaria actual: bd-pedidos-$PRIMARY · se reconstruye bd-pedidos-$OLD como réplica"

kubectl -n $NS delete pod "bd-pedidos-$OLD" --ignore-not-found --wait=true

# Toma el Pod del miembro caído del manifiesto y le dice que copie desde la primaria actual
py - "$OLD" "$PRIMARY" <<'EOF' | kubectl apply -f -
import sys, re
old, primary = sys.argv[1], sys.argv[2]
docs = open("20-bd-pedidos-warm-spare.yaml", encoding="utf-8").read().split("\n---\n")
pod = next(d for d in docs if "kind: Pod" in d and f"name: bd-pedidos-{old}\n" in d)
pod = re.sub(r'\{name: INIT_FROM, value: "[^"]*"\}', f'{{name: INIT_FROM, value: "bd-pedidos-{primary}"}}', pod)
print(pod)
EOF

kubectl -n $NS wait --for=condition=Ready "pod/bd-pedidos-$OLD" --timeout=180s
kubectl -n $NS logs "bd-pedidos-$OLD" -c preparar-replica | tail -3
echo "$(date -u +%FT%T.%3NZ) estado de la replicación en la primaria bd-pedidos-$PRIMARY:"
kubectl -n $NS exec "bd-pedidos-$PRIMARY" -c postgres -- psql -U user_buffit -d bd_pedidos \
  -c "SELECT application_name, client_addr, state, sync_state FROM pg_stat_replication;"
kubectl -n $NS exec "bd-pedidos-$OLD" -c postgres -- psql -U user_buffit -d bd_pedidos \
  -c "SELECT pg_is_in_recovery() AS es_replica, (SELECT COUNT(*) FROM orders) AS pedidos;"
