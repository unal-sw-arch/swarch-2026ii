#!/bin/sh
# Explicitly creates a NEW synthetic database, never connects to existing stacks.
# Keeps its container/tmpfs for inspection; no cleanup or broad Docker commands.
set -eu
test_image=${1:?Usage: sh tests/run_isolated_postgres.sh TEST_IMAGE UNIQUE_NAME}
name=${2:?Pass a unique container name}
case "$name" in prometeo-operation-test-*) ;; *) echo "Name must start prometeo-operation-test-" >&2; exit 1;; esac
root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
fixture=$(mktemp -d /tmp/opencode/operation-pg-XXXXXX)
docker run -d --pull never --name "$name" --network none \
  --tmpfs /var/lib/postgresql/data:rw \
  -e POSTGRES_DB=prometeo_operation -e POSTGRES_HOST_AUTH_METHOD=trust \
  -v "$root/database/postgres/migrations/operation:/migrations:ro" \
  --entrypoint bash postgres:17-bookworm -c '
set -eu
openssl req -x509 -newkey rsa:2048 -nodes -keyout /tmp/operation-test.key \
  -out /tmp/operation-test.crt -days 1 -subj /CN=localhost \
  -addext subjectAltName=DNS:localhost >/dev/null 2>&1
chmod 600 /tmp/operation-test.key
chown postgres:postgres /tmp/operation-test.key
exec docker-entrypoint.sh postgres -c ssl=on \
  -c ssl_cert_file=/tmp/operation-test.crt -c ssl_key_file=/tmp/operation-test.key'
# Bounded readiness of our own new DB, not an agent polling loop.
docker exec -u postgres "$name" sh -c '
set -eu
attempt=0
until pg_isready -q -d prometeo_operation; do
  attempt=$((attempt+1)); test "$attempt" -lt 30; sleep 1
done
for sql in /migrations/*.sql; do
  psql -v ON_ERROR_STOP=1 -d prometeo_operation -f "$sql"
done'
docker cp "$name:/tmp/operation-test.crt" "$fixture/ca.crt"
docker run --rm --pull never --network "container:$name" \
  -v "$fixture/ca.crt:/test-ca.crt:ro" \
  -e 'OPERATION_TEST_DATABASE_URL=host=localhost dbname=prometeo_operation user=postgres sslmode=verify-full sslrootcert=/test-ca.crt' \
  --entrypoint /build/operation_postgres_tests "$test_image"
echo "Synthetic DB retained: $name (tmpfs, no published ports); CA fixture: $fixture"
