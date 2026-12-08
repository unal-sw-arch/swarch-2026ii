"""Genera la tabla comparativa Before/After"""
import csv
import json
import re
import statistics
from collections import defaultdict
from pathlib import Path

TESTS_DIR = Path(__file__).resolve().parent
RESULTS_DIR = TESTS_DIR / "results"
RUN_PATTERN = re.compile(r"^(before|after)-(\d+)vu-run(\d+)\.json$")


def _metric(metrics: dict, name: str, key: str, default: float = 0.0) -> float:
    return float(metrics.get(name, {}).get(key, default))


def _summarize_stats(csv_path: Path) -> dict:
    if not csv_path.exists():
        return {}
    by_container = defaultdict(list)
    with csv_path.open("r", encoding="utf-8-sig") as fh:
        reader = csv.DictReader(fh)
        for row in reader:
            try:
                cpu = float(row["cpu_pct"].rstrip("%"))
                mem_pct = float(row["mem_pct"].rstrip("%"))
                by_container[row["container"]].append((cpu, mem_pct))
            except (KeyError, ValueError):
                continue
    summary = {}
    for name, vals in by_container.items():
        summary[name] = {
            "cpu_avg": sum(v[0] for v in vals) / len(vals),
            "cpu_max": max(v[0] for v in vals),
            "mem_max_pct": max(v[1] for v in vals),
        }
    return summary


def load_runs() -> dict:
    grouped = defaultdict(list)
    for path in sorted(RESULTS_DIR.glob("*.json")):
        m = RUN_PATTERN.match(path.name)
        if not m:
            continue
        phase, vus, rep = m.group(1), int(m.group(2)), int(m.group(3))
        data = json.loads(path.read_text(encoding="utf-8"))
        metrics = data.get("metrics", {})
        stats = _summarize_stats(RESULTS_DIR / f"{phase}-{vus}vu-run{rep}-stats.csv")
        audit_path = RESULTS_DIR / f"{phase}-{vus}vu-run{rep}-audit.json"
        audit = json.loads(audit_path.read_text(encoding="utf-8")) if audit_path.exists() else {}

        # Prefer order_req_duration (específico a /pedidos/crearOrden); fallback a http_req_duration
        lat_metric = "order_req_duration" if "order_req_duration" in metrics else "http_req_duration"
        grouped[(phase, vus)].append({
            "rep": rep,
            "avg_lat_ms": _metric(metrics, lat_metric, "avg"),
            "p95_lat_ms": _metric(metrics, lat_metric, "p(95)"),
            "confirm_avg_ms": _metric(metrics, "order_confirm_duration", "avg"),
            "confirm_p95_ms": _metric(metrics, "order_confirm_duration", "p(95)"),
            "throughput_rps": _metric(metrics, "http_reqs", "rate"),
            "admitted_ops": _metric(metrics, "orders_accepted", "rate"),
            "pct_429": _metric(metrics, "throttled_429_rate", "value") * 100.0,
            "server_err_pct": _metric(metrics, "server_error_rate", "value") * 100.0,
            "order_fail_pct": _metric(metrics, "order_error_rate", "value") * 100.0,
            "cpu_pedidos_avg": stats.get("gestor_pedidos", {}).get("cpu_avg", 0.0),
            "cpu_inv_avg": stats.get("gestor_inventario", {}).get("cpu_avg", 0.0),
            "audit_ok": bool(audit.get("consistent", False)),
        })
    return grouped


def aggregate(grouped: dict) -> list[dict]:
    rows = []
    for (phase, vus), runs in sorted(grouped.items(), key=lambda x: (0 if x[0][0] == "before" else 1, x[0][1])):
        def mean(field):
            return statistics.fmean(r[field] for r in runs)

        rows.append({
            "phase": phase.capitalize(),
            "phase_raw": phase,
            "vus": vus,
            "runs": len(runs),
            "avg_lat_ms": mean("avg_lat_ms"),
            "p95_lat_ms": mean("p95_lat_ms"),
            "confirm_avg_ms": mean("confirm_avg_ms"),
            "confirm_p95_ms": mean("confirm_p95_ms"),
            "throughput_rps": mean("throughput_rps"),
            "admitted_ops": mean("admitted_ops"),
            "pct_429": mean("pct_429"),
            "server_err_pct": mean("server_err_pct"),
            "order_fail_pct": mean("order_fail_pct"),
            "cpu_pedidos_avg": mean("cpu_pedidos_avg"),
            "cpu_inv_avg": mean("cpu_inv_avg"),
            "all_audits_ok": all(r["audit_ok"] for r in runs),
        })
    return rows


