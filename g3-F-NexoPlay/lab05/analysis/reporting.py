"""Gráficas y exportaciones a partir de resultados reales explícitamente cargados."""
from datetime import datetime, timezone
import json
from pathlib import Path
import re

import matplotlib.pyplot as plt
import pandas as pd

from analysis import run_identity, qualify_load


def json_dump(path, data):
    Path(path).write_text(json.dumps(data, ensure_ascii=False, indent=2, allow_nan=False, default=str) + "\n", encoding="utf-8")


def parse_size(text):
    if not isinstance(text, str):
        return None
    match = re.fullmatch(r"\s*([\d.]+)\s*(B|kB|KB|MB|GB|TB|KiB|MiB|GiB|TiB)\s*", text)
    if not match:
        return None
    powers = {"B": 1, "kB": 1000, "KB": 1000, "MB": 1000**2, "GB": 1000**3, "TB": 1000**4,
              "KiB": 1024, "MiB": 1024**2, "GiB": 1024**3, "TiB": 1024**4}
    try:
        return float(match[1]) * powers[match[2]]
    except ValueError:
        return None


def load_resource_samples(base, runs):
    rows, issues = [], []
    base = Path(base).resolve()
    for run in runs:
        run_base = Path(run.evidence.get("analysis_base", base)).resolve()
        relative = run.manifest.get("resource_samples_file")
        if not relative:
            issues.append({"run_id": run.identifier, "severity": "info", "code": "no_resources", "message": "Sin serie temporal de recursos; usar lab05/scripts/collect_metrics.py"})
            continue
        path = (run_base / relative).resolve()
        if not path.is_relative_to(run_base / "data/raw") or not path.is_file():
            issues.append({"run_id": run.identifier, "severity": "warning", "code": "resource_file", "message": f"Falta recurso dentro de data/raw: {relative}"})
            continue
        if not run.valid:
            continue
        with path.open(encoding="utf-8-sig") as stream:
            for line_number, line in enumerate(stream, 1):
                try:
                    record = json.loads(line)
                    if record.get("kind") != "resources":
                        continue  # PostgreSQL/Redis counters are retained in raw JSONL, not treated as CPU.
                    timestamp = pd.Timestamp(record["timestamp"])
                    if timestamp.tzinfo is None:
                        raise ValueError("Timestamp sin offset")
                    timestamp = timestamp.tz_convert("UTC")
                    if not run.evidence["start"] <= timestamp < run.evidence["end"]:
                        continue
                    containers = record["containers"]
                    if not isinstance(containers, list):
                        raise ValueError("Captura Docker incompleta")
                    for container in containers:
                        name = container.get("Name") or container.get("Container") or "no disponible"
                        cpu = pd.to_numeric(str(container.get("CPUPerc", "")).rstrip("%"), errors="coerce")
                        memory = parse_size(str(container.get("MemUsage", "")).split("/", 1)[0].strip())
                        rows.append({**run_identity(run), "container": name, "timestamp_utc": timestamp,
                            "seconds_from_steady_start": (timestamp - run.evidence["start"]).total_seconds(),
                            "cpu_docker_percent": None if pd.isna(cpu) else float(cpu),
                            "memory_mib": memory / 2**20 if memory is not None else None})
                except (ValueError, TypeError, KeyError, AttributeError, OverflowError):
                    issues.append({"run_id": run.identifier, "severity": "warning", "code": "resource_row", "message": f"Registro de recursos inválido en línea {line_number}; no se rellena con cero"})
    return pd.DataFrame(rows), issues


