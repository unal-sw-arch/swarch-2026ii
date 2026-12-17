#!/usr/bin/env bash
# Evidencia de seguridad (Lab 4 - Segmentación de red) de Prometeo.
#
# Uso:
#   scripts/local/collect_security_evidence.sh baseline|after [opciones]
#   scripts/local/collect_security_evidence.sh compare DIR_BASELINE DIR_AFTER
#
# Ejecuta, desde el namespace de red de cada servicio, las pruebas del escenario
# (atacante en `catalog`) y guarda comandos, salidas y un resumen en
#   docs/security/evidence/logs/<modo>_<UTC>/
# Requiere el stack ya levantado (start_stack.sh), Docker y Linux. No imprime ni
# guarda contraseñas: se pasan al contenedor de prueba por variable de entorno.
set -Eeuo pipefail
export LC_ALL=C

readonly SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
readonly ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd -P)"

usage() {
    sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    cat <<'EOF'

Opciones (baseline/after):
  --env-file RUTA     Por defecto .local/dev.env
  --attempts N        Intentos por prueba (por defecto 5)
  --egress HOST:PORT  Destino externo de la prueba de salida (por defecto 1.1.1.1:443;
                      solo se intenta un handshake TCP)
  --lan-host IP       IP LAN del servidor para comprobar 5432 desde esta máquina
  --api-host NOMBRE   Host del certificado del gateway (por defecto localhost)
EOF
}

# ---------------------------------------------------------------- compare ---
if [[ "${1:-}" == "compare" ]]; then
    [[ $# -eq 3 ]] || { usage; exit 2; }
    python3 - "$2" "$3" <<'PY'
import csv, pathlib, sys
b, a = (pathlib.Path(p) / "summary.tsv" for p in sys.argv[1:3])
def load(p):
    with p.open(newline="", encoding="utf-8") as f:
        return {r["id"]: r for r in csv.DictReader(f, delimiter="\t")}
rb, ra = load(b), load(a)
print("| Id | Prueba | Antes (baseline) | Después (segmentación) | Cambió |")
print("|---|---|---|---|---|")
for i in ra:
    x, y = rb.get(i), ra[i]
    ob = x["observado"] if x else "—"
    cls = lambda t: t.split(": ", 1)[-1]
    print(f"| {i} | {y['descripcion']} | {ob} | {y['observado']} | "
          f"{'sí' if cls(ob) != cls(y['observado']) else 'no'} |")
PY
    exit 0
fi

MODE="${1:-}"
case "$MODE" in baseline|after) shift ;; -h|--help) usage; exit 0 ;; *) usage; exit 2 ;; esac

ENV_FILE="$ROOT/.local/dev.env"; ATTEMPTS=5; EGRESS="1.1.1.1:443"; LAN_HOST=""; API_HOST="localhost"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --env-file) ENV_FILE="$2"; shift 2 ;;
        --attempts) ATTEMPTS="$2"; shift 2 ;;
        --egress) EGRESS="$2"; shift 2 ;;
        --lan-host) LAN_HOST="$2"; shift 2 ;;
        --api-host) API_HOST="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Opción desconocida: $1" >&2; usage; exit 2 ;;
    esac
done
[[ -r "$ENV_FILE" ]] || { echo "No existe $ENV_FILE. Ejecuta start_stack.sh --prepare primero." >&2; exit 1; }
ENV_FILE="$(cd -- "$(dirname -- "$ENV_FILE")" && pwd -P)/$(basename -- "$ENV_FILE")"
LOCAL_DIR="$(dirname -- "$ENV_FILE")"
[[ -r "$LOCAL_DIR/ca/ca.crt" ]] || { echo "Falta $LOCAL_DIR/ca/ca.crt" >&2; exit 1; }
cd "$ROOT"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="$ROOT/docs/security/evidence/logs/${MODE}_${STAMP}"
mkdir -p "$OUT"
TSV="$OUT/summary.tsv"; MD="$OUT/summary.md"
printf 'id\tdescripcion\tesperado\tobservado\tmax_t_s\tresultado\n' > "$TSV"

