#!/usr/bin/env bash
# Deja la BD de Pedidos en su estado normal: a = primaria, b = réplica (BORRA los pedidos de prueba).
# Se usa antes de cada prueba de failover. Uso: bash BUFFIT/k8s/pruebas/reiniciar_bd_pedidos.sh
set -e
cd "$(dirname "$0")/.."
NS=buffit
kubectl -n $NS scale deploy/monitor-failover --replicas=0
kubectl -n $NS delete pod bd-pedidos-a bd-pedidos-b --ignore-not-found --wait=true
kubectl apply -f 20-bd-pedidos-warm-spare.yaml -f 30-monitor-failover.yaml   # el selector de db-pedidos vuelve a member=a
kubectl -n $NS wait --for=condition=Ready pod/bd-pedidos-a pod/bd-pedidos-b --timeout=180s
kubectl -n $NS rollout restart deploy/gestor-pedidos       # recrea las tablas en la BD nueva
kubectl -n $NS rollout status deploy/gestor-pedidos --timeout=180s
kubectl -n $NS scale deploy/monitor-failover --replicas=1
kubectl -n $NS rollout status deploy/monitor-failover --timeout=120s
kubectl -n $NS get svc db-pedidos -o jsonpath='db-pedidos -> member={.spec.selector.member}{"\n"}'
