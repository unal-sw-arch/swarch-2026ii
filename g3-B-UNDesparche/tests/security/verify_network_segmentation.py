#!/usr/bin/env python3
"""Verificador reproducible de segmentación de red para UNDesparche.

Soporta dos modos de ejecución:
  - local:  inspección Docker, salud obligatoria antes/después, controles positivos
            desde frontend y contenedor ajeno, cruce entre redes (por IP en todas
            las interfaces), restricciones del gateway, integración DB/RabbitMQ,
            salidas externas y persistencia tras recrear contenedores.
  - remote: verificación desde un segundo equipo en la misma LAN hacia la IP del
            host, sin requerir Docker.

Solo utiliza biblioteca estándar de Python para ejecutarse sin dependencias extra.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
import errno
import getpass
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request
from typing import Any


INTERNAL_PORTS: list[tuple[str, int, str]] = [
    ("users", 8001, "http"),
    ("events", 8002, "http"),
    ("inventory", 8003, "http"),
    ("notifications_service", 8090, "http"),
    ("db", 5432, "tcp"),
    ("rabbitmq", 5672, "tcp"),
    ("rabbitmq", 15672, "http"),
]

EXPECTED_SERVICES: dict[str, str] = {
    "frontend": "frontend_web",
    "gateway": "undesparche_gateway",
    "users": "undesparche_users_service",
    "events": "undesparche_events_service",
    "inventory": "undesparche_inventory_service",
    "db": "undesparche_db",
    "rabbitmq": "rabbitmq",
    "notifications_service": "notifications_service",
}

EXPECTED_PUBLISHED_PORTS: dict[str, set[int]] = {
    "frontend": {5172},
    "gateway": {8000},
    "users": set(),
    "events": set(),
    "inventory": set(),
    "db": set(),
    "rabbitmq": set(),
    "notifications_service": set(),
}

EXPECTED_NETWORKS: dict[str, dict[str, Any]] = {
    "public": {"internal": False, "members": {"frontend", "gateway"}},
    "backend": {"internal": True, "members": {"gateway", "users", "events", "inventory"}},
    "data": {"internal": True, "members": {"users", "events", "inventory", "db"}},
    "messaging": {
        "internal": True,
        "members": {"events", "inventory", "rabbitmq", "notifications_service"},
    },
    "egress_events": {"internal": False, "members": {"events"}},
    "egress_inventory": {"internal": False, "members": {"inventory"}},
    "egress_notifications": {"internal": False, "members": {"notifications_service"}},
}

LOAD_BALANCER_SERVICES = {
    "frontend": "frontend_web",
    "gateway": "undesparche_gateway",
    "users": "undesparche_users_service",
    "events": "undesparche_events_1",
    "events-replica": "undesparche_events_2",
    "events-lb": "undesparche_events_lb",
    "events-worker": "undesparche_events_worker",
    "redis": "undesparche_redis",
    "inventory": "undesparche_inventory_service",
    "db": "undesparche_db",
    "rabbitmq": "rabbitmq",
    "notifications_service": "notifications_service",
}
LOAD_BALANCER_JOBS = {"events-migrate": "undesparche_events_migrate"}
LOAD_BALANCER_PUBLISHED_PORTS = {
    service: ({5172} if service == "frontend" else {8000} if service == "gateway" else set())
    for service in LOAD_BALANCER_SERVICES
}
LOAD_BALANCER_NETWORKS: dict[str, dict[str, Any]] = {
    "public": {"internal": False, "members": {"frontend", "gateway"}},
    "backend": {"internal": True, "members": {"gateway", "users", "inventory", "events-lb"}},
    "events_backend": {"internal": True, "members": {"events-lb", "events", "events-replica"}},
    # Compose retains completed one-off containers on their configured networks.
    "data": {"internal": True, "members": {"db", "users", "inventory", "events", "events-replica", "events-worker", "events-migrate"}},
    "messaging": {"internal": True, "members": {"rabbitmq", "inventory", "notifications_service", "events", "events-replica", "events-worker"}},
    "cache": {"internal": True, "members": {"redis", "events", "events-replica", "events-worker", "inventory"}},
    "egress_events": {"internal": False, "members": {"events", "events-replica"}},
    "egress_inventory": {"internal": False, "members": {"inventory"}},
    "egress_notifications": {"internal": False, "members": {"notifications_service"}},
}
LOAD_BALANCER_INTERNAL_PORTS = [
    *INTERNAL_PORTS,
    ("redis", 6379, "tcp"),
    ("events-replica", 8002, "http"),
    ("events-lb", 8080, "http"),
]

SPOOF_HEADERS = {
    "X-From-Gateway": "true",
    "X-User-Id": "admin-uid",
    "X-User-Email": "admin@unal.edu.co",
    "X-User-Role": "SYS_ADMIN",
    "X-User-Faculty": "ING",
    "X-User-Status": "ACT",
}

# Solo estos códigos de error de red representan bloqueo/aislamiento válido.
# PermissionError (EACCES/EPERM/10013), socket.gaierror y errores inesperados se tratan como ERROR.
BLOCKED_ERRNOS: set[int] = {
    errno.ECONNREFUSED,
    errno.ETIMEDOUT,
    errno.EHOSTUNREACH,
    errno.ENETUNREACH,
    errno.ECONNRESET,
    errno.ECONNABORTED,
    10051,  # WSAENETUNREACH
    10053,  # WSAECONNABORTED
    10054,  # WSAECONNRESET
    10060,  # WSAETIMEDOUT
    10061,  # WSAECONNREFUSED
    10065,  # WSAEHOSTUNREACH
}


@dataclass
class CheckResult:
    id: str
    group: str
    name: str
    mandatory: bool
    origin: str
    destination: str
    expected: str
    observed: str
    status: str  # PASS | FAIL | ERROR | SKIPPED
    duration_ms: float
    attempts: list[dict[str, Any]] = field(default_factory=list)


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _run_cmd(cmd: list[str], timeout: float = 30.0) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )


def _classify_connect_exception(exc: BaseException) -> tuple[str, str]:
    """Distingue bloqueo de red válido (BLOCKED) de errores de ejecución/permisos (ERROR)."""
    if isinstance(exc, PermissionError):
        return "ERROR", f"permission error ({type(exc).__name__}: {exc})"
    if isinstance(exc, socket.gaierror):
        return "ERROR", f"dns/address error ({type(exc).__name__}: {exc})"
    if isinstance(exc, (TimeoutError, socket.timeout)):
        return "BLOCKED", f"blocked (timeout: {type(exc).__name__})"
    if isinstance(exc, ConnectionRefusedError):
        return "BLOCKED", f"blocked (refused: {type(exc).__name__})"
    if isinstance(exc, OSError):
        err_no = getattr(exc, "winerror", None) or getattr(exc, "errno", None)
        if err_no in BLOCKED_ERRNOS:
            return "BLOCKED", f"blocked (errno={err_no}: {type(exc).__name__})"
        return "ERROR", f"os error (errno={err_no}: {type(exc).__name__}: {exc})"
    return "ERROR", f"unexpected error ({type(exc).__name__}: {exc})"


def _http_request(
    url: str,
    *,
    method: str = "GET",
    headers: dict[str, str] | None = None,
    timeout: float = 5.0,
) -> tuple[int | None, str, str | None]:
    """Ejecuta una petición HTTP sin usar credenciales en logs ni resultados."""
    req = urllib.request.Request(url, method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            body = resp.read(512).decode("utf-8", errors="replace")
            return resp.status, body, None
    except urllib.error.HTTPError as exc:
        body = exc.read(512).decode("utf-8", errors="replace") if exc.fp else ""
        return exc.code, body, None
    except Exception as exc:
        return None, "", f"{type(exc).__name__}: {exc}"


def _probe_direct_port(
    host: str,
    port: int,
    proto: str,
    *,
    attempts: int,
    timeout: float,
    headers: dict[str, str] | None = None,
) -> tuple[str, list[dict[str, Any]], str]:
    """Verifica que un puerto esté inaccesible; devuelve ('PASS'|'FAIL'|'ERROR', intentos, resumen)."""
    attempt_logs: list[dict[str, Any]] = []
    any_connected = False
    any_error = False

    for idx in range(1, attempts + 1):
        t0 = time.perf_counter()
        connected = False
        outcome = "ERROR"
        detail = ""
        try:
            with socket.create_connection((host, port), timeout=timeout) as sock:
                connected = True
                outcome = "CONNECTED"
                detail = "TCP connected"
                if proto == "http":
                    sock.settimeout(timeout)
                    hdr_lines = "".join(f"{k}: {v}\r\n" for k, v in (headers or {}).items())
                    raw = f"GET / HTTP/1.1\r\nHost: {host}:{port}\r\n{hdr_lines}Connection: close\r\n\r\n"
                    sock.sendall(raw.encode("ascii"))
                    chunk = sock.recv(256).decode("utf-8", errors="replace")
                    first_line = chunk.splitlines()[0] if chunk else "empty response"
                    detail = f"TCP+HTTP connected ({first_line})"
        except Exception as exc:
            outcome, detail = _classify_connect_exception(exc)

        elapsed = round((time.perf_counter() - t0) * 1000, 2)
        if outcome == "CONNECTED":
            any_connected = True
        elif outcome == "ERROR":
            any_error = True

        attempt_logs.append(
            {
                "attempt": idx,
                "outcome": outcome,
                "connected": connected,
                "detail": detail,
                "duration_ms": elapsed,
            }
        )

    if any_connected:
        status = "FAIL"
        summary = f"EXPUESTO: conexión aceptada en {host}:{port} ({attempt_logs})"
    elif any_error:
        status = "ERROR"
        errors = [a["detail"] for a in attempt_logs if a["outcome"] == "ERROR"]
        summary = f"ERROR de ejecución/permiso al sondear {host}:{port}: {errors[0]}"
    else:
        status = "PASS"
        summary = f"0/{attempts} conexiones exitosas ({attempt_logs[-1]['detail']})"

    return status, attempt_logs, summary


def _discover_docker_topology(
    compose_file: str,
    *,
    expected_networks: dict[str, dict[str, Any]] | None = None,
    expected_services: dict[str, str] | None = None,
    expected_jobs: dict[str, str] | None = None,
) -> dict[str, Any]:
    """Descubre contenedores reales, puertos publicados, redes e IPs por interfaz."""
    expected_networks = EXPECTED_NETWORKS if expected_networks is None else expected_networks
    expected_services = EXPECTED_SERVICES if expected_services is None else expected_services
    expected_jobs = expected_jobs or {}
    allowed_services = set(expected_services) | set(expected_jobs)
    ps_proc = _run_cmd(["docker", "compose", "-f", compose_file, "ps", "--all", "--format", "json"])
    if ps_proc.returncode != 0:
        raise RuntimeError(f"docker compose ps falló: {ps_proc.stderr.strip()}")

    ps_entries: list[dict[str, Any]] = []
    stdout = ps_proc.stdout.strip()
    if stdout.startswith("["):
        ps_entries = json.loads(stdout)
    elif stdout:
        for line in stdout.splitlines():
            line = line.strip()
            if line:
                ps_entries.append(json.loads(line))

    services_info: dict[str, Any] = {}
    project_name = None

    for entry in ps_entries:
        service = entry.get("Service") or entry.get("Name")
        container = entry.get("Name") or entry.get("ID")
        if not service or not container:
            continue
        if service not in allowed_services:
            continue
        insp_proc = _run_cmd(["docker", "inspect", container])
        if insp_proc.returncode != 0:
            raise RuntimeError(f"docker inspect {container} falló: {insp_proc.stderr.strip()}")
        insp = json.loads(insp_proc.stdout)[0]

        labels = insp.get("Config", {}).get("Labels", {})
        if not project_name:
            project_name = labels.get("com.docker.compose.project")

        port_bindings = insp.get("HostConfig", {}).get("PortBindings") or {}
        published_ports: set[int] = set()
        for bindings in port_bindings.values():
            if bindings:
                for b in bindings:
                    hp = b.get("HostPort")
                    if hp:
                        published_ports.add(int(hp))

        net_map: dict[str, str] = {}
        raw_nets = insp.get("NetworkSettings", {}).get("Networks") or {}
        for full_net_name, net_data in raw_nets.items():
            short_name = full_net_name
            if project_name and full_net_name.startswith(f"{project_name}_"):
                short_name = full_net_name[len(project_name) + 1 :]
            ip_addr = net_data.get("IPAddress") or ""
            net_map[short_name] = ip_addr

        services_info[service] = {
            "container": container,
            "state": insp.get("State", {}).get("Status"),
            "exit_code": insp.get("State", {}).get("ExitCode"),
            "health": (insp.get("State", {}).get("Health") or {}).get("Status"),
            "published_ports": sorted(published_ports),
            "networks": net_map,
        }

    networks_info: dict[str, Any] = {}
    if project_name:
        for short_net in expected_networks:
            full_net = f"{project_name}_{short_net}"
            net_proc = _run_cmd(["docker", "network", "inspect", full_net])
            if net_proc.returncode == 0:
                net_obj = json.loads(net_proc.stdout)[0]
                containers = {
                    c.get("Name"): (c.get("IPv4Address") or "").split("/")[0]
                    for c in (net_obj.get("Containers") or {}).values()
                }
                networks_info[short_net] = {
                    "full_name": full_net,
                    "internal": bool(net_obj.get("Internal", False)),
                    "driver": net_obj.get("Driver"),
                    "containers": containers,
                }

    return {
        "project": project_name,
        "services": services_info,
        "networks": networks_info,
    }


def _node_cross_probe_script(
    targets: list[dict[str, Any]],
    positive_url: str,
    attempts: int,
    timeout_ms: int,
) -> str:
    """Ejecuta control positivo antes y después de las sondas IP negativas desde frontend_web."""
    payload = json.dumps(
        {
            "targets": targets,
            "positive_url": positive_url,
            "attempts": attempts,
            "timeout_ms": timeout_ms,
        }
    )
    return f"""
