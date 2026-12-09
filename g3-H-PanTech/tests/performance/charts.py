#!/usr/bin/env python3
"""Genera las gráficas obligatorias del Laboratorio 5 desde results/summary.csv.

Produce:
  results/latency-vs-users.png      p95 (ms) vs usuarios, series before/after
  results/throughput-vs-users.png   req/s vs usuarios, series before/after
  results/error-rate-vs-users.png   error real (%) vs usuarios (evidencia extra)

Cada punto es el promedio de las repeticiones disponibles (columna `rep`) y
las barras muestran la desviación estándar cuando hay más de una repetición.
No inventa datos: si falta una fase o un nivel, la serie se dibuja solo con lo
que exista y se advierte por consola.

La rodilla se puede marcar con --knee-start/--knee-end (por ejemplo 200 y 500)
o dejar que el script sugiera un intervalo con una heurística basada en el
crecimiento del p95 y el aplanamiento del throughput.

Requisitos: pip install matplotlib
Uso:
    python tests/performance/charts.py --summary results/summary.csv \
        --outdir results --knee-start 200 --knee-end 500
"""
from __future__ import annotations

import argparse
import csv
import math
import statistics
import sys
from collections import defaultdict
from pathlib import Path

PHASES = ("before", "after")
COLORS = {"before": "#d9534f", "after": "#2e7d32"}
MARKERS = {"before": "o", "after": "s"}


def load_totals(path: Path) -> dict[str, dict[int, dict[str, list[float]]]]:
    data: dict[str, dict[int, dict[str, list[float]]]] = defaultdict(
        lambda: defaultdict(lambda: {"p95": [], "throughput": [], "error": []})
    )
    with path.open("r", encoding="utf-8-sig", newline="") as handle:
        for row in csv.DictReader(handle):
            if row.get("label") != "TOTAL":
                continue
            phase = row["phase"]
            users = int(row["users"])
            data[phase][users]["p95"].append(float(row["p95_ms"]))
            data[phase][users]["throughput"].append(float(row["throughput_rps"]))
            data[phase][users]["error"].append(float(row["error_pct"]))
    return {phase: dict(levels) for phase, levels in data.items()}


def mean_std(values: list[float]) -> tuple[float, float]:
    mean = sum(values) / len(values)
    if len(values) < 2:
        return mean, 0.0
    return mean, statistics.stdev(values)


def detect_knee(levels: list[int], p95: list[float], throughput: list[float]):
    """Sugiere un intervalo (usuarios) donde la curva se dobla.

    Criterio: primer intervalo donde el p95 crece >=100 % o el throughput
    deja de crecer (ganancia <=10 %), con al menos un punto posterior para
    confirmar que la tendencia continúa. Si no se cumple, usa el mayor salto
    relativo de p95.
    """
    if len(levels) < 3:
        return None

    p95_growth: list[float] = []
    throughput_gain: list[float] = []
    for index in range(1, len(levels)):
        previous_p95 = max(p95[index - 1], 1e-9)
        previous_tput = max(throughput[index - 1], 1e-9)
        p95_growth.append((p95[index] - p95[index - 1]) / previous_p95)
        throughput_gain.append((throughput[index] - throughput[index - 1]) / previous_tput)

    for index in range(1, len(levels) - 1):
        if p95_growth[index] >= 1.0 or throughput_gain[index] <= 0.10:
            return levels[index], levels[index + 1]

    index = max(range(len(p95_growth)), key=lambda i: p95_growth[i])
    return levels[index], levels[index + 1]


