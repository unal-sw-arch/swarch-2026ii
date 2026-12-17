#!/usr/bin/env bash
# Prueba controlada de failover del repuesto frío de reports (Lab 6, Parte B).
#
# 1. Registra el estado previo (repuesto creado y apagado) y docker stats.
# 2. Arranca el monitor (watch), la sonda de reportes y, opcionalmente, carga
#    de cobros con laboratory_05/smoke_load_balancer.py.
# 3. Tras --delay segundos termina abruptamente el reports activo (SIGKILL).
# 4. Al restaurarse el servicio, mide cuánto tardan en llegar a MongoDB las
#    ventas cerradas hasta ese momento; al final compara toda la ventana.
#    Durante la prueba registra la profundidad de la cola de reportes.
#
# Todo queda en .local/lab06/run-<fecha>/ (ignorado por Git). Requiere el
# contenedor de herramientas del Lab 5 o un host con Python 3, OpenSSL y Docker.
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
readonly ROOT
cd "$ROOT"

hall_id=1
delay=30
duration=120
wait_seconds=60
load_cycles=0
connect=()

usage() {
    cat <<'EOF'
Uso: laboratory_06/cold_spare/run_failover.sh [opciones]

  --hall-id N        Salón consultado por la sonda (por defecto 1)
  --delay S          Segundos antes de inyectar la falla (por defecto 30)
  --duration S       Duración de la sonda (por defecto 120)
  --wait S           Espera máxima de convergencia de ventas (por defecto 60)
  --load-cycles N    Ciclos de cobro de smoke_load_balancer.py en paralelo (0 = sin carga)
  --connect IP       Dirección a la que conectar conservando el nombre del origen

La contraseña del administrador se lee de PROMETEO_LAB05_ADMIN_PASSWORD.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --hall-id) hall_id="$2"; shift 2 ;;
        --delay) delay="$2"; shift 2 ;;
        --duration) duration="$2"; shift 2 ;;
        --wait) wait_seconds="$2"; shift 2 ;;
        --load-cycles) load_cycles="$2"; shift 2 ;;
        --connect) connect=(--connect "$2"); shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'Opción desconocida: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done
[[ -n "${PROMETEO_LAB05_ADMIN_PASSWORD:-}" ]] \
    || { printf 'Defina PROMETEO_LAB05_ADMIN_PASSWORD\n' >&2; exit 2; }

env_value() { sed -n "s/^$1=//p" .local/dev.env | head -n 1 | tr -d "'\""; }
project="$(env_value COMPOSE_PROJECT_NAME)"
origin="$(env_value PUBLIC_API_ORIGIN)"
compose=(docker compose --env-file .local/dev.env --project-name "$project" --profile cold-spare)
now() { date -u +%Y-%m-%dT%H:%M:%S.%3NZ; }
second() { date -u +%Y-%m-%dT%H:%M:%SZ "$@"; }

out=".local/lab06/run-$(date -u +%Y%m%d-%H%M%S)"
mkdir -p "$out"
chmod 0700 .local/lab06 "$out"
events="$out/injection.jsonl"
log_event() { printf '{"ts":"%s","event":"%s"%s}\n' "$(now)" "$1" "${2:-}" | tee -a "$events"; }

window_start="$(second -d '-5 seconds')"
log_event run_started ",\"hall_id\":$hall_id,\"delay_s\":$delay,\"duration_s\":$duration"
"${compose[@]}" ps --all --format '{{.Service}} {{.State}}' > "$out/states-before.txt"
docker stats --no-stream --format '{{.Name}} {{.CPUPerc}} {{.MemUsage}}' \
    $(docker ps -q --filter "label=com.docker.compose.project=$project") > "$out/stats-before.txt"

python3 -B laboratory_06/cold_spare/monitor.py "${connect[@]}" --log "$out/monitor.jsonl" \
    watch > /dev/null 2> "$out/monitor.err" &
monitor_pid=$!
python3 -B laboratory_06/cold_spare/reports_probe.py "${connect[@]}" --log "$out/probe.jsonl" \
    --hall-id "$hall_id" --duration "$duration" > /dev/null 2> "$out/probe.err" &
probe_pid=$!
load_pid=""
if (( load_cycles > 0 )); then
    python3 -B laboratory_05/smoke_load_balancer.py --origin "$origin" --ca .local/ca/ca.crt \
        --cycles "$load_cycles" --workers 2 > "$out/load.out" 2>&1 &
    load_pid=$!
fi

# Profundidad de la cola de reportes cada 2 s: muestra los order.closed que
# esperan mientras no hay consumidor y cómo se vacían al arrancar el repuesto.
rabbitmq="$("${compose[@]}" ps -q rabbitmq)"
(
    while true; do
        line="$(docker exec "$rabbitmq" rabbitmqctl -q list_queues -p prometeo-operation-lab \
            name messages consumers 2>/dev/null | grep '^prometeo.reports.operation.q' || true)"
        read -r _ messages consumers <<< "$line"
        printf '{"ts":"%s","event":"queue","messages":%s,"consumers":%s}\n' \
            "$(now)" "${messages:-null}" "${consumers:-null}" >> "$out/queue.jsonl"
        sleep 2
    done
) &
queue_pid=$!

sleep "$delay"
active="$("${compose[@]}" ps -q reports)"
log_event fault_injected ",\"container\":\"${active:0:12}\",\"signal\":\"KILL\""
docker kill --signal KILL "$active" > /dev/null

wait "$monitor_pid" || true
# Convergencia: las ventas cerradas hasta la restauración deben llegar a MongoDB.
restored_at="$(second)"
python3 -B laboratory_06/cold_spare/compare_sales.py --log "$out/convergence.jsonl" \
    --from "$window_start" --to "$restored_at" --wait "$wait_seconds" --interval 2 \
    > /dev/null 2>&1 && converged=1 || converged=0
log_event converged ",\"consistent\":$converged"

wait "$probe_pid" || true
[[ -n "$load_pid" ]] && { wait "$load_pid" || log_event load_failed; }
kill "$queue_pid" 2> /dev/null || true
log_event run_finished

"${compose[@]}" ps --all --format '{{.Service}} {{.State}}' > "$out/states-after.txt"
# Secuencia de arranque del repuesto (TLS, MongoDB, AMQP) con marcas de tiempo.
"${compose[@]}" logs --timestamps --no-log-prefix reports-spare > "$out/spare-logs.txt" 2>&1 || true
docker stats --no-stream --format '{{.Name}} {{.CPUPerc}} {{.MemUsage}}' \
    $(docker ps -q --filter "label=com.docker.compose.project=$project") > "$out/stats-after.txt"
python3 -B laboratory_06/cold_spare/compare_sales.py --log "$out/compare.jsonl" \
    --from "$window_start" --to "$(second -d '+5 seconds')" --wait "$wait_seconds" \
    > /dev/null 2>&1 && consistent=1 || consistent=0
log_event compared ",\"consistent\":$consistent"
printf 'Evidencia en %s\n' "$out"