def equipment_evidence(base, runs):
    rows, issues = [], []
    for run in runs:
        run_base = Path(run.evidence.get("analysis_base", base)).resolve()
        metadata = (run_base / "data/metadata").resolve()
        for role, field in (("application", "application_equipment_file"), ("generator", "generator_equipment_file")):
            relative = run.manifest.get(field) or (run.manifest.get("equipment_file") if role == "application" else None)
            if not relative:
                issues.append({"run_id": run.identifier, "severity": "info", "code": "equipment_reference", "message": f"Sin captura de equipo {role} asociada; las declaraciones no se validan retrospectivamente"})
                continue
            path = (run_base / relative).resolve()
            if not path.is_relative_to(metadata) or not path.is_file():
                issues.append({"run_id": run.identifier, "severity": "warning", "code": "equipment_reference", "message": f"Falta captura {role} dentro de data/metadata"})
                continue
            try:
                snapshot = json.loads(path.read_text(encoding="utf-8-sig"))
                components = snapshot.get("docker", {}).get("components", [])
                streaming = [component for component in components if component.get("service") == "streaming-service" and component.get("running")]
                rows.append({"run_id": run.identifier, "role": role, "file": relative,
                    "machine_id_observed": snapshot.get("captured_machine_id", "no disponible"),
                    "captured_at_utc": snapshot.get("captured_at_utc", "no disponible"),
                    "observed_running_replicas": len(streaming) if snapshot.get("docker", {}).get("status") == "detectado" else None,
                    "applied_cpu_limits_cores": json.dumps([component.get("cpu_limit_cores") for component in streaming]),
                    "applied_memory_limits_bytes": json.dumps([component.get("memory_bytes") for component in streaming])})
                if role == "application" and snapshot.get("docker", {}).get("status") == "detectado":
                    if len(streaming) != run.manifest.get("replicas"):
                        run.issue("warning", "declared_vs_applied", "La cantidad de réplicas declarada no coincide con la captura Docker asociada")
                        issues.append(run.issues[-1])
                    for component in streaming:
                        for declared, observed in (("cpu_cores", "cpu_limit_cores"), ("memory_bytes", "memory_bytes")):
                            claim = run.manifest.get("limits_per_replica", {}).get(declared)
                            actual = component.get(observed)
                            if claim == "unlimited":
                                claim = None
                            if claim != actual:
                                run.issue("warning", "declared_vs_applied", f"Límite {declared} declarado distinto del aplicado en {component.get('name')}")
                                issues.append(run.issues[-1])
            except (OSError, ValueError, TypeError, AttributeError):
                issues.append({"run_id": run.identifier, "severity": "warning", "code": "equipment_json", "message": "Captura de equipo inválida; completar o corregir sin inferir recursos"})
    return pd.DataFrame(rows), issues


def save_figure(fig, directory, name):
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    fig.tight_layout()
    files = []
    for extension in ("png", "svg"):
        path = directory / f"{name}.{extension}"
        fig.savefig(path, dpi=160, bbox_inches="tight")
        files.append(str(path))
    return files