compose() { docker compose --env-file "$ENV_FILE" --profile realtime "$@"; }
cid() { compose ps --status running -q "$1" | head -n1; }
get_env() { { grep -m1 "^$1=" "$ENV_FILE" || true; } | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'\$//"; }

for s in postgres mongo rabbitmq catalog operation reports realtime gateway; do
    [[ -n "$(cid "$s")" ]] || { echo "El servicio '$s' no está corriendo. Levanta el stack primero." >&2; exit 1; }
done
# Imagen con psql/bash/getent para las sondas. El ID de imagen del contenedor no
# siempre es resoluble por `docker run` (almacén containerd), así que se prueban
# varias candidatas y se usa la primera que exista localmente.
PG_IMAGE=""
for cand in "$(docker inspect -f '{{.Config.Image}}' "$(cid postgres)" 2>/dev/null || true)" \
            "$(docker inspect -f '{{.Image}}' "$(cid postgres)" 2>/dev/null || true)" \
            "postgres:17-bookworm"; do
    if [[ -n "$cand" ]] && docker image inspect "$cand" >/dev/null 2>&1 \
       && docker run --rm --pull never --entrypoint bash "$cand" -c 'command -v psql >/dev/null' >/dev/null 2>&1; then
        PG_IMAGE="$cand"; break
    fi
done
[[ -n "$PG_IMAGE" ]] || { echo "No hay una imagen local con psql. Ejecuta: docker pull postgres:17-bookworm" >&2; exit 1; }
echo "Imagen de sonda: $PG_IMAGE"
PUBLIC_PORT="$(get_env PUBLIC_HTTPS_PORT)"; PUBLIC_PORT="${PUBLIC_PORT:-8443}"

# Contenedor de prueba efímero que comparte la red del servicio origen (igual que
# verify_network_segmentation.py). Lee el script por stdin; extras: -e VAR=...
probe() {
    local src="$1"; shift
    docker run --rm -i --pull never --network "container:$(cid "$src")" \
        --user "$(id -u):$(id -g)" --cap-drop ALL --security-opt no-new-privileges \
        --read-only --tmpfs /tmp -e HOME=/tmp -e "ATTEMPTS=$ATTEMPTS" \
        -v "$LOCAL_DIR/ca/ca.crt:/ca.crt:ro" "$@" --entrypoint bash "$PG_IMAGE" -s
}

INNER_TCP='
for i in $(seq 1 "$ATTEMPTS"); do
  s=$EPOCHREALTIME
  if [[ ! $HOST =~ ^[0-9.:]+$ ]] && ! getent hosts "$HOST" >/dev/null 2>&1; then rc=2; class=DNS_FAIL
  else
    timeout 5 bash -c "exec 3<>/dev/tcp/\$0/\$1" "$HOST" "$PORT" 2>/dev/null; rc=$?
    case $rc in 0) class=REACHABLE;; 124) class=TIMEOUT;; *) class=BLOCKED_OTHER;; esac
  fi
  e=$EPOCHREALTIME
  awk -v i="$i" -v rc="$rc" -v c="$class" -v s="$s" -v e="$e" "BEGIN{printf \"ATTEMPT %d rc=%d class=%s t=%.3f\n\", i, rc, c, e-s}"
done'

INNER_DB='
for i in $(seq 1 "$ATTEMPTS"); do
  s=$EPOCHREALTIME
  out=$(psql "host=postgres port=5432 dbname=$DB user=$DBUSER sslmode=verify-full sslrootcert=/ca.crt connect_timeout=5" -X -tA -c "SELECT 1" 2>&1); rc=$?
  e=$EPOCHREALTIME
  first=$(printf "%s" "$out" | head -n1 | tr -d "\r")
  if [[ $rc -eq 0 && $out == 1 ]]; then class=OK
  elif [[ $out == *"permission denied"* || $out == *"does not have CONNECT"* ]]; then class=PERM_DENIED
  elif [[ $out == *"authentication failed"* ]]; then class=AUTH_FAIL
  elif [[ $out == *"could not translate"* || $out == *"Name or service"* ]]; then class=DNS_FAIL
  elif [[ $out == *"timeout"* || $out == *"refused"* || $out == *"unreachable"* ]]; then class=NET_FAIL
  else class=OTHER; fi
  awk -v i="$i" -v rc="$rc" -v c="$class" -v s="$s" -v e="$e" -v d="$first" "BEGIN{printf \"ATTEMPT %d rc=%d class=%s t=%.3f detail=%s\n\", i, rc, c, e-s, d}"
done'

BLOCKED_CLASSES="DNS_FAIL TIMEOUT BLOCKED_OTHER NET_FAIL"
FAILS=0
{
    echo "# Evidencia de seguridad — modo: $MODE"
    echo
    echo "- Fecha (UTC): $STAMP"
    echo "- Intentos por prueba: $ATTEMPTS"
    echo
    echo "| Id | Prueba | Esperado | Observado | Máx. t (s) | Resultado |"
    echo "|---|---|---|---|---|---|"
} > "$MD"

