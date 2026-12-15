#!/usr/bin/env bash
#
# Genera el material criptográfico del Canal Seguro interno de UNDesparche:
#   - Una CA interna de un solo nivel (ca.crt / ca.key)
#   - Certificados de servidor para Users, Events, Inventory y HAProxy
#   - Certificados de cliente para el Gateway y HAProxy hacia Events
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
SERVICES=("users:users" "events:events,events-replica" "inventory:inventory" "events-lb:events-lb")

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
  IFS=, read -r -a dns_names <<< "$dns"
  san_names=""
  for dns_name in "${dns_names[@]}"; do
    san_names="${san_names:+${san_names},}DNS:${dns_name}"
  done
  printf 'subjectAltName=%s\n' "$san_names" >"$ext_file"

  openssl genrsa -out "${name}.key" 2048
  openssl req -new -key "${name}.key" -subj "/CN=${dns}" -out "${name}.csr"
  openssl x509 -req -in "${name}.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -sha256 -days "$DAYS" -extfile "$ext_file" -out "${name}.crt"

  rm -f "${name}.csr" "$ext_file"
done

# --- Certificados de cliente del Gateway y de HAProxy hacia Events ---
for name in gateway-client events-lb-client; do
  if [[ "$name" == "gateway-client" ]]; then
    common_name="gateway"
  else
    common_name="$name"
  fi
  echo "==> Generando certificado de cliente: $name (CN=$common_name)"
  openssl genrsa -out "${name}.key" 2048
  openssl req -new -key "${name}.key" -subj "/CN=${common_name}" -out "${name}.csr"
  openssl x509 -req -in "${name}.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -sha256 -days "$DAYS" -out "${name}.crt"
  rm -f "${name}.csr"
done

# HAProxy requiere el certificado y la clave en un único PEM para cada rol TLS.
cat events-lb.crt events-lb.key > events-lb.pem
cat events-lb-client.crt events-lb-client.key > events-lb-client.pem

# Limpia el archivo de número de serie de la CA.
rm -f ca.srl

echo
echo "==> Listo. Artefactos en: $CERT_DIR"
ls -1 ./*.crt ./*.key ./*.pem
