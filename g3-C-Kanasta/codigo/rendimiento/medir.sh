#!/usr/bin/env bash
# Runs the JMeter plan (catalogo.jmx) against the API Gateway for one phase.
# Run it from the "codigo" folder while the system is running:
#   ./rendimiento/medir.sh antes      (with docker-compose.base.yml)
#   ./rendimiento/medir.sh despues    (with docker-compose.yml)
# Optional variables: RUNS (default 3), LEVELS, RAMP and STEADY (seconds).

cd "$(dirname "$0")/.." || exit 1

phase=$1
if [ "$phase" != "antes" ] && [ "$phase" != "despues" ]; then
  echo "Uso: ./rendimiento/medir.sh antes|despues"
  exit 1
fi

RUNS=${RUNS:-3}
LEVELS=${LEVELS:-"1 10 25 50 100 200 500"}
RAMP=${RAMP:-30}
STEADY=${STEADY:-60}
JMETER_IMAGE=alpine/jmeter:5.6.3
OUT="$PWD/../documentacion/lab05-rendimiento/evidencias/$phase"
mkdir -p "$OUT"

# The application gets CPUs 0-5 and JMeter gets CPUs 6-7, so they do not compete.
docker update --cpuset-cpus 0-5 $(docker ps -q --filter label=com.docker.compose.project=kanasta) >/dev/null

jmeter() {
  local name=$1 users=$2 ramp=$3 duration=$4
  rm -f "$OUT/$name.jtl" "$OUT/$name.jtl.gz"
  docker run --rm --network host --cpuset-cpus 6,7 -e JVM_ARGS="-Xms1g -Xmx1g" \
    -v "$PWD/rendimiento:/plan:ro" -v "$OUT:/out" "$JMETER_IMAGE" \
    -n -t /plan/catalogo.jmx -l "/out/$name.jtl" \
    -Jusers="$users" -Jramp="$ramp" -Jduration="$duration" \
    -Jjmeter.save.saveservice.response_message=false -Jjmeter.save.saveservice.thread_name=false \
    -Jjmeter.save.saveservice.data_type=false -Jjmeter.save.saveservice.bytes=false \
    -Jjmeter.save.saveservice.sent_bytes=false -Jjmeter.save.saveservice.url=false \
    -Jjmeter.save.saveservice.latency=false -Jjmeter.save.saveservice.idle_time=false \
    -Jjmeter.save.saveservice.connect_time=false >/dev/null
  gzip -f "$OUT/$name.jtl"
}

# CPU and memory of every container in the middle of the steady window
snapshot() {
  sleep $((RAMP + STEADY / 2))
  docker stats --no-stream --format "{{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}" \
    $(docker ps -q --filter label=com.docker.compose.project=kanasta) | sort > "$OUT/$1-recursos.txt"
}

{
  echo "Fecha: $(date '+%Y-%m-%d %H:%M:%S %z')"
  echo "Equipo: $(uname -srm), $(nproc) CPU, $(free -h | awk '/Mem:/ {print $2}') RAM"
  echo "Docker: $(docker version --format '{{.Server.Version}}')"
  echo "JMeter: $JMETER_IMAGE (CPU 6-7), aplicación en CPU 0-5"
  echo "Rampa: ${RAMP}s, ventana estable: ${STEADY}s, corridas por nivel: $RUNS"
  echo "Niveles: $LEVELS"
  echo
  docker ps --filter label=com.docker.compose.project=kanasta --format "{{.Names}}\t{{.Image}}\t{{.Status}}" | sort
} > "$OUT/entorno.txt"

echo "== Calentamiento (10 usuarios, 30 s, no se analiza)"
jmeter calentamiento 10 5 30
rm -f "$OUT/calentamiento.jtl.gz"

for run in $(seq 1 "$RUNS"); do
  for users in $LEVELS; do
    name="${users}u-corrida$run"
    echo "== $phase: $users usuarios, corrida $run"
    snapshot "$name" &
    jmeter "$name" "$users" "$RAMP" $((RAMP + STEADY))
    wait
    sleep 5
  done
done

echo "Listo. Resultados en $OUT"
