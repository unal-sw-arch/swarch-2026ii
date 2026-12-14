#!/usr/bin/env python3
"""Reduce the versioned JMeter evidence to the shared table and figures."""
from __future__ import annotations

import csv
import statistics
from collections import defaultdict
from pathlib import Path

import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parent
EVIDENCE = ROOT / "evidence"
SOURCE = EVIDENCE / "sweep-summary.csv"
COMMON = EVIDENCE / "sweep-summary-common.csv"

METRICS = [
    "mean_post_ms", "p95_post_ms", "p95_201_ms", "p95_429_ms",
    "attempts_per_second", "admitted_201_per_second", "rejected_percent",
    "unexpected_percent", "get_200_percent",
]


def number(value):
    try:
        if isinstance(value, str) and "," in value and "." not in value:
            value = value.replace(",", ".")
        return float(value)
    except (TypeError, ValueError):
        return None


def load_runs():
    if not SOURCE.exists():
        raise SystemExit(f"Missing {SOURCE}")
    with SOURCE.open(encoding="utf-8-sig", newline="") as stream:
        rows = list(csv.DictReader(stream))
    for row in rows:
        row.setdefault("profile", "concurrency-sweep")
        row.setdefault("target_posts_per_second", "")
    return rows


def summarize(frame):
    keys = ["profile", "variant", "post_threads", "target_posts_per_second", "ramp_seconds", "stable_seconds"]
    groups = defaultdict(list)
    for run in frame:
        groups[tuple(run.get(k, "") for k in keys)].append(run)
    records = []
    for group_key, group in groups.items():
        row = dict(zip(keys, group_key))
        row["repetitions"] = len(group)
        for metric in METRICS:
            values = [number(run.get(metric)) for run in group]
            values = [v for v in values if v is not None]
            row[f"{metric}_median"] = round(statistics.median(values), 3) if values else ""
            row[f"{metric}_min"] = round(min(values), 3) if values else ""
            row[f"{metric}_max"] = round(max(values), 3) if values else ""
        row["e2e_reconciled_repetitions"] = sum(str(run.get("end_to_end_reconciled", "")).lower() == "true" for run in group)
        records.append(row)
    records.sort(key=lambda r: (r["profile"], number(r["post_threads"]) or 0, r["variant"]))
    fields = keys + ["repetitions"] + [f"{metric}_{stat}" for metric in METRICS for stat in ("median", "min", "max")] + ["e2e_reconciled_repetitions"]
    with COMMON.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader(); writer.writerows(records)
    return records


def draw_concurrency(summary):
    data = [r for r in summary if r["profile"] == "concurrency-sweep"]
    if not data:
        return
    colors = {"baseline": "#B42318", "active": "#176B45"}
    labels = {"baseline": "Base", "active": "Activa"}
    fig, ax = plt.subplots(figsize=(8.4, 4.8), constrained_layout=True)
    for variant in ("baseline", "active"):
        group = sorted((r for r in data if r["variant"] == variant and number(r.get("p95_201_ms_median")) is not None), key=lambda r: number(r["post_threads"]))
        if not group: continue
        y = [number(r["p95_201_ms_median"]) for r in group]
        low = [max(0, v - number(r["p95_201_ms_min"])) for v, r in zip(y, group)]
        high = [max(0, number(r["p95_201_ms_max"]) - v) for v, r in zip(y, group)]
        ax.errorbar([number(r["post_threads"]) for r in group], y, yerr=[low, high],
                    marker="o", capsize=3, linewidth=2, label=labels[variant],
                    color=colors.get(variant, "#334155"))
    ax.set(title="p95 de latencia de suscripciones admitidas", xlabel="Hilos POST activos",
           ylabel="Latencia p95 de HTTP 201 (ms)")
    ax.grid(True, alpha=.25); ax.legend(title="Variante")
    fig.savefig(EVIDENCE / "p95-201-by-threads.png", dpi=180)
    plt.close(fig)

    fig, ax = plt.subplots(figsize=(8.4, 4.8), constrained_layout=True)
    for variant in ("baseline", "active"):
        group = sorted((r for r in data if r["variant"] == variant), key=lambda r: number(r["post_threads"]))
        if not group: continue
        x = [number(r["post_threads"]) for r in group]
        for metric, marker, style, label in (
            ("attempts_per_second", "o", "-", "Intentos"),
            ("admitted_201_per_second", "s", "--", "Altas 201"),
        ):
            y = [number(r[f"{metric}_median"]) for r in group]
            low = [max(0, v-number(r[f"{metric}_min"])) for v, r in zip(y, group)]
            high = [max(0, number(r[f"{metric}_max"])-v) for v, r in zip(y, group)]
            ax.errorbar(x, y, yerr=[low, high], marker=marker, linestyle=style,
                        capsize=3, linewidth=1.8, label=f"{label} - {labels[variant].lower()}",
                        color=colors.get(variant, "#334155"), alpha=.9 if label == "Intentos" else .68)
    ax.set(title="Intentos y altas por segundo", xlabel="Hilos POST activos", ylabel="Solicitudes por segundo")
    ax.grid(True, alpha=.25); ax.legend(ncol=2, fontsize=8)
    fig.savefig(EVIDENCE / "attempts-and-201-per-second.png", dpi=180)
    plt.close(fig)

    rejects = sorted((r for r in data if r["variant"] == "active" and number(r.get("p95_429_ms_median")) is not None), key=lambda r: number(r["post_threads"]))
    if rejects:
        fig, ax = plt.subplots(figsize=(8.4, 4.8), constrained_layout=True)
        y = [number(r["p95_429_ms_median"]) for r in rejects]
        low = [max(0, v - number(r["p95_429_ms_min"])) for v, r in zip(y, rejects)]
        high = [max(0, number(r["p95_429_ms_max"]) - v) for v, r in zip(y, rejects)]
        ax.errorbar([number(r["post_threads"]) for r in rejects], y, yerr=[low, high],
                    marker="o", capsize=3, linewidth=2, color="#5B50A1")
        ax.set(title="p95 de rechazos esperados", xlabel="Hilos POST activos", ylabel="Latencia p95 de HTTP 429 (ms)")
        ax.grid(True, alpha=.25)
        fig.savefig(EVIDENCE / "p95-429-by-threads.png", dpi=180)
        plt.close(fig)