const net = require('net');
const http = require('http');
const cfg = {payload};
const BLOCKED_CODES = new Set([
  'ECONNREFUSED', 'ETIMEDOUT', 'EHOSTUNREACH', 'ENETUNREACH', 'ECONNRESET', 'ECONNABORTED', 'EPIPE'
]);

function httpGet(url, timeoutMs) {{
  return new Promise((resolve) => {{
    const t0 = Date.now();
    const req = http.get(url, {{ timeout: timeoutMs }}, (res) => {{
      res.resume();
      res.on('end', () => resolve({{ ok: res.statusCode === 200, status: res.statusCode, detail: 'HTTP ' + res.statusCode, duration_ms: Date.now() - t0 }}));
    }});
    req.on('timeout', () => {{
      req.destroy(new Error('timeout'));
    }});
    req.on('error', (err) => {{
      resolve({{ ok: false, status: null, detail: (err.code || err.name || 'Error') + ': ' + err.message, duration_ms: Date.now() - t0 }});
    }});
  }});
}}

function probeTcp(ip, port, timeoutMs) {{
  return new Promise((resolve) => {{
    const t0 = Date.now();
    const s = net.createConnection({{ host: ip, port }});
    let settled = false;
    const finish = (outcome, connected, detail) => {{
      if (settled) return;
      settled = true;
      s.destroy();
      resolve({{ outcome, connected, detail, duration_ms: Date.now() - t0 }});
    }};
    s.setTimeout(timeoutMs, () => finish('BLOCKED', false, 'blocked (timeout)'));
    s.on('connect', () => finish('CONNECTED', true, 'TCP connected'));
    s.on('error', (err) => {{
      const code = err.code || '';
      if (BLOCKED_CODES.has(code)) {{
        finish('BLOCKED', false, 'blocked (' + code + ')');
      }} else {{
        finish('ERROR', false, 'error (' + (code || err.message) + ')');
      }}
    }});
  }});
}}

(async () => {{
  const positive_before = await httpGet(cfg.positive_url, cfg.timeout_ms);
  const targets = await Promise.all(cfg.targets.map(async (t) => {{
    const attempts = [];
    let anyConn = false;
    let anyErr = false;
    for (let i = 1; i <= cfg.attempts; i++) {{
      const r = await probeTcp(t.ip, t.port, cfg.timeout_ms);
      if (r.outcome === 'CONNECTED') anyConn = true;
      if (r.outcome === 'ERROR') anyErr = true;
      attempts.push({{ attempt: i, ...r }});
    }}
    return {{ ...t, any_connected: anyConn, any_error: anyErr, attempts }};
  }}));
  const positive_after = await httpGet(cfg.positive_url, cfg.timeout_ms);
  console.log(JSON.stringify({{ positive_before, targets, positive_after }}));
}})();
"""


def _python_cross_probe_script(
    targets: list[dict[str, Any]],
    attempts: int,
    timeout_sec: float,
    positive_url: str | None = None,
) -> str:
    """Sonda Python dentro de contenedor con distinción BLOCKED/CONNECTED/ERROR y control positivo opcional."""
    payload = json.dumps(
        {
            "targets": targets,
            "attempts": attempts,
            "timeout": timeout_sec,
            "positive_url": positive_url,
        }
    )
    return f"""
import errno, json, socket, time, urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor

cfg = json.loads({payload!r})
BLOCKED_ERRNOS = {{
    errno.ECONNREFUSED, errno.ETIMEDOUT, errno.EHOSTUNREACH,
    errno.ENETUNREACH, errno.ECONNRESET, errno.ECONNABORTED,
}}

def classify_exc(exc):
    if isinstance(exc, PermissionError):
        return 'ERROR', f'permission error ({{type(exc).__name__}}: {{exc}})'
    if isinstance(exc, socket.gaierror):
        return 'ERROR', f'dns/address error ({{type(exc).__name__}}: {{exc}})'
    if isinstance(exc, (TimeoutError, socket.timeout)):
        return 'BLOCKED', f'blocked (timeout: {{type(exc).__name__}})'
    if isinstance(exc, ConnectionRefusedError):
        return 'BLOCKED', f'blocked (refused: {{type(exc).__name__}})'
    if isinstance(exc, OSError):
        err_no = getattr(exc, 'errno', None)
        if err_no in BLOCKED_ERRNOS:
            return 'BLOCKED', f'blocked (errno={{err_no}}: {{type(exc).__name__}})'
        return 'ERROR', f'os error (errno={{err_no}}: {{type(exc).__name__}}: {{exc}})'
    return 'ERROR', f'unexpected error ({{type(exc).__name__}}: {{exc}})'

