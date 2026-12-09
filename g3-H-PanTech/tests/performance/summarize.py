#!/usr/bin/env python3
"""Resume un .jtl de JMeter en las métricas que exige el Laboratorio 5.

Métricas por ejecución y por sampler:
  - muestras, latencia promedio, p50, p95, p99 (ms, nearest-rank)
  - throughput (req/s) sobre la ventana real de la corrida
  - tasa de error real (%) y tasa de 429 (%)

La ventana de medición puede limitarse a los últimos N segundos con
``--steady-seconds``. Esto es importante porque JMeter incluye la rampa de
subida dentro de la duración del Thread Group: sin este filtro, el p95 y el
throughput mezclan la rampa con el estado estable.

Los 429 se reportan aparte porque en un patrón de throttling son admisión
esperada; en este laboratorio (Load Balancer) deben ser ~0 y su presencia
indicaría que el límite del gateway contaminó la medición.

Uso:
    python tests/performance/summarize.py results/after-50-r1.jtl \
        --phase after --users 50 --rep 1 --steady-seconds 120 \
        --append results/summary.csv --replace
"""
from __future__ import annotations

import argparse
import csv
import math
import sys
from array import array
from collections import defaultdict
from pathlib import Path

COLUMNS = [
    "phase", "users", "rep", "label", "samples", "avg_ms", "p50_ms", "p95_ms",
    "p99_ms", "throughput_rps", "error_pct", "http_429_pct", "window_s",
]


def percentile(values, fraction: float) -> float:
    """Percentil nearest-rank (sin interpolación)."""
    if not values:
        return 0.0
    ordered = sorted(values)
    rank = max(1, math.ceil(fraction * len(ordered)))
    return float(ordered[rank - 1])


def iter_rows(path: Path):
    """Itera el .jtl sin cargarlo completo en memoria.

    utf-8-sig tolera un BOM si el .jtl se editó en Windows.
    """
    with path.open("r", encoding="utf-8-sig", newline="") as handle:
        yield from csv.DictReader(handle)


def scan_window(path: Path) -> tuple[int | None, int, int]:
    """Devuelve (primer timestamp, último fin, filas válidas)."""
    min_start: int | None = None
    max_end = 0
    total = 0

    for row in iter_rows(path):
        try:
            start = int(row["timeStamp"])
            elapsed = int(row["elapsed"])
        except (KeyError, TypeError, ValueError):
            continue
        end = start + elapsed
        min_start = start if min_start is None else min(min_start, start)
        max_end = max(max_end, end)
        total += 1

    return min_start, max_end, total


def collect(path: Path, cutoff_ms: int | None):
    """Recolecta solo las muestras dentro de la ventana.

    Usa ``array('i')`` para no guardar un dict por fila cuando hay cientos de
    miles de muestras.
    """
    grouped: dict[str, dict] = defaultdict(
        lambda: {"elapsed": array("i"), "errors": 0, "http_429": 0}
    )
    total = {"elapsed": array("i"), "errors": 0, "http_429": 0}
    kept = 0

    for row in iter_rows(path):
        try:
            start = int(row["timeStamp"])
            elapsed = int(row["elapsed"])
        except (KeyError, TypeError, ValueError):
            continue
        if cutoff_ms is not None and start < cutoff_ms:
            continue

        label = row.get("label", "?")
        success = row.get("success", "").lower() == "true"
        code = row.get("responseCode", "")

        bucket = grouped[label]
        bucket["elapsed"].append(elapsed)
        total["elapsed"].append(elapsed)
        if not success:
            bucket["errors"] += 1
            total["errors"] += 1
        if code == "429":
            bucket["http_429"] += 1
            total["http_429"] += 1
        kept += 1

    return grouped, total, kept


def metrics(bucket: dict, window_s: float) -> dict:
    elapsed = bucket["elapsed"]
    total = len(elapsed)

    return {
        "samples": total,
        "avg_ms": round(sum(elapsed) / total, 1) if total else 0.0,
        "p50_ms": round(percentile(elapsed, 0.50), 1),
        "p95_ms": round(percentile(elapsed, 0.95), 1),
        "p99_ms": round(percentile(elapsed, 0.99), 1),
        "throughput_rps": round(total / window_s, 2) if window_s > 0 else 0.0,
        "error_pct": round(bucket["errors"] * 100.0 / total, 2) if total else 0.0,
        "http_429_pct": round(bucket["http_429"] * 100.0 / total, 2) if total else 0.0,
        "window_s": round(window_s, 2),
    }


