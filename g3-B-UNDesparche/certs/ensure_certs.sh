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
  gateway-client.crt gateway-client.key"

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
for entry in "users:users" "events:events" "inventory:inventory"; do
  name="${entry%%:*}"
  dns="${entry##*:}"
  echo "==> Certificado de servidor: $name (SAN=DNS:$dns)"
  printf "subjectAltName=DNS:%s\n" "$dns" > "${name}.ext"
  openssl genrsa -out "${name}.key" 2048
  openssl req -new -key "${name}.key" -subj "/CN=${dns}" -out "${name}.csr"
  openssl x509 -req -in "${name}.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -sha256 -days "$DAYS" -extfile "${name}.ext" -out "${name}.crt"
  rm -f "${name}.csr" "${name}.ext"
done

# Certificado de cliente del Gateway
echo "==> Certificado de cliente: gateway"
openssl genrsa -out gateway-client.key 2048
openssl req -new -key gateway-client.key -subj "/CN=gateway" -out gateway-client.csr
openssl x509 -req -in gateway-client.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days "$DAYS" -out gateway-client.crt
rm -f gateway-client.csr ca.srl

echo "==> Listo. Artefactos en $CERT_DIR:"
ls -1 ./*.crt ./*.key