def check_http(url, timeout):
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(url, timeout=timeout) as resp:
            return {{'ok': resp.status == 200, 'status': resp.status, 'detail': f'HTTP {{resp.status}}', 'duration_ms': round((time.perf_counter()-t0)*1000, 2)}}
    except urllib.error.HTTPError as exc:
        return {{'ok': False, 'status': exc.code, 'detail': f'HTTP {{exc.code}}', 'duration_ms': round((time.perf_counter()-t0)*1000, 2)}}
    except Exception as exc:
        return {{'ok': False, 'status': None, 'detail': f'{{type(exc).__name__}}: {{exc}}', 'duration_ms': round((time.perf_counter()-t0)*1000, 2)}}

def check_target(t):
    attempts = []
    any_conn = False
    any_err = False
    for i in range(1, cfg['attempts'] + 1):
        t0 = time.perf_counter()
        conn = False
        try:
            with socket.create_connection((t['ip'], int(t['port'])), timeout=cfg['timeout']):
                conn = True
                outcome = 'CONNECTED'
                detail = 'TCP connected'
        except Exception as exc:
            outcome, detail = classify_exc(exc)
        if outcome == 'CONNECTED':
            any_conn = True
        elif outcome == 'ERROR':
            any_err = True
        attempts.append({{'attempt': i, 'outcome': outcome, 'connected': conn, 'detail': detail, 'duration_ms': round((time.perf_counter()-t0)*1000, 2)}})
    return {{**t, 'any_connected': any_conn, 'any_error': any_err, 'attempts': attempts}}

pos_before = check_http(cfg['positive_url'], cfg['timeout']) if cfg['positive_url'] else None
with ThreadPoolExecutor(max_workers=max(1, len(cfg['targets']))) as pool:
    results = list(pool.map(check_target, cfg['targets']))
