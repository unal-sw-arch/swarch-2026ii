"""Before/after analysis of the recommendations throttling lab (Lab 5, scenario 2).

Reads every run directory in data/raw/ (run.json + results.jtl + resources.csv,
written by lab05_throttling/scripts/run-load-test.sh) and writes:

  results/tabla_pdf.csv      the PDF table (phase, users, ramp/steady, avg, p95, throughput, errors)
                             plus 429 and total-traffic columns
  results/comparativa.csv    before/after side by side per load level
  results/codo.csv           knee signals per phase and load level
  results/recursos.csv       peak CPU per container per run
  results/resumen.md         tables, knee conclusion and metric definitions
  figures/*.png|svg          latency, throughput and error/429 curves, same scale before/after

Metric definitions (also printed in resumen.md):
  * Only samples that START inside the steady window are counted: from
    test start + ramp_seconds to test start + ramp_seconds + steady_seconds.
    The ramp is the warm-up and is excluded.
  * Admitted = HTTP 200 with a PERSONALIZED body (JMeter assertion passed).
  * Throttled = HTTP 429 with Retry-After: deliberate admission control,
    reported separately, never counted as an error.
  * Unexpected error = anything else: 5xx, other codes, client timeouts,
    connection errors or a failed assertion.
  * Avg/p95 latency in the PDF table = admitted requests (what a served user
    experiences). Latency of all responses and of 429s is reported apart.
  * Throughput in the PDF table = admitted requests per second.

usage: python analysis.py   (no arguments; reads and writes next to this file)
"""
from __future__ import annotations

import json
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import pandas as pd  # noqa: E402

HERE = Path(__file__).resolve().parent
RAW = HERE / "data" / "raw"
RESULTS = HERE / "results"
FIGURES = HERE / "figures"
PHASES = {"before": "Before (main, sin throttle)", "after": "After (throttle 300 req/s)"}
COLORS = {"before": "#c2410c", "after": "#1d4ed8"}


def percentile(series: pd.Series, q: float) -> float | None:
    return None if series.empty else float(series.quantile(q / 100, interpolation="higher"))


def load_run(run_dir: Path) -> dict | None:
    manifest_file = run_dir / "run.json"
    # Raw JTLs are versioned gzip-compressed (results.jtl.gz); both forms are read.
    jtl_file = next((f for f in (run_dir / "results.jtl", run_dir / "results.jtl.gz") if f.exists()), None)
    if not manifest_file.exists() or jtl_file is None:
        return None
    manifest = json.loads(manifest_file.read_text())
    jtl = pd.read_csv(jtl_file, dtype={"responseCode": str}, keep_default_na=False)
    if jtl.empty:
        return None
    start = jtl["timeStamp"].min()
    window_start = start + manifest["ramp_seconds"] * 1000
    window_end = window_start + manifest["steady_seconds"] * 1000
    steady = jtl[(jtl["timeStamp"] >= window_start) & (jtl["timeStamp"] < window_end)]
    seconds = manifest["steady_seconds"]
    success = steady["success"].astype(str).str.lower() == "true"
    admitted = steady[(steady["responseCode"] == "200") & success]
    throttled = steady[(steady["responseCode"] == "429") & success]
    errors = steady[~steady.index.isin(admitted.index) & ~steady.index.isin(throttled.index)]
    total = len(steady)
    error_kinds = errors["responseCode"].where(errors["responseCode"] != "", "sin-codigo").value_counts()
    row = {
        "run_id": manifest["run_id"],
        "phase": manifest["phase"],
        "users": manifest["users_target"],
        "repeat": manifest.get("repeat", 1),
        "ramp_s": manifest["ramp_seconds"],
        "steady_s": seconds,
        "max_threads_observed": int(steady["allThreads"].max()) if total else 0,
        "requests": total,
        "total_rps": round(total / seconds, 1),
        "admitted_rps": round(len(admitted) / seconds, 1),
        "admitted_avg_ms": round(admitted["elapsed"].mean(), 1) if len(admitted) else None,
        "admitted_p50_ms": percentile(admitted["elapsed"], 50),
        "admitted_p95_ms": percentile(admitted["elapsed"], 95),
        "admitted_p99_ms": percentile(admitted["elapsed"], 99),
        "all_avg_ms": round(steady["elapsed"].mean(), 1) if total else None,
        "all_p95_ms": percentile(steady["elapsed"], 95),
        "throttled_pct": round(100 * len(throttled) / total, 2) if total else 0.0,
        "throttled_p95_ms": percentile(throttled["elapsed"], 95),
        "error_pct": round(100 * len(errors) / total, 2) if total else 0.0,
        "error_kinds": "; ".join(f"{code}: {count}" for code, count in error_kinds.items()),
    }
    resources = run_dir / "resources.csv"
    if resources.exists():
        stats = pd.read_csv(resources)
        stats["cpu"] = pd.to_numeric(stats["cpu"].astype(str).str.rstrip("%"), errors="coerce")
        row["peaks"] = stats.groupby("name")["cpu"].max().round(1).to_dict()
    return row


