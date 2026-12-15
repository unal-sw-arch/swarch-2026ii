#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-default}"
SERVICE_NAME="${SERVICE_NAME:-identity-service}"
ACTIVE_DEPLOYMENT="${ACTIVE_DEPLOYMENT:-identity-active}"
STANDBY_DEPLOYMENT="${STANDBY_DEPLOYMENT:-identity-standby}"
TIMEOUT_SECONDS="${TIMEOUT_SECONDS:-120}"

STAMP="$(date +%Y%m%d-%H%M%S)"
LOG_FILE="$(cd "$(dirname "$0")" && pwd)/failover-$STAMP.log"

now_utc() { date -u +"%Y-%m-%dT%H:%M:%S.%3NZ"; }
log() { echo "[$(now_utc)] $*" | tee -a "$LOG_FILE"; }

echo "Failover log - Identity warm spare" > "$LOG_FILE"
log "Inicio de prueba de failover (warm spare)."
log "Namespace=$NAMESPACE Service=$SERVICE_NAME Active=$ACTIVE_DEPLOYMENT Standby=$STANDBY_DEPLOYMENT"

log "Estado antes de la falla:"
kubectl -n "$NAMESPACE" get deploy,pods,svc,endpointslice -l app=identity -o wide | tee -a "$LOG_FILE"

ACTIVE_POD=$(kubectl -n "$NAMESPACE" get pod -l app=identity,role=active -o jsonpath='{.items[0].metadata.name}')
STANDBY_POD=$(kubectl -n "$NAMESPACE" get pod -l app=identity,role=standby -o jsonpath='{.items[0].metadata.name}')
if [ -z "$ACTIVE_POD" ] || [ -z "$STANDBY_POD" ]; then
  log "ERROR: active and standby Pods must both exist before the test."
  exit 1
fi
log "Pod activo: $ACTIVE_POD"
log "Pod standby: $STANDBY_POD"

log "Verificando que el standby esta listo antes de la falla (warm state)..."
kubectl -n "$NAMESPACE" wait --for=condition=Ready "pod/$STANDBY_POD" --timeout=60s | tee -a "$LOG_FILE"

BEFORE_ENDPOINT=$(kubectl -n "$NAMESPACE" get endpointslices -l "kubernetes.io/service-name=$SERVICE_NAME" -o jsonpath='{range .items[*].endpoints[*]}{.addresses[0]}{" "}{end}')
ACTIVE_IP=$(kubectl -n "$NAMESPACE" get pod "$ACTIVE_POD" -o jsonpath='{.status.podIP}')
STANDBY_IP=$(kubectl -n "$NAMESPACE" get pod "$STANDBY_POD" -o jsonpath='{.status.podIP}')
case " $BEFORE_ENDPOINT " in
  *" $ACTIVE_IP "*) ;;
  *)
    log "ERROR: active Pod is not a ready endpoint before fault injection."
    exit 1
    ;;
esac
log "Endpoints del Service antes de la falla: $BEFORE_ENDPOINT"

FAULT_AT=$(date +%s)
log "FAULT_INJECTION: escalando $ACTIVE_DEPLOYMENT a 0 replicas (simula caida del componente activo)."
kubectl -n "$NAMESPACE" scale deployment/"$ACTIVE_DEPLOYMENT" --replicas=0 | tee -a "$LOG_FILE"

log "Esperando deteccion: el endpoint activo debe desaparecer del Service."
DETECTED_AT=""
while [ -z "$DETECTED_AT" ]; do
  EPS=$(kubectl -n "$NAMESPACE" get endpointslices -l "kubernetes.io/service-name=$SERVICE_NAME" -o jsonpath='{range .items[*].endpoints[*]}{.addresses[0]}{" "}{end}' 2>/dev/null || true)
  ACTIVE_EXISTS=$(kubectl -n "$NAMESPACE" get pod -l app=identity,role=active --no-headers 2>/dev/null || true)
  case " $EPS " in
    *" $ACTIVE_IP "*) ACTIVE_ENDPOINT_EXISTS=1 ;;
    *) ACTIVE_ENDPOINT_EXISTS=0 ;;
  esac
  if [ "$ACTIVE_ENDPOINT_EXISTS" -eq 0 ] || [ -z "$ACTIVE_EXISTS" ]; then
    DETECTED_AT=$(date +%s)
    log "DETECTED: el activo ya no existe. Endpoints actuales: $EPS"
    break
  fi
  NOW=$(date +%s)
  if [ $((NOW - FAULT_AT)) -gt "$TIMEOUT_SECONDS" ]; then
    log "ERROR: timeout esperando deteccion."
    exit 1
  fi
  sleep 2
done

log "PROMOTION: cambiando selector del Service a role=standby."
kubectl -n "$NAMESPACE" patch service "$SERVICE_NAME" -p '{"spec":{"selector":{"app":"identity","role":"standby"}}}' | tee -a "$LOG_FILE"
PROMOTED_AT=$(date +%s)

log "Esperando que el Service exponga el endpoint standby..."
RECOVERED_AT=""
while [ -z "$RECOVERED_AT" ]; do
  EPS=$(kubectl -n "$NAMESPACE" get endpointslices -l "kubernetes.io/service-name=$SERVICE_NAME" -o jsonpath='{range .items[*].endpoints[*]}{.addresses[0]}{" "}{end}' 2>/dev/null || true)
  READY=$(kubectl -n "$NAMESPACE" get pod -l app=identity,role=standby -o jsonpath='{.items[0].status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
  case " $EPS " in
    *" $STANDBY_IP "*) STANDBY_ENDPOINT_EXISTS=1 ;;
    *) STANDBY_ENDPOINT_EXISTS=0 ;;
  esac
  if [ "$STANDBY_ENDPOINT_EXISTS" -eq 1 ] && [ "$READY" = "True" ]; then
    RECOVERED_AT=$(date +%s)
    log "RECOVERED: Service apunta al standby. Endpoints: $EPS"
    break
  fi
  NOW=$(date +%s)
  if [ $((NOW - FAULT_AT)) -gt "$TIMEOUT_SECONDS" ]; then
    log "ERROR: timeout esperando recuperacion."
    exit 1
  fi
  sleep 2
done

log "Estado despues del failover:"
kubectl -n "$NAMESPACE" get deploy,pods,svc,endpointslice -l app=identity -o wide | tee -a "$LOG_FILE"

log "RESUMEN:"
log "  detection_seconds=$((DETECTED_AT - FAULT_AT))"
log "  promotion_to_ready_seconds=$((RECOVERED_AT - PROMOTED_AT))"
log "  total_recovery_seconds=$((RECOVERED_AT - FAULT_AT))"
log "Prueba de failover completada. Log: $LOG_FILE"
