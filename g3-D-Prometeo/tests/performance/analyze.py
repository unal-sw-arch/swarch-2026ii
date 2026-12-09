"""Resume las corridas JMeter del flujo de pedidos de Prometeo."""

from __future__ import annotations

import argparse
import csv
import math
from collections import Counter, defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from xml.sax.saxutils import escape

from result_validation import JTL_FIELDS, analyse_results, in_cohort, read_phases, records


PHASES = {"before": "Antes", "after": "Después"}
COLORS = {"before": "#17569b", "after": "#a43f13"}
LOAD_LEVELS = {1, 10, 25, 50, 100, 200, 500}
STEADY_SECONDS = 120
RUN_FIELDS = {"phase", "users", "jtl", "phase_metadata", "peak_generator_cpu_pct"}
RUN_TIMING = {"warmup": 30, "rampup": 30, "duration": 180}
ERROR_NAMES = {
    "CLIENT_CANCELLED": "Solicitud cancelada",
    "CLIENT_CONNECTION_ERROR": "Error de conexión",
    "CLIENT_CONTRACT_ERROR": "Error de contrato",
    "CLIENT_PREPARATION_ERROR": "Error de preparación",
    "CLIENT_TIMEOUT": "Timeout",
    "CLIENT_TLS_ERROR": "Error TLS",
}


@dataclass(frozen=True)
class Run:
    phase: str
    users: int
    jtl: Path
    phase_metadata: Path
    peak_generator_cpu_pct: float


@dataclass
class Samples:
    durations: Counter = field(default_factory=Counter)
    errors: Counter = field(default_factory=Counter)


@dataclass(frozen=True)
class Metrics:
    runs: int
    requests: int
    successes: int
    average_ms: float | None
    p95_ms: int | None
    throughput: float
    error_pct: float
    errors: Counter


def check_columns(reader, required, path):
    columns = reader.fieldnames or []
    missing = required.difference(columns)
    if missing:
        raise ValueError(f"{path.name}: faltan columnas: {', '.join(sorted(missing))}")
    if len(columns) != len(set(columns)):
        raise ValueError(f"{path.name}: hay columnas repetidas")


def read_runs(path):
    runs = []
    seen = set()
    with path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream, strict=True)
        check_columns(reader, RUN_FIELDS, path)
        for line, row in enumerate(reader, start=2):
            try:
                phase = row["phase"]
                users = int(row["users"])
                cpu = float(row["peak_generator_cpu_pct"])
                if phase not in PHASES or users <= 0:
                    raise ValueError("fase o usuarios inválidos")
                if not 0 <= cpu <= 100:
                    raise ValueError("la CPU pico debe ser un porcentaje de 0 a 100")
                if any(not (row[key] or "").strip() for key in ("jtl", "phase_metadata")):
                    raise ValueError("faltan el .jtl o los metadatos de fases")
                jtl = (path.parent / row["jtl"]).resolve()
                metadata = (path.parent / row["phase_metadata"]).resolve()
                if jtl == metadata or jtl in seen or metadata in seen:
                    raise ValueError("un archivo de evidencia aparece más de una vez")
            except (ValueError, TypeError) as error:
                raise ValueError(f"{path.name}, fila {line}: {error}") from error
            seen.update((jtl, metadata))
            runs.append(Run(phase, users, jtl, metadata, cpu))
    if not runs:
        raise ValueError(f"{path.name}: no contiene corridas")
    return runs


def read_samples(run, timing):
    config = {"users": run.users, **timing}
    phases = read_phases(run.phase_metadata, **config)
    report = analyse_results(run.jtl, run.phase_metadata, **config)
    if not report["valid"]:
        raise ValueError(f"{run.jtl.name}: evidencia JMeter incompleta o inválida")

    load = phases["load"]
    samples = Samples()
    for row in records(run.jtl, JTL_FIELDS):
        if not row["label"].startswith("load."):
            continue
        if not in_cohort(row, start=load["stable_start_ms"], end=load["end_ms"]):
            continue
        if row["success"] == "true":
            samples.durations[int(row["elapsed"])] += 1
        else:
            code = row["responseCode"]
            samples.errors[ERROR_NAMES.get(code, f"HTTP {code}")] += 1
    return samples