def draw_target_rate():
    valid_ids = {
        row.get("run_id", "")
        for row in load_runs()
        if row.get("profile") == "target-30-post-s"
    }
    files = [
        path for path in EVIDENCE.glob("*-target-30rps-r*-per-second.csv")
        if path.name.removesuffix("-per-second.csv") in valid_ids
    ]
    if not files:
        return
    runs = []
    for path in files:
        variant = "active" if path.name.startswith("active-") else "baseline"
        with path.open(encoding="utf-8-sig", newline="") as stream:
            for row in csv.DictReader(stream):
                runs.append({"variant": variant, "second": int(row["second"]),
                             "attempts": int(row["attempts"]), "admitted_201": int(row["admitted_201"])})
    frame = defaultdict(list)
    for run in runs:
        frame[(run["variant"], run["second"])].append(run)
    rows = []
    for (variant, second), group in frame.items():
        row = {"variant": variant, "second": second, "repetitions": len(group)}
        for metric in ("attempts", "admitted_201"):
            values = [run[metric] for run in group]
            row[f"{metric}_median"] = statistics.median(values)
            row[f"{metric}_min"] = min(values)
            row[f"{metric}_max"] = max(values)
        rows.append(row)
    rows.sort(key=lambda r: (r["variant"], r["second"]))
    with (EVIDENCE / "target-rate-per-second-summary.csv").open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader(); writer.writerows(rows)
    fig, ax = plt.subplots(figsize=(9, 4.8), constrained_layout=True)
    colors = {"baseline": "#B42318", "active": "#176B45"}
    labels = {"baseline": "Base", "active": "Activa"}
    for variant in ("baseline", "active"):
        group = sorted((r for r in rows if r["variant"] == variant), key=lambda r: r["second"])
        if not group: continue
        x = [r["second"] for r in group]
        for metric, marker, style, label in (
            ("attempts", "o", "-", "Intentos"),
            ("admitted_201", "s", "--", "Altas 201"),
        ):
            y = [r[f"{metric}_median"] for r in group]
            low = [max(0, v-r[f"{metric}_min"]) for v, r in zip(y, group)]
            high = [max(0, r[f"{metric}_max"]-v) for v, r in zip(y, group)]
            ax.errorbar(x, y, yerr=[low, high], marker=marker, linestyle=style,
                        label=f"{label} - {labels[variant].lower()}", color=colors[variant],
                        capsize=2, linewidth=1.4, alpha=.9 if label == "Intentos" else .68)
    ax.axhspan(29, 31, color="#777777", alpha=.16, label="Tolerancia operativa 29-31 POST/s")
    ax.set(title="Ráfaga de tasa objetivo: mediana por segundo", xlabel="Segundo de ventana estable", ylabel="POST por segundo")
    ax.set_xticks(range(1, 31, 2)); ax.grid(True, alpha=.25); ax.legend(ncol=2, fontsize=8)
    fig.savefig(EVIDENCE / "target-rate-per-second.png", dpi=180)
    plt.close(fig)


if __name__ == "__main__":
    common = summarize(load_runs())
    draw_concurrency(common)
    draw_target_rate()
    print(f"Wrote {COMMON}")
