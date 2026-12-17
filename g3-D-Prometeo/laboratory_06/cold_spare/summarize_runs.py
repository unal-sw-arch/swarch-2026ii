#!/usr/bin/env python3
"""Resume las corridas de ``run_failover.sh`` en una tabla Markdown (Lab 6).

Cada corrida es un directorio ``.local/lab06/run-*`` (un archivo por fuente) o
un archivo único ``run-*.txt`` que agrupa esas fuentes en secciones
``=== nombre ===``. De la inyección, el monitor, la sonda, la cola y las
comparaciones calcula las medidas que pide la guía: falla inyectada, detección,
failover, primera respuesta 200, consultas fallidas, profundidad máxima de la
cola, convergencia de ventas y coherencia final. Uso:

    python3 -B laboratory_06/cold_spare/summarize_runs.py .local/lab06/run-*
    # Agrupa cada directorio en un archivo único para publicarlo como evidencia:
    python3 -B laboratory_06/cold_spare/summarize_runs.py --bundle-to laboratory_06/evidence \\
        .local/lab06/run-*
"""
from __future__ import annotations

import argparse
from datetime import datetime
import json
from pathlib import Path
import re
import sys

SECTION = re.compile(r"^=== (\S+) ===$")
# Orden de lectura de las fuentes dentro del archivo único.
SOURCES = ("injection.jsonl", "states-before.txt", "stats-before.txt", "monitor.jsonl",
           "probe.jsonl", "queue.jsonl", "convergence.jsonl", "load.out",
           "states-after.txt", "stats-after.txt", "spare-logs.txt", "compare.jsonl",
           "failback.jsonl")


def read_run(path: Path) -> dict[str, str]:
    """Fuentes de una corrida (nombre → texto), desde un directorio o un archivo único."""
    if path.is_dir():
        return {item.name: item.read_text(encoding="utf-8") for item in sorted(path.iterdir())
                if item.is_file() and item.stat().st_size}
    sources, name, lines = {}, None, []
    for line in path.read_text(encoding="utf-8").splitlines():
        match = SECTION.match(line)
        if match:
            if name:
                sources[name] = "\n".join(lines).strip() + "\n"
            name, lines = match.group(1), []
        elif name:
            lines.append(line)
    if name:
        sources[name] = "\n".join(lines).strip() + "\n"
    return sources


def bundle(sources: dict[str, str]) -> str:
    """Archivo único con una sección por fuente, en orden cronológico de la prueba."""
    names = [name for name in SOURCES if name in sources]
    names += sorted(name for name in sources if name not in SOURCES)
    return "\n".join(f"=== {name} ===\n{sources[name].strip()}\n" for name in names)


def run_name(path: Path) -> str:
    return path.name if path.is_dir() else path.stem


def read_jsonl(text: str | None) -> list[dict]:
    return [json.loads(line) for line in (text or "").splitlines() if line.strip()]


def first(records, event):
    return next((record for record in records if record.get("event") == event), None)


def last(records, event):
    return next((record for record in reversed(records) if record.get("event") == event), None)


def seconds(start: str | None, end: str | None):
    if not start or not end:
        return None
    parse = lambda value: datetime.fromisoformat(value.replace("Z", "+00:00"))  # noqa: E731
    return round((parse(end) - parse(start)).total_seconds(), 1)


def load_result(text: str | None) -> str:
    if text is None:
        return "sin carga"
    match = re.search(r"ciclos completos (\d+)/(\d+).*?respuestas (\{.*\})", text)
    if not match:
        return "fallida"
    done, total, responses = match.groups()
    failed = sum(1 for status in re.findall(r"\(\'\w+\', (\d+)\)", responses)
                 if status not in ("200", "201"))
    return f"{done}/{total} ciclos" + ("" if not failed else f", {failed} códigos inesperados")


def summarize(path: Path) -> dict:
    sources = read_run(path)
    injection = read_jsonl(sources.get("injection.jsonl"))
    monitor = read_jsonl(sources.get("monitor.jsonl"))
    probe = read_jsonl(sources.get("probe.jsonl"))
    queue = read_jsonl(sources.get("queue.jsonl"))
    convergence = read_jsonl(sources.get("convergence.jsonl"))
    compare = read_jsonl(sources.get("compare.jsonl"))
    fault = (first(injection, "fault_injected") or {}).get("ts")
    detected = (first(monitor, "fault_detected") or {}).get("ts")
    activated = (first(monitor, "spare_activation_finished") or {}).get("ts")
    restored = (first(monitor, "restored") or {}).get("ts")
    summary = last(probe, "summary") or {}
    final = last(compare, "comparison") or {}
    converged = last(convergence, "comparison") or {}
    depths = [record["messages"] for record in queue if isinstance(record.get("messages"), int)]
    return {
        "run": run_name(path),
        "fault": fault,
        "detection_s": seconds(fault, detected),
        "spare_running_s": seconds(fault, activated),
        "monitor_restored_s": seconds(fault, restored),
        "first_200_s": seconds(fault, summary.get("first_success_after_failure")),
        "failed_queries": f"{summary.get('failed', '?')}/{summary.get('queries', '?')}",
        "longest_outage_s": summary.get("longest_outage_s"),
        "max_queue": max(depths) if depths else None,
        "convergence_s": converged.get("elapsed_s") if converged.get("consistent") else None,
        "sales": f"{final.get('sales_in_mongo', '?')}/{final.get('closed_in_postgres', '?')}",
        "consistent": final.get("consistent"),
        "load": load_result(sources.get("load.out")),
    }


COLUMNS = [
    ("run", "Corrida"), ("fault", "Falla inyectada (UTC)"), ("detection_s", "Detección (s)"),
    ("spare_running_s", "Repuesto corriendo (s)"), ("monitor_restored_s", "Primer 200 del monitor (s)"),
    ("first_200_s", "Primer 200 de la sonda (s)"),
    ("failed_queries", "Consultas fallidas"), ("longest_outage_s", "Interrupción (s)"),
    ("max_queue", "Cola máx."), ("convergence_s", "Convergencia (s)"),
    ("sales", "Ventas Mongo/PostgreSQL"), ("load", "Cobros"),
]


def markdown(rows: list[dict]) -> str:
    header = "| " + " | ".join(title for _, title in COLUMNS) + " |"
    rule = "| " + " | ".join(":---" for _ in COLUMNS) + " |"
    body = ["| " + " | ".join("—" if row[key] is None else str(row[key]) for key, _ in COLUMNS)
            + " |" for row in rows]
    return "\n".join([header, rule, *body])


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("runs", nargs="+", type=Path,
                        help="Directorios run-* o archivos únicos run-*.txt")
    parser.add_argument("--bundle-to", type=Path,
                        help="Escribe cada corrida como <dir>/<corrida>.txt antes de resumir")
    args = parser.parse_args(argv)
    runs = [path for path in args.runs if path.exists()]
    if args.bundle_to:
        args.bundle_to.mkdir(parents=True, exist_ok=True)
        for path in runs:
            target = args.bundle_to / f"{run_name(path)}.txt"
            target.write_text(bundle(read_run(path)), encoding="utf-8", newline="\n")
    rows = [summarize(path) for path in runs]
    print(markdown(rows))
    return 0 if rows and all(row["consistent"] for row in rows) else 1


if __name__ == "__main__":
    sys.exit(main())
