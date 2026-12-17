"""Summarizes the JMeter results of both phases and draws the charts.

Usage (from the "codigo" folder): python3 rendimiento/resumir.py

Reads evidencias/antes and evidencias/despues (files <users>u-corrida<n>.jtl.gz),
keeps only the samples of the steady window (after the ramp-up) and writes
resultados.csv, resultados.md and the SVG charts in the lab folder.
"""
import csv
import gzip
import math
import statistics
from pathlib import Path

RAMP_MS = 30_000
LAB = Path(__file__).resolve().parent.parent.parent / "documentacion" / "lab05-rendimiento"
EVIDENCE = LAB / "evidencias"
CHARTS = LAB / "graficas"
PHASES = {"antes": "Antes (1 réplica)", "despues": "Después (balanceador + 3 réplicas)"}
COLORS = {"antes": "#c0392b", "despues": "#1f8a5b"}


def percentile(values, p):
    ordered = sorted(values)
    index = max(0, math.ceil(p / 100 * len(ordered)) - 1)
    return ordered[index]


def read_run(path):
    with gzip.open(path, "rt", encoding="utf-8") as file:
        rows = list(csv.DictReader(file))
    start = min(int(row["timeStamp"]) for row in rows)
    end = max(int(row["timeStamp"]) + int(row["elapsed"]) for row in rows)
    steady = [row for row in rows if int(row["timeStamp"]) >= start + RAMP_MS]
    seconds = (end - start - RAMP_MS) / 1000
    elapsed = [int(row["elapsed"]) for row in steady]
    errors = [row for row in steady if row["success"] != "true"]
    return {
        "samples": len(steady),
        "avg": statistics.mean(elapsed),
        "p95": percentile(elapsed, 95),
        "p99": percentile(elapsed, 99),
        "throughput": (len(steady) - len(errors)) / seconds,
        "errors": 100 * len(errors) / len(steady),
        "threads": max(int(row["allThreads"]) for row in steady),
    }


def summarize():
    table = []
    for phase in PHASES:
        files = sorted((EVIDENCE / phase).glob("*u-corrida*.jtl.gz"))
        levels = sorted({int(f.name.split("u-")[0]) for f in files})
        for users in levels:
            runs = [read_run(f) for f in files if f.name.startswith(f"{users}u-")]
            row = {"phase": phase, "users": users, "runs": len(runs)}
            for key in ["samples", "avg", "p95", "p99", "throughput", "errors", "threads"]:
                row[key] = statistics.median(run[key] for run in runs)
            row["p95_min"] = min(run["p95"] for run in runs)
            row["p95_max"] = max(run["p95"] for run in runs)
            row["tp_min"] = min(run["throughput"] for run in runs)
            row["tp_max"] = max(run["throughput"] for run in runs)
            table.append(row)
    return table


def find_knee(rows):
    """First level where the successful throughput grows less than 10 %."""
    for previous, current in zip(rows, rows[1:]):
        if current["throughput"] < previous["throughput"] * 1.10:
            return previous["users"], current["users"]
    return None


