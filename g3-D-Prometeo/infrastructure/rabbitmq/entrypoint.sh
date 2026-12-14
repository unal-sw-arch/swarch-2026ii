#!/bin/sh
# Prepara una copia privada del material TLS para el usuario rabbitmq (999:999).
# La imagen arranca el entrypoint como root y después reduce privilegios con gosu.
# No modifica los archivos del host: el directorio de origen se monta read-only.
set -eu

source_dir=/run/tls-in
target_dir=/run/tls/rabbitmq

install -d -m 0755 "$target_dir"
chown 999:999 "$target_dir"
for name in ca.crt rabbitmq.crt rabbitmq.key; do
    cp "$source_dir/$name" "$target_dir/$name"
done
chown 999:999 "$target_dir/ca.crt" "$target_dir/rabbitmq.crt" "$target_dir/rabbitmq.key"
chmod 0444 "$target_dir/ca.crt" "$target_dir/rabbitmq.crt"
chmod 0400 "$target_dir/rabbitmq.key"

exec /usr/local/bin/docker-entrypoint.sh rabbitmq-server