def curve_figures(metrics, repetitions, directory, show=True, protocol=None, signals=None):
    from lab_requirements import load_protocol
    slo = (protocol or load_protocol())["slo_200"]
    if metrics.empty or repetitions.empty:
        return []  # No fictional plot, axes or zero curves without real samples.
    files = []
    specs = [("p95", "pooled_requests_p95_ms", "p95 total [ms]"),
             ("media", "pooled_requests_mean_ms", "Tiempo medio total [ms]"),
             ("throughput", "pooled_rps", "Solicitudes/s"),
             ("errores", "pooled_error_pct", "Errores inesperados [%]")]
    titles = {"playlist": "Playlists", "segment": "Segmentos"}
    for group_index, (comparison_group, comparison) in enumerate(repetitions.groupby("comparison_group")):
        conditions = list(comparison.groupby(["phase", "condition"]).groups)
        colors = {key: plt.get_cmap("tab10")(index % 10) for index, key in enumerate(conditions)}
        for figure_name, column, ylabel in specs:
            available = comparison.loc[comparison["request_type"].isin(titles)]
            if available.empty:
                continue
            fig, axes = plt.subplots(1, 2, figsize=(13, 4.8), sharey=True)
            for ax, kind in zip(axes, titles):
                for key, data in comparison.loc[comparison["request_type"].eq(kind)].groupby(["phase", "condition"]):
                    data = data.sort_values("users_target")
                    color = colors[key]
                    label = ("Antes" if key[0] == "before" else "Después") + " | " + str(key[1])
                    ax.plot(data["users_target"], data[column], marker="o" if key[0] == "before" else "x",
                            linestyle="-", label=label, color=color, markerfacecolor="none")
                    if figure_name == "p95":
                        ax.fill_between(data["users_target"], data["p95_run_min_ms"], data["p95_run_max_ms"], color=color, alpha=.12)
                        points = metrics.loc[metrics["comparison_group"].eq(comparison_group) & metrics["phase"].eq(key[0]) & metrics["condition"].eq(key[1]) & metrics["request_type"].eq(kind)]
                        ax.scatter(points["users_target"], points["p95_elapsed_ms"], marker="x", color=color, alpha=.7)
                    if figure_name == "throughput":
                        ax.plot(data["users_target"], data["pooled_successful_rps"], "x--", color=color, label=label + " (exitosas)")
                if figure_name == "p95":
                    ax.axhline(slo[f"{kind}_p95_ms"], color="firebrick", linestyle=":", label="Meta propuesta NexoPlay (200 usuarios)")
                if figure_name == "errores":
                    ax.axhline(slo["error_pct_strictly_less_than"], color="firebrick", linestyle=":", label="Límite de errores propuesto (200 usuarios)")
                if figure_name in {"p95", "throughput"} and signals is not None and not signals.empty:
                    selected = signals.loc[signals["comparison_group"].eq(comparison_group) & signals["request_type"].eq(kind) & signals["observed_signal"]]
                    for _, signal in selected.iterrows():
                        ax.axvspan(signal["lower_users"], signal["upper_users"], color=colors.get((signal["phase"], signal["condition"]), "gray"), alpha=.07,
                                   label=f"Señal de codo {signal['phase']}/{signal['condition']}: {signal['lower_users']}–{signal['upper_users']}")
                ax.set(title=titles[kind], xlabel="Usuarios objetivo", ylabel=ylabel)
                ax.grid(alpha=.25)
                if ax.lines:
                    ax.legend(fontsize=8)
            # Shared limits must be computed AFTER both panels and references;
            # setting them in the first panel would hide larger segment values.
            observed_max = float(available[column].max())
            reference_max = max(slo["playlist_p95_ms"], slo["segment_p95_ms"]) if figure_name == "p95" else slo["error_pct_strictly_less_than"] if figure_name == "errores" else 0
            upper = max(observed_max, reference_max, .01) * 1.08
            loads = sorted(available["users_target"].unique())
            margin = max(1, (loads[-1] - loads[0]) * .05, loads[-1] * .02 if len(loads) == 1 else 1)
            for ax in axes:
                ax.set_ylim(0, upper)
                ax.set_xlim(max(0, loads[0] - margin), loads[-1] + margin)
                ax.set_xticks(loads)
            note = "p95 combinado; cruces y banda = p95/rango de ejecuciones, no intervalo de confianza" if figure_name == "p95" else "Solo cargas observadas; sin extrapolación"
            fig.suptitle(f"{comparison_group} · {note}", fontsize=10)
            files += save_figure(fig, directory, f"curva_{group_index}_{figure_name}")
            if show:
                plt.show()
            plt.close(fig)
    return files