def percentile_95(durations, total):
    rank = (95 * total + 99) // 100
    for elapsed, count in sorted(durations.items()):
        rank -= count
        if rank <= 0:
            return elapsed
    return None


def summarize(samples, runs):
    successes = sum(samples.durations.values())
    failures = sum(samples.errors.values())
    requests = successes + failures
    average = None
    if successes:
        average = sum(ms * count for ms, count in samples.durations.items()) / successes
    return Metrics(runs, requests, successes, average, percentile_95(samples.durations, successes),
                   successes / (runs * STEADY_SECONDS), 100 * failures / requests, samples.errors)


def analyze(runs):
    pooled = defaultdict(Samples)
    accepted = Counter()
    rejected = Counter()
    for run in runs:
        condition = (run.phase, run.users)
        if run.peak_generator_cpu_pct > 70:
            rejected[condition] += 1
            continue
        samples = read_samples(run, RUN_TIMING)
        pooled[condition].durations.update(samples.durations)
        pooled[condition].errors.update(samples.errors)
        accepted[condition] += 1
    return {key: summarize(samples, accepted[key]) for key, samples in pooled.items()}, rejected


def find_knee(series, levels):
    previous = None
    for users in levels:
        current = series.get(users)
        if current is None:
            return None, f"sin intervalo verificable: faltan datos válidos en {users} usuarios"
        if current.error_pct > 1:
            if previous is None:
                return None, f"más de 1 % de errores ya en {users} usuarios; sin intervalo inferior"
            return (previous, users), "los errores superan 1 %"
        if previous is not None:
            prior = series[previous]
            if (prior.successes > 0 and prior.p95_ms is not None and prior.p95_ms > 0
                    and current.p95_ms is not None
                    and 10 * current.successes * prior.runs < 11 * prior.successes * current.runs
                    and 2 * current.p95_ms > 3 * prior.p95_ms):
                return (previous, users), "throughput crece menos de 10 % y p95 sube más de 50 %"
        previous = users
    return None, "los niveles válidos no encierran una rodilla con el criterio acordado"


def metric_row(phase, users, metrics):
    return [PHASES[phase], users, "30 s / 2 min", metrics.runs, metrics.requests,
            format_number(metrics.average_ms), format_number(metrics.p95_ms),
            format_number(metrics.throughput), format_number(metrics.error_pct)]


def format_number(value):
    return "—" if value is None else f"{value:.3f}"


