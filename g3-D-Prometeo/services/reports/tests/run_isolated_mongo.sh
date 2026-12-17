#!/bin/sh
# Explicitly creates a NEW synthetic MongoDB, never connects to existing stacks.
# The container has no published ports, uses tmpfs and is removed on exit.
set -eu
test_image=${1:?Usage: sh tests/run_isolated_mongo.sh TEST_IMAGE UNIQUE_NAME}
name=${2:?Pass a unique container name}
case "$name" in prometeo-reports-test-*) ;; *) echo "Name must start prometeo-reports-test-" >&2; exit 1;; esac
root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
image=${REPORTS_MONGO_IMAGE:-mongo:8.0}
root_user=prometeo_reports_root
app_user=prometeo_reports_service
database=prometeo_reports
root_password=$(openssl rand -hex 16)
app_password=$(openssl rand -hex 16)
docker run -d --pull never --name "$name" --network none \
  --tmpfs /data/db:rw \
  -e REPORTS_MONGO_ROOT_USER="$root_user" \
  -e REPORTS_MONGO_ROOT_PASSWORD="$root_password" \
  -e REPORTS_MONGO_USER="$app_user" \
  -e REPORTS_MONGO_PASSWORD="$app_password" \
  -e REPORTS_MONGO_DATABASE="$database" \
  -v "$root/infrastructure/mongo/init.js:/docker-entrypoint-initdb.d/10-prometeo.js:ro" \
  -v "$root/infrastructure/mongo/entrypoint.sh:/usr/local/bin/prometeo-mongo-entrypoint.sh:ro" \
  --entrypoint /usr/local/bin/prometeo-mongo-entrypoint.sh \
  "$image" >/dev/null
cleanup() { docker rm -f "$name" >/dev/null 2>&1 || true; }
trap cleanup EXIT INT TERM
# Bounded readiness of our own new DB, not an agent polling loop. Wait for the
# application user (created by init.js), not just the temporary root listener,
# so the test never races the official image's initialization phase.
attempt=0
until docker exec "$name" mongosh --quiet --host 127.0.0.1 --port 27017 \
      -u "$app_user" -p "$app_password" --authenticationDatabase "$database" \
      --eval 'quit(db.runCommand({ping:1}).ok ? 0 : 1)' >/dev/null 2>&1; do
  attempt=$((attempt+1)); test "$attempt" -lt 40; sleep 1
done
docker run --rm --pull never --network "container:$name" \
  -e "REPORTS_TEST_MONGO_URL=mongodb://$app_user:$app_password@localhost:27017/$database?authSource=$database" \
  -e "REPORTS_TEST_MONGO_DATABASE=$database" \
  --entrypoint /build/reports_mongo_tests "$test_image"
echo "Synthetic MongoDB removed; no container or volume retained"