def temporal_figures(temporal, resources, directory, show=True, protocol=None):
    from lab_requirements import load_protocol
    slo = (protocol or load_protocol())["slo_200"]
    files = []
    if not temporal.empty:
        relevant = temporal.loc[temporal["request_type"].isin(["playlist", "segment"])]
        if not relevant.empty:
            fig, axes = plt.subplots(3, 2, figsize=(14, 12), sharex=True, sharey="row")
            for column_index, kind in enumerate(("playlist", "segment")):
                for run_id, data in relevant.loc[relevant["request_type"].eq(kind)].groupby("run_id"):
                    data = data.sort_values("seconds_from_steady_start")
                    for row, (metric, ylabel) in enumerate((("rps", "Solicitudes/s"), ("mean_elapsed_ms", "Media total [ms]"), ("p95_elapsed_ms", "p95 total [ms]"))):
                        axes[row, column_index].plot(data["seconds_from_steady_start"], data[metric], label=run_id)
                        axes[row, column_index].set(ylabel=ylabel, xlabel="Segundos desde inicio estable")
                        axes[row, column_index].grid(alpha=.25)
                axes[0, column_index].set_title("Playlists" if kind == "playlist" else "Segmentos")
                axes[2, column_index].axhline(slo[f"{kind}_p95_ms"], color="firebrick", linestyle=":")
            for row, metric in enumerate(("rps", "mean_elapsed_ms", "p95_elapsed_ms")):
                maximum = float(relevant[metric].max())
                reference = max(slo["playlist_p95_ms"], slo["segment_p95_ms"]) if metric == "p95_elapsed_ms" else 0
                for ax in axes[row]:
                    ax.set_ylim(0, max(maximum, reference, .01) * 1.08)
                    ax.set_xlim(0, float((relevant["seconds_from_steady_start"] + relevant["bin_width_s"]).max()))
            axes[0, 0].legend(fontsize=7)
            fig.suptitle("200 usuarios: evolución por ejecución; huecos sin muestras permanecen vacíos")
            files += save_figure(fig, directory, "evolucion_200")
            if show:
                plt.show()
            plt.close(fig)
    if not resources.empty and resources[["cpu_docker_percent", "memory_mib"]].notna().any().any():
        fig, axes = plt.subplots(2, 1, figsize=(13, 8), sharex=True)
        for (run_id, container), data in resources.groupby(["run_id", "container"]):
            data = data.sort_values("seconds_from_steady_start")
            for ax, column, ylabel in zip(axes, ("cpu_docker_percent", "memory_mib"), ("CPU Docker [%; 100 % ≈ 1 vCPU]", "Memoria Docker [MiB]")):
                ax.plot(data["seconds_from_steady_start"], data[column], label=f"{run_id} / {container}")
                ax.set(ylabel=ylabel, xlabel="Segundos desde inicio estable")
                ax.grid(alpha=.25)
        for ax, column in zip(axes, ("cpu_docker_percent", "memory_mib")):
            valid = resources[column].dropna()
            maximum = float(valid.max()) if not valid.empty else 0
            ax.set_ylim(0, max(maximum, .01) * 1.08)
        axes[0].legend(fontsize=6, loc="upper left", bbox_to_anchor=(1.01, 1))
        fig.suptitle("Recursos observados: por contenedor; memoria Docker no equivale a RSS de Node")
        files += save_figure(fig, directory, "recursos")
        if show:
            plt.show()
        plt.close(fig)
    return files


def pair_deltas(metrics, pairs):
    if metrics.empty or pairs.empty:
        return pd.DataFrame()
    rows = []
    for _, pair in pairs.loc[pairs["status"].eq("comparable")].iterrows():
        before = metrics.loc[metrics["run_id"].eq(pair["before_run"])].set_index("request_type")
        after = metrics.loc[metrics["run_id"].eq(pair["after_run"])].set_index("request_type")
        for kind in before.index.intersection(after.index):
            left, right = before.loc[kind], after.loc[kind]
            rows.append({"before_run": pair["before_run"], "after_run": pair["after_run"], "request_type": kind,
                "p95_before_ms": left["p95_elapsed_ms"], "p95_after_ms": right["p95_elapsed_ms"],
                "p95_change_pct": (right["p95_elapsed_ms"] / left["p95_elapsed_ms"] - 1) * 100 if left["p95_elapsed_ms"] > 0 else None,
                "throughput_before_rps": left["total_rps"], "throughput_after_rps": right["total_rps"],
                "error_before_pct": left["unexpected_error_pct"], "error_after_pct": right["unexpected_error_pct"],
                "interpretation": "Diferencia observada; no aísla recursos adicionales de la replicación"})
    return pd.DataFrame(rows)