def detect_knee(rows: list[dict], phase: str = "before") -> dict:
    """Detecta el intervalo donde la latencia p95 crece desproporcionadamente, el throughput se aplana o suben errores."""
    series = sorted([r for r in rows if r["phase_raw"] == phase], key=lambda r: r["vus"])
    if len(series) < 2:
        return {"found": False, "reason": "Se requieren al menos 2 niveles de carga para evaluar un knee."}

    best_score = 0.0
    knee_pair = None
    reasons = []
    for prev, curr in zip(series, series[1:]):
        lat_ratio = curr["p95_lat_ms"] / max(prev["p95_lat_ms"], 1.0)
        vu_ratio = curr["vus"] / max(prev["vus"], 1)
        tp_gain = (curr["throughput_rps"] - prev["throughput_rps"]) / max(prev["throughput_rps"], 0.1)
        err_jump = curr["server_err_pct"] - prev["server_err_pct"]

        score = 0.0
        step_reasons = []
        if lat_ratio >= 2.0:
            score += lat_ratio
            step_reasons.append(f"p95 creció {lat_ratio:.1f}x ({prev['p95_lat_ms']:.1f}→{curr['p95_lat_ms']:.1f} ms)")
        if vu_ratio >= 1.5 and tp_gain < 0.15:
            score += 2.0
            step_reasons.append(f"throughput se aplanó ({prev['throughput_rps']:.1f}→{curr['throughput_rps']:.1f} req/s)")
        if err_jump >= 1.0:
            score += 3.0 + err_jump
            step_reasons.append(f"errores subieron +{err_jump:.2f}%")

        if score > best_score and step_reasons:
            best_score = score
            knee_pair = (prev["vus"], curr["vus"])
            reasons = step_reasons

    if not knee_pair:
        return {
            "found": False,
            "reason": f"Las cargas probadas ({series[0]['vus']}–{series[-1]['vus']} VUs) no acotaron un knee claro; se requieren niveles mayores o intermedios.",
        }
    return {
        "found": True,
        "interval": knee_pair,
        "knee_vus": knee_pair[1],
        "reason": "; ".join(reasons),
    }


