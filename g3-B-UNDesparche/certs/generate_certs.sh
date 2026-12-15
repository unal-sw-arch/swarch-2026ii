#!/usr/bin/env bash
#
# Genera el material criptográfico del Canal Seguro interno de UNDesparche:
#   - Una CA interna de un solo nivel (ca.crt / ca.key)
#   - Un certificado de servidor por servicio de negocio, con SAN = nombre DNS
#     interno del servicio en Docker Compose (users / events / inventory)
#   - Un certificado de cliente para el API Gateway (gateway-client.*)
#
# Reproducible: borrar certs/*.crt y certs/*.key y volver a ejecutar regenera todo.
# Requiere openssl. En Windows puede usarse el de Git:
#   "C:\Program Files\Git\usr\bin\openssl.exe"
#
# Uso:
#   bash certs/generate_certs.sh
#
set -euo pipefail

# En Git Bash / MSYS (Windows), evita que los argumentos que empiezan por "/"
# (como -subj "/CN=...") se reescriban como rutas Windows.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL="*"

# Directorio donde vive este script (y donde se dejan los certificados).
CERT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$CERT_DIR"

DAYS=825
CA_SUBJECT="/CN=UNDesparche Internal CA"

# Servicios de negocio: "nombre_archivo:nombre_dns_SAN"
SERVICES=("users:users" "events:events" "inventory:inventory")

echo "==> Generando CA interna"
openssl genrsa -out ca.key 4096
openssl req -x509 -new -nodes -key ca.key -sha256 -days "$DAYS" \
  -subj "$CA_SUBJECT" -out ca.crt

# --- Certificados de servidor (uno por servicio de negocio) ---
for entry in "${SERVICES[@]}"; do
  name="${entry%%:*}"
  dns="${entry##*:}"
  echo "==> Generando certificado de servidor: $name (SAN=DNS:$dns)"

  # Archivo de extensión con el SAN. Se crea dentro de CERT_DIR (no en /tmp) para
  # que openssl lo abra correctamente también bajo Git Bash / MSYS en Windows.
  ext_file="${name}.ext"
  cat >"$ext_file" <<EOF
subjectAltName=DNS:$dns
EOF

  openssl genrsa -out "${name}.key" 2048
  openssl req -new -key "${name}.key" -subj "/CN=${dns}" -out "${name}.csr"
  openssl x509 -req -in "${name}.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -sha256 -days "$DAYS" -extfile "$ext_file" -out "${name}.crt"

  rm -f "${name}.csr" "$ext_file"
done

# --- Certificado de cliente del Gateway ---
echo "==> Generando certificado de cliente: gateway"
openssl genrsa -out gateway-client.key 2048
openssl req -new -key gateway-client.key -subj "/CN=gateway" -out gateway-client.csr
openssl x509 -req -in gateway-client.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -sha256 -days "$DAYS" -out gateway-client.crt
rm -f gateway-client.csr

# Limpia el archivo de número de serie de la CA.
rm -f ca.srl

echo
echo "==> Listo. Artefactos en: $CERT_DIR"
ls -1 ./*.crt ./*.key