def write_tables(out, metrics, rejected, series, knees, levels):
    header = ["Fase", "Usuarios", "Subida / ventana", "Corridas", "Peticiones",
              "Promedio (ms)", "p95 (ms)", "Éxitos (req/s)", "Errores (%)"]
    rows = [metric_row(phase, users, metrics[phase, users]) for phase in PHASES
            for stage, users in sorted(metrics) if stage == phase]
    with (out / "resultados.csv").open("w", encoding="utf-8", newline="") as stream:
        csv.writer(stream).writerows([header, *rows])
    with (out / "errores.csv").open("w", encoding="utf-8", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["Fase", "Usuarios", "Tipo", "Ocurrencias", "% de peticiones"])
        for (phase, users), item in sorted(metrics.items()):
            for category, count in sorted(item.errors.items()):
                writer.writerow([PHASES[phase], users, category, count,
                                 format_number(100 * count / item.requests)])

    notes = ["# Resultados del flujo de pedidos", "",
             "| " + " | ".join(header) + " |", "| " + " | ".join(["---"] * len(header)) + " |"]
    notes.extend("| " + " | ".join(map(str, row)) + " |" for row in rows)
    notes.extend(["", "El promedio y el p95 usan las peticiones exitosas de todas las corridas válidas.",
                  "El throughput divide los éxitos por la duración acumulada de las ventanas estables.",
                  "El porcentaje de errores usa todas las peticiones incluidas."])
    for phase, conditions in series.items():
        missing = [str(users) for users in levels if users not in conditions]
        if missing:
            notes.extend(["", f"**{PHASES[phase]} sin corridas válidas:** {', '.join(missing)} usuarios."])
    notes.extend(["", "## Rodilla de la curva", ""])
    for phase, (interval, reason) in knees.items():
        location = f"entre {interval[0]} y {interval[1]} usuarios. " if interval else ""
        notes.append(f"- **{PHASES[phase]}:** {location}{reason}.")
    notes.extend(["", "## Metas del escenario con 500 usuarios", ""])
    for phase, conditions in series.items():
        current = conditions.get(500)
        outcome = "sin datos válidos"
        if current is not None:
            meets = (current.p95_ms is not None and current.p95_ms <= 500
                     and current.throughput >= 100 and current.error_pct < 1)
            outcome = "cumple las tres metas" if meets else "no cumple las tres metas simultáneamente"
        notes.append(f"- **{PHASES[phase]}:** {outcome}.")
    notes.extend(["", "## Gráficos", "", "![p95](p95.svg)", "",
                  "![Throughput exitoso](throughput.svg)", "", "![Errores](errores.svg)", "",
                  "[Desglose de errores](errores.csv)"])
    if rejected:
        notes.extend(["", "## Corridas descartadas por CPU del generador mayor que 70 %", ""])
        notes.extend(f"- {PHASES[phase]}, {users} usuarios: {count}."
                     for (phase, users), count in sorted(rejected.items()))
    (out / "resumen.md").write_text("\n".join(notes) + "\n", encoding="utf-8")


