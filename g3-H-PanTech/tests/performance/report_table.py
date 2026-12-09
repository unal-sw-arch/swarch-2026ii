#!/usr/bin/env python3
"""Genera la tabla Markdown del Laboratorio 5 desde results/summary.csv.

Promedia las repeticiones de cada fase/nivel usando solo las filas TOTAL.
No inventa datos: si falta una combinación, la omite y lo advierte.

Uso:
    python tests/performance/report_table.py --summary results/summary.csv
"""
from __future__ import annotations

import argparse
import csv
import statistics
import sys
from collections import defaultdict
from pathlib import Path

FIELDS = {
    "avg": "avg_ms",
    "p95": "p95_ms",
    "throughput": "throughput_rps",
    "error": "error_pct",
    "http_429": "http_429_pct",
}


def main() -> int:
    parser = argparse.ArgumentParser(description="Tabla Markdown del Lab 5")
    parser.add_argument("--summary", type=Path, default=Path("results/summary.csv"))
    args = parser.parse_args()

    if not args.summary.exists():
        print(f"No existe {args.summary}", file=sys.stderr)
        return 1

    data: dict[tuple[str, int], dict[str, list[float]]] = defaultdict(
        lambda: {name: [] for name in FIELDS}
    )
    with args.summary.open("r", encoding="utf-8-sig", newline="") as handle:
        for row in csv.DictReader(handle):
            if row.get("label") != "TOTAL":
                continue
            key = (row["phase"], int(row["users"]))
            for name, column in FIELDS.items():
                data[key][name].append(float(row[column]))

    if not data:
        print("No hay filas TOTAL en el resumen.", file=sys.stderr)
        return 1

    def mean(values: list[float]) -> float:
        return statistics.mean(values) if values else 0.0

    print("| Fase | Usuarios | Reps | Lat. prom (ms) | p95 (ms) | Throughput (req/s) | Error real (%) | 429 (%) |")
    print("|---|---|---|---|---|---|---|---|")

    expected = {"before": [1, 50, 200, 500], "after": [1, 50, 200, 500]}
    for phase in ("before", "after"):
        for users in expected.get(phase, []):
            key = (phase, users)
            if key not in data:
                print(f"| {phase.capitalize()} | {users} | 0 | — | — | — | — | — |")
                continue
            values = data[key]
            reps = len(values["avg"])
            print(
                f"| {phase.capitalize()} | {users} | {reps} | "
                f"{mean(values['avg']):.1f} | {mean(values['p95']):.1f} | "
                f"{mean(values['throughput']):.2f} | {mean(values['error']):.2f} | "
                f"{mean(values['http_429']):.2f} |"
            )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
