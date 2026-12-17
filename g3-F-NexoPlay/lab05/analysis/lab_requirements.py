"""Escenario, cobertura y tabla exigida por el PDF; nunca genera mediciones."""
import json
from pathlib import Path

import pandas as pd

from analysis import load_runs, qualify_load, run_identity

SCENARIO_PARTS = ("source", "stimulus", "artifact", "environment", "response", "response_measure")
PDF_LOADS = (1, 50, 200, 500)


def load_protocol(base=None):
    base = Path(base) if base is not None else Path(__file__).parent
    protocol_file = base / "protocol.json"
    if not protocol_file.is_file():
        protocol_file = Path(__file__).parent / "protocol.json"
    data = json.loads(protocol_file.read_text(encoding="utf-8"))
    if any(not isinstance(data.get("quality_scenario", {}).get(key), str) or
           not data["quality_scenario"][key].strip() for key in SCENARIO_PARTS):
        raise ValueError("El escenario de calidad debe contener las seis partes completas")
    slo = data.get("slo_200", {})
    for key in ("playlist_p95_ms", "segment_p95_ms", "error_pct_strictly_less_than"):
        value = slo.get(key)
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not 0 < value < float("inf"):
            raise ValueError(f"Meta propuesta inválida: {key}")
    if data.get("reference_loads") != list(PDF_LOADS):
        raise ValueError("Conservar las cargas de referencia del PDF; justificar omisiones en omitted_loads")
    if not isinstance(data.get("recommended_repetitions"), int) or data["recommended_repetitions"] < 1:
        raise ValueError("recommended_repetitions debe ser positivo")
    for omission in data.get("omitted_loads", []):
        if omission.get("phase") not in {"before", "after"} or omission.get("users_target") not in PDF_LOADS or not omission.get("justification"):
            raise ValueError("Cada carga omitida necesita fase, usuarios de referencia y justificación")
    return data


def load_branch_runs(base, label_mapping=None):
    """Before y after se conservan en carpetas separadas de main."""
    base = Path(base).resolve()
    context = json.loads((base / "analysis_context.json").read_text(encoding="utf-8"))
    phase = context.get("phase")
    if phase not in {"before", "after"}:
        raise ValueError("El contexto local debe ser before o after")
    runs, issues = load_runs(base, label_mapping)
    if any(run.manifest.get("phase") != phase for run in runs):
        raise ValueError(f"Este checkout solo registra {phase}; conservar cada fase en su carpeta")
    source = context.get("before_analysis_directory")
    if source:
        if phase != "after":
            raise ValueError("Solo after puede importar la comparación de before")
        before_base = Path(source)
        if not before_base.is_absolute():
            before_base = base / before_base
        before_base = before_base.resolve()
        before_context = json.loads((before_base / "analysis_context.json").read_text(encoding="utf-8"))
        if before_context.get("phase") != "before" or before_context.get("branch") != "main":
            raise ValueError("La fuente de before debe declarar main y phase=before")
        before, extra_issues = load_runs(before_base, label_mapping)
        if any(run.manifest.get("phase") != "before" for run in before):
            raise ValueError("La fuente before mezcla fases")
        if set(run.identifier for run in before) & set(run.identifier for run in runs):
            raise ValueError("Los IDs de ejecución deben ser únicos entre fases")
        runs = before + runs
        issues += extra_issues
    return runs, issues, context


def pdf_tables(runs, metrics, protocol):
    """Una fila por ejecución; filas pendientes explícitas sin ceros de rendimiento."""
    groups = sorted({run.manifest.get("comparison_group") for run in runs if isinstance(run.manifest.get("comparison_group"), str)}) or ["protocolo-720p-cache-caliente"]
    conditions = {(item["phase"], item["condition"]) for item in protocol["planned_conditions"]}
    conditions |= {(run.manifest.get("phase"), run.manifest.get("condition")) for run in runs
                   if run.manifest.get("phase") in {"before", "after"} and isinstance(run.manifest.get("condition"), str)}
    results, coverage = [], []
    for group in groups:
        for phase, condition in sorted(conditions, key=lambda item: (item[0] != "before", item[1])):
            levels = set(PDF_LOADS) | {run.manifest["users_target"] for run in runs if
                run.manifest.get("comparison_group") == group and run.manifest.get("condition") == condition and
                isinstance(run.manifest.get("users_target"), int)}
            for users in sorted(levels):
                selected = [run for run in runs if all(run.manifest.get(key) == value for key, value in
                    (("phase", phase), ("condition", condition), ("comparison_group", group), ("users_target", users)))]
                omitted = next((item["justification"] for item in protocol.get("omitted_loads", []) if
                    item.get("phase") == phase and item.get("condition") == condition and item.get("users_target") == users and
                    item.get("comparison_group", group) == group), None)
                measured = 0
                sustained = 0
                for run in selected:
                    identity = run_identity(run)
                    data = metrics.loc[metrics["run_id"].eq(run.identifier) & metrics["request_type"].eq("all_http")] if not metrics.empty else pd.DataFrame()
                    available = run.valid and identity["analysis_scope"] == "performance" and not data.empty
                    qualification = qualify_load(run)
                    measured += int(available)
                    sustained += int(available and qualification["sustained_load"])
                    row = data.iloc[0] if available else {}
                    results.append({**identity, "ramp_up_s": run.manifest.get("ramp_up_s"),
                        "steady_duration_s": run.manifest.get("steady_duration_s"), "request_population": "all_http: respuestas completas; no duración de reproducción",
                        "avg_latency_ms": row.get("mean_elapsed_ms"), "p95_latency_ms": row.get("p95_elapsed_ms"),
                        "throughput_rps": row.get("total_rps"), "successful_throughput_rps": row.get("successful_rps"),
                        "error_rate_pct": row.get("unexpected_error_pct"),
                        "minimum_observed_threads": qualification.get("minimum_observed_threads"),
                        "sustained_load": qualification["sustained_load"],
                        "status": "medido" if available else "funcional/sin verificar" if run.valid else "inválido",
                        "load_evidence": qualification["reasons"]})
                if not selected:
                    results.append({"phase": phase, "condition": condition, "comparison_group": group,
                        "users_target": users, "run_id": None, "repetition": None, "ramp_up_s": None, "steady_duration_s": None,
                        "avg_latency_ms": None, "p95_latency_ms": None, "throughput_rps": None,
                        "successful_throughput_rps": None, "error_rate_pct": None, "minimum_observed_threads": None,
                        "sustained_load": None, "status": "omitido con justificación" if omitted else "pendiente", "load_evidence": omitted})
                coverage.append({"phase": phase, "condition": condition, "comparison_group": group, "users_target": users,
                    "measured_repetitions": measured, "sustained_repetitions": sustained,
                    "recommended_repetitions": protocol["recommended_repetitions"],
                    "status": "medido" if measured else "omitido con justificación" if omitted else "pendiente",
                    "recommendation": "Repeticiones recomendadas completas" if measured >= protocol["recommended_repetitions"] else "Faltan repeticiones recomendadas",
                    "omission_justification": omitted})
    return pd.DataFrame(results), pd.DataFrame(coverage)