def chart(path, title, y_label, key, table, knees):
    width, height, left, right, top, bottom = 760, 440, 80, 30, 60, 75
    plot_w, plot_h = width - left - right, height - top - bottom
    levels = sorted({row["users"] for row in table})
    top_value = max(row[key] for row in table) * 1.1 or 5
    step = 10 ** math.floor(math.log10(top_value / 5))
    step = next(n * step for n in (1, 2, 5, 10) if n * step * 5 >= top_value)
    y_max = step * 5

    def x(users):
        return left + plot_w * levels.index(users) / (len(levels) - 1)

    def y(value):
        return top + plot_h - value / y_max * plot_h

    svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" font-family="DejaVu Sans, Arial">',
           '<rect width="100%" height="100%" fill="white"/>',
           f'<text x="{width / 2}" y="26" text-anchor="middle" font-size="17" font-weight="bold">{title}</text>']
    for i in range(6):
        value = y_max * i / 5
        svg.append(f'<line x1="{left}" y1="{y(value):.1f}" x2="{left + plot_w}" y2="{y(value):.1f}" stroke="#e5e5e5"/>')
        svg.append(f'<text x="{left - 8}" y="{y(value) + 4:.1f}" text-anchor="end" font-size="11" fill="#555">{value:,.0f}</text>')
    for phase, knee in knees.items():
        if knee:
            x1, x2 = x(knee[0]), x(knee[1])
            svg.append(f'<rect x="{x1:.1f}" y="{top}" width="{x2 - x1:.1f}" height="{plot_h}" fill="{COLORS[phase]}" opacity="0.10"/>')
            svg.append(f'<text x="{(x1 + x2) / 2:.1f}" y="{top + 14 + 14 * list(PHASES).index(phase)}" text-anchor="middle" '
                       f'font-size="11" fill="{COLORS[phase]}">rodilla {knee[0]}–{knee[1]}</text>')
    svg.append(f'<line x1="{left}" y1="{top + plot_h}" x2="{left + plot_w}" y2="{top + plot_h}" stroke="#333"/>')
    svg.append(f'<line x1="{left}" y1="{top}" x2="{left}" y2="{top + plot_h}" stroke="#333"/>')
    for users in levels:
        svg.append(f'<text x="{x(users):.1f}" y="{top + plot_h + 20}" text-anchor="middle" font-size="12">{users}</text>')
    svg.append(f'<text x="{left + plot_w / 2}" y="{height - 30}" text-anchor="middle" font-size="13">Usuarios activos (hilos de JMeter, eje no lineal)</text>')
    svg.append(f'<text x="18" y="{top + plot_h / 2}" text-anchor="middle" font-size="13" transform="rotate(-90 18 {top + plot_h / 2})">{y_label}</text>')
    legend_x = left
    for phase, name in PHASES.items():
        rows = [row for row in table if row["phase"] == phase]
        points = " ".join(f"{x(row['users']):.1f},{y(row[key]):.1f}" for row in rows)
        svg.append(f'<polyline fill="none" stroke="{COLORS[phase]}" stroke-width="2.5" points="{points}"/>')
        for row in rows:
            svg.append(f'<circle cx="{x(row["users"]):.1f}" cy="{y(row[key]):.1f}" r="4" fill="{COLORS[phase]}"/>')
        svg.append(f'<line x1="{legend_x}" y1="{height - 10}" x2="{legend_x + 24}" y2="{height - 10}" stroke="{COLORS[phase]}" stroke-width="3"/>')
        svg.append(f'<text x="{legend_x + 30}" y="{height - 6}" font-size="12">{name}</text>')
        legend_x += 330
    svg.append("</svg>")
    path.write_text("\n".join(svg), encoding="utf-8")


def main():
    table = summarize()
    knees = {phase: find_knee([row for row in table if row["phase"] == phase]) for phase in PHASES}

    with (LAB / "resultados.csv").open("w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fieldnames=list(table[0]))
        writer.writeheader()
        writer.writerows(table)

    lines = ["| Fase | Usuarios | Rampa / ventana estable | Muestras | Prom. (ms) | p95 (ms) | p99 (ms) | Throughput (req/s) | Error (%) |",
             "|---|---:|---|---:|---:|---:|---:|---:|---:|"]
    for row in table:
        lines.append(f"| {PHASES[row['phase']].split(' (')[0]} | {row['users']} | 30 s / 60 s | {row['samples']:,.0f} | "
                     f"{row['avg']:,.1f} | {row['p95']:,.0f} | {row['p99']:,.0f} | {row['throughput']:,.1f} | {row['errors']:.2f} |")
    lines += ["", "| Usuarios | p95 antes | p95 después | Cambio p95 | Throughput antes | Throughput después | Cambio throughput |",
              "|---:|---:|---:|---:|---:|---:|---:|"]
    before = {row["users"]: row for row in table if row["phase"] == "antes"}
    for row in table:
        if row["phase"] == "despues" and row["users"] in before:
            b = before[row["users"]]
            lines.append(f"| {row['users']} | {b['p95']:,.0f} ms | {row['p95']:,.0f} ms | {(row['p95'] / b['p95'] - 1) * 100:+.0f} % | "
                         f"{b['throughput']:,.1f} | {row['throughput']:,.1f} | {(row['throughput'] / b['throughput'] - 1) * 100:+.0f} % |")
    lines += ["", "Rango entre corridas (mín.–máx.):", "",
              "| Fase | Usuarios | p95 (ms) | Throughput (req/s) |", "|---|---:|---|---|"]
    for row in table:
        lines.append(f"| {PHASES[row['phase']].split(' (')[0]} | {row['users']} | {row['p95_min']:,.0f}–{row['p95_max']:,.0f} | "
                     f"{row['tp_min']:,.1f}–{row['tp_max']:,.1f} |")
    lines += ["", "Rodilla (primer nivel donde el throughput crece menos de 10 %):", ""]
    for phase, knee in knees.items():
        lines.append(f"- {PHASES[phase]}: " + (f"entre {knee[0]} y {knee[1]} usuarios" if knee else "no se alcanzó en los niveles medidos"))
    (LAB / "resultados.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    CHARTS.mkdir(exist_ok=True)
    chart(CHARTS / "latencia-p95.svg", "Latencia p95 vs usuarios activos", "p95 (ms)", "p95", table, knees)
    chart(CHARTS / "throughput.svg", "Throughput vs usuarios activos", "Peticiones exitosas por segundo", "throughput", table, knees)
    chart(CHARTS / "errores.svg", "Tasa de error vs usuarios activos", "Error (%)", "errors", table, knees)
    print("\n".join(lines))


if __name__ == "__main__":
    main()
