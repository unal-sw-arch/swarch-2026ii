#!/usr/bin/env bash
# Inicia todos los servicios locales (API, WSS, reportes y bases) con un comando.
set -Eeuo pipefail

readonly SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
LOCAL_DIR="${PROMETEO_LOCAL_DIR:-$ROOT/.local}"
ENV_FILE="$LOCAL_DIR/dev.env"
CA_FILE="$LOCAL_DIR/ca/ca.crt"

usage() {
    cat <<'EOF'
Uso: scripts/local/start_stack.sh [opciones]

Arranca PostgreSQL, RabbitMQ, la provisión AMQP, identidad, catálogo,
operación, reportes, MongoDB, realtime y el gateway. Es idempotente.

Opciones:
  --host NOMBRE          Host DNS/IP para preparar .local; repetible. Si se usa
                         en un entorno existente, aplica el cambio en sitio.
  --enable-development-fixtures
                         Semillas de desarrollo al preparar un entorno nuevo.
  --realtime-port PUERTO Puerto externo WSS (por defecto 9443).
  --no-build             No reconstruye imágenes; solo arranca lo existente.
  --prepare              Reejecuta prepare_dev.py aunque .local ya exista.
  --dry-run              Muestra las órdenes sin ejecutarlas.
  -h, --help             Muestra esta ayuda.

Si falta .local/dev.env, se prepara automáticamente al pasar --host.
Requiere Docker Engine/Compose y Python 3; no instala nada.
EOF
}

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

hosts=()
prepare=0
fixtures=0
realtime_port=""
build=1
dry_run=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --host)
            [[ $# -ge 2 ]] || die "--host requiere un valor"
            hosts+=("$2"); shift 2 ;;
        --enable-development-fixtures)
            fixtures=1; shift ;;
        --realtime-port)
            [[ $# -ge 2 ]] || die "--realtime-port requiere un valor"
            realtime_port="$2"; shift 2 ;;
        --no-build)
            build=0; shift ;;
        --prepare)
            prepare=1; shift ;;
        --dry-run)
            dry_run=1; shift ;;
        *)
            die "opción desconocida: $1 (use --help)" ;;
    esac
done

[[ "$LOCAL_DIR" = /* ]] || LOCAL_DIR="$ROOT/$LOCAL_DIR"
ENV_FILE="$LOCAL_DIR/dev.env"
CA_FILE="$LOCAL_DIR/ca/ca.crt"

run() {
    if (( dry_run )); then
        printf '+'
        printf ' %q' "$@"
        printf '\n'
        return 0
    fi
    "$@"
}

if [[ -n "$realtime_port" ]] && (( ! prepare )) && (( ${#hosts[@]} == 0 )); then
    die "--realtime-port requiere --prepare y --host (o prepare_dev.py)"
fi

command -v docker >/dev/null 2>&1 || die "docker no está en PATH"
docker compose version >/dev/null 2>&1 || die "docker compose no está disponible"

if (( prepare )) || (( ${#hosts[@]} > 0 )) || [[ ! -f "$ENV_FILE" ]]; then
    (( ${#hosts[@]} > 0 )) || die "falta $ENV_FILE; use --host <DNS> [--host <IP>]"
    prepare_args=(python3 -B "$ROOT/scripts/local/prepare_dev.py")
    for host in "${hosts[@]}"; do
        prepare_args+=(--host "$host")
    done
    if (( fixtures )); then
        prepare_args+=(--enable-development-fixtures)
    fi
    if [[ -n "$realtime_port" ]]; then
        prepare_args+=(--realtime-port "$realtime_port")
    fi
    run "${prepare_args[@]}"
fi

[[ -f "$ENV_FILE" ]] || die "falta $ENV_FILE. Ejecute:
  scripts/local/start_stack.sh --prepare --host <DNS>"
[[ -f "$CA_FILE" ]] || die "falta el certificado $CA_FILE"

project="$(sed -n 's/^COMPOSE_PROJECT_NAME=//p' "$ENV_FILE" | head -n 1 | tr -d "'\"")"
[[ "$project" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] \
    || die "COMPOSE_PROJECT_NAME inválido o ausente en $ENV_FILE"

compose=(docker compose --env-file "$ENV_FILE" --project-name "$project")

printf '==> Imágenes, bases y broker\n'
bases=( "${compose[@]}" up -d --wait )
if (( build )); then
    bases+=(--build)
fi
bases+=(postgres rabbitmq)
run "${bases[@]}"

printf '==> Migraciones y roles pendientes\n'
run "${compose[@]}" exec -T --user postgres \
    -e PGHOST=/var/run/postgresql -e PGUSER=postgres \
    postgres python3 -B /opt/prometeo/postgres/initialize.py

printf '==> Provisión AMQP\n'
run python3 -B "$ROOT/scripts/local/provision_identity_amqp.py" \
    --local-dir "$LOCAL_DIR" --project-name "$project" \
    --credentials-file "$LOCAL_DIR/rabbitmq/p2b.env"
run python3 -B "$ROOT/scripts/local/provision_operation_amqp.py" \
    --local-dir "$LOCAL_DIR" --project-name "$project" \
    --credentials-file "$LOCAL_DIR/rabbitmq/operation.env"

printf '==> Servicios\n'
up=( "${compose[@]}" --profile realtime up -d --wait )
if (( build )); then
    up+=(--build)
fi
run "${up[@]}"

api_origin="$(sed -n 's/^PUBLIC_API_ORIGIN=//p' "$ENV_FILE" | head -n 1 | tr -d "'\"")"
wss_origin="$(sed -n 's/^REALTIME_PUBLIC_ORIGIN=//p' "$ENV_FILE" | head -n 1 | tr -d "'\"")"
printf '\nStack iniciado.\n  API: %s\n  WSS: %s\n  Clientes: scripts/local/run_flutter.sh admin|operational\n' \
    "${api_origin:-?}" "${wss_origin:-?}"
