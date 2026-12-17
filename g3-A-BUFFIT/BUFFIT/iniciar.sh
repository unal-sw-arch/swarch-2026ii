#!/usr/bin/env sh
set -u

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
cd "$SCRIPT_DIR" || exit 1

# Uso:
#   ./iniciar.sh          -> construye y levanta todo (bases, servicios y portal)
#   ./iniciar.sh stop     -> detiene todo (conserva los datos)
#   ./iniciar.sh reset    -> detiene todo y BORRA usuarios, pedidos e inventario
#   ./iniciar.sh logs     -> muestra los logs en vivo (Ctrl+C para salir)
# Requisitos: Docker y Docker Compose instalados y en ejecucion.

if ! command -v docker >/dev/null 2>&1; then
    echo "[ERROR] Docker no esta instalado."
    echo "  - macOS: instala Docker Desktop (https://www.docker.com/products/docker-desktop)"
    echo "  - Linux: instala Docker Engine + Compose plugin (https://docs.docker.com/engine/install/)"
    exit 1
fi

if ! docker info >/dev/null 2>&1; then
    echo "[ERROR] Docker no esta corriendo o tu usuario no tiene permisos."
    echo "  - macOS: abre Docker Desktop y espera a que inicie."
    echo "  - Linux: inicia el servicio (sudo systemctl start docker) y verifica permisos (grupo docker)."
    exit 1
fi

run_compose() {
    if docker compose version >/dev/null 2>&1; then
        docker compose "$@"
    elif command -v docker-compose >/dev/null 2>&1; then
        docker-compose "$@"
    else
        echo "[ERROR] No se encontro 'docker compose' ni 'docker-compose'."
        echo "Instala el plugin Docker Compose v2 o Docker Desktop."
        exit 1
    fi
}

check_health() {
    if command -v curl >/dev/null 2>&1; then
        curl -s -o /dev/null -f "http://localhost:8000/health" && curl -s -o /dev/null "http://localhost:3000"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O /dev/null "http://localhost:8000/health" && wget -q -O /dev/null "http://localhost:3000"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c "import urllib.request; urllib.request.urlopen('http://localhost:8000/health', timeout=2); urllib.request.urlopen('http://localhost:3000', timeout=2)" >/dev/null 2>&1
    else
        return 1
    fi
}

open_browser() {
    case "$(uname -s)" in
        Darwin)
            if command -v open >/dev/null 2>&1; then
                open "http://localhost:3000" >/dev/null 2>&1 || true
            fi
            ;;
        Linux)
            if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v xdg-open >/dev/null 2>&1; then
                xdg-open "http://localhost:3000" >/dev/null 2>&1 &
            fi
            ;;
    esac
}

SUBCMD="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"

case "$SUBCMD" in
    stop)
        echo "Deteniendo BUFF/T..."
        run_compose down
        exit $?
        ;;
    logs)
        run_compose logs -f
        exit $?
        ;;
    reset)
        echo "ATENCION: se borraran usuarios, pedidos e inventario."
        if [ "${NOPAUSE:-0}" != "1" ]; then
            printf "Continuar [s/N]? "
            read -r respuesta
            case "$respuesta" in
                s|S|y|Y|si|SI|yes|YES) ;;
                *) exit 0 ;;
            esac
        fi
        run_compose down -v
        ;;
esac

echo "========================================="
echo "Construyendo y levantando BUFF/T..."
echo "(la primera vez tarda varios minutos)"
echo "========================================="
if ! run_compose up --build -d; then
    echo "[ERROR] docker compose fallo. Revisa el mensaje de arriba."
    echo "Si dice \"port is already allocated\", otro programa usa uno de estos puertos:"
    echo "3000, 8000, 8002, 8003, 8004, 8005, 50051, 5432, 5433, 5434, 5672, 15672, 27018"
    exit 1
fi

echo "Esperando a que los servicios respondan..."
intentos=0
while ! check_health; do
    intentos=$((intentos + 1))
    if [ "$intentos" -ge 45 ]; then
        echo "[ERROR] Los servicios no respondieron a tiempo. Revisa con:  ./iniciar.sh logs"
        run_compose ps
        exit 1
    fi
    sleep 2
done

echo ""
echo "========================================="
echo "BUFF/T esta listo:  http://localhost:3000"
echo "========================================="
run_compose ps --format "table {{.Name}}\t{{.Status}}" 2>/dev/null || run_compose ps

if [ "${NOPAUSE:-0}" != "1" ]; then
    open_browser
fi

exit 0