def render_svg_chart(
    out_path: Path,
    title: str,
    y_label: str,
    series_list: list[tuple[str, str, list[tuple[int, float]]]],
    knee_vus: int | None = None,
) -> None:
    width, height = 820, 440
    pad_l, pad_r, pad_t, pad_b = 75, 30, 55, 65
    plot_w = width - pad_l - pad_r
    plot_h = height - pad_t - pad_b

    all_x = sorted({pt[0] for _, _, pts in series_list for pt in pts})
    all_y = [pt[1] for _, _, pts in series_list for pt in pts]
    if not all_x or not all_y:
        return
    min_x, max_x = min(all_x), max(all_x)
    max_y = max(all_y) * 1.15 or 10.0

    def sx(x: float) -> float:
        if max_x == min_x:
            return pad_l + plot_w / 2
        return pad_l + ((x - min_x) / (max_x - min_x)) * plot_w

    def sy(y: float) -> float:
        return pad_t + plot_h - (y / max_y) * plot_h

    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">',
        '<rect width="100%" height="100%" fill="#ffffff"/>',
        f'<text x="{width / 2}" y="28" text-anchor="middle" font-family="Segoe UI, Arial" font-size="16" font-weight="bold" fill="#14253f">{title}</text>',
    ]

    # Grid Y
    for i in range(6):
        val = (max_y / 5) * i
        y = sy(val)
        parts.append(f'<line x1="{pad_l}" y1="{y:.1f}" x2="{width - pad_r}" y2="{y:.1f}" stroke="#e5e7eb" stroke-width="1"/>')
        parts.append(f'<text x="{pad_l - 8}" y="{y + 4:.1f}" text-anchor="end" font-family="Segoe UI, Arial" font-size="11" fill="#4b5563">{val:.1f}</text>')

    # Ejes
    parts.append(f'<line x1="{pad_l}" y1="{pad_t}" x2="{pad_l}" y2="{pad_t + plot_h}" stroke="#374151" stroke-width="1.5"/>')
    parts.append(f'<line x1="{pad_l}" y1="{pad_t + plot_h}" x2="{width - pad_r}" y2="{pad_t + plot_h}" stroke="#374151" stroke-width="1.5"/>')

    # Ticks X
    for xv in all_x:
        x = sx(xv)
        parts.append(f'<line x1="{x:.1f}" y1="{pad_t + plot_h}" x2="{x:.1f}" y2="{pad_t + plot_h + 5}" stroke="#374151"/>')
        parts.append(f'<text x="{x:.1f}" y="{pad_t + plot_h + 20}" text-anchor="middle" font-family="Segoe UI, Arial" font-size="11" fill="#374151">{xv}</text>')

    parts.append(f'<text x="{pad_l + plot_w / 2}" y="{height - 15}" text-anchor="middle" font-family="Segoe UI, Arial" font-size="12" font-weight="bold" fill="#1f2937">Usuarios activos (VUs)</text>')
    parts.append(f'<text x="18" y="{pad_t + plot_h / 2}" text-anchor="middle" transform="rotate(-90 18 {pad_t + plot_h / 2})" font-family="Segoe UI, Arial" font-size="12" font-weight="bold" fill="#1f2937">{y_label}</text>')

    # Marca del knee
    if knee_vus is not None and min_x <= knee_vus <= max_x:
        kx = sx(knee_vus)
        parts.append(f'<line x1="{kx:.1f}" y1="{pad_t}" x2="{kx:.1f}" y2="{pad_t + plot_h}" stroke="#dc2626" stroke-width="1.5" stroke-dasharray="6,4"/>')
        parts.append(f'<text x="{kx - 6:.1f}" y="{pad_t + 14}" text-anchor="end" font-family="Segoe UI, Arial" font-size="11" font-weight="bold" fill="#dc2626">Knee (~{knee_vus} VUs)</text>')

    # Series
    for label, color, pts in series_list:
        if not pts:
            continue
        pts_sorted = sorted(pts, key=lambda p: p[0])
        coord_str = " ".join(f"{sx(x):.1f},{sy(y):.1f}" for x, y in pts_sorted)
        parts.append(f'<polyline fill="none" stroke="{color}" stroke-width="2.5" points="{coord_str}"/>')
        for x, y in pts_sorted:
            parts.append(f'<circle cx="{sx(x):.1f}" cy="{sy(y):.1f}" r="4.5" fill="{color}" stroke="#ffffff" stroke-width="1.2"/>')

    # Leyenda
    lx = pad_l + 15
    ly = pad_t + 10
    for idx, (label, color, _) in enumerate(series_list):
        oy = ly + idx * 18
        parts.append(f'<rect x="{lx}" y="{oy - 8}" width="14" height="4" fill="{color}"/>')
        parts.append(f'<text x="{lx + 20}" y="{oy - 3}" font-family="Segoe UI, Arial" font-size="11" fill="#111827">{label}</text>')

    parts.append("</svg>")
    out_path.write_text("\n".join(parts), encoding="utf-8")


