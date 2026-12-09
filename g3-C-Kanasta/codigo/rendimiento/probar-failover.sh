#!/usr/bin/env bash
# Stops one Catalog Service replica and checks that the balancer keeps answering.
# Run it from the "codigo" folder while the system (docker-compose.yml) is running:
#   ./rendimiento/probar-failover.sh

cd "$(dirname "$0")/.." || exit 1
URL=${URL:-http://localhost:8000/api/catalog/products}
REQUESTS=30

ask() {
  ok=0
  : > /tmp/kanasta-upstreams.txt
  for i in $(seq 1 $REQUESTS); do
    headers=$(curl -s -m 5 -D - -o /dev/null "$URL")
    echo "$headers" | grep -q "^HTTP/1.1 200" && ok=$((ok + 1))
    echo "$headers" | grep -i "x-catalog-upstream" | tr -d '\r' | sed 's/^[^:]*: //; s/ //g' >> /tmp/kanasta-upstreams.txt
  done
  echo "  Respuestas 200: $ok de $REQUESTS"
  echo "  Réplica que atendió (IP:puerto, cantidad):"
  sort /tmp/kanasta-upstreams.txt | uniq -c | awk '{print "    " $2 "  " $1}'
}

echo "Réplicas y sus IP:"
for replica in catalog-service-1 catalog-service-2 catalog-service-3; do
  ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$(docker compose ps -q $replica)")
  echo "  $replica: $ip"
done

echo
echo "1) Con las tres réplicas activas"
ask

echo
echo "2) Se detiene catalog-service-2 (falla simulada)"
docker compose stop catalog-service-2 >/dev/null 2>&1
ask

echo
echo "3) Se vuelve a iniciar catalog-service-2"
docker compose start catalog-service-2 >/dev/null 2>&1
sleep 12
ask