def knee_signals(table: pd.DataFrame) -> pd.DataFrame:
    """Flags, per phase, the first load step where performance stops scaling.

    Signals between consecutive levels (prev -> cur):
      latency:    admitted p95 grows > 2x and exceeds 500 ms
      throughput: admitted req/s grows < 50 % of the growth in users
      errors:     unexpected errors exceed 1 %
    429s are not a knee signal: they are the throttle working as designed.
    """
    rows = []
    for phase, group in table.sort_values("users").groupby("phase"):
        previous = None
        for _, cur in group.iterrows():
            signals = []
            if previous is not None:
                if cur.admitted_p95_ms and previous.admitted_p95_ms and cur.admitted_p95_ms > 2 * previous.admitted_p95_ms and cur.admitted_p95_ms > 500:
                    signals.append("latencia p95 > 2x y > 500 ms")
                user_growth = cur.users / previous.users
                tput_growth = cur.admitted_rps / previous.admitted_rps if previous.admitted_rps else 0
                if user_growth > 1 and (tput_growth - 1) < 0.5 * (user_growth - 1):
                    signals.append("throughput admitido crece < 50 % de lo que crecen los usuarios")
            if cur.error_pct > 1:
                signals.append("errores inesperados > 1 %")
            rows.append({
                "phase": phase, "users": cur.users,
                "from_users": None if previous is None else previous.users,
                "signals": "; ".join(signals) or "-",
            })
            previous = cur
    return pd.DataFrame(rows)


def knee_interval(signals: pd.DataFrame, phase: str) -> str:
    flagged = signals[(signals.phase == phase) & (signals.signals != "-") & signals.from_users.notna()]
    if flagged.empty:
        return "no se observa codo en los niveles medidos"
    first = flagged.iloc[0]
    return f"entre {int(first.from_users)} y {int(first.users)} usuarios ({first.signals})"


def plot(table: pd.DataFrame, signals: pd.DataFrame) -> list[str]:
    FIGURES.mkdir(parents=True, exist_ok=True)
    users = sorted(table.users.unique())
    written = []

    def shade_knee(ax):
        for phase in PHASES:
            flagged = signals[(signals.phase == phase) & (signals.signals != "-") & signals.from_users.notna()]
            if not flagged.empty:
                first = flagged.iloc[0]
                ax.axvspan(first.from_users, first.users, color=COLORS[phase], alpha=0.08,
                           label=f"codo {phase}: {int(first.from_users)}–{int(first.users)}")

    def finish(fig, ax, name, title, ylabel, log=False):
        ax.set_title(title)
        ax.set_xlabel("Usuarios activos (threads, 1 petición/s cada uno)")
        ax.set_ylabel(ylabel)
        ax.set_xticks(users)
        if log:
            ax.set_yscale("log")
        ax.grid(True, alpha=0.3)
        ax.legend(fontsize=8)
        fig.tight_layout()
        for ext in ("png", "svg"):
            fig.savefig(FIGURES / f"{name}.{ext}", dpi=150)
        plt.close(fig)
        written.append(name)

    for metric, label in (("admitted_p95_ms", "p95"), ("admitted_avg_ms", "media")):
        fig, ax = plt.subplots(figsize=(8, 4.8))
        shade_knee(ax)
        for phase, name in PHASES.items():
            data = table[table.phase == phase].sort_values("users")
            ax.plot(data.users, data[metric], marker="o", color=COLORS[phase], label=name)
        ax.axhline(800, color="gray", linestyle="--", linewidth=1, label="meta p95 800 ms")
        finish(fig, ax, f"curva_latencia_{label}", f"Latencia {label} de las peticiones admitidas (200)",
               "ms (escala logarítmica)", log=True)

    fig, ax = plt.subplots(figsize=(8, 4.8))
    shade_knee(ax)
    ax.plot(users, users, color="gray", linestyle=":", label="demanda ofrecida ideal (1 req/s por usuario)")
    ax.axhline(300, color=COLORS["after"], linestyle="--", linewidth=1, alpha=0.6, label="límite del throttle (300 req/s)")
    for phase, name in PHASES.items():
        data = table[table.phase == phase].sort_values("users")
        ax.plot(data.users, data.admitted_rps, marker="o", color=COLORS[phase], label=f"{name}: admitidas (200)/s")
        ax.plot(data.users, data.total_rps, marker="x", linestyle="--", color=COLORS[phase], alpha=0.6,
                label=f"{name}: respuestas totales/s")
    finish(fig, ax, "curva_throughput", "Throughput frente a usuarios activos", "peticiones por segundo")

    fig, ax = plt.subplots(figsize=(8, 4.8))
    for phase, name in PHASES.items():
        data = table[table.phase == phase].sort_values("users")
        ax.plot(data.users, data.error_pct, marker="o", color=COLORS[phase], label=f"{name}: errores inesperados %")
        ax.plot(data.users, data.throttled_pct, marker="s", linestyle="--", color=COLORS[phase], alpha=0.7,
                label=f"{name}: 429 (rechazo deliberado) %")
    finish(fig, ax, "curva_errores_429", "Errores inesperados y rechazos 429", "% de las respuestas de la ventana estable")
    return written