def plot(
    data,
    field: str,
    ylabel: str,
    title: str,
    out: Path,
    *,
    slo_line: float | None = None,
    slo_label: str = "",
    knee_start: int | None = None,
    knee_end: int | None = None,
    value_format: str = "{:.1f}",
) -> None:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    plt.figure(figsize=(9, 5.5))
    ax = plt.gca()
    all_levels: set[int] = set()

    for phase in PHASES:
        if phase not in data:
            continue
        levels = sorted(data[phase])
        all_levels.update(levels)
        means = []
        deviations = []
        for level in levels:
            mean, std = mean_std(data[phase][level][field])
            means.append(mean)
            deviations.append(std)

        plt.errorbar(
            levels,
            means,
            yerr=deviations,
            marker=MARKERS[phase],
            linewidth=2,
            capsize=4,
            color=COLORS[phase],
            label=phase.capitalize(),
        )
        for level, value in zip(levels, means):
            plt.annotate(
                value_format.format(value),
                (level, value),
                textcoords="offset points",
                xytext=(0, 9),
                ha="center",
                fontsize=8,
                color=COLORS[phase],
            )

    if slo_line is not None:
        plt.axhline(
            slo_line,
            color="#555555",
            linestyle="--",
            linewidth=1,
            label=slo_label or f"SLO {slo_line:g}",
        )

    if knee_start is not None and knee_end is not None and knee_start < knee_end:
        ax.axvspan(
            knee_start,
            knee_end,
            color="#f0ad4e",
            alpha=0.18,
            label=f"Rodilla ≈ {knee_start}-{knee_end} usuarios",
        )

    plt.title(title)
    plt.xlabel("Usuarios concurrentes (threads)")
    plt.ylabel(ylabel)
    plt.xscale("log")
    if all_levels:
        levels_sorted = sorted(all_levels)
        plt.xticks(levels_sorted, [str(level) for level in levels_sorted])
    plt.grid(True, which="both", alpha=0.3)
    plt.legend()
    plt.tight_layout()
    out.parent.mkdir(parents=True, exist_ok=True)
    plt.savefig(out, dpi=150)
    plt.close()
    print(f"OK {out}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Gráficas del Lab 5")
    parser.add_argument("--summary", type=Path, default=Path("results/summary.csv"))
    parser.add_argument("--outdir", type=Path, default=Path("results"))
    parser.add_argument("--knee-start", type=int, default=None)
    parser.add_argument("--knee-end", type=int, default=None)
    parser.add_argument(
        "--auto-knee",
        action="store_true",
        help="Marca la rodilla sugerida por la heurística si no se indica una.",
    )
    args = parser.parse_args()

    if not args.summary.exists():
        print(f"No existe {args.summary}. Ejecuta primero run.ps1.", file=sys.stderr)
        return 1

    if (args.knee_start is None) != (args.knee_end is None):
        print("Usa --knee-start y --knee-end juntos.", file=sys.stderr)
        return 1

    try:
        import matplotlib  # noqa: F401
    except ImportError:
        print("Falta matplotlib: python -m pip install matplotlib", file=sys.stderr)
        return 1

    data = load_totals(args.summary)
    knee_start = args.knee_start
    knee_end = args.knee_end

    for phase in PHASES:
        if phase not in data:
            print(f"Advertencia: no hay filas TOTAL para la fase '{phase}'.", file=sys.stderr)
            continue
        levels = sorted(data[phase])
        p95 = [mean_std(data[phase][level]["p95"])[0] for level in levels]
        throughput = [mean_std(data[phase][level]["throughput"])[0] for level in levels]
        knee = detect_knee(levels, p95, throughput)
        if knee:
            print(f"Rodilla sugerida ({phase}): {knee[0]}-{knee[1]} usuarios")

    if knee_start is None and knee_end is None and args.auto_knee:
        for phase in ("after", "before"):
            if phase not in data:
                continue
            levels = sorted(data[phase])
            p95 = [mean_std(data[phase][level]["p95"])[0] for level in levels]
            throughput = [mean_std(data[phase][level]["throughput"])[0] for level in levels]
            knee = detect_knee(levels, p95, throughput)
            if knee:
                knee_start, knee_end = knee
                print(f"Rodilla marcada automáticamente ({phase}): {knee_start}-{knee_end} usuarios")
                break

    plot(
        data,
        "p95",
        "Latencia p95 (ms)",
        "Latencia p95 vs usuarios concurrentes (promedio ± desviación estándar)",
        args.outdir / "latency-vs-users.png",
        slo_line=500,
        slo_label="SLO p95 500 ms",
        knee_start=knee_start,
        knee_end=knee_end,
    )
    plot(
        data,
        "throughput",
        "Throughput (req/s)",
        "Throughput vs usuarios concurrentes (promedio ± desviación estándar)",
        args.outdir / "throughput-vs-users.png",
        knee_start=knee_start,
        knee_end=knee_end,
    )
    plot(
        data,
        "error",
        "Error real (%)",
        "Tasa de error real vs usuarios concurrentes (promedio ± desviación estándar)",
        args.outdir / "error-rate-vs-users.png",
        slo_line=1,
        slo_label="SLO error 1 %",
        knee_start=knee_start,
        knee_end=knee_end,
        value_format="{:.2f}",
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
