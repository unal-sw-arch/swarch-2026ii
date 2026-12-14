#!/usr/bin/env bash
# Ejecuta el stack y las herramientas del Lab 5 dentro de un contenedor.
# En el host solo se necesitan Docker (Engine + Compose v2) y bash.
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLS_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"
readonly SCRIPT_DIR TOOLS_ROOT
readonly DOCKERFILE_DIR="$SCRIPT_DIR/docker"
readonly ENV_SCRIPTS="$TOOLS_ROOT/laboratory_05/environment"

usage() {
    cat <<'EOF'
Uso: laboratory_05/environment/lab05-docker.sh [opciones] COMANDO [argumentos]

Construye (una vez) la imagen prometeo-lab05-tools y ejecuta el COMANDO dentro
de ella, con el socket de Docker, red del host y el repositorio montado en la
misma ruta que en el host. Los archivos que se crean quedan a nombre del
usuario que ejecuta el script (no se permite root).

Comandos:
  start-stack ARGS   bash scripts/local/start_stack.sh ARGS (en --stack-dir)
  compose ARGS       docker compose --env-file .local/dev.env ARGS (ps, logs…)
  smoke-lb ARGS      laboratory_05/smoke_load_balancer.py ARGS
  seed ARGS          seed_load_data.py
  snapshot ARGS      db_snapshot.py (backup | verify DIR | restore DIR --yes)
  monitor ARGS       monitor.py
  smoke-wss ARGS     smoke_realtime.py
  collect ARGS       collect_environment.py
  check-jmeter ARGS  check_jmeter_host.py
  check-readme ARGS  check_readme.py
  test               pruebas de laboratory_05/environment/tests
  shell              bash dentro del contenedor
  build              solo construye la imagen

Opciones (antes del comando):
  --stack-dir DIR    Copia del repositorio que levanta el stack (por defecto,
                     la de este script). Se puede usar un worktree para las
                     herramientas y otra copia en df3cf1e para el stack.
  --server-ip IP     Resuelve el nombre del servidor a IP dentro del
                     contenedor (máquina de JMeter). Sin esta opción, en el
                     servidor el nombre resuelve a 127.0.0.1.
  --host-name NOMBRE Nombre del servidor si no hay .local/dev.env (prometeo).
  --dry-run          Muestra la orden docker sin ejecutarla.
  -h, --help         Esta ayuda.

Variables:
  PROMETEO_LAB05_ADMIN_PASSWORD  se pasa al contenedor si existe.
  PROMETEO_LAB05_TOOLS_IMAGE     usa esta imagen en lugar de construir la propia.
EOF
}

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

stack_dir="$TOOLS_ROOT"
server_ip=""
host_name=""
dry_run=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --stack-dir) [[ $# -ge 2 ]] || die "--stack-dir requiere un valor"; stack_dir="$2"; shift 2 ;;
        --server-ip) [[ $# -ge 2 ]] || die "--server-ip requiere un valor"; server_ip="$2"; shift 2 ;;
        --host-name) [[ $# -ge 2 ]] || die "--host-name requiere un valor"; host_name="$2"; shift 2 ;;
        --dry-run) dry_run=1; shift ;;
        --) shift; break ;;
        -*) die "opción desconocida: $1 (use --help)" ;;
        *) break ;;
    esac
done

