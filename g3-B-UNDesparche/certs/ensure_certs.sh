#!/bin/sh
#
# Genera el material criptográfico del Canal Seguro SOLO si falta. Pensado para
# ejecutarse dentro de un contenedor init de Docker Compose (imagen con openssl),
# de modo que `docker compose up` deje todo listo sin pasos manuales.
#
# Idempotente: si ya existen todos los artefactos, no regenera nada (así no rompe
# un stack en marcha ni invalida certificados ya cargados por los servicios).
#
# A diferencia de generate_certs.sh (pensado para ejecutarse a mano, incluso con
# el openssl de Git Bash en Windows), este script usa /bin/sh y el openssl de la
# imagen del contenedor.
#
set -eu

CERT_DIR="${CERT_DIR:-/certs}"
cd "$CERT_DIR"

DAYS=825

# Lista de artefactos que deben existir para considerar el material completo.
REQUIRED="ca.crt ca.key \
  users.crt users.key events.crt events.key inventory.crt inventory.key \
  events-lb.crt events-lb.key gateway-client.crt gateway-client.key \
  events-lb-client.crt events-lb-client.key events-lb.pem events-lb-client.pem"

missing=0
for f in $REQUIRED; do
  [ -f "$f" ] || missing=1
done

if [ "$missing" -eq 0 ]; then
  echo "==> Certificados ya presentes en $CERT_DIR; no se regenera nada."
  exit 0
fi

echo "==> Falta material criptográfico; generando en $CERT_DIR"

# CA interna
openssl genrsa -out ca.key 4096
openssl req -x509 -new -nodes -key ca.key -sha256 -days "$DAYS" \
  -subj "/CN=UNDesparche Internal CA" -out ca.crt

# Certificado de servidor por servicio (SAN = nombre DNS interno en Compose)
for entry in "users:users" "events:events" "inventory:inventory" "events-lb:events-lb"; do
  name="${entry%%:*}"
  dns="${entry##*:}"
  echo "==> Certificado de servidor: $name (SAN=DNS:$dns)"
  if [ "$name" = "events" ]; then
    printf 'subjectAltName=DNS:events,DNS:events-replica\n' > "${name}.ext"
  else
    printf 'subjectAltName=DNS:%s\n' "$dns" > "${name}.ext"
  fi
  openssl genrsa -out "${name}.key" 2048
  openssl req -new -key "${name}.key" -subj "/CN=${dns}" -out "${name}.csr"
  openssl x509 -req -in "${name}.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -sha256 -days "$DAYS" -extfile "${name}.ext" -out "${name}.crt"
  rm -f "${name}.csr" "${name}.ext"
done

# Certificados de cliente del Gateway y de HAProxy hacia Events
for entry in "gateway-client:gateway" "events-lb-client:events-lb-client"; do
  name="${entry%%:*}"
  common_name="${entry##*:}"
  echo "==> Certificado de cliente: $name (CN=$common_name)"
  openssl genrsa -out "${name}.key" 2048
  openssl req -new -key "${name}.key" -subj "/CN=${common_name}" -out "${name}.csr"
  openssl x509 -req -in "${name}.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -sha256 -days "$DAYS" -out "${name}.crt"
  rm -f "${name}.csr"
done

# HAProxy recibe el certificado y la clave en un único PEM para cada lado TLS.
cat events-lb.crt events-lb.key > events-lb.pem
cat events-lb-client.crt events-lb-client.key > events-lb-client.pem
rm -f ca.srl

echo "==> Listo. Artefactos en $CERT_DIR:"
ls -1 ./*.crt ./*.key