pos_after = check_http(cfg['positive_url'], cfg['timeout']) if cfg['positive_url'] else None
print(json.dumps({{'positive_before': pos_before, 'targets': results, 'positive_after': pos_after}}))
"""


class Verifier:
    def __init__(
        self,
        *,
        mode: str,
        target_host: str,
        compose_file: str,
        attempts: int,
        timeout: float,
        firebase_token: str | None,
        source_label: str | None,
        profile: str = "lab4",
    ):
        self.mode = mode
        self.target_host = target_host
        self.compose_file = compose_file
        self.attempts = attempts
        self.timeout = timeout
        self.firebase_token = firebase_token
        self.profile = profile
        if profile == "load-balancer":
            self.expected_services = LOAD_BALANCER_SERVICES
            self.expected_jobs = LOAD_BALANCER_JOBS
            self.expected_published_ports = LOAD_BALANCER_PUBLISHED_PORTS
            self.expected_networks = LOAD_BALANCER_NETWORKS
            self.internal_ports = LOAD_BALANCER_INTERNAL_PORTS
            self.services_without_healthcheck = {"events-worker"}
        else:
            self.expected_services = EXPECTED_SERVICES
            self.expected_jobs = {}
            self.expected_published_ports = EXPECTED_PUBLISHED_PORTS
            self.expected_networks = EXPECTED_NETWORKS
            self.internal_ports = INTERNAL_PORTS
            self.services_without_healthcheck = set()
        self.source_label = source_label or (
            f"local-host ({socket.gethostname()})"
            if mode == "local"
            else f"remote-host ({socket.gethostname()})"
        )
        self.results: list[CheckResult] = []
        self.metadata: dict[str, Any] = {
            "timestamp_utc": _now_iso(),
            "mode": mode,
            "topology_profile": profile,
            "target_host": target_host,
            "source_host": socket.gethostname(),
            "source_label": self.source_label,
            "attempts_per_target": attempts,
            "timeout_seconds": timeout,
        }

    def add(self, res: CheckResult) -> None:
        self.results.append(res)

    def run_health_checks(self, topo: dict[str, Any], *, phase: str, prefix: str = "") -> None:
        t0 = time.perf_counter()
        services = topo["services"]
        unhealthy: list[str] = []
        for svc, container in self.expected_services.items():
            info = services.get(svc)
            if not info:
                unhealthy.append(f"{svc}({container}): ausente")
                continue
            state = info.get("state")
            health = info.get("health")
            health_ok = health == "healthy" or (
                svc in self.services_without_healthcheck and health is None
            )
            if state != "running" or not health_ok:
                unhealthy.append(f"{svc}({container}): state={state}, health={health}")

        self.add(
            CheckResult(
                id=f"{prefix}health_{phase}",
                group="Salud del despliegue",
                name=f"Servicios permanentes están disponibles ({phase})",
                mandatory=True,
                origin="docker inspect",
                destination=f"{len(self.expected_services)} servicios permanentes UNDesparche",
                expected=f"{len(self.expected_services)} servicios activos; healthcheck healthy cuando está definido",
                observed=f"{len(self.expected_services)}/{len(self.expected_services)} disponibles" if not unhealthy else "; ".join(unhealthy),
                status="PASS" if not unhealthy else "FAIL",
                duration_ms=round((time.perf_counter() - t0) * 1000, 2),
            )
        )

    def run_authorized_and_auth_checks(self, prefix: str = "") -> None:
        base_gw = f"http://{self.target_host}:8000"
        base_fe = f"http://{self.target_host}:5172"

        # Acceso autorizado
        authorized_targets = [
            ("authz_frontend", "Acceso autorizado", "Frontend web accesible", f"{base_fe}/"),
            ("authz_gateway_root", "Acceso autorizado", "API Gateway raíz accesible", f"{base_gw}/"),
            ("authz_events_public", "Acceso autorizado", "Consulta pública de eventos", f"{base_gw}/events/"),
            (
                "authz_inventory_public",
                "Acceso autorizado",
                "Consulta pública de implementos",
                f"{base_gw}/inventory/implements/",
            ),
        ]
        for cid, group, name, url in authorized_targets:
            t0 = time.perf_counter()
            code, _, err = _http_request(url, timeout=self.timeout)
            ok = code == 200
            self.add(
                CheckResult(
                    id=f"{prefix}{cid}",
                    group=group,
                    name=name,
                    mandatory=True,
                    origin=self.source_label,
                    destination=url,
                    expected="HTTP 200",
                    observed=f"HTTP {code}" if code is not None else f"error ({err})",
                    status="PASS" if ok else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )

        # Autenticación válida: SIEMPRE es requisito obligatorio para validación completa.
        t0 = time.perf_counter()
        if self.firebase_token:
            code, _, err = _http_request(
                f"{base_gw}/users/me/",
                headers={"Authorization": f"Bearer {self.firebase_token}"},
                timeout=self.timeout,
            )
            ok = code == 200
            self.add(
                CheckResult(
                    id=f"{prefix}authn_valid_firebase",
                    group="Autenticación válida",
                    name="/users/me/ con token real de Firebase",
                    mandatory=True,
                    origin=self.source_label,
                    destination=f"{base_gw}/users/me/",
                    expected="HTTP 200",
                    observed=f"HTTP {code}" if code is not None else f"error ({err})",
                    status="PASS" if ok else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )
        else:
            self.add(
                CheckResult(
                    id=f"{prefix}authn_valid_firebase",
                    group="Autenticación válida",
                    name="/users/me/ con token real de Firebase",
                    mandatory=True,
                    origin=self.source_label,
                    destination=f"{base_gw}/users/me/",
                    expected="HTTP 200",
                    observed="SKIPPED: FIREBASE_ID_TOKEN / --firebase-token no proporcionado (requisito obligatorio pendiente)",
                    status="SKIPPED",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )

        # Autenticación inválida -> 401
        invalid_cases = [
            ("authn_missing_token", "Sin token en /users/me/", None),
            ("authn_invalid_token", "Token Firebase inválido en /users/me/", "Bearer invalid.jwt.token"),
            ("authn_demo_token", "Token demo_user_* rechazado en /users/me/", "Bearer demo_user_dbarragang@unal.edu.co"),
            ("authn_mock_token", "Token mock_* rechazado en /users/me/", "Bearer mock_admin@unal.edu.co"),
        ]
        for cid, name, auth_hdr in invalid_cases:
            t0 = time.perf_counter()
            hdrs = {"Authorization": auth_hdr} if auth_hdr else {}
            code, _, err = _http_request(f"{base_gw}/users/me/", headers=hdrs, timeout=self.timeout)
            ok = code == 401
            self.add(
                CheckResult(
                    id=f"{prefix}{cid}",
                    group="Autenticación inválida",
                    name=name,
                    mandatory=True,
                    origin=self.source_label,
                    destination=f"{base_gw}/users/me/",
                    expected="HTTP 401",
                    observed=f"HTTP {code}" if code is not None else f"error ({err})",
                    status="PASS" if ok else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )

        # Suplantación de cabeceras del gateway
        spoof_cases = [
            ("spoof_users_me", "GET", f"{base_gw}/users/me/", "Cabeceras X-From-Gateway/X-User-* en /users/me/"),
            ("spoof_users_list", "GET", f"{base_gw}/users/", "Cabeceras X-From-Gateway/X-User-* en /users/"),
            ("spoof_events_create", "POST", f"{base_gw}/events/", "Cabeceras X-From-Gateway/X-User-* en POST /events/"),
        ]
        for cid, method, url, name in spoof_cases:
            t0 = time.perf_counter()
            code, _, err = _http_request(url, method=method, headers=SPOOF_HEADERS, timeout=self.timeout)
            ok = code == 401
            self.add(
                CheckResult(
                    id=f"{prefix}{cid}",
                    group="Suplantación",
                    name=name,
                    mandatory=True,
                    origin=self.source_label,
                    destination=url,
                    expected="HTTP 401",
                    observed=f"HTTP {code}" if code is not None else f"error ({err})",
                    status="PASS" if ok else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )

    def run_direct_port_checks(self, hosts: list[str], prefix: str = "") -> None:
        jobs = [(host, svc, port, proto) for host in hosts for svc, port, proto in self.internal_ports]

        def _check_one(job: tuple[str, str, int, str]) -> CheckResult:
            host, svc, port, proto = job
            t0 = time.perf_counter()
            status, attempt_logs, summary = _probe_direct_port(
                host,
                port,
                proto,
                attempts=self.attempts,
                timeout=self.timeout,
                headers=SPOOF_HEADERS if proto == "http" else None,
            )
            return CheckResult(
                id=f"{prefix}direct_{host}_{svc}_{port}",
                group="Acceso directo",
                name=f"Bloqueo directo a {svc}:{port} desde {self.mode}",
                mandatory=True,
                origin=self.source_label,
                destination=f"{host}:{port}",
                expected=f"0/{self.attempts} conexiones exitosas (timeout o rechazo)",
                observed=summary,
                status=status,
                duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                attempts=attempt_logs,
            )

        with ThreadPoolExecutor(max_workers=max(1, len(jobs))) as pool:
            for res in pool.map(_check_one, jobs):
                self.add(res)

    def run_config_checks(self, topo: dict[str, Any], prefix: str = "") -> None:
        services = topo["services"]
        networks = topo["networks"]

        t0 = time.perf_counter()
        port_diffs = []
        for svc, container in self.expected_services.items():
            info = services.get(svc)
            if not info:
                port_diffs.append(f"{svc}: faltante")
                continue
            actual = set(info["published_ports"])
            expected = self.expected_published_ports[svc]
            if actual != expected:
                port_diffs.append(f"{svc}({container}) puertos={sorted(actual)} != {sorted(expected)}")
        self.add(
            CheckResult(
                id=f"{prefix}cfg_ports",
                group="Configuración",
                name="Solo frontend (5172) y gateway (8000) publican puertos",
                mandatory=True,
                origin="docker inspect",
                destination="docker-compose services",
                expected="frontend={5172}, gateway={8000}, internos={}",
                observed="OK" if not port_diffs else "; ".join(port_diffs),
                status="PASS" if not port_diffs else "FAIL",
                duration_ms=round((time.perf_counter() - t0) * 1000, 2),
            )
        )

        t0 = time.perf_counter()
        net_diffs = []
        for svc, info in services.items():
            if "default" in info["networks"]:
                net_diffs.append(f"{svc} conectado a red default")
            expected_nets = {n for n, spec in self.expected_networks.items() if svc in spec["members"]}
            actual_nets = set(info["networks"].keys())
            if actual_nets != expected_nets:
                net_diffs.append(f"{svc} redes={sorted(actual_nets)} != {sorted(expected_nets)}")

        for net_name, spec in self.expected_networks.items():
            net_info = networks.get(net_name)
            if not net_info:
                net_diffs.append(f"red {net_name} no encontrada")
                continue
            if net_info["internal"] != spec["internal"]:
                net_diffs.append(f"red {net_name} internal={net_info['internal']} != {spec['internal']}")

        self.add(
            CheckResult(
                id=f"{prefix}cfg_networks",
                group="Configuración",
                name=f"Redes, política internal:true y membresías coinciden con el perfil {self.profile}",
                mandatory=True,
                origin="docker network inspect",
                destination=f"{len(self.expected_networks)} redes segmentadas",
                expected=f"{len(self.expected_networks)} redes exactas, sin default, membresías y políticas internal previstas",
                observed="OK" if not net_diffs else "; ".join(net_diffs),
                status="PASS" if not net_diffs else "FAIL",
                duration_ms=round((time.perf_counter() - t0) * 1000, 2),
            )
        )

        if self.expected_jobs:
            job_diffs = []
            for svc, container in self.expected_jobs.items():
                info = services.get(svc)
                if not info:
                    job_diffs.append(f"{svc}({container}): ausente")
                elif info.get("state") != "exited" or info.get("exit_code") != 0:
                    job_diffs.append(
                        f"{svc}({container}): state={info.get('state')}, exit={info.get('exit_code')}"
                    )
            self.add(
                CheckResult(
                    id="cfg_migration_job",
                    group="Configuración",
                    name="La migración Events finalizó correctamente",
                    mandatory=True,
                    origin="docker inspect",
                    destination="events-migrate",
                    expected="state=exited, exit_code=0",
                    observed="OK" if not job_diffs else "; ".join(job_diffs),
                    status="PASS" if not job_diffs else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )

    def _collect_internal_ip_targets(self, topo: dict[str, Any]) -> list[dict[str, Any]]:
        """Construye la lista de (servicio, red/interfaz, ip, puerto) cubriendo TODAS las interfaces."""
        targets: list[dict[str, Any]] = []
        services = topo["services"]
        for svc, port, _ in self.internal_ports:
            info = services.get(svc)
            if not info:
                continue
            for net_name, ip_addr in sorted(info["networks"].items()):
                if ip_addr:
                    targets.append({"service": svc, "network": net_name, "ip": ip_addr, "port": port})
        return targets

    @staticmethod
    def _evaluate_probe_targets(targets: list[dict[str, Any]]) -> tuple[str, str]:
        exposed = [r for r in targets if r.get("any_connected")]
        errored = [r for r in targets if r.get("any_error")]
        if exposed:
            return "FAIL", f"EXPUESTO: {exposed}"
        if errored:
            return "ERROR", f"ERROR en sondas (no cuenta como aislamiento): {errored}"
        return "PASS", f"0 conexiones exitosas en {len(targets)} interfaces"

    def run_cross_network_and_gateway_checks(self, topo: dict[str, Any], prefix: str = "") -> None:
        all_ip_targets = self._collect_internal_ip_targets(topo)

        # Cruce 1: desde frontend_web hacia gateway (positivo antes/después) y todas las IP internas
        t0 = time.perf_counter()
        fe_script = _node_cross_probe_script(
            all_ip_targets,
            "http://gateway:8000/",
            self.attempts,
            int(self.timeout * 1000),
        )
        fe_proc = _run_cmd(
            ["docker", "exec", "frontend_web", "node", "-e", fe_script],
            timeout=max(60.0, len(all_ip_targets) * self.attempts * self.timeout + 25),
        )
        if fe_proc.returncode != 0:
            err_msg = f"error ejecutando sonda en frontend_web: {fe_proc.stderr.strip()}"
            self.add(
                CheckResult(
                    id=f"{prefix}cross_frontend_positive",
                    group="Cruce entre redes",
                    name="Frontend alcanza gateway (http://gateway:8000/) antes y después",
                    mandatory=True,
                    origin="frontend_web (public)",
                    destination="http://gateway:8000/",
                    expected="HTTP 200 antes y después",
                    observed=err_msg,
                    status="ERROR",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )
            self.add(
                CheckResult(
                    id=f"{prefix}cross_frontend",
                    group="Cruce entre redes",
                    name="Frontend aislado de todas las IP internas (todas las interfaces)",
                    mandatory=True,
                    origin="frontend_web (public)",
                    destination=f"{len(all_ip_targets)} interfaces internas",
                    expected=f"0/{self.attempts} conexiones exitosas por destino",
                    observed=err_msg,
                    status="ERROR",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )
        else:
            fe_data = json.loads(fe_proc.stdout.strip())
            pos_before = fe_data["positive_before"]
            pos_after = fe_data["positive_after"]
            pos_ok = bool(pos_before.get("ok")) and bool(pos_after.get("ok"))
            self.add(
                CheckResult(
                    id=f"{prefix}cross_frontend_positive",
                    group="Cruce entre redes",
                    name="Frontend alcanza gateway (http://gateway:8000/) antes y después",
                    mandatory=True,
                    origin="frontend_web (public)",
                    destination="http://gateway:8000/",
                    expected="HTTP 200 antes y después",
                    observed=f"antes={pos_before.get('detail')}, después={pos_after.get('detail')}",
                    status="PASS" if pos_ok else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )
            probe_results = fe_data["targets"]
            probe_status, probe_obs = self._evaluate_probe_targets(probe_results)
            self.add(
                CheckResult(
                    id=f"{prefix}cross_frontend",
                    group="Cruce entre redes",
                    name="Frontend aislado de todas las IP internas (todas las interfaces)",
                    mandatory=True,
                    origin="frontend_web (public)",
                    destination=f"{len(all_ip_targets)} interfaces internas",
                    expected=f"0/{self.attempts} conexiones exitosas por destino",
                    observed=probe_obs,
                    status=probe_status,
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                    attempts=probe_results,
                )
            )

        # Cruce 2: desde un contenedor en una red bridge ajena hacia puerto publicado del gateway (positivo)
        # y hacia todas las IP internas (negativo)
        alien_net = "undesparche_sec_alien_probe"
        t0 = time.perf_counter()
        _run_cmd(["docker", "network", "rm", alien_net])
        create_net = _run_cmd(["docker", "network", "create", "--driver", "bridge", alien_net])
        if create_net.returncode != 0:
            err_msg = f"no se pudo crear red temporal: {create_net.stderr.strip()}"
            self.add(
                CheckResult(
                    id=f"{prefix}cross_alien_positive",
                    group="Cruce entre redes",
                    name="Contenedor en red ajena alcanza puerto publicado del gateway (:8000)",
                    mandatory=True,
                    origin=f"contenedor temporal ({alien_net})",
                    destination="http://host.docker.internal:8000/",
                    expected="HTTP 200 antes y después",
                    observed=err_msg,
                    status="ERROR",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )
            self.add(
                CheckResult(
                    id=f"{prefix}cross_alien_container",
                    group="Cruce entre redes",
                    name="Contenedor en red ajena aislado de todas las IP internas",
                    mandatory=True,
                    origin=f"contenedor temporal ({alien_net})",
                    destination=f"{len(all_ip_targets)} interfaces internas",
                    expected="0 conexiones exitosas",
                    observed=err_msg,
                    status="ERROR",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )
        else:
            try:
                gw_image = json.loads(_run_cmd(["docker", "inspect", "undesparche_gateway"]).stdout)[0]["Config"]["Image"]
                alien_script = _python_cross_probe_script(
                    all_ip_targets,
                    self.attempts,
                    self.timeout,
                    positive_url="http://host.docker.internal:8000/",
                )
                alien_proc = _run_cmd(
                    [
                        "docker",
                        "run",
                        "--rm",
                        "--add-host=host.docker.internal:host-gateway",
                        "--network",
                        alien_net,
                        gw_image,
                        "python",
                        "-c",
                        alien_script,
                    ],
                    timeout=max(60.0, len(all_ip_targets) * self.attempts * self.timeout + 25),
                )
                if alien_proc.returncode != 0:
                    err_msg = f"error ejecutando sonda externa: {alien_proc.stderr.strip()}"
                    self.add(
                        CheckResult(
                            id=f"{prefix}cross_alien_positive",
                            group="Cruce entre redes",
                            name="Contenedor en red ajena alcanza puerto publicado del gateway (:8000)",
                            mandatory=True,
                            origin=f"contenedor temporal ({alien_net})",
                            destination="http://host.docker.internal:8000/",
                            expected="HTTP 200 antes y después",
                            observed=err_msg,
                            status="ERROR",
                            duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                        )
                    )
                    self.add(
                        CheckResult(
                            id=f"{prefix}cross_alien_container",
                            group="Cruce entre redes",
                            name="Contenedor en red ajena aislado de todas las IP internas",
                            mandatory=True,
                            origin=f"contenedor temporal ({alien_net})",
                            destination=f"{len(all_ip_targets)} interfaces internas",
                            expected="0 conexiones exitosas",
                            observed=err_msg,
                            status="ERROR",
                            duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                        )
                    )
                else:
                    alien_data = json.loads(alien_proc.stdout.strip())
                    pos_before = alien_data["positive_before"]
                    pos_after = alien_data["positive_after"]
                    pos_ok = bool(pos_before.get("ok")) and bool(pos_after.get("ok"))
                    self.add(
                        CheckResult(
                            id=f"{prefix}cross_alien_positive",
                            group="Cruce entre redes",
                            name="Contenedor en red ajena alcanza puerto publicado del gateway (:8000)",
                            mandatory=True,
                            origin=f"contenedor temporal ({alien_net})",
                            destination="http://host.docker.internal:8000/",
                            expected="HTTP 200 antes y después",
                            observed=f"antes={pos_before.get('detail')}, después={pos_after.get('detail')}",
                            status="PASS" if pos_ok else "FAIL",
                            duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                        )
                    )
                    probe_results = alien_data["targets"]
                    probe_status, probe_obs = self._evaluate_probe_targets(probe_results)
                    self.add(
                        CheckResult(
                            id=f"{prefix}cross_alien_container",
                            group="Cruce entre redes",
                            name="Contenedor en red ajena aislado de todas las IP internas",
                            mandatory=True,
                            origin=f"contenedor temporal ({alien_net})",
                            destination=f"{len(all_ip_targets)} interfaces internas",
                            expected="0 conexiones exitosas",
                            observed=probe_obs,
                            status=probe_status,
                            duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                            attempts=probe_results,
                        )
                    )
            finally:
                _run_cmd(["docker", "network", "rm", alien_net])

        # Restricciones del gateway: sin conexión directa a PostgreSQL (5432) ni RabbitMQ (5672/15672) por IP
        gw_restricted_targets = [
            t for t in all_ip_targets if t["service"] in {"db", "rabbitmq"}
        ]
        t0 = time.perf_counter()
        gw_script = _python_cross_probe_script(gw_restricted_targets, self.attempts, self.timeout)
        gw_proc = _run_cmd(
            ["docker", "exec", "undesparche_gateway", "python", "-c", gw_script],
            timeout=max(30.0, len(gw_restricted_targets) * self.attempts * self.timeout + 15),
        )
        if gw_proc.returncode != 0:
            self.add(
                CheckResult(
                    id=f"{prefix}gw_no_db_rabbitmq",
                    group="Restricciones del gateway",
                    name="Gateway sin acceso directo por IP a PostgreSQL ni RabbitMQ",
                    mandatory=True,
                    origin="undesparche_gateway (public, backend)",
                    destination="db:5432, rabbitmq:5672, rabbitmq:15672",
                    expected="0 conexiones exitosas",
                    observed=f"error ejecutando sonda en gateway: {gw_proc.stderr.strip()}",
                    status="ERROR",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )
        else:
            gw_data = json.loads(gw_proc.stdout.strip())
            probe_results = gw_data["targets"]
            probe_status, probe_obs = self._evaluate_probe_targets(probe_results)
            self.add(
                CheckResult(
                    id=f"{prefix}gw_no_db_rabbitmq",
                    group="Restricciones del gateway",
                    name="Gateway sin acceso directo por IP a PostgreSQL ni RabbitMQ",
                    mandatory=True,
                    origin="undesparche_gateway (public, backend)",
                    destination="db:5432, rabbitmq:5672, rabbitmq:15672",
                    expected="0 conexiones exitosas",
                    observed=probe_obs,
                    status=probe_status,
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                    attempts=probe_results,
                )
            )

        if self.profile == "load-balancer":
            self.run_gateway_events_route_checks(topo, prefix=prefix)

    def run_gateway_events_route_checks(self, topo: dict[str, Any], prefix: str = "") -> None:
        """Require the Gateway to reach HAProxy and block direct Events access by name and IP."""
        event_ip_targets = [
            target
            for target in self._collect_internal_ip_targets(topo)
            if target["service"] in {"events", "events-replica"}
        ]
        targets = [
            {"kind": "name", "service": "events", "host": "events", "port": 8002},
            {"kind": "name", "service": "events-replica", "host": "events-replica", "port": 8002},
            *[
                {
                    "kind": "ip",
                    "service": target["service"],
                    "network": target["network"],
                    "host": target["ip"],
                    "port": target["port"],
                }
                for target in event_ip_targets
            ],
        ]
        payload = json.dumps({"targets": targets, "attempts": self.attempts, "timeout": self.timeout})
        probe_code = f"""