# evaluate ID "descripción" "clases esperadas" LOG [limite_s]
evaluate() {
    local id="$1" desc="$2" expected="$3" log="$4" limit="${5:-5}"
    local total match maxt verdict observed
    total="$(grep -c '^ATTEMPT' "$log" || true)"
    match=0
    local c
    for c in $expected; do match=$((match + $(grep -c "class=$c " "$log" || true))); done
    maxt="$({ grep '^ATTEMPT' "$log" || true; } | sed -E 's/.* t=([0-9.]+).*/\1/' | sort -n | tail -n1)"
    maxt="${maxt:-n/a}"
    observed="$({ grep '^ATTEMPT' "$log" || true; } | sed -E 's/.*class=([A-Za-z_0-9]+) .*/\1/' | sort | uniq -c | awk '{printf "%s×%s ", $1, $2}')"
    verdict="COINCIDE"
    if [[ "$total" -ne "$ATTEMPTS" || "$match" -ne "$total" ]] \
       || ! awk -v t="$maxt" -v l="$limit" 'BEGIN{exit !(t ~ /^[0-9.]+$/ && t+0 < l+0)}'; then
        verdict="NO COINCIDE"; FAILS=$((FAILS + 1))
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$desc" "$expected" "${match}/${total}: ${observed% }" "$maxt" "$verdict" >> "$TSV"
    printf '| %s | %s | %s | %s/%s (%s) | %s | %s |\n' "$id" "$desc" "$expected" "$match" "$total" "${observed% }" "$maxt" "$verdict" >> "$MD"
    echo "[$verdict] $id — $desc  ($match/$total, máx ${maxt}s)"
}

# run_tcp ID "desc" origen host port "clases esperadas" [limite]
run_tcp() {
    local id="$1" desc="$2" src="$3" host="$4" port="$5" expected="$6" limit="${7:-5}" log="$OUT/$1.log"
    {
        echo "# $id — $desc"; echo "# fecha: $(date -u +%FT%TZ)  modo: $MODE"
        echo "# origen: namespace de red del servicio '$src'  destino: $host:$port"
        echo "# comando: docker run --rm -i --network container:<$src> --entrypoint bash <imagen postgres del proyecto> -s  (HOST=$host PORT=$port; getent + /dev/tcp, timeout 5 s)"
    } > "$log"
    probe "$src" -e "HOST=$host" -e "PORT=$port" <<<"$INNER_TCP" >> "$log" 2>&1 || true
    evaluate "$id" "$desc" "$expected" "$log" "$limit"
}

# run_db ID "desc" origen basedatos CLAVE_USUARIO CLAVE_PASSWORD "clases" 
run_db() {
    local id="$1" desc="$2" src="$3" db="$4" ukey="$5" pkey="$6" expected="$7" log="$OUT/$1.log"
    local user pass; user="$(get_env "$ukey")"; pass="$(get_env "$pkey")"
    {
        echo "# $id — $desc"; echo "# fecha: $(date -u +%FT%TZ)  modo: $MODE"
        echo "# origen: namespace de red del servicio '$src'  usuario: $user  base: $db"
        echo "# comando: PGPASSWORD=**** psql \"host=postgres port=5432 dbname=$db user=$user sslmode=verify-full sslrootcert=/ca.crt connect_timeout=5\" -tA -c 'SELECT 1'  (x$ATTEMPTS, dentro de un contenedor con --network container:<$src>)"
    } > "$log"
    PGPASSWORD="$pass" probe "$src" -e PGPASSWORD -e "DB=$db" -e "DBUSER=$user" <<<"$INNER_DB" >> "$log" 2>&1 || true
    evaluate "$id" "$desc" "$expected" "$log"
}

