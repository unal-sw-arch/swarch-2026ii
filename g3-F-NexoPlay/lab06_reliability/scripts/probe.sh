#!/usr/bin/env bash
# start | stop | logs: the in-cluster probe Pod (same image as the service,
# which already contains Node) that calls the Service 10 times per second.
source "$(dirname "$0")/common.sh"

case "${1:-}" in
  start)
    kc delete pod probe --ignore-not-found --wait=true >/dev/null
    kc create configmap probe-script --from-file=probe.mjs="$LAB_DIR/scripts/probe.mjs" --dry-run=client -o yaml | kc apply -f - >/dev/null
    kc apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: probe
  namespace: $NS
  labels: { role: client }
spec:
  restartPolicy: Never
  containers:
    - name: probe
      image: $IMAGE
      imagePullPolicy: Never
      command: ["node", "/probe/probe.mjs"]
      volumeMounts: [{ name: script, mountPath: /probe }]
  volumes:
    - name: script
      configMap: { name: probe-script }
YAML
    kc wait --for=condition=Ready pod/probe --timeout=60s >/dev/null
    log "probe running";;
  stop) kc delete pod probe --ignore-not-found --wait=false >/dev/null;;
  logs) kc logs probe;;
  *) echo "usage: $0 start|stop|logs" >&2; exit 2;;
esac