import errno, json, socket, time, urllib.error, urllib.request
cfg = json.loads({payload!r})
blocked_errnos = {{errno.ECONNREFUSED, errno.ETIMEDOUT, errno.EHOSTUNREACH, errno.ENETUNREACH, errno.ECONNRESET, errno.ECONNABORTED}}

def probe_tcp(target):
    attempts = []
    any_connected = False
    any_error = False
    for index in range(1, cfg['attempts'] + 1):
        started = time.perf_counter()
        try:
            with socket.create_connection((target['host'], int(target['port'])), timeout=cfg['timeout']):
                outcome, detail = 'CONNECTED', 'TCP connected'
                any_connected = True
        except socket.gaierror as error:
            if target['kind'] == 'name':
                outcome, detail = 'BLOCKED', f'name unavailable: {{error}}'
            else:
                outcome, detail = 'ERROR', f'IP lookup error: {{error}}'
                any_error = True
        except PermissionError as error:
            outcome, detail = 'ERROR', f'permission error: {{error}}'
            any_error = True
        except OSError as error:
            code = getattr(error, 'errno', None)
            if code in blocked_errnos or isinstance(error, (TimeoutError, socket.timeout)):
                outcome, detail = 'BLOCKED', f'blocked (errno={{code}})'
            else:
                outcome, detail = 'ERROR', f'network error (errno={{code}}): {{error}}'
                any_error = True
        attempts.append({{'attempt': index, 'outcome': outcome, 'detail': detail, 'duration_ms': round((time.perf_counter() - started) * 1000, 2)}})
    return {{**target, 'any_connected': any_connected, 'any_error': any_error, 'attempts': attempts}}

