#!/usr/bin/env bash
# Shared settings for the Lab 6 Part A scripts.
set -euo pipefail

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DIR="$(cd "$LAB_DIR/.." && pwd)"
K8S_DIR="$LAB_DIR/k8s"
EVIDENCE_DIR="$LAB_DIR/evidence"
CLUSTER=nexoplay
CONTEXT="kind-$CLUSTER"
NS=nexoplay
APP=streaming-service
IMAGE=nexoplay/streaming-service:lab06
# Docker network of the Compose data zone (PostgreSQL, MinIO, Redis).
DATA_NETWORK="${DATA_NETWORK:-metadataba_restricted_data_zone}"

kc() { kubectl --context "$CONTEXT" -n "$NS" "$@"; }

# Wall-clock time with milliseconds (macOS date has no %N).
now() { perl -MTime::HiRes=time -MPOSIX=strftime -e '$t=time; printf "%s.%03dZ\n", strftime("%Y-%m-%dT%H:%M:%S", gmtime($t)), ($t-int($t))*1000'; }
now_ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time*1000'; }

log() { echo "[$(now)] $*"; }
