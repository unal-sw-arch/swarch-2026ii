#!/bin/sh
# Starts one Metadata DB instance (Lab 6 Part B, warm spare).
# - Empty data directory and BOOTSTRAP=primary: the official image entrypoint
#   runs initdb and the scripts in /docker-entrypoint-initdb.d.
# - Empty data directory and BOOTSTRAP=standby: clone UPSTREAM_HOST with
#   pg_basebackup -R (writes standby.signal and primary_conninfo) and start as
#   a warm standby that keeps replaying the primary's WAL.
# - Non-empty data directory: start with the role the data already has. A
#   promoted standby has no standby.signal any more, so it stays primary.
set -eu
log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [$INSTANCE] $*"; }

if [ ! -s "$PGDATA/PG_VERSION" ] && [ "${BOOTSTRAP:-primary}" = standby ]; then
  export PGPASSWORD="$REPLICATION_PASSWORD"
  until pg_isready -q -h "$UPSTREAM_HOST" -p 5432; do
    log "waiting for upstream $UPSTREAM_HOST"; sleep 2
  done
  slot="standby_$(echo "$INSTANCE" | tr - _)"
  # A previous clone of this instance may have left its slot on the upstream.
  pg_receivewal -h "$UPSTREAM_HOST" -U replicator --drop-slot -S "$slot" 2>/dev/null || true
  rm -rf "$PGDATA"; mkdir -p "$PGDATA"
  log "cloning warm standby from $UPSTREAM_HOST (slot $slot)"
  pg_basebackup -h "$UPSTREAM_HOST" -U replicator -D "$PGDATA" -R -X stream -C -S "$slot" --checkpoint=fast
  chmod 700 "$PGDATA"
fi

if [ -f "$PGDATA/standby.signal" ]; then log "role at start: STANDBY (replaying WAL from upstream)"
elif [ -s "$PGDATA/PG_VERSION" ]; then log "role at start: PRIMARY"
else log "empty data directory: initialising as PRIMARY"; fi

exec docker-entrypoint.sh postgres \
  -c listen_addresses='*' \
  -c cluster_name="$INSTANCE" \
  -c wal_level=replica \
  -c max_wal_senders=5 \
  -c max_replication_slots=5 \
  -c wal_keep_size=128MB \
  -c hot_standby=on \
  -c wal_receiver_status_interval=1s \
  -c wal_sender_timeout=10s
