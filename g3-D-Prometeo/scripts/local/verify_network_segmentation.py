#!/usr/bin/env python3
"""Verifica los límites TCP de un Compose de Prometeo que esté en ejecución."""

import argparse
import json
from pathlib import Path
import subprocess


ROOT = Path(__file__).resolve().parents[2]
PROBE_IMAGE = "python:3.12-bookworm"
EDGE_NETWORK = {"gateway": "https_edge", "realtime": "wss_edge"}
REST = ("identity", "catalog", "operation", "reports")
SPARE = "reports-spare"
PORTS = {
    **dict.fromkeys(REST, 8080),
    "gateway": 443,
    "realtime": 8443,
    "postgres": 5432,
    "mongo": 27017,
    "rabbitmq": 5671,
}
ALLOWED = {
    "gateway": REST,
    "identity": ("postgres", "rabbitmq"),
    "reports": ("mongo", "rabbitmq"),
    "realtime": ("rabbitmq",),
}
BLOCKED = {
    "gateway": ("postgres", "mongo", "rabbitmq", "realtime"),
    "reports": ("postgres",),
    "realtime": (*REST, "postgres", "mongo", "gateway"),
}
PROBE = """
import errno
import json
import socket
import sys

blocked_errors = {
    errno.ECONNREFUSED, errno.ETIMEDOUT, errno.ENETUNREACH, errno.EHOSTUNREACH,
}
failed = 0
for label, host, port, allowed in json.load(sys.stdin):
    expected = "alcanzable" if allowed else "bloqueado"
    try:
        with socket.create_connection((host, port), timeout=1.5):
            observed = "alcanzable"
    except socket.gaierror as error:
        unresolved = error.errno in (socket.EAI_NONAME, socket.EAI_AGAIN)
        observed = "bloqueado" if not allowed and unresolved else f"error DNS {error.errno}"
    except TimeoutError:
        observed = "bloqueado"
    except OSError as error:
        observed = "bloqueado" if error.errno in blocked_errors else f"error {error.errno}"

    passed = expected == observed
    failed += not passed
    print(f"{'PASS' if passed else 'FAIL'} {label}:{port} "
          f"esperado={expected} observado={observed}", flush=True)
sys.exit(bool(failed))
"""


def inspect_json(kind, resource, field):
    output = subprocess.check_output(
        ["docker", kind, "inspect", "--format", "{{json " + field + "}}", resource],
        text=True,
    )
    return json.loads(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--env-file", type=Path, default=ROOT / ".local/dev.env")
    parser.add_argument("--project-name")
    args = parser.parse_args()
    compose = ["docker", "compose", "--env-file", str(args.env_file.resolve()),
               "--profile", "realtime", "--profile", "cold-spare"]
    if args.project_name:
        compose.extend(["--project-name", args.project_name])

    def running(service):
        return subprocess.check_output(
            [*compose, "ps", "--status", "running", "-q", service], cwd=ROOT, text=True,
        ).split()

    containers = {}
    for service in PORTS:
        ids = running(service)
        if not ids and service == "reports":
            # Tras un failover del Lab 6, el repuesto frío atiende como reports.
            ids = running(SPARE)
        if not ids:
            parser.exit(1, f"Se requiere un contenedor activo para {service}.\n")
        # operation tiene réplicas (Lab 5): todas comparten redes, basta una.
        containers[service] = ids[0]
    # El repuesto frío de reports solo se comprueba si está en servicio; cuando
    # corre debe cumplir los mismos límites que el activo.
    spare = running(SPARE)
    if spare and spare[0] != containers["reports"]:
        containers[SPARE] = spare[0]
        ALLOWED[SPARE] = ALLOWED["reports"]
        BLOCKED[SPARE] = BLOCKED["reports"]

    networks = {
        service: inspect_json("container", container, ".NetworkSettings.Networks")
        for service, container in containers.items()
    }
    failed = False
    for service in (*REST, "postgres", "mongo", "rabbitmq", *([SPARE] if SPARE in containers else [])):
        ports = inspect_json("container", containers[service], ".NetworkSettings.Ports") or {}
        published = any(ports.values())
        print(f"{'FAIL' if published else 'PASS'} {service}: "
              f"puertos publicados={'sí' if published else 'no'}", flush=True)
        failed |= published

    for source, destinations in ALLOWED.items():
        checks = [(f"{source} → {service} (DNS)", service, PORTS[service], True)
                  for service in destinations]
        for service in BLOCKED.get(source, ()):
            checks.append((f"{source} → {service} (DNS)", service, PORTS[service], False))
            for network, interface in sorted(networks[service].items()):
                if service in EDGE_NETWORK:
                    labels = inspect_json("network", network, ".Labels") or {}
                    if labels.get("com.docker.compose.network") == EDGE_NETWORK[service]:
                        continue
                for field in ("IPAddress", "GlobalIPv6Address"):
                    address = interface.get(field)
                    if address:
                        label = f"{source} → {service} ({network} {address})"
                        checks.append((label, address, PORTS[service], False))

        result = subprocess.run(
            ["docker", "run", "--rm", "-i", "--pull", "never", "--read-only",
             "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
             "--user", "65534:65534", "--network", f"container:{containers[source]}",
             PROBE_IMAGE, "python3", "-c", PROBE],
            input=json.dumps(checks), text=True,
        )
        failed |= result.returncode != 0

    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
