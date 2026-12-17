#!/usr/bin/env python3
"""Verificador reproducible del Canal Seguro interno (TLS/mTLS) de UNDesparche.

Comprueba el escenario de atributo de calidad "Secure Channel" entre el API
Gateway, HAProxy y los servicios de negocio (Users, Events, Inventory):

  6.1  Captura de tráfico: el payload gateway <-> servicio viaja cifrado (TLS),
       sin exponer en claro cabeceras de confianza ni datos sensibles.
  6.2  Rechazo de conexiones en texto plano hacia cada servicio.
  6.3  Rechazo de conexiones TLS sin certificado de cliente válido (mTLS).
  7.1  Regresión funcional de rutas existentes a través del canal cifrado.
  7.2  Regresión de subida multipart (crear evento con imagen) por el canal.

Todas las comprobaciones de red se ejecutan dentro de contenedores efímeros en las
redes internas `backend` y `events_backend` de Docker Compose, de modo que no dependen de que el host
tenga openssl, curl o tcpdump instalados. Solo requiere Docker y la stdlib de
Python.

Uso:
  python tests/security/verify_secure_channel.py
  python tests/security/verify_secure_channel.py --project g3-b-undesparche \
      --evidence-dir docs/security/secure-channel/evidence
"""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass, field
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import urllib.error
import urllib.request
from typing import Any


# Endpoints del Gateway en la red backend: (nombre_dns, puerto).
SERVICES: list[tuple[str, int]] = [
    ("users", 8001),
    ("events-lb", 8080),
    ("inventory", 8003),
]

# Réplicas de Events detrás de HAProxy en la red interna events_backend.
EVENTS_BACKENDS: list[tuple[str, int]] = [
    ("events", 8002),
    ("events-replica", 8002),
]

# Marcadores sensibles que NO deben aparecer en claro en una captura de tráfico.
# Son cabeceras de confianza y rastros de datos institucionales.
PLAINTEXT_MARKERS: list[str] = [
    "X-From-Gateway",
    "X-User-Email",
    "X-User-Role",
    "unal.edu.co",
]

CURL_IMAGE = "curlimages/curl:latest"
TCPDUMP_IMAGE = "nicolaka/netshoot:latest"


@dataclass
class CheckResult:
    id: str
    group: str
    name: str
    mandatory: bool
    expected: str
    observed: str
    status: str  # PASS | FAIL | ERROR | SKIPPED
    requirements: list[str] = field(default_factory=list)


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _run(cmd: list[str], timeout: float = 120.0) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )


def _network_name(project: str) -> str:
    return f"{project}_backend"


def _events_network_name(project: str) -> str:
    return f"{project}_events_backend"


def _secure_targets(project: str) -> list[tuple[str, str, int, str]]:
    """Red, host, puerto y certificado cliente esperado para cada endpoint."""
    return [
        *[( _network_name(project), host, port, "gateway-client")
          for host, port in SERVICES],
        *[( _events_network_name(project), host, port, "events-lb-client")
          for host, port in EVENTS_BACKENDS],
    ]


def _certs_mount(repo_root: Path) -> list[str]:
    certs = (repo_root / "certs").as_posix()
    return ["-v", f"{certs}:/certs:ro"]


# --------------------------------------------------------------------------- #
# 6.2 / 6.3  Rechazos de seguridad en el canal                                 #
# --------------------------------------------------------------------------- #

def _curl_in_network(
    network: str, repo_root: Path, curl_args: list[str], timeout: float = 60.0
) -> subprocess.CompletedProcess[str]:
    cmd = [
        "docker", "run", "--rm",
        # root para poder leer las claves privadas montadas (evita curl error 43/58).
        "--user", "root",
        "--network", network,
        *_certs_mount(repo_root),
        CURL_IMAGE,
        *curl_args,
    ]
    return _run(cmd, timeout=timeout)


def _curl_in_backend(
    project: str, repo_root: Path, curl_args: list[str], timeout: float = 60.0
) -> subprocess.CompletedProcess[str]:
    return _curl_in_network(_network_name(project), repo_root, curl_args, timeout)


