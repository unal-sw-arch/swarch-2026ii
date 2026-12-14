#!/usr/bin/env bash
set -Eeuo pipefail

export PGHOST=/var/run/postgresql PGUSER=postgres PGDATABASE=postgres
unset PGHOSTADDR PGSERVICE PGSERVICEFILE
python3 -B /opt/prometeo/postgres/initialize.py

if [[ "${PROMETEO_ENABLE_DEVELOPMENT_FIXTURES:-0}" == "1" ]]; then
    python3 -B /opt/prometeo/postgres/seed_development.py --enable-development-fixtures
fi

# This hook runs only against new PGDATA, before the public TCP server starts.
printf '1\n' > "${PGDATA}/.prometeo_initialized"