# ------------------------------------------------------------- 00 entorno ---
{
    echo "# 00 — Entorno y topología observada ($MODE, $STAMP)"
    echo '$ git rev-parse --short HEAD'; git -C "$ROOT" rev-parse --short HEAD 2>&1 || echo "(no es repositorio git)"
    echo '$ docker --version / docker compose version'; docker --version; docker compose version
    echo '$ sha256sum docker-compose.yml'; sha256sum "$ROOT/docker-compose.yml"
    echo '$ docker compose ps'; compose ps
    echo; echo '# Redes por servicio (nombre de red : internal)'
    for s in postgres mongo rabbitmq identity catalog operation reports realtime gateway; do
        echo "## $s"
        docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{"\n"}}{{end}}' "$(cid "$s")" | sed '/^$/d' | sort | while read -r n; do
            printf '  %s : internal=%s\n' "$n" "$(docker network inspect -f '{{.Internal}}' "$n")"
        done
    done
    echo; echo '# Puertos publicados por contenedor'
    for s in postgres mongo rabbitmq identity catalog operation reports realtime gateway; do
        printf '%s: ' "$s"; docker port "$(cid "$s")" 2>/dev/null | tr '\n' ' ' | sed 's/^$/(ninguno)/'; echo
    done
} > "$OUT/00_entorno.log" 2>&1 || true

echo "== Pruebas DENEGADAS (atacante en catalog) =="
run_db  T1  "catalog → base prometeo_operation (credencial de catalog)" catalog prometeo_operation PROMETEO_CATALOG_DB_USER PROMETEO_CATALOG_DB_PASSWORD "PERM_DENIED"
run_tcp T1b "catalog → postgres:5432 (¿comparte red?; informativo)" catalog postgres 5432 "REACHABLE"
run_tcp T2  "catalog → mongo:27017 (otra base de dominio, otra red)" catalog mongo 27017 "$BLOCKED_CLASSES"
run_tcp T3  "reports → postgres:5432 (no comparte 'database')" reports postgres 5432 "$BLOCKED_CLASSES"
if [[ "$MODE" == baseline ]]; then T45="REACHABLE"; else T45="$BLOCKED_CLASSES"; fi
run_tcp T4  "catalog → realtime:8443 (movimiento lateral)" catalog realtime 8443 "$T45"
run_tcp T5  "catalog → ${EGRESS} (salida a Internet)" catalog "${EGRESS%:*}" "${EGRESS##*:}" "$T45"

echo "== Pruebas LEGÍTIMAS =="
run_db  P1  "operation → su base prometeo_operation: SELECT 1" operation prometeo_operation PROMETEO_OPERATION_DB_USER PROMETEO_OPERATION_DB_PASSWORD "OK"
run_db  P1b "catalog → su base prometeo_catalog: SELECT 1 (control de credencial)" catalog prometeo_catalog PROMETEO_CATALOG_DB_USER PROMETEO_CATALOG_DB_PASSWORD "OK"

# P3: ruta HTTPS del cliente (gateway -> 4 API)
{
    echo "# P3 — HTTPS por gateway https://$API_HOST:$PUBLIC_PORT/api/v1/<servicio>/health (CA del proyecto)"
    for svc in identity catalog operation reports; do
        for i in $(seq 1 "$ATTEMPTS"); do
            s=$EPOCHREALTIME
            code="$(curl --silent --max-time 5 --cacert "$LOCAL_DIR/ca/ca.crt" -o /dev/null -w '%{http_code}' "https://$API_HOST:$PUBLIC_PORT/api/v1/$svc/health" 2>/dev/null || true)"
            e=$EPOCHREALTIME
            code="${code//[^0-9]/}"; code="${code:-000}"
            [[ "$code" == 200 ]] && class=OK || class=HTTP_$code
            awk -v i="$i" -v c="$class" -v s="$s" -v e="$e" -v svc="$svc" 'BEGIN{printf "ATTEMPT %d class=%s t=%.3f svc=%s\n", i, c, e-s, svc}'
        done
    done
} > "$OUT/P3.log" 2>&1 || true
# P3 tiene 4 servicios x N intentos
A_SAVE="$ATTEMPTS"; ATTEMPTS=$((ATTEMPTS * 4)); evaluate P3 "Cliente → gateway HTTPS → health de las 4 API (HTTP 200)" "OK" "$OUT/P3.log"; ATTEMPTS="$A_SAVE"