started = time.perf_counter()
try:
    import ssl
    context = ssl.create_default_context(cafile='/certs/ca.crt')
    context.load_cert_chain('/certs/gateway-client.crt', '/certs/gateway-client.key')
    with urllib.request.urlopen('https://events-lb:8080/healthz', timeout=cfg['timeout'], context=context) as response:
        lb_probe = {{'status': response.status, 'content_type': response.headers.get('content-type', ''), 'detail': 'HTTP ' + str(response.status)}}
except urllib.error.HTTPError as error:
    lb_probe = {{'status': error.code, 'content_type': error.headers.get('content-type', ''), 'detail': 'HTTP ' + str(error.code)}}
except Exception as error:
    lb_probe = {{'status': None, 'content_type': '', 'detail': type(error).__name__ + ': ' + str(error)}}
lb_probe['duration_ms'] = round((time.perf_counter() - started) * 1000, 2)
results = [probe_tcp(target) for target in cfg['targets']]
print(json.dumps({{'load_balancer': lb_probe, 'targets': results}}))
"""
        started = time.perf_counter()
        proc = _run_cmd(
            ["docker", "exec", topo["services"]["gateway"]["container"], "python", "-c", probe_code],
            timeout=max(30.0, len(targets) * self.attempts * self.timeout + 15),
        )
        if proc.returncode != 0:
            self.add(
                CheckResult(
                    id=f"{prefix}gw_events_route_probe",
                    group="Restricciones del gateway",
                    name="Gateway alcanza HAProxy y no alcanza Events directamente",
                    mandatory=True,
                    origin=f"{topo['services']['gateway']['container']} (public, backend)",
                    destination="events-lb:8080 y Events por nombre/IP",
                    expected="HTTP 200 por HAProxy; acceso directo bloqueado",
                    observed=f"error ejecutando la sonda: {proc.stderr.strip() or proc.stdout.strip()}",
                    status="ERROR",
                    duration_ms=round((time.perf_counter() - started) * 1000, 2),
                )
            )
            return

        data = json.loads(proc.stdout.strip())
        lb = data["load_balancer"]
        name_targets = [target for target in data["targets"] if target["kind"] == "name"]
        ip_targets = [target for target in data["targets"] if target["kind"] == "ip"]
        for check_id, name, destination, observed_targets in (
            (
                "gw_events_lb_allowed",
                "Gateway alcanza el monitor de HAProxy",
                "https://events-lb:8080/healthz (mTLS)",
                None,
            ),
            (
                "gw_no_events_by_name",
                "Gateway no alcanza Events por nombre DNS",
                "events:8002, events-replica:8002",
                name_targets,
            ),
            (
                "gw_no_events_by_ip",
                "Gateway no alcanza Events por IP directa",
                "interfaces de Events y Events replica",
                ip_targets,
            ),
        ):
            if check_id == "gw_events_lb_allowed":
                ok = lb["status"] == 200
                observed = f"{lb['detail']} ({lb['duration_ms']} ms)"
            else:
                ok = bool(observed_targets) and all(
                    not target["any_connected"] and not target["any_error"]
                    for target in observed_targets
                )
                observed = self._evaluate_probe_targets(observed_targets)[1]
            self.add(
                CheckResult(
                    id=f"{prefix}{check_id}",
                    group="Restricciones del gateway",
                    name=name,
                    mandatory=True,
                    origin=f"{topo['services']['gateway']['container']} (public, backend)",
                    destination=destination,
                    expected="HTTP 200" if check_id == "gw_events_lb_allowed" else "0 conexiones TCP exitosas",
                    observed=observed,
                    status="PASS" if ok else "FAIL",
                    duration_ms=round((time.perf_counter() - started) * 1000, 2),
                    attempts=observed_targets or [],
                )
            )

    def run_internal_integration_and_egress_checks(self) -> None:
        # 1. PostgreSQL desde users, events, inventory (solo lectura)
        for svc in ("users", "events", "inventory"):
            t0 = time.perf_counter()
            proc = _run_cmd(
                [
                    "docker",
                    "compose",
                    "-f",
                    self.compose_file,
                    "exec",
                    "-T",
                    svc,
                    "python",
                    "-c",
                    (
                        "import os, django; "
                        f"os.environ.setdefault('DJANGO_SETTINGS_MODULE', '{svc}_service.settings'); "
                        "django.setup(); "
                        "from django.db import connection; "
                        "c = connection.cursor(); c.execute('SELECT 1'); "
                        "print('db_ok', c.fetchone()[0])"
                    ),
                ]
            )
            ok = proc.returncode == 0 and "db_ok 1" in proc.stdout
            self.add(
                CheckResult(
                    id=f"int_db_{svc}",
                    group="Integración interna",
                    name=f"{svc} consulta PostgreSQL (db:5432)",
                    mandatory=True,
                    origin=f"{svc} (data)",
                    destination="db:5432",
                    expected="SELECT 1 -> db_ok 1",
                    observed=proc.stdout.strip() or proc.stderr.strip(),
                    status="PASS" if ok else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )

        # 2. Notifications health y modo EMAIL_DRY_RUN=true + flujo RabbitMQ -> Notifications
        t0 = time.perf_counter()
        health_proc = _run_cmd(
            [
                "docker",
                "compose",
                "-f",
                self.compose_file,
                "exec",
                "-T",
                "notifications_service",
                "python",
                "-c",
                "from urllib.request import urlopen; print(urlopen('http://127.0.0.1:8090/health', timeout=4).read().decode())",
            ]
        )
        health_data: dict[str, Any] = {}
        health_ok = False
        if health_proc.returncode == 0:
            try:
                health_data = json.loads(health_proc.stdout.strip())
                health_ok = health_data.get("status") == "ok" and bool(health_data.get("rabbitmq"))
            except json.JSONDecodeError:
                pass
        self.add(
            CheckResult(
                id="int_notifications_health",
                group="Integración interna",
                name="notifications_service conectado a RabbitMQ (/health)",
                mandatory=True,
                origin="notifications_service (messaging)",
                destination="rabbitmq:5672",
                expected="status=ok, rabbitmq=True",
                observed=health_proc.stdout.strip() or health_proc.stderr.strip(),
                status="PASS" if health_ok else "FAIL",
                duration_ms=round((time.perf_counter() - t0) * 1000, 2),
            )
        )

        # Publicación de mensaje de prueba identificable solo si email_mode == "dry-run"
        dry_run_active = health_data.get("email_mode") == "dry-run"
        for src_svc, ntype, extra_data in (
            (
                "events",
                "event.rescheduled",
                {
                    "event_name": "[SEC-TEST] Verificacion segmentacion",
                    "place": "Auditorio",
                    "previous_datetime_start": "2026-11-26T14:00:00Z",
                    "datetime_start": "2026-11-26T15:00:00Z",
                    "datetime_end": "2026-11-26T17:00:00Z",
                },
            ),
            (
                "inventory",
                "implement.reserved",
                {
                    "implement_name": "[SEC-TEST] Balon de prueba",
                    "expires_at": "2026-11-26T15:10:00Z",
                },
            ),
        ):
            t0 = time.perf_counter()
            if not dry_run_active:
                self.add(
                    CheckResult(
                        id=f"int_mq_{src_svc}",
                        group="Integración interna",
                        name=f"Flujo {src_svc} -> RabbitMQ -> notifications_service (dry-run)",
                        mandatory=True,
                        origin=f"{src_svc} (messaging)",
                        destination="notifications_service",
                        expected="email_mode=dry-run para prueba segura sin envío real",
                        observed=f"bloqueado: email_mode={health_data.get('email_mode')}",
                        status="FAIL",
                        duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                    )
                )
                continue

            marker_id = f"sec-test-{src_svc}-{int(time.time() * 1000)}"
            since_ts = _now_iso()
            unique_data = dict(extra_data)
            if "event_name" in unique_data:
                unique_data["event_name"] = f"[SEC-TEST-{marker_id}] Verificacion segmentacion"
            if "implement_name" in unique_data:
                unique_data["implement_name"] = f"[SEC-TEST-{marker_id}] Balon de prueba"
            pub_code = (
                "import json; "
                "from core.notifications_publisher import _publish_sync; "
                f"body = json.dumps({{'message_id': {marker_id!r}, 'schema_version': 1, "
                f"'type': {ntype!r}, 'source': {src_svc!r}, 'occurred_at': {since_ts!r}, "
                "'recipients': [{'email': 'sec-test@unal.edu.co', 'name': 'SecTest'}], "
                f"'data': {unique_data!r}}}).encode(); "
                f"_publish_sync(body, {marker_id!r}); "
                "print('published')"
            )
            pub_proc = _run_cmd(
                [
                    "docker",
                    "compose",
                    "-f",
                    self.compose_file,
                    "exec",
                    "-T",
                    src_svc,
                    "python",
                    "-c",
                    pub_code,
                ]
            )
            consumed = False
            obs = pub_proc.stdout.strip() or pub_proc.stderr.strip()
            if pub_proc.returncode == 0 and "published" in pub_proc.stdout:
                deadline = time.time() + 10.0
                while time.time() < deadline:
                    logs_proc = _run_cmd(
                        [
                            "docker",
                            "compose",
                            "-f",
                            self.compose_file,
                            "logs",
                            "--since",
                            since_ts,
                            "notifications_service",
                        ]
                    )
                    if "[DRY-RUN]" in logs_proc.stdout and marker_id in logs_proc.stdout:
                        consumed = True
                        obs = f"mensaje {marker_id} procesado en modo [DRY-RUN]"
                        break
                    time.sleep(0.5)
                if not consumed:
                    obs = f"publicado {marker_id}, pero no apareció [DRY-RUN] en logs dentro de 10s"

            self.add(
                CheckResult(
                    id=f"int_mq_{src_svc}",
                    group="Integración interna",
                    name=f"Flujo {src_svc} -> RabbitMQ -> notifications_service (dry-run)",
                    mandatory=True,
                    origin=f"{src_svc} (messaging)",
                    destination="rabbitmq -> notifications_service",
                    expected="Publicación AMQP confirmada y consumo [DRY-RUN]",
                    observed=obs,
                    status="PASS" if consumed else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )

        # 3. Salidas externas legítimas + verificación de aislamiento de salida en internos
        # 3a. Gateway -> Firebase Auth certs HTTPS
        t0 = time.perf_counter()
        gw_egress = _run_cmd(
            [
                "docker",
                "compose",
                "-f",
                self.compose_file,
                "exec",
                "-T",
                "gateway",
                "python",
                "-c",
                (
                    "import httpx; "
                    "from app.firebase import init_firebase; init_firebase(); "
                    "r = httpx.get('https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com', timeout=8); "
                    "print('firebase_egress', r.status_code)"
                ),
            ]
        )
        ok_gw_egress = gw_egress.returncode == 0 and "firebase_egress 200" in gw_egress.stdout
        self.add(
            CheckResult(
                id="egress_gateway_firebase",
                group="Salidas externas",
                name="Gateway accede a Firebase Auth (HTTPS) por red public",
                mandatory=True,
                origin="gateway (public)",
                destination="googleapis.com (Firebase Auth)",
                expected="init_firebase OK + HTTP 200",
                observed=gw_egress.stdout.strip() or gw_egress.stderr.strip(),
                status="PASS" if ok_gw_egress else "FAIL",
                duration_ms=round((time.perf_counter() - t0) * 1000, 2),
            )
        )

        # 3b. Events & Inventory -> Firebase Storage (lectura autorizada)
        for svc in ("events", "inventory"):
            t0 = time.perf_counter()
            stg_proc = _run_cmd(
                [
                    "docker",
                    "compose",
                    "-f",
                    self.compose_file,
                    "exec",
                    "-T",
                    svc,
                    "python",
                    "-c",
                    (
                        "import os, django; "
                        f"os.environ.setdefault('DJANGO_SETTINGS_MODULE', '{svc}_service.settings'); "
                        "django.setup(); "
                        "from django.conf import settings; "
                        "from firebase_admin import storage; "
                        "from core.firebase import init_firebase; "
                        "init_firebase(); "
                        "b = storage.bucket(settings.FIREBASE_STORAGE_BUCKET); "
                        "blobs = list(b.list_blobs(max_results=1)); "
                        "print('storage_ok', b.name, len(blobs))"
                    ),
                ]
            )
            ok_stg = stg_proc.returncode == 0 and "storage_ok" in stg_proc.stdout
            self.add(
                CheckResult(
                    id=f"egress_{svc}_storage",
                    group="Salidas externas",
                    name=f"{svc} lectura autorizada en Firebase Storage",
                    mandatory=True,
                    origin=f"{svc} (egress_{svc})",
                    destination="Firebase Storage HTTPS",
                    expected="storage_ok <bucket>",
                    observed=stg_proc.stdout.strip() or stg_proc.stderr.strip(),
                    status="PASS" if ok_stg else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )

        # 3c. Notifications -> Brevo HTTPS reachability (sin enviar correo)
        t0 = time.perf_counter()
        brevo_proc = _run_cmd(
            [
                "docker",
                "compose",
                "-f",
                self.compose_file,
                "exec",
                "-T",
                "notifications_service",
                "python",
                "-c",
                "import httpx; r = httpx.get('https://api.brevo.com/v3/account', timeout=8); print('brevo_https', r.status_code)",
            ]
        )
        ok_brevo = brevo_proc.returncode == 0 and "brevo_https" in brevo_proc.stdout
        self.add(
            CheckResult(
                id="egress_notifications_brevo",
                group="Salidas externas",
                name="notifications_service conectividad HTTPS hacia Brevo",
                mandatory=True,
                origin="notifications_service (egress_notifications)",
                destination="https://api.brevo.com/v3/account",
                expected="Respuesta HTTPS de api.brevo.com (ej. 401/200 sin error TLS/red)",
                observed=brevo_proc.stdout.strip() or brevo_proc.stderr.strip(),
                status="PASS" if ok_brevo else "FAIL",
                duration_ms=round((time.perf_counter() - t0) * 1000, 2),
            )
        )

        # 3d. Control negativo de salida en servicio totalmente interno (users):
        # evalúa el resultado estructurado dentro del contenedor para no confundir errores de docker exec / permisos.
        self._check_users_no_egress()

    def _check_users_no_egress(self) -> None:
        t0 = time.perf_counter()
        probe_code = (
            "import errno, json, socket; "
            "BLOCKED = {errno.ECONNREFUSED, errno.ETIMEDOUT, errno.EHOSTUNREACH, errno.ENETUNREACH, errno.ECONNRESET, errno.ECONNABORTED}; "
            "out = {}; "
            "\ntry:\n"
            " s = socket.create_connection(('1.1.1.1', 443), timeout=3); s.close(); "
            " out = {'outcome': 'CONNECTED', 'detail': 'TCP connected'}\n"
            "except PermissionError as exc:\n"
            " out = {'outcome': 'ERROR', 'detail': f'permission error ({type(exc).__name__}: {exc})'}\n"
            "except socket.gaierror as exc:\n"
            " out = {'outcome': 'ERROR', 'detail': f'dns error ({type(exc).__name__}: {exc})'}\n"
            "except (TimeoutError, socket.timeout) as exc:\n"
            " out = {'outcome': 'BLOCKED', 'detail': f'blocked (timeout: {type(exc).__name__})'}\n"
            "except ConnectionRefusedError as exc:\n"
            " out = {'outcome': 'BLOCKED', 'detail': f'blocked (refused: {type(exc).__name__})'}\n"
            "except OSError as exc:\n"
            " out = {'outcome': 'BLOCKED' if exc.errno in BLOCKED else 'ERROR', 'detail': f'errno={exc.errno} ({type(exc).__name__}: {exc})'}\n"
            "except Exception as exc:\n"
            " out = {'outcome': 'ERROR', 'detail': f'unexpected ({type(exc).__name__}: {exc})'}\n"
            "print(json.dumps(out))"
        )
        proc = _run_cmd(
            ["docker", "compose", "-f", self.compose_file, "exec", "-T", "users", "python", "-c", probe_code]
        )

        status = "ERROR"
        observed = ""
        if proc.returncode != 0:
            observed = f"ERROR ejecutando sonda en users (rc={proc.returncode}): {proc.stderr.strip() or proc.stdout.strip()}"
        else:
            try:
                parsed = json.loads(proc.stdout.strip())
                outcome = parsed.get("outcome")
                detail = parsed.get("detail", "")
                if outcome == "BLOCKED":
                    status = "PASS"
                    observed = detail
                elif outcome == "CONNECTED":
                    status = "FAIL"
                    observed = f"EXPUESTO: users alcanzó Internet ({detail})"
                else:
                    status = "ERROR"
                    observed = f"ERROR en sonda de salida: {detail}"
            except json.JSONDecodeError:
                status = "ERROR"
                observed = f"ERROR parseando salida de users: {proc.stdout.strip()}"

        self.add(
            CheckResult(
                id="egress_users_blocked",
                group="Salidas externas",
                name="users sin salida externa (solo redes internal:true)",
                mandatory=True,
                origin="users (backend, data)",
                destination="1.1.1.1:443",
                expected="Conexión externa bloqueada (BLOCKED)",
                observed=observed,
                status=status,
                duration_ms=round((time.perf_counter() - t0) * 1000, 2),
            )
        )

    def run_local(self, recreate: bool) -> None:
        topo = _discover_docker_topology(
            self.compose_file,
            expected_networks=self.expected_networks,
            expected_services=self.expected_services,
            expected_jobs=self.expected_jobs,
        )
        self.metadata["topology"] = topo

        self.run_health_checks(topo, phase="before")
        self.run_config_checks(topo)
        self.run_authorized_and_auth_checks()
        self.run_direct_port_checks([self.target_host])
        self.run_cross_network_and_gateway_checks(topo)
        self.run_internal_integration_and_egress_checks()
        topo_after_probes = _discover_docker_topology(
            self.compose_file,
            expected_networks=self.expected_networks,
            expected_services=self.expected_services,
            expected_jobs=self.expected_jobs,
        )
        self.run_health_checks(topo_after_probes, phase="after")

        if recreate:
            t0 = time.perf_counter()
            rec_proc = _run_cmd(
                ["docker", "compose", "-f", self.compose_file, "up", "-d", "--force-recreate", "--wait"],
                timeout=180.0,
            )
            ok_rec = rec_proc.returncode == 0
            self.add(
                CheckResult(
                    id="recreate_containers",
                    group="Persistencia de la política",
                    name="Recrear contenedores con docker compose up -d --force-recreate",
                    mandatory=True,
                    origin="docker compose",
                    destination="stack completo",
                    expected="Recreado saludable sin -v",
                    observed="OK" if ok_rec else rec_proc.stderr.strip(),
                    status="PASS" if ok_rec else "FAIL",
                    duration_ms=round((time.perf_counter() - t0) * 1000, 2),
                )
            )
            if ok_rec:
                topo_after = _discover_docker_topology(
                    self.compose_file,
                    expected_networks=self.expected_networks,
                    expected_services=self.expected_services,
                    expected_jobs=self.expected_jobs,
                )
                self.metadata["topology_after_recreate"] = topo_after
                self.run_health_checks(topo_after, phase="before", prefix="post_recreate_")
                self.run_config_checks(topo_after, prefix="post_recreate_")
                self.run_authorized_and_auth_checks(prefix="post_recreate_")
                self.run_direct_port_checks([self.target_host], prefix="post_recreate_")
                self.run_cross_network_and_gateway_checks(topo_after, prefix="post_recreate_")
                topo_after_post_probes = _discover_docker_topology(
                    self.compose_file,
                    expected_networks=self.expected_networks,
                    expected_services=self.expected_services,
                    expected_jobs=self.expected_jobs,
                )
                self.run_health_checks(topo_after_post_probes, phase="after", prefix="post_recreate_")

    def run_remote(self) -> None:
        self.run_authorized_and_auth_checks()
        self.run_direct_port_checks([self.target_host])

    def build_report(self) -> dict[str, Any]:
        passed = sum(1 for r in self.results if r.status == "PASS")
        failed = sum(1 for r in self.results if r.status == "FAIL")
        errored = sum(1 for r in self.results if r.status == "ERROR")
        skipped = sum(1 for r in self.results if r.status == "SKIPPED")
        mandatory_failed = sum(
            1 for r in self.results if r.status in {"FAIL", "ERROR"} and r.mandatory
        )
        mandatory_skipped = sum(
            1 for r in self.results if r.status == "SKIPPED" and r.mandatory
        )
        executed_passed = mandatory_failed == 0
        complete = mandatory_failed == 0 and mandatory_skipped == 0 and skipped == 0

        if not executed_passed:
            overall = "FAIL"
        elif not complete:
            overall = "INCOMPLETE"
        else:
            overall = "PASS"

        return {
            "metadata": self.metadata,
            "summary": {
                "total": len(self.results),
                "executed": passed + failed + errored,
                "passed": passed,
                "failed": failed,
                "errored": errored,
                "skipped": skipped,
                "mandatory_failed": mandatory_failed,
                "mandatory_skipped": mandatory_skipped,
                "executed_passed": executed_passed,
                "complete": complete,
                "overall": overall,
            },
            "checks": [asdict(r) for r in self.results],
        }


def format_text_summary(report: dict[str, Any]) -> str:
    meta = report["metadata"]
    summary = report["summary"]
    executed_label = "PASS" if summary["executed_passed"] else "FAIL"
    completeness_label = "COMPLETA" if summary["complete"] else "INCOMPLETA (faltan requisitos obligatorios)"
    lines = [
        "=" * 78,
        "UNDesparche — Verificación de Segmentación de Red",
        "=" * 78,
        f"Fecha (UTC)   : {meta['timestamp_utc']}",
        f"Modo          : {meta['mode']}",
        f"Origen        : {meta['source_label']}",
        f"Host objetivo : {meta['target_host']}",
        f"Intentos/Tout : {meta['attempts_per_target']} intentos / {meta['timeout_seconds']}s timeout",
        f"Resultado     : {summary['overall']} "
        f"(Ejecutadas={executed_label} | Validación={completeness_label})",
        f"Conteos       : PASS={summary['passed']}, FAIL={summary['failed']}, "
        f"ERROR={summary['errored']}, SKIPPED={summary['skipped']}, "
        f"MANDATORY_FAIL={summary['mandatory_failed']}, MANDATORY_SKIPPED={summary['mandatory_skipped']}",
        "-" * 78,
    ]
    for c in report["checks"]:
        lines.append(
            f"[{c['status']:7s}] [{c['group']}] {c['name']} "
            f"| {c['origin']} -> {c['destination']} | esperado={c['expected']} "
            f"| observado={c['observed']} ({c['duration_ms']} ms)"
        )
    lines.append("=" * 78)
    return "\n".join(lines)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Verificador reproducible de Network Segmentation en UNDesparche."
    )
    parser.add_argument(
        "--mode",
        choices=("local", "remote"),
        default="local",
        help="local: inspecciona Docker y ejecuta pruebas internas/cruce; remote: pruebas LAN sin Docker.",
    )
    parser.add_argument(
        "--target-host",
        default=None,
        help="IP o host objetivo (por defecto 127.0.0.1 en modo local; obligatorio en modo remote).",
    )
    parser.add_argument(
        "--evidence-dir",
        default="docs/security/network-segmentation/evidence",
        help="Directorio donde se guardarán los reportes JSON y TXT.",
    )
    parser.add_argument(
        "--compose-file",
        default="docker-compose.yml",
        help="Ruta al archivo docker-compose.yml (solo modo local).",
    )
    parser.add_argument(
        "--profile",
        choices=("auto", "lab4", "load-balancer"),
        default="auto",
        help="auto detecta events-lb en Compose local y usa load-balancer en remoto.",
    )
    parser.add_argument(
        "--config-only",
        action="store_true",
        help="Comprueba puertos, redes, migración y ruta Gateway/HAProxy/Events sin sondas generales de aplicación o egreso.",
    )
    parser.add_argument(
        "--attempts",
        type=int,
        default=3,
        help="Número de intentos por destino y origen (por defecto 3).",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=5.0,
        help="Timeout en segundos por intento (por defecto 5.0).",
    )
    parser.add_argument(
        "--firebase-token",
        default=None,
        help="ID Token real de Firebase (preferible usar FIREBASE_ID_TOKEN o --prompt-token).",
    )
    parser.add_argument(
        "--prompt-token",
        action="store_true",
        help="Solicita el ID Token de Firebase por entrada oculta sin eco en consola.",
    )
    parser.add_argument(
        "--recreate",
        action="store_true",
        help="Recrea los contenedores con --force-recreate y repite las comprobaciones clave (solo local).",
    )
    parser.add_argument(
        "--source-label",
        default=None,
        help="Etiqueta identificable del origen (p. ej. segundo-equipo-lan).",
    )
    args = parser.parse_args(argv)
    if args.mode == "remote" and args.profile == "auto":
        args.profile = "load-balancer"
    if args.mode == "local" and not args.target_host:
        args.target_host = "127.0.0.1"
    if args.mode == "remote" and not args.target_host:
        parser.error("--target-host es obligatorio en --mode remote.")
    if args.mode == "remote" and args.config_only:
        parser.error("--config-only requiere --mode local.")
    return args


def resolve_topology_profile(compose_file: str, requested: str) -> str:
    if requested != "auto":
        return requested
    proc = _run_cmd(["docker", "compose", "-f", compose_file, "config", "--services"])
    if proc.returncode != 0:
        raise RuntimeError(f"docker compose config --services falló: {proc.stderr.strip()}")
    return "load-balancer" if "events-lb" in proc.stdout.splitlines() else "lab4"


def exit_code_for_report(report: dict[str, Any]) -> int:
    overall = report["summary"]["overall"]
    if overall == "PASS":
        return 0
    if overall == "INCOMPLETE":
        return 2
    return 1


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    profile = resolve_topology_profile(args.compose_file, args.profile) if args.mode == "local" else args.profile
    token = args.firebase_token or os.getenv("FIREBASE_ID_TOKEN") or None
    if args.prompt_token and not token:
        token = getpass.getpass("Firebase ID Token (entrada oculta, Enter para omitir): ").strip() or None

    verifier = Verifier(
        mode=args.mode,
        target_host=args.target_host,
        compose_file=args.compose_file,
        attempts=args.attempts,
        timeout=args.timeout,
        firebase_token=token,
        source_label=args.source_label,
        profile=profile,
    )

    if args.mode == "local":
        if args.config_only:
            topo = _discover_docker_topology(
                args.compose_file,
                expected_networks=verifier.expected_networks,
                expected_services=verifier.expected_services,
                expected_jobs=verifier.expected_jobs,
            )
            verifier.metadata["topology"] = topo
            verifier.run_config_checks(topo)
            if profile == "load-balancer":
                verifier.run_gateway_events_route_checks(topo)
        else:
            verifier.run_local(recreate=args.recreate)
    else:
        verifier.run_remote()

    report = verifier.build_report()
    summary_text = format_text_summary(report)

    evidence_dir = Path(args.evidence_dir)
    evidence_dir.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    json_path = evidence_dir / f"verification-{args.mode}-{stamp}.json"
    txt_path = evidence_dir / f"verification-{args.mode}-{stamp}.txt"
    latest_json = evidence_dir / f"latest-{args.mode}.json"

    json_content = json.dumps(report, indent=2, ensure_ascii=False)
    json_path.write_text(json_content, encoding="utf-8")
    latest_json.write_text(json_content, encoding="utf-8")
    txt_path.write_text(summary_text + "\n", encoding="utf-8")

    print(summary_text)
    print(f"Evidencia JSON: {json_path}")
    print(f"Evidencia TXT : {txt_path}")

    return exit_code_for_report(report)


if __name__ == "__main__":
    sys.exit(main())