def write_summary(path: Path, rows: list[dict], replace_key: tuple | None = None) -> None:
    """Agrega filas al CSV y, opcionalmente, reemplaza las de una corrida."""
    existing: list[dict] = []
    if path.exists():
        with path.open("r", encoding="utf-8-sig", newline="") as handle:
            existing = list(csv.DictReader(handle))

    if replace_key is not None:
        existing = [
            row for row in existing
            if (row.get("phase"), row.get("users"), row.get("rep")) != replace_key
        ]

    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=COLUMNS, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(existing + rows)


def main() -> int:
    parser = argparse.ArgumentParser(description="Resume un .jtl de JMeter")
    parser.add_argument("jtl", type=Path)
    parser.add_argument("--phase", required=True)
    parser.add_argument("--users", type=int, required=True)
    parser.add_argument("--rep", type=int, default=1)
    parser.add_argument(
        "--steady-seconds",
        type=int,
        default=0,
        help="Mide solo los últimos N segundos (0 = corrida completa).",
    )
    parser.add_argument("--append", type=Path, help="CSV acumulado a agregar")
    parser.add_argument(
        "--replace",
        action="store_true",
        help="Con --append, reemplaza las filas de esta fase/usuarios/repetición.",
    )
    args = parser.parse_args()

    if not args.jtl.exists():
        print(f"No existe {args.jtl}", file=sys.stderr)
        return 1

    min_start, max_end, scanned = scan_window(args.jtl)
    if scanned == 0 or min_start is None:
        print(f"{args.jtl} está vacío o no tiene columnas timeStamp/elapsed", file=sys.stderr)
        return 1

    cutoff_ms: int | None = None
    if args.steady_seconds > 0:
        cutoff_ms = max_end - args.steady_seconds * 1000
    window_start = cutoff_ms if cutoff_ms is not None else min_start
    window_s = max(1.0, (max_end - window_start) / 1000.0)

    grouped, total, kept = collect(args.jtl, cutoff_ms)
    if kept == 0:
        print(
            f"Advertencia: la ventana de {args.steady_seconds}s no contiene muestras; "
            "se usa la corrida completa.",
            file=sys.stderr,
        )
        cutoff_ms = None
        window_s = max(1.0, (max_end - min_start) / 1000.0)
        grouped, total, kept = collect(args.jtl, None)

    if kept < scanned:
        print(
            f"Ventana estable: {kept}/{scanned} muestras "
            f"({args.steady_seconds}s, {window_s:.1f}s efectivos)."
        )
    else:
        print(f"Corrida completa: {kept} muestras ({window_s:.1f}s).")

    output: list[dict] = []
    for label in sorted(grouped):
        output.append({
            "phase": args.phase,
            "users": args.users,
            "rep": args.rep,
            "label": label,
            **metrics(grouped[label], window_s),
        })

    output.append({
        "phase": args.phase,
        "users": args.users,
        "rep": args.rep,
        "label": "TOTAL",
        **metrics(total, window_s),
    })

    print(f"\n=== {args.phase} | {args.users} usuarios | rep {args.rep} ===")
    header = f"{'label':<24}{'n':>7}{'avg':>9}{'p95':>9}{'req/s':>9}{'err%':>7}{'429%':>7}"
    print(header)
    print("-" * len(header))
    for row in output:
        print(
            f"{row['label']:<24}{row['samples']:>7}{row['avg_ms']:>9.1f}"
            f"{row['p95_ms']:>9.1f}{row['throughput_rps']:>9.2f}"
            f"{row['error_pct']:>7.2f}{row['http_429_pct']:>7.2f}"
        )

    if args.append:
        replace_key = None
        if args.replace:
            replace_key = (args.phase, str(args.users), str(args.rep))
        write_summary(args.append, output, replace_key)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
