#!/bin/sh
set -eu
# No configuration means fail before sockets/workers/DB, not a server launch.
# Also detects missing dynamic libraries and fixed-home/UID assumptions.
output="/tmp/identity-runtime-startup-$$.log"
trap 'rm -f "$output"' EXIT HUP INT TERM
if /usr/local/bin/identity >"$output" 2>&1; then
    echo "FAIL: startup accepted missing security configuration" >&2
    exit 1
else
    status=$?
fi
test "$status" -eq 1
grep -q '^Identity startup failed: check configuration and readable TLS/RSA secrets$' "$output"
echo "PASS: non-root runtime links and fails closed before listening (uid=$(id -u))"