def summary_markdown(runs, metrics, pairs, goals, repetitions, signals, resources, issues, manual_elbow):
    lines = ["# Análisis de Streaming — laboratorio 5", "", f"Exportado UTC: {datetime.now(timezone.utc).isoformat()}", "",
        "Las métricas usan elapsed (descarga completa) e incluyen solicitudes fallidas. Throughput = inicios dentro de la ventana / duración declarada; los cuerpos de solicitudes que terminan después se conservan completos.", ""]
    if metrics.empty:
        lines += ["**No hay mediciones reales válidas para comparar.** No se generaron curvas ni resultados sustitutos.", "",
            "Se necesitan JTL CSV de before/after en data/raw de sus respectivos checkouts y sus manifiestos completos en data/metadata/runs.json. Los smokes funcionales no acreditan rendimiento.",
            "Sin mediciones de varios niveles no se puede acotar el codo ni afirmar una mejora observada del balanceador."]
        lines += ["", "## Recomendaciones para completar la evidencia", "",
            "1. Recopilar baseline en main y after en la rama del laboratorio con el mismo JMX, video y condiciones; registrar 1/50/200/500 usuarios o justificar explícitamente las omisiones.",
            "2. Separar el generador del despliegue cuando sea posible, capturar límites/recursos por prueba y completar tres repeticiones antes de interpretar variabilidad o atribuir mejoras."]
    else:
        lines += [f"Se analizaron {metrics['run_id'].nunique()} ejecuciones y {len(runs)} manifiestos.", "",
            "## Comparabilidad", ""]
        if pairs.empty:
            lines.append("No hay pares before/after verificables.")
        else:
            for _, row in pairs.iterrows():
                lines.append(f"- {row.get('before_run')} → {row.get('after_run')}: **{row['status']}**. Diferencias: {row.get('differences') or 'ninguna detectada'}. Metadatos pendientes: {row.get('missing_metadata') or 'ninguno'}.")
        if pairs.empty or not pairs["status"].eq("comparable").any():
            lines += ["", "**No se puede afirmar una mejora observada del patrón:** faltan pares before/after comparables. Las curvas disponibles describen el comportamiento bajo carga de cada condición."]
        lines += ["", "## Metas para 200 usuarios", ""]
        if goals.empty:
            lines.append("No evaluables: no hay ejecuciones registradas de 200 usuarios.")
        else:
            for _, row in goals.iterrows():
                lines.append(f"- {row['run_id']}: **{row['status']}**. {row['reason'] or 'Metas comprobadas con la evidencia de carga declarada.'}")
        lines += ["", "## Variabilidad y codo", "",
            "El p95 combinado se calculó sobre las solicitudes; la mediana, mínimo y máximo de p95 de ejecuciones se presentan aparte. No se promedian percentiles."]
        if signals.empty:
            lines.append("No hay suficientes cargas distintas para localizar un intervalo de cambio.")
        else:
            found = signals.loc[signals["observed_signal"]]
            if found.empty:
                lines.append("Las cargas observadas no muestran las señales heurísticas configuradas. No se fuerza un punto de saturación.")
            for _, row in found.iterrows():
                lines.append(f"- Señal observada en {row['phase']}/{row['condition']}/{row['request_type']}, entre {row['lower_users']} y {row['upper_users']} usuarios. Es un intervalo a investigar, no una causa demostrada.")
        lines += ["", "## Recomendaciones basadas en evidencia", ""]
        recs = []
        unpaired = int(pairs["status"].ne("comparable").sum()) if not pairs.empty else 1
        if unpaired:
            recs.append(f"Completar o corregir los {unpaired} registros de emparejamiento pendientes antes de atribuir un cambio al balanceador.")
        short_repetitions = int(repetitions["repetitions"].lt(3).sum()) if not repetitions.empty else 0
        if short_repetitions:
            recs.append(f"Completar tres repeticiones comparables: {short_repetitions} condiciones/tipos de solicitud aún tienen menos de tres.")
        if not goals.empty and goals["status"].ne("cumple").any():
            recs.append("Revisar las ejecuciones de 200 usuarios no acreditadas y repetir solo después de resolver las causas documentadas; una latencia baja con carga no sostenida no demuestra capacidad.")
        if resources.empty:
            recs.append("Recopilar la serie temporal de recursos: no hay muestras para contrastar las hipótesis de PostgreSQL, Redis, MinIO o red.")
        if len(recs) < 2:
            maximum = int(metrics["users_target"].max())
            recs.append(f"Conservar como referencia el mayor nivel realmente observado ({maximum} usuarios); cualquier exploración superior debe repetir el mismo video, ritmo y condiciones.")
            recs.append("Separar LB+1 de LB+2 en la siguiente comparación: las réplicas cambian el presupuesto agregado y los contrastes actuales no aíslan por sí solos ese efecto.")
        lines += [f"{index}. {item}" for index, item in enumerate(recs, 1)]
    lines += ["", "## Límites", "",
        "- La selección por inicio conserva solicitudes que cruzan el final; las iniciadas antes se excluyen y cuentan en el diagnóstico de fronteras.",
        "- Bytes/s de la cohorte no equivalen al caudal físico instantáneo de la NIC. No se infiere velocidad de red del hardware.",
        "- Generador y aplicación en el mismo equipo compiten por CPU, RAM y red; comprobar los IDs y la captura de equipo.",
        "- Sin series de recursos no se atribuye un cuello de botella a un componente. Correlación temporal tampoco prueba causalidad.",
        "- /health acredita vida HTTP; el balanceador y dependencias compartidas siguen teniendo límites.",
        "- Los datos ausentes permanecen no disponibles. Los grupos de caché/configuración se mantienen separados."]
    if manual_elbow:
        lines += ["", "## Anotación manual (hipótesis del operador)", "", json.dumps(manual_elbow, ensure_ascii=False)]
    if issues:
        lines += ["", "## Validaciones y datos pendientes", ""]
        lines += [f"- [{item['severity']}] {item.get('run_id') or 'global'}: {item['message']}" for item in issues]
    return "\n".join(lines) + "\n"


