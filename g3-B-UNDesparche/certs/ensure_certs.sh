#!/bin/sh
#
# Genera el material criptográfico del Canal Seguro solo si falta. Lo ejecuta el
# servicio certs-init de Docker Compose, de modo que `docker compose up` deje todo
# listo sin pasos manuales. Idempotente: si ya existe, no regenera nada.
#
# Debe tener finales de línea LF: un CRLF rompe /bin/sh en el contenedor Alpine.
#
set -eu

CERT_DIR="${CERT_DIR:-/certs}"
cd "$CERT_DIR"

DAYS=825

REQUIRED="ca.crt ca.key \
  users.crt users.key events.crt events.key inventory.crt inventory.key \
  gateway-client.crt gateway-client.key \
  events-lb.pem events-lb-client.pem"

missing=0
for f in $REQUIRED; do
  [ -f "$f" ] || missing=1
done

if [ "$missing" -eq 0 ]; then
  echo "==> Certificados ya presentes en $CERT_DIR; no se regenera nada."
  exit 0
fi

echo "==> Falta material criptográfico; generando en $CERT_DIR"

openssl genrsa -out ca.key 4096
openssl req -x509 -new -nodes -key ca.key -sha256 -days "$DAYS" \
  -subj "/CN=UNDesparche Internal CA" -out ca.crt

# events incluye el SAN events-replica porque ambas réplicas comparten el cert.
for entry in "users:users" "events:events,events-replica" "inventory:inventory"; do
  name="${entry%%:*}"
  sans="${entry##*:}"
  echo "==> Certificado de servidor: $name (SAN=$sans)"
  san_line="subjectAltName="
  first=1
  OLDIFS="$IFS"; IFS=","
  for d in $sans; do
    if [ "$first" -eq 1 ]; then san_line="${san_line}DNS:${d}"; first=0
    else san_line="${san_line},DNS:${d}"; fi
  done
  IFS="$OLDIFS"
  cn="${sans%%,*}"
  printf "%s\n" "$san_line" > "${name}.ext"
  openssl genrsa -out "${name}.key" 2048
  openssl req -new -key "${name}.key" -subj "/CN=${cn}" -out "${name}.csr"
  openssl x509 -req -in "${name}.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -sha256 -days "$DAYS" -extfile "${name}.ext" -out "${name}.crt"
  rm -f "${name}.csr" "${name}.ext"
done

echo "==> Certificado de cliente: gateway"
openssl genrsa -out gateway-client.key 2048
openssl req -new -key gateway-client.key -subj "/CN=gateway" -out gateway-client.csr
openssl x509 -req -in gateway-client.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days "$DAYS" -out gateway-client.crt
rm -f gateway-client.csr

echo "==> Certificado de servidor del balanceador: events-lb (SAN=events-lb)"
printf "subjectAltName=DNS:events-lb\n" > events-lb.ext
openssl genrsa -out events-lb.key 2048
openssl req -new -key events-lb.key -subj "/CN=events-lb" -out events-lb.csr
openssl x509 -req -in events-lb.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days "$DAYS" -extfile events-lb.ext -out events-lb.crt
cat events-lb.crt events-lb.key > events-lb.pem
rm -f events-lb.csr events-lb.ext events-lb.crt events-lb.key

echo "==> Certificado de cliente del balanceador: events-lb-client"
openssl genrsa -out events-lb-client.key 2048
openssl req -new -key events-lb-client.key -subj "/CN=events-lb-client" -out events-lb-client.csr
openssl x509 -req -in events-lb-client.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days "$DAYS" -out events-lb-client.crt
cat events-lb-client.crt events-lb-client.key > events-lb-client.pem
rm -f events-lb-client.csr

rm -f ca.srl

echo "==> Listo. Artefactos en $CERT_DIR:"
ls -1 ./*.crt ./*.key ./*.pem
