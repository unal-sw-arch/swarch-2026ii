#!/usr/bin/env bash
# Lanza un cliente Flutter contra el entorno local ya preparado y arrancado.
set -euo pipefail

readonly SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
readonly LOCAL_DIR="${PROMETEO_LOCAL_DIR:-$PROJECT_ROOT/.local}"
readonly ENV_FILE="$LOCAL_DIR/dev.env"
readonly CA_FILE="$LOCAL_DIR/ca/ca.crt"

usage() {
    cat <<'EOF'
Uso: scripts/local/run_flutter.sh <admin|operational> [opciones] [-- args de flutter]

Opciones:
  -d, --device NOMBRE   Dispositivo de Flutter (por defecto: linux)
      --dry-run         Muestra la orden sin ejecutarla ni comprobar el servidor
  -h, --help            Muestra esta ayuda

Requiere .local/dev.env y .local/ca/ca.crt generados con prepare_dev.py,
y el servidor local arrancado con docker compose.
EOF
}

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

client_dir() {
    case "$1" in
        admin) printf '%s\n' "$PROJECT_ROOT/apps/admin_client" ;;
        operational) printf '%s\n' "$PROJECT_ROOT/apps/operational_client" ;;
        *) die "cliente desconocido: $1 (use admin u operational)" ;;
    esac
}

require_material() {
    [[ -f "$ENV_FILE" ]] || die "falta $ENV_FILE. Ejecute desde la raíz:
  python3 -B scripts/local/prepare_dev.py --host <IP-LAN> --enable-development-fixtures"
    [[ -f "$CA_FILE" ]] || die "falta el certificado $CA_FILE"
}

api_origin() {
    local origin
    origin="$(sed -n 's/^PUBLIC_API_ORIGIN=//p' "$ENV_FILE" | head -n 1 | tr -d "'\"")"
    [[ -n "$origin" ]] || die "PUBLIC_API_ORIGIN ausente en $ENV_FILE"
    [[ "$origin" == https://* ]] || die "PUBLIC_API_ORIGIN debe usar https: $origin"
    printf '%s\n' "$origin"
}

realtime_origin() {
    local origin
    origin="$(sed -n 's/^REALTIME_PUBLIC_ORIGIN=//p' "$ENV_FILE" | head -n 1 | tr -d "'\"")"
    [[ -n "$origin" ]] || die "REALTIME_PUBLIC_ORIGIN ausente en $ENV_FILE"
    [[ "$origin" == wss://* ]] || die "REALTIME_PUBLIC_ORIGIN debe usar wss: $origin"
    printf '%s\n' "$origin"
}

server_ready() {
    python3 - "$1" "$CA_FILE" <<'EOF'
import ssl
import sys
import urllib.request

origin, ca_file = sys.argv[1], sys.argv[2]
context = ssl.create_default_context(cafile=ca_file)
request = urllib.request.Request(origin + "/health")
with urllib.request.urlopen(request, timeout=5, context=context) as response:
    sys.exit(0 if response.status == 200 else 1)
EOF
}

ca_base64() {
    python3 - "$CA_FILE" <<'EOF'
import base64
import sys

with open(sys.argv[1], "rb") as certificate:
    sys.stdout.write(base64.b64encode(certificate.read()).decode())
EOF
}

command -v flutter >/dev/null 2>&1 || die "flutter no está en PATH"

client="${1:-}"
[[ -n "$client" ]] || { usage >&2; exit 2; }
shift

case "$client" in
    -h|--help) usage; exit 0 ;;
esac

device="linux"
dry_run=0
extra=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        -d|--device) [[ $# -ge 2 ]] || die "$1 requiere un valor"; device="$2"; shift 2 ;;
        --dry-run) dry_run=1; shift ;;
        --) shift; extra+=("$@"); break ;;
        *) extra+=("$1"); shift ;;
    esac
done

target="$(client_dir "$client")"
[[ -d "$target" ]] || die "no existe $target"
require_material
origin="$(api_origin)"
wss="$(realtime_origin)"

case "$device" in
    chrome|web-server|edge|firefox)
        printf 'Aviso: en web el certificado debe confiarse en el navegador; PROMETEO_CA_CERT_BASE64 no aplica.\n' >&2
        defines=(
            "--dart-define=RESTAURANT_API_URL=$origin"
            "--dart-define=REALTIME_PUBLIC_ORIGIN=$wss"
        )
        ;;
    *)
        defines=(
            "--dart-define=RESTAURANT_API_URL=$origin"
            "--dart-define=REALTIME_PUBLIC_ORIGIN=$wss"
            "--dart-define=PROMETEO_CA_CERT_BASE64=$(ca_base64)"
        )
        ;;
esac

if [[ "$dry_run" -eq 1 ]]; then
    shown=()
    for value in "${defines[@]}"; do
        if [[ "$value" == --dart-define=PROMETEO_CA_CERT_BASE64=* ]]; then
            value='--dart-define=PROMETEO_CA_CERT_BASE64=<ca-local>'
        fi
        shown+=("$value")
    done
    printf 'cd %q\nflutter run -d %q' "$target" "$device"
    for value in "${shown[@]}" "${extra[@]}"; do
        printf " '%s'" "$value"
    done
    printf '\n'
    exit 0
fi

api_host="${origin#*://}"
api_host="${api_host%%/*}"
api_host="${api_host%%:*}"
if ! getent hosts "$api_host" >/dev/null 2>&1; then
    printf 'Aviso: %s no resuelve por DNS; el cliente lo buscará por UDP en la LAN.\n' \
        "$api_host" >&2
elif ! server_ready "$origin"; then
    die "el servidor no responde en $origin/health. Arránquelo con:
  scripts/local/start_stack.sh"
fi

cd -- "$target"
exec flutter run -d "$device" "${defines[@]}" "${extra[@]}"