def write_markdown_report(rows: list[dict], env_doc: dict, knee: dict) -> Path:
    workload = env_doc.get("workload", {})
    ramp_steady = f"{workload.get('ramp_up', '?')} / {workload.get('steady_duration', '?')}"
    lines = [
        "# Reporte de Rendimiento y Escalabilidad (BUFF/T - k6)",
        "",
        "## 1. Documentación del entorno",
        f"- **Fecha:** {env_doc.get('captured_at', 'N/D')}",
        f"- **Sistema operativo / CPU / RAM:** {env_doc.get('os', 'N/D')} | {env_doc.get('cpu_logical_cores', 'N/D')} vCPUs | {env_doc.get('ram_gb', 'N/D')} GiB",
        f"- **Docker:** `{env_doc.get('docker_version', 'N/D')}`",
        f"- **k6:** `{env_doc.get('k6_version', 'N/D')}`",
        f"- **Red y réplicas:** {env_doc.get('network', 'N/D')} (1 réplica por servicio)",
        f"- **Warm-up previo:** {workload.get('warmup_vus', 'N/D')} VUs durante {workload.get('warmup_duration', 'N/D')} (descartado de métricas) + reset `docker compose down -v` y reabastecimiento entre corridas.",
        "",
        "## 2. Tabla de resultados (promedio de repeticiones)",
        "",
        "| Phase | Active users | Ramp-up / steady | Avg latency (ms) | p95 latency (ms) | Throughput (req/s) | Admitted (ord/s) | 429 (%) | Unexpected Error (%) | Confirm p95 (ms) | CPU Pedidos / Inv (%) | Audit OK |",
        "| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |",
    ]

    for r in rows:
        lines.append(
            f"| {r['phase']} | {r['vus']} | {ramp_steady} | "
            f"{r['avg_lat_ms']:.2f} | {r['p95_lat_ms']:.2f} | "
            f"{r['throughput_rps']:.2f} | {r['admitted_ops']:.2f} | "
            f"{r['pct_429']:.2f}% | {r['server_err_pct']:.2f}% | "
            f"{r['confirm_p95_ms']:.1f} | {r['cpu_pedidos_avg']:.1f}% / {r['cpu_inv_avg']:.1f}% | "
            f"{'Sí' if r['all_audits_ok'] else 'No'} |"
        )

    lines.extend([
        "",
        "## 3. Definición de métricas",
        "- **Avg / p95 latency (ms):** latencia por petición hacia `POST /pedidos/crearOrden` (`order_req_duration`).",
        "- **Confirm p95 (ms):** latencia extremo a extremo para confirmar una orden incluyendo los reintentos del portal (`order_confirm_duration`).",
        "- **Throughput (req/s) vs. Admitted (ord/s):** `http_reqs` totales por segundo frente a órdenes realmente confirmadas con HTTP `201` (`orders_accepted`).",
        "- **429 (%):** porcentaje de intentos de `/pedidos/crearOrden` rechazados por control de admisión (`throttled_429_rate`), reportado por separado.",
        "- **Unexpected Error (%):** porcentaje de fallos reales del servidor (`5xx`, `400`, timeouts o fallos de login/menú; `server_error_rate`), excluyendo los `429`.",
        "",
        "## 4. Análisis del punto de inflexión (Knee) y gráficas",
        f"- **Resultado del knee (Before):** {knee['reason']}",
        "",
        "![Latencia vs VUs](./latency_vs_vus.svg)",
        "",
        "![Throughput vs VUs](./throughput_vs_vus.svg)",
    ])

    report_path = RESULTS_DIR / "benchmark_report.md"
    report_path.write_text("\n".join(lines), encoding="utf-8")
    return report_path


def main():
    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    env_path = RESULTS_DIR / "environment.json"
    env_doc = json.loads(env_path.read_text(encoding="utf-8")) if env_path.exists() else {}
    grouped = load_runs()
    if not grouped:
        print("No se encontraron archivos <phase>-<vus>vu-run<rep>.json en BUFFIT/tests/results/")
        return
    rows = aggregate(grouped)
    knee = detect_knee(rows, phase="before")
    knee_vus = knee.get("knee_vus") if knee.get("found") else None

    lat_series = [
        ("Before - p95 (ms)", "#dc2626", [(r["vus"], r["p95_lat_ms"]) for r in rows if r["phase_raw"] == "before"]),
        ("Before - Avg (ms)", "#f97316", [(r["vus"], r["avg_lat_ms"]) for r in rows if r["phase_raw"] == "before"]),
        ("After - p95 (ms)", "#2563eb", [(r["vus"], r["p95_lat_ms"]) for r in rows if r["phase_raw"] == "after"]),
        ("After - Avg (ms)", "#06b6d4", [(r["vus"], r["avg_lat_ms"]) for r in rows if r["phase_raw"] == "after"]),
    ]
    tp_series = [
        ("Before - Throughput (req/s)", "#dc2626", [(r["vus"], r["throughput_rps"]) for r in rows if r["phase_raw"] == "before"]),
        ("Before - Admitted (ord/s)", "#f97316", [(r["vus"], r["admitted_ops"]) for r in rows if r["phase_raw"] == "before"]),
        ("After - Throughput (req/s)", "#2563eb", [(r["vus"], r["throughput_rps"]) for r in rows if r["phase_raw"] == "after"]),
        ("After - Admitted (ord/s)", "#16a34a", [(r["vus"], r["admitted_ops"]) for r in rows if r["phase_raw"] == "after"]),
    ]

    render_svg_chart(RESULTS_DIR / "latency_vs_vus.svg", "(a) Latencia vs. Usuarios Activos (Before vs After)", "Latencia (ms)", lat_series, knee_vus)
    render_svg_chart(RESULTS_DIR / "throughput_vs_vus.svg", "(b) Throughput vs. Usuarios Activos (Before vs After)", "Peticiones / Órdenes por segundo", tp_series, knee_vus)
    report_path = write_markdown_report(rows, env_doc, knee)
    print(f"Reporte y gráficas generados en: {report_path}")


if __name__ == "__main__":
    main()