def main() -> None:
    rows = [r for d in sorted(RAW.iterdir()) if d.is_dir() and (r := load_run(d))]
    if not rows:
        print("No runs in data/raw: nothing to analyze.")
        return
    RESULTS.mkdir(parents=True, exist_ok=True)
    runs = pd.DataFrame(rows)
    # One row per phase and load level: the mean over repeats (one repeat if only one exists).
    numeric = [c for c in runs.columns if runs[c].dtype.kind in "if" and c not in ("users", "repeat", "ramp_s", "steady_s")]
    table = runs.groupby(["phase", "users"], as_index=False).agg(
        {**{c: "mean" for c in numeric}, "ramp_s": "first", "steady_s": "first", "repeat": "count", "error_kinds": "; ".join}
    ).rename(columns={"repeat": "repeats"})
    table[numeric] = table[numeric].round(2)

    pdf = table.sort_values(["phase", "users"], key=lambda s: s.map({"before": 0, "after": 1}) if s.name == "phase" else s)
    pdf_table = pd.DataFrame({
        "Phase": pdf.phase.str.capitalize(),
        "Active users": pdf.users,
        "Ramp-up / steady duration": pdf.ramp_s.astype(int).astype(str) + " s / " + pdf.steady_s.astype(int).astype(str) + " s",
        "Avg latency (ms)": pdf.admitted_avg_ms,
        "p95 latency (ms)": pdf.admitted_p95_ms,
        "Throughput (req/s)": pdf.admitted_rps,
        "Error rate (%)": pdf.error_pct,
        "429 (%)": pdf.throttled_pct,
        "Total responses (req/s)": pdf.total_rps,
        "p95 all responses (ms)": pdf.all_p95_ms,
        "Repeats": pdf.repeats,
    })
    pdf_table.to_csv(RESULTS / "tabla_pdf.csv", index=False)

    before = table[table.phase == "before"].set_index("users")
    after = table[table.phase == "after"].set_index("users")
    comparison = before[["admitted_rps", "admitted_p95_ms", "error_pct", "throttled_pct"]].join(
        after[["admitted_rps", "admitted_p95_ms", "error_pct", "throttled_pct"]], lsuffix="_before", rsuffix="_after", how="outer")
    comparison.to_csv(RESULTS / "comparativa.csv")

    signals = knee_signals(table)
    signals.to_csv(RESULTS / "codo.csv", index=False)

    peaks = pd.DataFrame([{"run_id": r["run_id"], "phase": r["phase"], "users": r["users"], **r.get("peaks", {})} for r in rows])
    peaks.columns = [c.replace("microservices-arquisoft-mvp1-", "") for c in peaks.columns]
    peaks.sort_values(["phase", "users"]).to_csv(RESULTS / "recursos.csv", index=False)

    figures = plot(table, signals)

    def md(df: pd.DataFrame) -> str:
        cols = list(df.columns)
        lines = ["| " + " | ".join(map(str, cols)) + " |", "| " + " | ".join("---" for _ in cols) + " |"]
        lines += ["| " + " | ".join("" if pd.isna(v) else str(v) for v in row) + " |" for row in df.itertuples(index=False)]
        return "\n".join(lines)

    summary = [
        "# Resumen: throttling de recomendaciones (Lab 5, escenario 2)",
        "",
        "Generado por `analysis.py` a partir de los JTL de `data/raw/`. No editar a mano.",
        "",
        "## Tabla del enunciado",
        "",
        "Latencias y throughput de las peticiones **admitidas** (200 PERSONALIZED). "
        "`Error rate` = errores inesperados (5xx, timeouts, conexión, aserción fallida); "
        "los `429` con `Retry-After` se reportan aparte porque son el control de admisión funcionando.",
        "",
        md(pdf_table),
        "",
        "## Codo",
        "",
        f"- **Before:** {knee_interval(signals, 'before')}.",
        f"- **After:** {knee_interval(signals, 'after')}.",
        "",
        "Señales por nivel (`codo.csv`):",
        "",
        md(signals),
        "",
        "## CPU máxima por contenedor (% de un núcleo)",
        "",
        md(peaks.sort_values(["phase", "users"]).drop(columns=["run_id"])),
        "",
        "## Ejecuciones incluidas",
        "",
        md(runs[["run_id", "phase", "users", "max_threads_observed", "requests", "error_kinds"]]),
        "",
        "## Definiciones",
        "",
        __doc__.split("Metric definitions (also printed in resumen.md):")[1].split("usage:")[0].strip(),
        "",
        "Figuras: " + ", ".join(f"`figures/{name}.png`" for name in figures),
    ]
    (RESULTS / "resumen.md").write_text("\n".join(summary) + "\n")
    print((RESULTS / "resumen.md").read_text())


if __name__ == "__main__":
    main()
