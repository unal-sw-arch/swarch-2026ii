#!/bin/bash
# Samples CPU/memory of the containers in the recommendation path, plus the
# number of PostgreSQL connections, until it receives SIGTERM.
# usage: scripts/stats.sh <out.csv>
out="$1"
root="$(cd "$(dirname "$0")/../.." && pwd)"
ids="$(docker compose -f "$root/compose.yaml" ps -q api-gateway recommendation-service qdrant metadataba-db streaming-service)"
echo "ts,name,cpu,mem,pids" > "$out"
# Stop the running docker client with the loop, so no process is left behind.
trap 'pkill -P $$; exit' INT TERM
while true; do
  ts=$(date +%s)
  # shellcheck disable=SC2086
  docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}},{{.PIDs}}' $ids \
    2>/dev/null | sed "s/^/$ts,/" >> "$out"
  pg=$(docker exec metadataba-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "select count(*) from pg_stat_activity where datname=current_database()"' 2>/dev/null)
  echo "$ts,pg_connections,$pg,," >> "$out"
done
