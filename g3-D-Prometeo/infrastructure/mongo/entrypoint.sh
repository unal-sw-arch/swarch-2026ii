#!/bin/sh
# Maps the prepared REPORTS_MONGO_* secrets to the names the official image
# expects. The secrets are provided at runtime by services.env (0600); nothing
# is baked into the image or the repository.
set -eu
: "${REPORTS_MONGO_ROOT_USER:?Falta usuario root de reportes}"
: "${REPORTS_MONGO_ROOT_PASSWORD:?Falta secreto root de reportes}"
: "${REPORTS_MONGO_DATABASE:?Falta base de reportes}"
export MONGO_INITDB_ROOT_USERNAME="$REPORTS_MONGO_ROOT_USER"
export MONGO_INITDB_ROOT_PASSWORD="$REPORTS_MONGO_ROOT_PASSWORD"
export MONGO_INITDB_DATABASE="$REPORTS_MONGO_DATABASE"
if [ "$#" -eq 0 ]; then
  set -- mongod
fi
exec /usr/local/bin/docker-entrypoint.sh "$@"