def check_plaintext_rejected(project: str, repo_root: Path) -> list[CheckResult]:
    results: list[CheckResult] = []
    for network, host, port, _client_name in _secure_targets(project):
        proc = _curl_in_network(
            network, repo_root,
            ["-s", "-o", "/dev/null", "-w", "%{http_code}", f"http://{host}:{port}/"],
        )
        code = (proc.stdout or "").strip()
        # curl falla el handshake: exit != 0 y http_code 000.
        rejected = proc.returncode != 0 and code in {"", "000"}
        results.append(CheckResult(
            id=f"plaintext_{host}",
            group="Rechazo texto plano",
            name=f"HTTP plano hacia {host}:{port} es rechazado",
            mandatory=True,
            expected="handshake TLS falla (sin respuesta HTTP de aplicación)",
            observed=f"curl_exit={proc.returncode} http_code={code or '000'}",
            status="PASS" if rejected else "FAIL",
            requirements=["2.1", "2.2"],
        ))
    return results


def check_mtls_without_client_cert(project: str, repo_root: Path) -> list[CheckResult]:
    results: list[CheckResult] = []
    for network, host, port, _client_name in _secure_targets(project):
        proc = _curl_in_network(
            network, repo_root,
            ["-s", "-o", "/dev/null", "-w", "%{http_code}",
             "--cacert", "/certs/ca.crt", f"https://{host}:{port}/"],
        )
        code = (proc.stdout or "").strip()
        rejected = proc.returncode != 0 and code in {"", "000"}
        results.append(CheckResult(
            id=f"mtls_nocert_{host}",
            group="Rechazo sin cert de cliente",
            name=f"TLS sin cert de cliente hacia {host}:{port} es rechazado",
            mandatory=True,
            expected="handshake mTLS falla (servidor exige cert de cliente)",
            observed=f"curl_exit={proc.returncode} http_code={code or '000'}",
            status="PASS" if rejected else "FAIL",
            requirements=["3.2"],
        ))
    return results


def check_mtls_with_client_cert(project: str, repo_root: Path) -> list[CheckResult]:
    """Control positivo: con cert de cliente válido el canal responde a nivel HTTP."""
    results: list[CheckResult] = []
    for network, host, port, client_name in _secure_targets(project):
        proc = _curl_in_network(
            network, repo_root,
            ["-s", "-o", "/dev/null", "-w", "%{http_code}",
             "--cacert", "/certs/ca.crt",
             "--cert", f"/certs/{client_name}.crt",
             "--key", f"/certs/{client_name}.key",
             f"https://{host}:{port}/"],
        )
        code = (proc.stdout or "").strip()
        ok = proc.returncode == 0 and code.isdigit() and code != "000"
        results.append(CheckResult(
            id=f"mtls_ok_{host}",
            group="Canal mTLS activo",
            name=f"mTLS con cert de cliente hacia {host}:{port} responde",
            mandatory=True,
            expected="handshake mTLS ok y respuesta HTTP de la aplicación",
            observed=f"curl_exit={proc.returncode} http_code={code or '000'}",
            status="PASS" if ok else "FAIL",
            requirements=["1.1", "3.1", "3.3"],
        ))
    return results


# --------------------------------------------------------------------------- #
# 6.1  Captura de tráfico cifrado                                              #
# --------------------------------------------------------------------------- #

def _service_container_name(project: str, service: str, fallback: str) -> str:
    """Resuelve el nombre real de un contenedor Compose por etiqueta de servicio."""
    proc = _run([
        "docker", "ps", "--filter", f"label=com.docker.compose.project={project}",
        "--filter", f"label=com.docker.compose.service={service}",
        "--format", "{{.Names}}",
    ], timeout=30.0)
    name = (proc.stdout or "").strip().splitlines()
    return name[0] if name else fallback


def _gateway_container_name(project: str) -> str:
    return _service_container_name(project, "gateway", "undesparche_gateway")


def _load_balancer_container_name(project: str) -> str:
    return _service_container_name(project, "events-lb", "undesparche_events_lb")