def export_results(directory, runs, tables, equipment, architecture, issues, manual_elbow=None, protocol=None, context=None):
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    for name, frame in tables.items():
        exported = frame if len(frame.columns) else pd.DataFrame(columns=["run_id", "phase", "users_target"])
        exported.to_csv(directory / f"{name}.csv", index=False, encoding="utf-8")
    json_dump(directory / "manifiestos.json", {"schema_version": "1.0", "runs": [run.manifest for run in runs]})
    json_dump(directory / "equipo.json", equipment)
    json_dump(directory / "arquitectura_declarada.json", architecture)
    json_dump(directory / "validaciones.json", issues)
    json_dump(directory / "anotacion_codo.json", manual_elbow or {"interval": None, "justification": "Sin anotación; no se fuerza saturación"})
    evidence = [{**run_identity(run), "valid": run.valid,
        **{key: value for key, value in run.evidence.items() if key not in {"start", "end"}}} for run in runs]
    json_dump(directory / "integridad_y_ventanas.json", evidence)
    report = summary_markdown(runs, tables["comparativa"], tables["pares"], tables["metas_200"],
        tables["repeticiones"], tables["senales_codo"], tables["recursos"], issues, manual_elbow)
    if protocol is not None:
        from lab_requirements import pdf_report
        json_dump(directory / "protocolo_y_escenario.json", protocol)
        json_dump(directory / "contexto_rama.json", context or {})
        report += "\n" + pdf_report(protocol, tables["tabla_pdf"], tables["cobertura_pdf"], context or {})
    (directory / "resumen.md").write_text(report, encoding="utf-8")
    return report