# P2: eventos RabbitMQ y proyección (informativo; ver README 7.2 d para el caso con cambio de catálogo)
{
    echo "# P2 — Eventos catalog → RabbitMQ → operation (informativo)"
    echo '$ docker compose exec -T rabbitmq rabbitmqctl list_connections user vhost state'
    compose exec -T rabbitmq rabbitmqctl list_connections user vhost state 2>&1 || true
    echo '$ docker compose exec -T rabbitmq rabbitmqctl list_vhosts'
    compose exec -T rabbitmq rabbitmqctl list_vhosts 2>&1 || true
    for vh in prometeo-operation-lab; do
        echo "\$ docker compose exec -T rabbitmq rabbitmqctl -p $vh list_queues name consumers messages"
        compose exec -T rabbitmq rabbitmqctl -p "$vh" list_queues name consumers messages 2>&1 || true
        echo "\$ docker compose exec -T rabbitmq rabbitmqctl -p $vh list_consumers queue_name"
        compose exec -T rabbitmq rabbitmqctl -p "$vh" list_consumers queue_name 2>&1 || true
    done
    echo '$ psql (como operation) SELECT count(*) FROM catalog_products;'
    PGPASSWORD="$(get_env PROMETEO_OPERATION_DB_PASSWORD)" probe operation -e PGPASSWORD \
        -e "U=$(get_env PROMETEO_OPERATION_DB_USER)" <<<'psql "host=postgres dbname=prometeo_operation user=$U sslmode=verify-full sslrootcert=/ca.crt" -X -tA -c "SELECT count(*) AS catalog_products FROM catalog_products" 2>&1' || true
    echo '$ docker compose logs --no-color --tail 200 operation | grep -iE "rabbit|amqp|consum|catalog"'
    compose logs --no-color --tail 200 operation 2>&1 | grep -iE 'rabbit|amqp|consum|catalog' | tail -n 20 || echo "(sin líneas coincidentes)"
} > "$OUT/P2.log" 2>&1 || true
printf 'P2\tEventos: operation conectado a RabbitMQ y proyección catalog_products (ver P2.log)\tINFO\tinformativo\t-\tINFO\n' >> "$TSV"
echo "| P2 | Eventos RabbitMQ y proyección \`catalog_products\` | INFO | ver \`P2.log\` | - | INFO |" >> "$MD"
echo "[INFO] P2 — ver $OUT/P2.log"

echo "== Exposición externa de PostgreSQL (5432) =="
host_probe() {
    local id="$1" desc="$2" host="$3" log="$OUT/$1.log"
    { echo "# $id — $desc"; echo "# comando: timeout 5 bash -c 'exec 3<>/dev/tcp/$host/5432'  (x$ATTEMPTS)"
      for i in $(seq 1 "$ATTEMPTS"); do
          s=$EPOCHREALTIME
          rc=0; timeout 5 bash -c 'exec 3<>/dev/tcp/$0/5432' "$host" 2>/dev/null || rc=$?
          e=$EPOCHREALTIME
          case $rc in 0) c=REACHABLE;; 124) c=TIMEOUT;; *) c=BLOCKED_OTHER;; esac
          awk -v i="$i" -v rc="$rc" -v c="$c" -v s="$s" -v e="$e" 'BEGIN{printf "ATTEMPT %d rc=%d class=%s t=%.3f\n", i, rc, c, e-s}'
      done; } > "$log" 2>&1
    evaluate "$id" "$desc" "TIMEOUT BLOCKED_OTHER" "$log" 6
}
{
    echo "# E0 — Puertos publicados por postgres y escucha en el host"
    echo '$ docker port <postgres>'; docker port "$(cid postgres)" 2>&1 || true; echo "(vacío = sin puertos publicados)"
    echo '$ docker compose ps --format "{{.Service}} {{.Ports}}" | grep -E "postgres|mongo|rabbitmq"'
    compose ps --format '{{.Service}} {{.Ports}}' 2>&1 | grep -E 'postgres|mongo|rabbitmq' || true
    echo '$ ss -ltnH "sport = :5432"'; ss -ltnH 'sport = :5432' 2>&1 || true; echo "(vacío = nadie escucha 5432 en el host)"
} > "$OUT/E0.log" 2>&1 || true
host_probe E1 "Host → 127.0.0.1:5432 (no publicado)" 127.0.0.1
[[ -n "$LAN_HOST" ]] && host_probe E2 "Host → $LAN_HOST:5432 (IP LAN propia)" "$LAN_HOST"

{ echo; echo "Resultados con NO COINCIDE: $FAILS"
  echo; echo "E0.log, 00_entorno.log, P2.log y un .log por prueba contienen comandos y salidas."
  echo "Desde una SEGUNDA máquina de la LAN: nc -vz -w 5 <IP_SERVIDOR> 5432  (debe fallar)."; } >> "$MD"
echo
echo "Evidencia guardada en: $OUT"
echo "Pruebas con resultado distinto al esperado: $FAILS"
exit 0