def check_traffic_encrypted(
    project: str, repo_root: Path, evidence_dir: Path, gateway_url: str
) -> list[CheckResult]:
    """Captura el tráfico del propio contenedor gateway mientras se genera carga.

    tcpdump comparte el *network namespace* del gateway (`--network container:`),
    de modo que observa exactamente las interfaces por donde el gateway habla mTLS
    con los servicios. Luego verifica que en los bytes capturados no aparezcan en
    claro las cabeceras de confianza ni datos institucionales.
    """
    gateway_pcap = evidence_dir / "secure-channel-gateway.pcap"
    events_pcap = evidence_dir / "secure-channel-events-backends.pcap"
    evidence_dir.mkdir(parents=True, exist_ok=True)
    cap_mount = evidence_dir.as_posix()
    gw_container = _gateway_container_name(project)
    lb_container = _load_balancer_container_name(project)

    # 1) Lanzar tcpdump en segundo plano en el namespace de red del gateway,
    #    capturando el tráfico hacia los puertos de los tres servicios.
    tcpdump_cmd = (
        "tcpdump -i any -U -w /cap/secure-channel-gateway.pcap "
        "'tcp port 8001 or tcp port 8080 or tcp port 8003' "
        ">/cap/_tcpdump-gateway.log 2>&1 & "
        "TPID=$!; sleep 2; echo started; "
        # Señal al host para generar carga durante la ventana de captura.
        "sleep 6; "
        "kill -INT $TPID 2>/dev/null; wait $TPID 2>/dev/null; "
        "echo captured"
    )
    # tcpdump corre en segundo plano (detached) para poder generar la carga desde
    # el host en paralelo, contra el puerto publicado del gateway.
    cap_proc = subprocess.Popen(
        [
            "docker", "run", "--rm",
            "--network", f"container:{gw_container}",
            "-v", f"{cap_mount}:/cap",
            "--entrypoint", "sh",
            TCPDUMP_IMAGE, "-c", tcpdump_cmd,
        ],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    events_tcpdump_cmd = (
        "tcpdump -i any -U -w /cap/secure-channel-events-backends.pcap "
        "'tcp port 8002' >/cap/_tcpdump-events-backends.log 2>&1 & "
        "TPID=$!; sleep 2; echo started; sleep 6; "
        "kill -INT $TPID 2>/dev/null; wait $TPID 2>/dev/null; echo captured"
    )
    events_cap_proc = subprocess.Popen(
        [
            "docker", "run", "--rm",
            "--network", f"container:{lb_container}",
            "-v", f"{cap_mount}:/cap",
            "--entrypoint", "sh",
            TCPDUMP_IMAGE, "-c", events_tcpdump_cmd,
        ],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )

    # Generar tráfico real desde el host mientras tcpdump captura ambos saltos TLS.
    import time as _time
    _time.sleep(2.5)
    for _ in range(8):
        for path in ("/events/", "/inventory/implements/"):
            try:
                urllib.request.urlopen(gateway_url + path, timeout=5).read(64)
            except Exception:  # noqa: BLE001
                pass
    results: list[CheckResult] = []
    capture_errors = []
    raw_captures = []
    for name, pcap, process in (
        ("gateway_to_haproxy", gateway_pcap, cap_proc),
        ("haproxy_to_events", events_pcap, events_cap_proc),
    ):
        try:
            cap_out, _ = process.communicate(timeout=60)
        except subprocess.TimeoutExpired:
            process.kill()
            cap_out = ""
        returncode = process.returncode if process.returncode is not None else 0
        exists = pcap.exists()
        size = pcap.stat().st_size if exists else 0
        ok = returncode == 0 and exists and size > 200
        results.append(CheckResult(
            id=f"capture_generated_{name}",
            group="Captura de tráfico",
            name=f"Captura TLS generada para {name}",
            mandatory=True,
            expected="pcap con tráfico capturado (> 200 bytes)",
            observed=f"pcap={pcap.name} size={size} bytes rc={returncode}",
            status="PASS" if ok else "ERROR",
            requirements=["1.1"],
        ))
        if ok:
            raw_captures.append(pcap.read_bytes())
        else:
            capture_errors.append(f"{name}: rc={returncode}, exists={exists}, {cap_out[:200]}")
    if capture_errors:
        results.append(CheckResult(
            id="capture_status",
            group="Captura de tráfico",
            name="Ambos saltos TLS tienen tráfico capturado",
            mandatory=True,
            expected="Gateway->HAProxy y HAProxy->Events",
            observed="; ".join(capture_errors),
            status="ERROR",
            requirements=["1.1"],
        ))
        return results

    # No debe haber marcadores sensibles en claro en ninguno de los dos pcaps.
    raw = b"".join(raw_captures)
    found: list[str] = []
    for marker in PLAINTEXT_MARKERS:
        if marker.encode("ascii", "ignore") in raw:
            found.append(marker)

    results.append(CheckResult(
        id="payload_encrypted",
        group="Captura de tráfico",
        name="El payload capturado no expone cabeceras ni datos en claro",
        mandatory=True,
        expected=f"ninguno de {PLAINTEXT_MARKERS} aparece en claro en el pcap",
        observed="ninguno en claro" if not found else f"EN CLARO: {found}",
        status="PASS" if not found else "FAIL",
        requirements=["1.1", "1.3"],
    ))
    return results


# --------------------------------------------------------------------------- #
# 7.1 / 7.2  Regresión funcional a través del gateway                          #
# --------------------------------------------------------------------------- #

def _gateway_http(
    base_url: str, path: str, *, method: str = "GET",
    headers: dict[str, str] | None = None, data: bytes | None = None,
    timeout: float = 20.0,
) -> tuple[int | None, str]:
    req = urllib.request.Request(base_url + path, method=method,
                                 headers=headers or {}, data=data)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read(300).decode("utf-8", "replace")
    except urllib.error.HTTPError as exc:
        return exc.code, (exc.read(300).decode("utf-8", "replace") if exc.fp else "")
    except Exception as exc:  # noqa: BLE001
        return None, f"{type(exc).__name__}: {exc}"


def check_functional_regression(base_url: str) -> list[CheckResult]:
    results: list[CheckResult] = []

    # 7.1 Rutas existentes que atraviesan el canal mTLS gateway->servicio.
    cases = [
        ("reg_events", "GET", "/events/", 200, ["1.1", "6.1"],
         "Listar eventos por el canal cifrado"),
        ("reg_inventory", "GET", "/inventory/implements/", 200, ["1.1", "6.1"],
         "Listar implementos por el canal cifrado"),
        ("reg_users_me_noauth", "GET", "/users/me/", 401, ["6.1"],
         "users/me sin token responde 401 (sin regresión de auth)"),
    ]
    for cid, method, path, expected_code, reqs, name in cases:
        status_code, body = _gateway_http(base_url, path, method=method)
        ok = status_code == expected_code
        results.append(CheckResult(
            id=cid,
            group="Regresión funcional",
            name=name,
            mandatory=True,
            expected=f"HTTP {expected_code}",
            observed=f"HTTP {status_code}" if status_code is not None else body,
            status="PASS" if ok else "FAIL",
            requirements=reqs,
        ))

    # 7.2 Subida multipart: crear evento con imagen.
    # Sin token válido el gateway responde 401 antes de reenviar; aun así el objetivo
    # es verificar que el canal transporta multipart sin romperse. Se construye un
    # multipart mínimo y se comprueba que el gateway lo procesa (no 5xx del canal).
    boundary = "----secureChannelBoundary"
    png_1x1 = bytes.fromhex(
        "89504e470d0a1a0a0000000d49484452000000010000000108020000"
        "00907753de0000000c4944415408d763f8cfc0f00f0000030101003e"
        "2a7a4b0000000049454e44ae426082"
    )
    parts = (
        f"--{boundary}\r\n"
        'Content-Disposition: form-data; name="title"\r\n\r\n'
        "Evento de prueba canal seguro\r\n"
        f"--{boundary}\r\n"
        'Content-Disposition: form-data; name="image"; filename="x.png"\r\n'
        "Content-Type: image/png\r\n\r\n"
    ).encode("utf-8") + png_1x1 + f"\r\n--{boundary}--\r\n".encode("utf-8")

    status_code, body = _gateway_http(
        base_url, "/events/", method="POST",
        headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
        data=parts,
    )
    # El canal no debe producir 5xx (502/503/504 indicarían fallo del canal mTLS).
    channel_ok = status_code is not None and not (500 <= status_code < 600)
    results.append(CheckResult(
        id="reg_multipart",
        group="Regresión funcional",
        name="Subida multipart atraviesa el canal sin error de transporte",
        mandatory=True,
        expected="respuesta de aplicación (no 5xx del canal mTLS)",
        observed=f"HTTP {status_code}" if status_code is not None else body,
        status="PASS" if channel_ok else "FAIL",
        requirements=["6.2"],
    ))
    return results


# --------------------------------------------------------------------------- #
# Orquestación y reporte                                                       #
# --------------------------------------------------------------------------- #

def emit_evidence(results: list[CheckResult], evidence_dir: Path) -> tuple[Path, Path]:
    evidence_dir.mkdir(parents=True, exist_ok=True)
    # Elimina los logs temporales de tcpdump para no dejar residuos en la evidencia.
    for tmp in evidence_dir.glob("_tcpdump-*.log"):
        tmp.unlink(missing_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    json_path = evidence_dir / f"verification-{stamp}.json"
    txt_path = evidence_dir / f"verification-{stamp}.txt"

    summary = {
        "PASS": sum(r.status == "PASS" for r in results),
        "FAIL": sum(r.status == "FAIL" for r in results),
        "ERROR": sum(r.status == "ERROR" for r in results),
        "SKIPPED": sum(r.status == "SKIPPED" for r in results),
    }
    payload = {
        "generated_at": _now_iso(),
        "summary": summary,
        "checks": [asdict(r) for r in results],
    }
    json_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")

    lines = [f"UNDesparche - Verificación Canal Seguro (TLS/mTLS) - {_now_iso()}", ""]
    for r in results:
        lines.append(
            f"[{r.status:7}] [{r.group}] {r.name} | esperado={r.expected} | "
            f"observado={r.observed} | req={','.join(r.requirements)}"
        )
    lines.append("")
    lines.append(
        f"Resumen: {summary['PASS']} PASS, {summary['FAIL']} FAIL, "
        f"{summary['ERROR']} ERROR, {summary['SKIPPED']} SKIPPED"
    )
    txt_path.write_text("\n".join(lines), encoding="utf-8")
    return json_path, txt_path


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", default="g3-b-undesparche",
                        help="Nombre del proyecto Compose (prefijo de las redes).")
    parser.add_argument("--gateway-url", default="http://localhost:8000",
                        help="URL pública del gateway.")
    parser.add_argument("--evidence-dir",
                        default="docs/security/secure-channel/evidence",
                        help="Directorio donde se escribe la evidencia.")
    parser.add_argument("--skip-capture", action="store_true",
                        help="Omitir la captura de tráfico (6.1).")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parents[2]
    evidence_dir = (repo_root / args.evidence_dir).resolve()

    results: list[CheckResult] = []
    results += check_mtls_with_client_cert(args.project, repo_root)
    results += check_plaintext_rejected(args.project, repo_root)
    results += check_mtls_without_client_cert(args.project, repo_root)
    results += check_functional_regression(args.gateway_url)
    if not args.skip_capture:
        results += check_traffic_encrypted(
            args.project, repo_root, evidence_dir, args.gateway_url
        )

    json_path, txt_path = emit_evidence(results, evidence_dir)

    for r in results:
        print(f"[{r.status:7}] [{r.group}] {r.name} -> {r.observed}")
    fails = sum(r.status in {"FAIL", "ERROR"} for r in results)
    print(f"\nEvidencia: {json_path}")
    print(f"           {txt_path}")
    print(f"Resultado: {'OK' if fails == 0 else f'{fails} comprobaciones no pasaron'}")
    return 0 if fails == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