def plot(out, title, unit, metric, series, levels, knees, target):
    # La escala horizontal logarítmica deja visibles las cargas bajas.
    left, right, top, bottom = 90, 830, 65, 370
    observed = max(getattr(item, metric) or 0 for phase in series.values() for item in phase.values())
    show_target = observed == 0 or target <= 1.25 * observed
    highest = max(observed, target) if show_target else observed
    raw_step = highest / 5
    base = 10 ** math.floor(math.log10(raw_step))
    step = next(scale * base for scale in (1, 2, 2.5, 5, 10) if scale * base >= raw_step)
    ceiling = math.ceil(highest / step) * step
    load_range = math.log10(levels[-1] / levels[0])

    def x(users):
        return left + (right - left) * math.log10(users / levels[0]) / load_range

    def y(value):
        return bottom - (bottom - top) * value / ceiling

    svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="880" height="460" '
           f'viewBox="0 0 880 460" role="img"><title>{escape(title)}</title>',
           '<rect width="880" height="460" fill="white"/>',
           '<g font-family="sans-serif" font-size="13" fill="#26354a">',
           f'<text x="90" y="32" font-size="22" font-weight="bold">{escape(title)}</text>',
           f'<text x="90" y="52">{escape(unit)}</text>']
    for phase, (interval, _) in knees.items():
        if interval:
            start, end = map(x, interval)
            svg.append(f'<rect x="{start:.2f}" y="{top}" width="{end-start:.2f}" '
                       f'height="{bottom-top}" fill="{COLORS[phase]}" opacity="0.13"/>')
    for tick in range(round(ceiling / step) + 1):
        value = tick * step
        axis_y = y(value)
        svg.append(f'<path d="M{left} {axis_y:.2f}H{right}" stroke="#d8e0e8"/>')
        svg.append(f'<text x="{left-10}" y="{axis_y+4:.2f}" text-anchor="end">{value:g}</text>')
    svg.append(f'<path d="M{left} {top}V{bottom}H{right}" fill="none" stroke="#53647a"/>')
    last_tick_x = -math.inf
    for users in levels:
        axis_x = x(users)
        # Los niveles adicionales pueden quedar demasiado cerca para rotularlos todos.
        if users not in LOAD_LEVELS and (axis_x - last_tick_x < 27 or any(
                abs(axis_x - x(standard)) < 27 for standard in LOAD_LEVELS)):
            continue
        svg.append(f'<path d="M{axis_x:.2f} {bottom}v5" stroke="#53647a"/>')
        svg.append(f'<text x="{axis_x:.2f}" y="{bottom+22}" text-anchor="middle">{users}</text>')
        last_tick_x = axis_x
    goal = f"Meta ({target:g}) por encima de la escala."
    if show_target:
        svg.append(f'<path d="M{left} {y(target):.2f}H{right}" stroke="#53647a" stroke-dasharray="3 3"/>')
        goal = f"Línea gris: meta ({target:g})."
    for index, (phase, items) in enumerate(series.items()):
        color = COLORS[phase]
        dash = ' stroke-dasharray="6 4"' if phase == "after" else ""
        radius = 3 if phase == "after" else 5
        previous = None
        for users in levels:
            value = getattr(items[users], metric) if users in items else None
            if value is None:
                previous = None
                continue
            axis_x, axis_y = x(users), y(value)
            if previous is not None:
                svg.append(f'<path d="M{previous[0]:.2f} {previous[1]:.2f}L{axis_x:.2f} {axis_y:.2f}" '
                           f'stroke="{color}" stroke-width="2"{dash}/>')
            svg.append(f'<circle cx="{axis_x:.2f}" cy="{axis_y:.2f}" r="{radius}" fill="{color}" '
                       f'stroke="white"><title>{PHASES[phase]}, {users} usuarios: {value:.3f}</title></circle>')
            previous = axis_x, axis_y
        legend_x = left + index * 100
        svg.append(f'<path d="M{legend_x} 442h23" stroke-width="2" stroke="{color}"{dash}/>')
        svg.append(f'<text x="{legend_x+29}" y="446">{PHASES[phase]}</text>')
    svg.extend(['<text x="460" y="417" text-anchor="middle">Usuarios activos (escala logarítmica)</text>',
                f'<text x="290" y="446">{goal} '
                'Franjas: intervalos de rodilla.</text>', '</g></svg>'])
    out.write_text("\n".join(svg) + "\n", encoding="utf-8")


def ladder(runs):
    """Solo los niveles medidos: los intermedios se agregan si hace falta."""
    return sorted({run.users for run in runs})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, help="CSV con corridas y ventanas de medición")
    parser.add_argument("--output", type=Path, required=True, help="Directorio de resultados")
    args = parser.parse_args()
    try:
        runs = read_runs(args.manifest)
        metrics, rejected = analyze(runs)
        if not metrics:
            raise ValueError("todas las corridas fueron descartadas por CPU del generador mayor que 70 %")
        levels = ladder(runs)
        series = {phase: {users: item for (stage, users), item in metrics.items() if stage == phase}
                  for phase in PHASES}
        knees = {phase: find_knee(items, levels) for phase, items in series.items()}
        args.output.mkdir(parents=True, exist_ok=True)
        write_tables(args.output, metrics, rejected, series, knees, levels)
        plot(args.output / "p95.svg", "p95 del tiempo de respuesta", "Milisegundos",
             "p95_ms", series, levels, knees, 500)
        plot(args.output / "throughput.svg", "Throughput exitoso", "Peticiones exitosas por segundo",
             "throughput", series, levels, knees, 100)
        plot(args.output / "errores.svg", "Errores del flujo de pedidos", "Porcentaje de peticiones",
             "error_pct", series, levels, knees, 1)
    except (OSError, ValueError, csv.Error) as error:
        parser.error(str(error))
    print(f"Resultados escritos en {args.output}")


if __name__ == "__main__":
    main()
