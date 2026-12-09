#!/usr/bin/env python3
"""Compara before vs after nivel por nivel a partir de results/summary.csv.

Promedia las repeticiones (solo filas TOTAL) y muestra el delta porcentual de
latencia y throughput. Sirve para redactar la discusión sin recalcular a mano.

Uso:
    python tests/performance/compare.py --summary results/summary.csv
"""
from __future__ import annotations

import argparse
import csv
import statistics
import sys
from collections import defaultdict
from pathlib import Path

METRICS = ("avg_ms", "p95_ms", "throughput_rps", "error_pct")


def main() -> int:
    parser = argparse.ArgumentParser(description="Delta before vs after")
    parser.add_argument("--summary", type=Path, default=Path("results/summary.csv"))
    args = parser.parse_args()

    if not args.summary.exists():
        print(f"No existe {args.summary}", file=sys.stderr)
        return 1

    data: dict[tuple[str, int], dict[str, list[float]]] = defaultdict(
        lambda: {name: [] for name in METRICS}
    )
    with args.summary.open("r", encoding="utf-8-sig", newline="") as handle:
        for row in csv.DictReader(handle):
            if row.get("label") != "TOTAL":
                continue
            key = (row["phase"], int(row["users"]))
            for name in METRICS:
                data[key][name].append(float(row[name]))

    levels = sorted({users for _, users in data})
    if not levels:
        print("No hay filas TOTAL en el resumen.", file=sys.stderr)
        return 1

    def mean(key: tuple[str, int], name: str) -> float:
        values = data.get(key, {}).get(name, [])
        return statistics.mean(values) if values else float("nan")

    def delta(before: float, after: float) -> str:
        if not before or before != before:  # 0 o NaN
            return "—"
        return f"{(after - before) / before * 100:+.1f} %"

    print(
        "| Usuarios | p95 before | p95 after | Δ p95 | req/s before | req/s after | Δ req/s | err% before | err% after |"
    )
    print("|---|---|---|---|---|---|---|---|---|")
    for users in levels:
        b_p95, a_p95 = mean(("before", users), "p95_ms"), mean(("after", users), "p95_ms")
        b_tp, a_tp = (
            mean(("before", users), "throughput_rps"),
            mean(("after", users), "throughput_rps"),
        )
        b_err, a_err = mean(("before", users), "error_pct"), mean(("after", users), "error_pct")
        print(
            f"| {users} | {b_p95:.1f} | {a_p95:.1f} | {delta(b_p95, a_p95)} | "
            f"{b_tp:.1f} | {a_tp:.1f} | {delta(b_tp, a_tp)} | "
            f"{b_err:.2f} | {a_err:.2f} |"
        )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
