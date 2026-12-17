#!/usr/bin/env python3
"""Sonda de disponibilidad de reportes del administrador (Lab 6, Parte B).

Inicia sesión como administrador y consulta ``GET /api/v1/reports/summary``
cada ``--interval`` segundos durante ``--duration`` segundos. Registra en JSONL
el código HTTP, la latencia y la marca de tiempo de cada consulta, y al final
un resumen: consultas fallidas, primera falla, primera respuesta 200 después de
la falla y la interrupción más larga. Es la evidencia del flujo de usuario que
protege el repuesto frío.

La contraseña del administrador se lee de ``PROMETEO_LAB05_ADMIN_PASSWORD``
(la reenvía ``lab05-docker.sh``) o se pide por consola. Uso en el servidor:

    python3 -B laboratory_06/cold_spare/reports_probe.py --connect 127.0.0.1 \
        --hall-id 1 --duration 300
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import getpass
import http.client
import os
from pathlib import Path
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from lab06_common import (  # noqa: E402
    EventLog, Lab05Error, Origin, Stack, add_stack_arguments, error_code, login,
    private_log_path,
)

SUMMARY_PATH = "/api/v1/reports/summary"


def summary_path(hall_id: int, date: str) -> str:
    return f"{SUMMARY_PATH}?hallId={hall_id}&date={date}"


def query(session, path: str, monotonic=time.monotonic) -> dict:
    """Una consulta; nunca lanza excepciones de red."""
    started = monotonic()
    try:
        status, _, body = session.call("GET", path)
        result = {"status": status, "error": error_code(body) or None}
    except (OSError, ValueError, http.client.HTTPException) as exception:
        result = {"status": None, "error": type(exception).__name__}
    result["ok"] = result["status"] == 200
    result["latency_ms"] = round((monotonic() - started) * 1000, 1)
    return result


def parse_ts(value: str) -> datetime:
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def summarize(records: list[dict]) -> dict:
    """Resumen de las consultas: fallas, primera falla, recuperación y peor interrupción."""
    samples = [record for record in records if record.get("event") == "query"]
    failed = [record for record in samples if not record["ok"]]
    summary = {"queries": len(samples), "failed": len(failed),
               "first_failure": None, "first_success_after_failure": None,
               "longest_outage_s": 0.0}
    outage_start = None
    for record in samples:
        if not record["ok"]:
            if outage_start is None:
                outage_start = record["ts"]
                summary["first_failure"] = summary["first_failure"] or record["ts"]
        elif outage_start is not None:
            seconds = (parse_ts(record["ts"]) - parse_ts(outage_start)).total_seconds()
            summary["longest_outage_s"] = max(summary["longest_outage_s"], round(seconds, 3))
            summary["first_success_after_failure"] = (
                summary["first_success_after_failure"] or record["ts"])
            outage_start = None
    summary["unrecovered"] = outage_start is not None
    return summary


def run_probe(session, path: str, log: EventLog, *, interval: float, duration: float,
              sleep=time.sleep, monotonic=time.monotonic) -> dict:
    deadline = monotonic() + duration
    try:
        while monotonic() < deadline:
            log.write("query", **query(session, path, monotonic))
            sleep(interval)
    except KeyboardInterrupt:
        log.write("interrupted")
    summary = summarize(log.records)
    log.write("summary", **summary)
    return summary


def admin_password() -> str:
    value = os.environ.get("PROMETEO_LAB05_ADMIN_PASSWORD")
    if value:
        return value
    if not sys.stdin.isatty():
        raise Lab05Error("defina PROMETEO_LAB05_ADMIN_PASSWORD o ejecute en una terminal")
    return getpass.getpass("Contraseña del admin: ")


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    add_stack_arguments(parser)
    parser.add_argument("--connect", help="Dirección a la que conectar (p. ej. 127.0.0.1) "
                        "conservando el nombre de PUBLIC_API_ORIGIN para TLS y DPoP")
    parser.add_argument("--hall-id", type=int, required=True)
    parser.add_argument("--date", default=None,
                        help="Día UTC YYYY-MM-DD del resumen (por defecto, hoy)")
    parser.add_argument("--interval", type=float, default=1.0)
    parser.add_argument("--duration", type=float, default=300.0)
    parser.add_argument("--admin-user", default="admin")
    parser.add_argument("--log", type=Path, help="Archivo JSONL (por defecto, en .local/lab06)")
    args = parser.parse_args(argv)
    if args.hall_id <= 0 or args.interval <= 0 or args.duration <= 0:
        parser.error("--hall-id, --interval y --duration deben ser positivos")
    date = args.date or datetime.now(timezone.utc).strftime("%Y-%m-%d")
    try:
        datetime.strptime(date, "%Y-%m-%d")
    except ValueError:
        parser.error("--date debe tener el formato YYYY-MM-DD")

    try:
        stack = Stack(args.stack_dir, args.local_dir)
        origin = Origin(stack.api_origin, stack.ca_file, args.connect, timeout=5)
        log = EventLog(args.log or private_log_path(stack, "reports-probe"))
        with tempfile.TemporaryDirectory() as directory:
            session = login(origin, Path(directory), "lab06-probe", args.admin_user,
                            admin_password(), "admin")
            log.write("probe_started", hall_id=args.hall_id, date=date,
                      interval_s=args.interval, duration_s=args.duration)
            summary = run_probe(session, summary_path(args.hall_id, date), log,
                                interval=args.interval, duration=args.duration)
        return 1 if summary["unrecovered"] else 0
    except Lab05Error as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
