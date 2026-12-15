#!/usr/bin/env bash
# Deletes the kind cluster. The Compose stack keeps running; the kind nodes
# disappear from its data network together with the cluster.
source "$(dirname "$0")/common.sh"
kind delete cluster --name "$CLUSTER"
