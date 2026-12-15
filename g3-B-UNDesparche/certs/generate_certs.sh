#!/usr/bin/env bash
#
# Genera manualmente el material criptográfico del Canal Seguro interno. En
# despliegue con Docker Compose no hace falta ejecutarlo: el servicio certs-init
# genera lo que falte al hacer `docker compose up`.
#
#   bash certs/generate_certs.sh
#
set -euo pipefail

# En Git Bash / MSYS (Windows), evita que -subj "/CN=..." se reescriba como ruta.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL="*"

CERT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$CERT_DIR"

DAYS=825
CA_SUBJECT="/CN=UNDesparche Internal CA"

# "nombre_archivo:SAN_separado_por_comas"; events incluye events-replica porque
# ambas réplicas comparten el certificado.
SERVICES=("users:users" "events:events,events-replica" "inventory:inventory")

echo "==> Generando CA interna"
openssl genrsa -out ca.key 4096
openssl req -x509 -new -nodes -key ca.key -sha256 -days "$DAYS" \
  -subj "$CA_SUBJECT" -out ca.crt

for entry in "${SERVICES[@]}"; do
  name="${entry%%:*}"
  sans="${entry##*:}"
  echo "==> Generando certificado de servidor: $name (SAN=$sans)"
  san_line="subjectAltName="
  first=1
  IFS=',' read -ra parts <<< "$sans"
  for d in "${parts[@]}"; do
    if [ "$first" -eq 1 ]; then san_line="${san_line}DNS:${d}"; first=0
    else san_line="${san_line},DNS:${d}"; fi
  done
  cn="${parts[0]}"
  ext_file="${name}.ext"
  printf "%s\n" "$san_line" > "$ext_file"
  openssl genrsa -out "${name}.key" 2048
  openssl req -new -key "${name}.key" -subj "/CN=${cn}" -out "${name}.csr"
  openssl x509 -req -in "${name}.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -sha256 -days "$DAYS" -extfile "$ext_file" -out "${name}.crt"
  rm -f "${name}.csr" "$ext_file"
done

echo "==> Generando certificado de cliente: gateway"
openssl genrsa -out gateway-client.key 2048
openssl req -new -key gateway-client.key -subj "/CN=gateway" -out gateway-client.csr
openssl x509 -req -in gateway-client.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days "$DAYS" -out gateway-client.crt
rm -f gateway-client.csr

echo "==> Generando certificado de servidor del balanceador: events-lb (SAN=events-lb)"
printf "subjectAltName=DNS:events-lb\n" > events-lb.ext
openssl genrsa -out events-lb.key 2048
openssl req -new -key events-lb.key -subj "/CN=events-lb" -out events-lb.csr
openssl x509 -req -in events-lb.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days "$DAYS" -extfile events-lb.ext -out events-lb.crt
cat events-lb.crt events-lb.key > events-lb.pem
rm -f events-lb.csr events-lb.ext events-lb.crt events-lb.key

echo "==> Generando certificado de cliente del balanceador: events-lb-client"
openssl genrsa -out events-lb-client.key 2048
openssl req -new -key events-lb-client.key -subj "/CN=events-lb-client" -out events-lb-client.csr
openssl x509 -req -in events-lb-client.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days "$DAYS" -out events-lb-client.crt
cat events-lb-client.crt events-lb-client.key > events-lb-client.pem
rm -f events-lb-client.csr

rm -f ca.srl

echo
echo "==> Listo. Artefactos en: $CERT_DIR"
ls -1 ./*.crt ./*.key ./*.pem