[[ $# -ge 1 ]] || { usage >&2; exit 2; }
command_name="$1"
shift

[[ -d "$stack_dir" ]] || die "no existe --stack-dir $stack_dir"
stack_dir="$(cd -- "$stack_dir" && pwd -P)"

uid="$(id -u)"
gid="$(id -g)"
(( uid != 0 )) || die "no ejecute como root; use un usuario del grupo docker"
command -v docker >/dev/null 2>&1 || die "docker no está en PATH"

origin_host() {
    printf '%s' "$1" | sed -E 's#^[a-z]+://\[?([^]/:]+)\]?(:[0-9]+)?/?$#\1#'
}

# Nombre del servidor: el de --origin en check-jmeter (máquina de JMeter) o el
# de PUBLIC_API_ORIGIN si el stack ya está preparado.
if [[ -z "$host_name" && "$command_name" == "check-jmeter" ]]; then
    previous=""
    for argument in "$@"; do
        [[ "$previous" == "--origin" ]] && host_name="$(origin_host "$argument")"
        [[ "$argument" == --origin=* ]] && host_name="$(origin_host "${argument#--origin=}")"
        previous="$argument"
    done
fi
if [[ -z "$host_name" ]]; then
    env_file="$stack_dir/.local/dev.env"
    if [[ -r "$env_file" ]]; then
        host_name="$(origin_host "$(sed -n 's/^PUBLIC_API_ORIGIN=//p' "$env_file" \
            | head -n 1 | tr -d "'\"")")"
    fi
fi
host_name="${host_name:-prometeo}"

image_tag() {
    local digest
    digest="$(sha256sum < "$DOCKERFILE_DIR/Dockerfile" | cut -c1-12)"
    printf 'prometeo-lab05-tools:%s' "$digest"
}
# PROMETEO_LAB05_TOOLS_IMAGE permite usar una imagen ya construida o importada
# (servidor sin acceso al registro); en ese caso no se construye nada.
IMAGE="${PROMETEO_LAB05_TOOLS_IMAGE:-$(image_tag)}"
readonly IMAGE

ensure_image() {
    if [[ -n "${PROMETEO_LAB05_TOOLS_IMAGE:-}" ]]; then
        return 0
    fi
    if (( dry_run )); then
        printf '+ docker build --tag %q %q\n' "$IMAGE" "$DOCKERFILE_DIR"
        return 0
    fi
    if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
        printf '==> Construyendo %s (solo la primera vez)\n' "$IMAGE" >&2
        docker build --tag "$IMAGE" "$DOCKERFILE_DIR" >&2
    fi
}

case "$command_name" in
    start-stack) inner=(bash scripts/local/start_stack.sh "$@") ;;
    compose) inner=(docker compose --env-file .local/dev.env "$@") ;;
    smoke-lb) inner=(python3 -B "$TOOLS_ROOT/laboratory_05/smoke_load_balancer.py" "$@") ;;
    seed) inner=(python3 -B "$ENV_SCRIPTS/seed_load_data.py" --stack-dir "$stack_dir" "$@") ;;
    snapshot) inner=(python3 -B "$ENV_SCRIPTS/db_snapshot.py" --stack-dir "$stack_dir" "$@") ;;
    monitor) inner=(python3 -B "$ENV_SCRIPTS/monitor.py" --stack-dir "$stack_dir" "$@") ;;
    smoke-wss) inner=(python3 -B "$ENV_SCRIPTS/smoke_realtime.py" --stack-dir "$stack_dir" "$@") ;;
    collect) inner=(python3 -B "$ENV_SCRIPTS/collect_environment.py" --stack-dir "$stack_dir" "$@") ;;
    check-jmeter) inner=(python3 -B "$ENV_SCRIPTS/check_jmeter_host.py" "$@") ;;
    check-readme) inner=(python3 -B "$ENV_SCRIPTS/check_readme.py" "$@") ;;
    test) inner=(python3 -B -m unittest discover -s "$ENV_SCRIPTS/tests" -v "$@") ;;
    shell) inner=(bash "$@") ;;
    build) ensure_image; exit 0 ;;
    *) die "comando desconocido: $command_name (use --help)" ;;
esac

# Los comandos del stack trabajan en --stack-dir; los que solo reciben archivos
# por argumento (CA, README) trabajan en el directorio actual.
workdir="$stack_dir"
case "$command_name" in
    check-jmeter|check-readme) workdir="$(pwd -P)" ;;
esac

run=(docker run --rm --init --network host
     --user "$uid:$gid"
     --volume "$stack_dir:$stack_dir"
     --workdir "$workdir")

# El socket de Docker da control total del daemon: solo en máquinas de pruebas.
socket=/var/run/docker.sock
if [[ -S "$socket" ]]; then
    run+=(--volume "$socket:$socket" --group-add "$(stat -c %g "$socket")")
fi
# Las herramientas pueden venir de otra copia (worktree) y los archivos
# indicados por argumento suelen estar en el directorio actual.
for directory in "$TOOLS_ROOT" "$(pwd -P)"; do
    if [[ "$directory" != "$stack_dir" && "$directory" != "$stack_dir"/* ]]; then
        run+=(--volume "$directory:$directory")
    fi
done
# collect_environment.py debe describir el sistema del host, no el de la imagen.
if [[ -r /etc/os-release ]]; then
    run+=(--volume /etc/os-release:/host/os-release:ro --env PROMETEO_HOST_OS_RELEASE=/host/os-release)
fi
# Con red del host, el contenedor hereda /etc/hosts del host; --add-host fija
# además el nombre del servidor (127.0.0.1 en el propio servidor).
if [[ -n "$server_ip" ]]; then
    run+=(--add-host "$host_name:$server_ip")
elif [[ "$command_name" != "check-jmeter" && "$host_name" != "localhost" \
        && ! "$host_name" =~ ^[0-9.]+$ && "$host_name" != *:* ]]; then
    run+=(--add-host "$host_name:127.0.0.1")
fi
if [[ -n "${PROMETEO_LAB05_ADMIN_PASSWORD:-}" ]]; then
    run+=(--env PROMETEO_LAB05_ADMIN_PASSWORD)
fi
if [[ -t 0 && -t 1 ]]; then
    run+=(--interactive --tty)
else
    run+=(--interactive)
fi

ensure_image
run+=("$IMAGE" "${inner[@]}")
if (( dry_run )); then
    printf '+'
    printf ' %q' "${run[@]}"
    printf '\n'
    exit 0
fi
exec "${run[@]}"