def markdown_table(frame):
    # No dependencia opcional tabulate; los ausentes se distinguen de ceros reales.
    if frame.empty:
        return "Sin datos disponibles."
    def cell(value):
        if value is None or pd.isna(value):
            return "—"
        if isinstance(value, float):
            return f"{value:.3f}"
        return str(value).replace("|", "\\|").replace("\n", " ")
    return "\n".join(["| " + " | ".join(map(str, frame.columns)) + " |", "| " + " | ".join(["---"] * len(frame.columns)) + " |"] +
                     ["| " + " | ".join(cell(value) for value in row) + " |" for row in frame.itertuples(index=False, name=None)])


def pdf_report(protocol, table, coverage, context):
    lines = ["## Alineación con el enunciado del laboratorio 5", "",
        "Fuente: " + protocol["source"] + ". Las filas pendientes son planificación; **no son mediciones**.", "",
        f"Proyecto: {protocol['project']}. Patrón único evaluado: **{protocol['pattern']}**. Táctica: {protocol['tactic']}.", "",
        "### Escenario de calidad de seis partes", ""]
    names = ("Fuente", "Estímulo", "Artefacto", "Entorno", "Respuesta", "Medida de respuesta")
    lines += [f"- **{name}:** {protocol['quality_scenario'][key]}" for name, key in zip(names, SCENARIO_PARTS)]
    lines += ["", "**Recorrido real y justificación:** " + protocol["architecture_justification"], "",
        "**Hipótesis arquitectónica:** " + protocol["hypothesis"], "",
        "### Método y criterios del proyecto", "",
        "El PDF solicita el mismo trabajo antes/después, cargas de referencia 1/50/200/500, ramp-up y ventana estable explícitos; recomienda tres repeticiones. Adaptaciones y cargas omitidas requieren justificación.", "",
        protocol["project_choices"]["note"], "", protocol["slo_200"]["origin"], "", protocol["slo_200"]["rationale"], "",
        f"Contexto local: **{context.get('phase', 'sin declarar')}** / `{context.get('branch', 'sin declarar')}`. Before y after permanecen en carpetas separadas de main. Leer before para comparar no modifica su checkout.", "",
        "### Tabla de resultados requerida (PDF, página 4)", "",
        "Una fila por ejecución: no se promedian percentiles entre repeticiones. Los valores agregan HTTP de la ventana estable, incluidas fallas; el detalle por playlists/segmentos se conserva en comparativa.csv. Threads activos y RPS no equivalen a llegadas simultáneas. Carga sostenida y comparabilidad se revisan por separado.", ""]
    columns = ["phase", "condition", "comparison_group", "users_target", "repetition", "ramp_up_s", "steady_duration_s", "avg_latency_ms", "p95_latency_ms", "throughput_rps", "error_rate_pct", "status"]
    lines += [markdown_table(table[columns]), "", "### Cobertura y repeticiones", "", markdown_table(coverage), "",
        "### Evidencia para README, PDF y PR", "",
        "Este resumen es material de análisis; no acredita por sí solo una entrega completa. Revisar la matriz de trazabilidad en README.md.", "",
        "- Equipo y nombres completos: " + (", ".join(protocol["submission"]["team_members"]) or "pendiente de confirmar por el equipo") + ".",
        "- Diagramas antes/después, configuración y guía: lab05/README.md de la rama del laboratorio; contrastar con compose.yaml real de main.",
        "- Evidencia funcional: lab05/VALIDATION.md. No sustituye el baseline de rendimiento.",
        "- Evidencia experimental: JMX/Groovy/properties, JTL originales, manifiestos, SHA-256, equipo, recursos, tablas y PNG/SVG; conservar el mismo plan en ambos recorridos.",
        "- Discusión: separar cambios observados de hipótesis, declarar recursos adicionales y competencia entre generador y aplicación; incluir al menos dos recomendaciones concretas.",
        "- URL completa del PR abierto hacia main: " + (protocol["submission"].get("open_pr_url") or "pendiente; verificar manualmente que esté abierto") + ".",
        "- PDF final por equipo con guía, miembros, diagrama, tabla, gráficas, análisis y URL del PR: " + (protocol["submission"].get("final_pdf") or "pendiente de preparar y revisar") + "."]
    return "\n".join(lines) + "\n"
