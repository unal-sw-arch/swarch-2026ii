#!/usr/bin/env bash
# Checks which network paths are open between the Kanasta containers.
# Run it from the "codigo" folder while the system is running:
#   ./seguridad/verificar-segmentacion.sh
# Each test opens a TCP connection from inside a real container (3 s timeout).

cd "$(dirname "$0")/.." || exit 1

passed=0
failed=0

# Tries a TCP connection from a container, by name and by every IP of the target
connects() {
  local from=$1 host=$2 port=$3
  local targets="$host"
  local container
  container=$(docker compose ps -q "$host" 2>/dev/null)
  if [ -n "$container" ]; then
    targets="$host $(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$container")"
  fi
  for target in $targets; do
    if docker compose exec -T "$from" sh -c "
      if command -v nc >/dev/null; then nc -z -w 3 $target $port;
      else python3 -c 'import socket,sys; socket.create_connection((sys.argv[1], int(sys.argv[2])), 3)' $target $port; fi
    " >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

check() {
  local expected=$1 from=$2 host=$3 port=$4
  local result="bloqueado"
  if [ "$from" = "host" ]; then
    curl -s -m 3 -o /dev/null "http://localhost:$port" && result="permitido"
  elif connects "$from" "$host" "$port"; then
    result="permitido"
  fi
  if [ "$result" = "$expected" ]; then
    passed=$((passed + 1)); mark="OK   "
  else
    failed=$((failed + 1)); mark="FALLA"
  fi
  printf "[%s] %-22s -> %-24s esperado: %-10s obtenido: %s\n" "$mark" "$from" "$host:$port" "$expected" "$result"
}

echo "== Caminos permitidos =="
check permitido web                   api-gateway           8000
check permitido admin-desktop         api-gateway           8000
check permitido api-gateway           catalog-lb            8001
check permitido api-gateway           orders-service        8002
check permitido api-gateway           image-provider        8003
check permitido api-gateway           accounts-service      8004
check permitido api-gateway           notifications-service 8005
check permitido orders-service        catalog-lb            8001
check permitido notifications-service catalog-lb            8001
check permitido catalog-lb            catalog-service-1     8001
check permitido catalog-lb            catalog-service-3     8001
check permitido catalog-service-1     catalog-db            5432
check permitido catalog-service-2     catalog-db            5432
check permitido accounts-service      accounts-db           5432
check permitido orders-service        orders-db             27017
check permitido notifications-service notifications-db      27017
check permitido orders-service        message-broker        5672
check permitido accounts-service      message-broker        5672
check permitido notifications-service message-broker        5672
check permitido notifications-service api.resend.com        443

echo
echo "== Caminos que deben estar bloqueados =="
check bloqueado web                   catalog-db            5432
check bloqueado web                   catalog-lb            8001
check bloqueado api-gateway           catalog-service-1     8001
check bloqueado orders-service        catalog-service-2     8001
check bloqueado api-gateway           catalog-db            5432
check bloqueado api-gateway           accounts-db           5432
check bloqueado api-gateway           orders-db             27017
check bloqueado api-gateway           notifications-db      27017
check bloqueado api-gateway           message-broker        5672
check bloqueado image-provider        accounts-db           5432
check bloqueado image-provider        message-broker        5672
check bloqueado catalog-service-1     accounts-db           5432
check bloqueado catalog-service-2     orders-db             27017
check bloqueado orders-service        accounts-db           5432
check bloqueado accounts-service      catalog-db            5432
check bloqueado notifications-service accounts-db           5432
check bloqueado catalog-service-3     api.resend.com        443
check bloqueado catalog-lb            catalog-db            5432
check bloqueado accounts-service      api.resend.com        443
check bloqueado host                  "localhost"           15672

echo
echo "Resultado: $passed pruebas como se esperaba, $failed con diferencias."
[ "$failed" -eq 0 ]
