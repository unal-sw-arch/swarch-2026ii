#!/bin/bash
# Runs every load level of one phase in the same order and with the same
# timing, with a pause between levels so the system returns to idle.
# usage: scripts/run-series.sh <before|after> [repeat]
#   LEVELS (default "1 50 200 300 400 500"), RAMP (30), STEADY (120), PAUSE (30)
set -euo pipefail
phase="$1"; repeat="${2:-1}"
here="$(cd "$(dirname "$0")" && pwd)"
levels="${LEVELS:-1 50 200 300 400 500}"
# macOS: keep the host awake for the whole series. An idle sleep in the middle
# of a run pauses Docker and JMeter and invalidates the measurement.
if command -v caffeinate >/dev/null; then caffeinate -dimsu -w $$ & fi
for users in $levels; do
  echo "== $phase users=$users repeat=$repeat $(date -u +%H:%M:%SZ)"
  "$here/run-load-test.sh" "$phase" "$users" "${RAMP:-30}" "${STEADY:-120}" "$repeat"
  sleep "${PAUSE:-30}"
done
