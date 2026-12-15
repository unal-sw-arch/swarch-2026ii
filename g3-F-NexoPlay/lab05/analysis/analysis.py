"""Análisis de JTL reales. Nunca ejecuta carga ni modifica los archivos originales."""
from dataclasses import dataclass, field
import hashlib
import importlib.util
import json
import math
from pathlib import Path
import re

import pandas as pd

DEFAULT_LABELS = {"playlist_master": "playlist", "playlist_720p": "playlist", "segment": "segment",
                  "catalog": "catalog", "preflight": "setup"}
REQUIRED_COLUMNS = {"timeStamp", "elapsed", "label", "responseCode", "success", "bytes"}
REFERENCE_LOADS = {1, 50, 200, 500}
SOURCE = Path(__file__).resolve().parents[2] / "lab05/scripts/analyze_jtl.py"
existing = None
if SOURCE.is_file():
    spec = importlib.util.spec_from_file_location("existing_lab05_analyzer", SOURCE)
    existing = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(existing)


def p95(values):
    """Mismo nearest-rank que el analizador CLI existente; no se promedian percentiles."""
    values = [float(value) for value in values if not pd.isna(value)]
    if existing is not None:
        return existing.p95(values)
    # Alternativa para copias sin el helper CLI: misma definición nearest-rank.
    values.sort()
    return values[math.ceil(.95 * len(values)) - 1] if values else None


def utc(value):
    if value is None:
        raise ValueError("Fecha no disponible")
    result = pd.Timestamp(value)
    if pd.isna(result) or result.tzinfo is None:
        raise ValueError("Se requiere fecha ISO-8601 con Z u offset explícito")
    return result.tz_convert("UTC")


def digest(path):
    checksum = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def known(value):
    return value is not None and value != "" and value != "no disponible"


def number(value, positive=False):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and (value > 0 if positive else value >= 0)


def nested(data, path):
    for key in path.split("."):
        if not isinstance(data, dict):
            return None
        data = data.get(key)
    return data


@dataclass
class Run:
    manifest: dict
    samples: pd.DataFrame = field(default_factory=pd.DataFrame)
    steady: pd.DataFrame = field(default_factory=pd.DataFrame)
    issues: list = field(default_factory=list)
    evidence: dict = field(default_factory=dict)

    @property
    def identifier(self):
        value = self.manifest.get("run_id")
        return value if isinstance(value, str) and value else "sin identificador"

    @property
    def valid(self):
        return not any(issue["severity"] == "error" for issue in self.issues)

    def issue(self, severity, code, message):
        self.issues.append({"run_id": self.identifier, "severity": severity, "code": code, "message": message})


def validate_manifest(run):
    m = run.manifest
    for key in ("run_id", "condition", "comparison_group", "commit", "jtl_file"):
        if not isinstance(m.get(key), str) or not m[key].strip():
            run.issue("error", "manifest_field", f"Falta {key}")
    if not isinstance(m.get("phase"), str) or m["phase"] not in {"before", "after"}:
        run.issue("error", "manifest_phase", "phase debe ser before o after")
    if isinstance(m.get("commit"), str) and not re.fullmatch(r"[0-9a-fA-F]{7,40}", m["commit"]):
        run.issue("error", "manifest_commit", "commit debe identificar una revisión Git real")
    for key in ("video", "limits_per_replica", "load_balancer", "expected_response_codes"):
        if m.get(key) is not None and not isinstance(m[key], dict):
            run.issue("error", "manifest_type", f"{key} debe ser un objeto")
    for key in ("repetition", "users_target", "replicas"):
        if not isinstance(m.get(key), int) or isinstance(m.get(key), bool) or m[key] < 1:
            run.issue("error", "manifest_field", f"{key} debe ser un entero positivo")
    for key in ("ramp_up_s", "steady_duration_s"):
        if not number(m.get(key), positive=key == "steady_duration_s"):
            run.issue("error", "manifest_field", f"{key} inválido")
    minimum_samples = m.get("minimum_slo_samples", 20)
    if not isinstance(minimum_samples, int) or isinstance(minimum_samples, bool) or minimum_samples < 1:
        run.issue("error", "minimum_samples", "minimum_slo_samples debe ser un entero positivo")
    if isinstance(m.get("users_target"), int) and m["users_target"] not in REFERENCE_LOADS and not m.get("load_justification"):
        run.issue("error", "load_justification", "Una carga distinta de 1/50/200/500 necesita justificación")
    try:
        start, end = utc(m.get("steady_start_utc")), utc(m.get("steady_end_utc"))
        duration = (end - start).total_seconds()
        if duration <= 0 or not number(m.get("steady_duration_s"), True) or abs(duration - m["steady_duration_s"]) > .001:
            raise ValueError("Duración de ventana inconsistente")
        run.evidence.update(start=start, end=end, window_s=duration)
    except (TypeError, ValueError, OverflowError) as error:
        run.issue("error", "window", str(error))
    if m.get("phase") == "before" and m.get("replicas") != 1:
        run.issue("warning", "topology", "El baseline del repositorio tiene una réplica sin proxy; revisar manifiesto")
    if m.get("phase") == "after" and nested(m, "load_balancer.enabled") is not True:
        run.issue("warning", "topology", "No está confirmado el balanceador en la condición after")
    if m.get("users_target") == 200 and (m.get("ramp_up_s"), m.get("steady_duration_s")) != (60, 300):
        run.issue("warning", "protocol", "El protocolo propuesto para 200 usuarios es ramp 60 s + estable 300 s; documentar desviación")
    for key in ("video.id", "video.duration_s", "video.mean_media_bitrate_mbps", "cache_condition",
                "limits_per_replica.cpu_cores", "limits_per_replica.memory_bytes", "plan_sha256", "streaming_image_id",
                "application_machine_id", "generator_machine_id", "generator_configuration", "dependencies_configuration"):
        if not known(nested(m, key)):
            run.issue("warning", "metadata_missing", f"No disponible: {key}; limita la comparación")
    for key in ("capture_start_utc", "capture_end_utc"):
        if m.get(key) is not None:
            try:
                utc(m[key])
            except (TypeError, ValueError):
                run.issue("error", "capture_window", f"Fecha inválida: {key}")


def load_run(base, manifest, label_mapping=None):
    base = Path(base).resolve()
    run = Run(manifest)
    run.evidence["analysis_base"] = str(base)
    validate_manifest(run)
    if not run.valid:
        return run
    raw_root = (base / "data/raw").resolve()
    source = (base / manifest["jtl_file"]).resolve()
    if not source.is_relative_to(raw_root):
        run.issue("error", "jtl_location", "El JTL debe estar dentro de data/raw; no se leerán rutas arbitrarias")
        return run
    if not source.is_file():
        run.issue("error", "missing_file", f"Falta {manifest['jtl_file']}")
        return run
    run.evidence["sha256"] = digest(source)
    if manifest.get("source_jtl_sha256") and manifest["source_jtl_sha256"] != run.evidence["sha256"]:
        run.issue("error", "source_checksum", "El SHA-256 no coincide con el registrado al importar")
        return run
    try:
        frame = pd.read_csv(source, dtype="string", keep_default_na=False, encoding="utf-8-sig", on_bad_lines="error")
    except (OSError, ValueError, pd.errors.ParserError, pd.errors.EmptyDataError) as error:
        run.issue("error", "csv", f"No se pudo leer el CSV: {type(error).__name__}")
        return run
    missing = REQUIRED_COLUMNS - set(frame.columns)
    if missing:
        run.issue("error", "columns", f"Columnas necesarias ausentes: {', '.join(sorted(missing))}")
        return run
    frame["_line"] = range(2, len(frame) + 2)
    for key in ("elapsed", "bytes"):
        values = pd.to_numeric(frame[key], errors="coerce")
        bad = values.isna() | ~values.map(lambda item: math.isfinite(float(item)) if not pd.isna(item) else False) | (values < 0)
        if key == "bytes":
            bad |= values % 1 != 0
        if bad.any():
            run.issue("error", "numeric_values", f"{key}: {int(bad.sum())} valores inválidos; líneas {frame.loc[bad, '_line'].head(5).tolist()}")
        frame[key] = values
    timestamp_format = manifest.get("timestamp_format", "epoch_ms")
    if timestamp_format == "epoch_ms":
        values = pd.to_numeric(frame["timeStamp"], errors="coerce")
        bad = values.isna() | (values < 0) | (values % 1 != 0)
        frame["_start"] = pd.to_datetime(values, unit="ms", utc=True, errors="coerce")
    elif timestamp_format == "iso8601":
        bad = ~frame["timeStamp"].str.contains(r"(?:Z|[+-]\d{2}:\d{2})$", regex=True, case=False)
        frame["_start"] = pd.to_datetime(frame["timeStamp"], format="mixed", utc=True, errors="coerce")
    else:
        run.issue("error", "timestamp_format", "timestamp_format debe ser epoch_ms o iso8601")
        return run
    bad |= frame["_start"].isna()
    if bad.any():
        run.issue("error", "timestamp", f"timeStamp: {int(bad.sum())} valores inválidos o sin zona horaria")
    boolean = frame["success"].str.strip().str.lower()
    if (~boolean.isin(["true", "false"])).any():
        run.issue("error", "success", "success debe contener true o false, sin valores omitidos")
    frame["_success_flag"] = boolean.eq("true")
    for key in ("label", "responseCode"):
        frame[key] = frame[key].str.strip()
        if frame[key].eq("").any():
            run.issue("error", "empty_values", f"{key} contiene valores vacíos")
    for key in ("grpThreads", "allThreads", "Latency", "Connect", "body_bytes", "segment_duration_s"):
        if key not in frame:
            continue
        supplied = ~frame[key].str.strip().str.lower().isin(["", "null", "nan", "no disponible"])
        values = pd.to_numeric(frame[key].where(supplied), errors="coerce")
        bad = supplied & (values.isna() | values.lt(0) | ~values.map(lambda x: math.isfinite(float(x)) if not pd.isna(x) else False))
        if key in {"grpThreads", "allThreads", "body_bytes"}:
            bad |= supplied & values.mod(1).ne(0)
        if bad.any():
            run.issue("error", "optional_numeric", f"{key}: {int(bad.sum())} valores suministrados inválidos")
        frame[key] = values
    if not run.valid:
        return run  # Do not silently remove invalid rows or calculate a flattering subset.
    frame["_end"] = frame["_start"] + pd.to_timedelta(frame["elapsed"], unit="ms", errors="coerce")
    if frame["_end"].isna().any():
        run.issue("error", "elapsed_range", "elapsed excede el rango de duración representable")
        return run
    mapping = label_mapping if label_mapping is not None else DEFAULT_LABELS
    frame["request_type"] = frame["label"].map(mapping).fillna("unmapped")
    numeric_codes = frame["responseCode"].str.fullmatch(r"\d{3}")
    response_text = frame["responseCode"] + " " + (frame["responseMessage"] if "responseMessage" in frame else "")
    frame["_timeout"] = response_text.str.contains(r"timeout|timed\s*out", case=False, regex=True)
    allowed = manifest.get("expected_response_codes") or {}
    frame["_expected_code"] = [str(code) in {str(item) for item in allowed.get(kind, ["200"])}
                              for code, kind in zip(frame["responseCode"], frame["request_type"])]
    frame["_error"] = ~frame["_success_flag"] | ~frame["_expected_code"]
    frame["_http_error"] = numeric_codes & ~frame["_expected_code"]
    frame["_transport_error"] = ~numeric_codes
    frame["_successful"] = ~frame["_error"]
    start, end = run.evidence["start"], run.evidence["end"]
    in_window = frame["_start"].ge(start) & frame["_start"].lt(end)
    steady = frame.loc[in_window & frame["request_type"].ne("setup")].copy()
    unknown = steady.loc[steady["request_type"].eq("unmapped"), "label"].unique().tolist()
    if unknown:
        run.issue("warning", "unmapped", f"Etiquetas sin clasificar, conservadas como unmapped: {unknown}")
    if frame.duplicated(subset=["timeStamp", "elapsed", "label", "responseCode", "bytes"]).any():
        run.issue("warning", "duplicate_rows", "Hay filas coincidentes; se conservan. Revisar exportación, no se deduplican automáticamente")
    if "measurement" in steady and steady["measurement"].ne("performance").any():
        run.issue("warning", "functional", "El JTL no identifica todas las muestras como performance")
    if "video_id" in steady and known(nested(manifest, "video.id")) and steady["video_id"].ne(manifest["video"]["id"]).any():
        run.issue("error", "video_id", "El UUID declarado no coincide con el JTL")
    if "run_id" in steady and steady["run_id"].ne(manifest["run_id"]).any():
        run.issue("error", "run_id", "El identificador del manifiesto no coincide con el JTL")
    if "phase" in steady and steady["phase"].ne("steady").any():
        run.issue("warning", "phase_tag", "Ventana manual y etiquetas phase del JTL no coinciden; revisar reloj/epoch")
    run.evidence.update(raw_rows=len(frame), steady_rows=len(steady),
        crosses_left=int((frame["_start"].lt(start) & frame["_end"].gt(start)).sum()),
        crosses_right=int((in_window & frame["_end"].gt(end)).sum()),
        rows_outside=int((~in_window).sum()), unknown_labels=unknown,
        expected_playlist_labels=[label for label, kind in mapping.items() if kind == "playlist"])
    run.samples, run.steady = frame, steady
    if steady.empty:
        run.issue("warning", "empty_window", "No hay solicitudes HTTP en la ventana estable; no se calcularán ceros sustitutos")
    return run


def load_runs(base, label_mapping=None):
    base = Path(base)
    path = base / "data/metadata/runs.json"
    if not path.is_file():
        return [], [{"run_id": None, "severity": "info", "code": "no_manifest",
            "message": "Falta data/metadata/runs.json. Copiar runs.template.json, agregar manifiestos reales y sus JTL en data/raw."}]
    try:
        document = json.loads(path.read_text(encoding="utf-8-sig"))
        manifests = document["runs"]
        if not isinstance(manifests, list) or any(not isinstance(item, dict) for item in manifests):
            raise ValueError("runs debe ser una lista de objetos")
    except (OSError, ValueError, KeyError, TypeError):
        return [], [{"run_id": None, "severity": "error", "code": "manifest_json", "message": "runs.json no tiene el formato esperado"}]
    runs = [load_run(base, m, label_mapping) for m in manifests]
    seen_ids, seen_hashes, seen_repetitions = {}, {}, {}
    for run in runs:
        for value, seen, code in ((run.identifier, seen_ids, "duplicate_id"), (run.evidence.get("sha256"), seen_hashes, "duplicate_jtl")):
            if value is None:
                continue
            if value in seen:
                message = "Dos manifiestos reutilizan el mismo identificador/JTL; no son ejecuciones independientes"
                run.issue("error", code, message)
                seen[value].issue("error", code, message)
            else:
                seen[value] = run
        if run.valid:
            identity = tuple(run.manifest.get(key) for key in ("phase", "condition", "comparison_group", "users_target", "repetition"))
            if identity in seen_repetitions:
                message = "La misma fase/condición/carga/grupo repite número de repetición; corregir antes de combinar"
                run.issue("error", "duplicate_repetition", message)
                seen_repetitions[identity].issue("error", "duplicate_repetition", message)
            else:
                seen_repetitions[identity] = run
    issues = [issue for run in runs for issue in run.issues]
    if not manifests:
        issues.append({"run_id": None, "severity": "info", "code": "no_data", "message": "No hay ejecuciones registradas; se necesitan mediciones before y after reales"})
    return runs, issues


def run_identity(run):
    m = run.manifest
    identity = {key: m.get(key) for key in ("run_id", "phase", "condition", "comparison_group", "repetition", "users_target", "commit", "replicas", "measurement_type")}
    identity["analysis_scope"] = "performance" if m.get("measurement_type") == "performance" and not (
        "measurement" in run.steady and run.steady["measurement"].ne("performance").any()) else "functional_or_unverified"
    return identity


def request_metrics(frame, window_s):
    count = len(frame)
    return {"requests": count, "observation_window_s": window_s, "mean_elapsed_ms": float(frame["elapsed"].mean()), "p95_elapsed_ms": p95(frame["elapsed"]),
        "statistics_population": "todas las solicitudes, incluidas fallidas", "successful_requests": int(frame["_successful"].sum()),
        "total_rps": count / window_s, "successful_rps": int(frame["_successful"].sum()) / window_s,
        "unexpected_errors": int(frame["_error"].sum()), "unexpected_error_pct": float(frame["_error"].mean() * 100),
        "unexpected_http_pct": float(frame["_http_error"].mean() * 100), "timeout_pct": float(frame["_timeout"].mean() * 100),
        "transport_error_pct": float(frame["_transport_error"].mean() * 100),
        "jmeter_bytes_total": int(frame["bytes"].sum()), "jmeter_mib_per_s": float(frame["bytes"].sum() / window_s / 2**20),
        "body_bytes_total": int(frame["body_bytes"].sum()) if "body_bytes" in frame and frame["body_bytes"].notna().all() else None,
        "body_mib_per_s": float(frame["body_bytes"].sum() / window_s / 2**20) if "body_bytes" in frame and frame["body_bytes"].notna().all() else None,
        "mean_latency_ttfb_ms": float(frame["Latency"].mean()) if "Latency" in frame and frame["Latency"].notna().any() else None}


def metric_tables(runs):
    rows, labels, samples = [], [], []
    for run in runs:
        if not run.valid or run.steady.empty:
            continue
        identity = run_identity(run)
        for kind, group in run.steady.groupby("request_type", sort=True):
            rows.append({**identity, "request_type": kind, **request_metrics(group, run.evidence["window_s"])})
        rows.append({**identity, "request_type": "all_http", **request_metrics(run.steady, run.evidence["window_s"])})
        for label, group in run.steady.groupby("label", sort=True):
            labels.append({**identity, "label": label, "request_type": group["request_type"].iloc[0], **request_metrics(group, run.evidence["window_s"])})
        samples.append(run.steady.assign(**identity))
    return pd.DataFrame(rows), pd.DataFrame(labels), pd.concat(samples, ignore_index=True) if samples else pd.DataFrame()


def qualify_load(run):
    m, reasons = run.manifest, []
    evidence = {"run_id": run.identifier, "sustained_load": False}
    if not run.valid or run.steady.empty:
        return {**evidence, "reasons": "Datos/manifiesto inválidos o ventana sin muestras"}
    segment = run.steady.loc[run.steady["request_type"].eq("segment")]
    if segment.empty:
        return {**evidence, "reasons": "No hay segmentos clasificados en la ventana"}
    duration = run.evidence["window_s"]
    start, end = run.evidence["start"], run.evidence["end"]
    coverage = max(0, min(duration, (min(end, segment["_end"].max()) - max(start, segment["_start"].min())).total_seconds()))
    if coverage < .95 * duration:
        reasons.append("Cobertura observada inferior al 95 % de la ventana")
    if m.get("log_complete") is not True:
        reasons.append("No está confirmada la integridad del log")
    try:
        if utc(m.get("capture_start_utc")) > start or utc(m.get("capture_end_utc")) < end:
            reasons.append("La captura no cubre la ventana estable completa")
    except (TypeError, ValueError):
        reasons.append("Faltan fechas verificadas de inicio/fin de captura")
    interval = m.get("segment_interval_s")
    if "segment_duration_s" in segment and segment["segment_duration_s"].notna().all() and segment["segment_duration_s"].gt(0).all():
        interval = float(segment["segment_duration_s"].mean())
    expected = m["users_target"] / interval if number(interval, True) else None
    achieved = len(segment) / duration
    if expected is None or achieved < .9 * expected:
        reasons.append("No se acredita al menos el 90 % del ritmo de segmentos previsto")
    bin_width = max(10, 2 * interval) if number(interval, True) else 10
    bin_ids = ((segment["_start"] - start).dt.total_seconds() // bin_width).astype(int)
    bin_counts = bin_ids.value_counts()
    bins = math.ceil(duration / bin_width)
    supported_bins = 0
    if expected is not None:
        for index in range(bins):
            observed = bin_counts.get(index)
            width = min(bin_width, duration - index * bin_width)
            if observed is not None and observed >= .8 * expected * width:
                supported_bins += 1
    supported_fraction = supported_bins / bins
    if supported_fraction < .9:
        reasons.append("Menos del 90 % de intervalos sostiene al menos el 80 % del ritmo previsto; posible carga concentrada o log incompleto")
    column = m.get("threads_column", "grpThreads")
    interior = segment.loc[segment["_start"].ge(start + pd.Timedelta(seconds=5)) & segment["_start"].lt(end - pd.Timedelta(seconds=5))]
    minimum = None
    if column not in segment or interior.empty or interior[column].isna().any():
        reasons.append("Falta evidencia suficiente de hilos activos durante la fase estable")
    else:
        minimum = float(interior[column].min())
        if minimum < m["users_target"]:
            reasons.append("La concurrencia observada no sostuvo todos los usuarios objetivo")
        if column == "allThreads" and not m.get("threads_column_justification"):
            reasons.append("allThreads incluye otros grupos; justificar su uso como concurrencia de reproducción")
    video = m.get("video") or {}
    if video.get("resolution_height") != 720 or not number(video.get("duration_s"), True) or video["duration_s"] < max(600, m["ramp_up_s"] + duration + 4):
        reasons.append("No está acreditado un video 720p de duración suficiente (mínimo diez minutos)")
    if m.get("measurement_type") != "performance" or ("measurement" in run.steady and run.steady["measurement"].ne("performance").any()):
        reasons.append("Ejecución funcional o tipo de medición no confirmado")
    if run.evidence.get("unknown_labels"):
        reasons.append("Hay etiquetas sin clasificar; corregir el mapeo")
    if any(row["code"] == "phase_tag" for row in run.issues):
        reasons.append("Ventana estable y tags JTL inconsistentes")
    if any(row["code"] == "declared_vs_applied" for row in run.issues):
        reasons.append("La captura de límites/réplicas no coincide con el manifiesto")
    return {**evidence, "sustained_load": not reasons, "reasons": "; ".join(reasons),
        "coverage_s": coverage, "expected_segment_rps": expected, "observed_segment_rps": achieved,
        "temporal_load_supported_fraction": supported_fraction,
        "minimum_observed_threads": minimum, "crosses_left": run.evidence["crosses_left"], "crosses_right": run.evidence["crosses_right"]}


def goals_200(runs, protocol=None):
    from lab_requirements import load_protocol
    slo = (protocol or load_protocol())["slo_200"]
    rows = []
    for run in runs:
        if run.manifest.get("users_target") != 200:
            continue
        qualification = qualify_load(run)
        if not run.valid:
            rows.append({**run_identity(run), **qualification, "status": "no evaluable",
                         "reason": qualification["reasons"], "playlist_p95_ms": None,
                         "segment_p95_ms": None, "error_pct": None})
            continue
        required_labels = run.evidence.get("expected_playlist_labels", [])
        by_label = {label: p95(group["elapsed"]) for label, group in run.steady.groupby("label")} if not run.steady.empty else {}
        playlists = run.steady.loc[run.steady["request_type"].eq("playlist")] if not run.steady.empty else pd.DataFrame()
        segments_frame = run.steady.loc[run.steady["request_type"].eq("segment")] if not run.steady.empty else pd.DataFrame()
        minimum_samples = run.manifest.get("minimum_slo_samples", 20)
        label_counts = run.steady["label"].value_counts() if not run.steady.empty else pd.Series(dtype=int)
        enough_playlists = bool(required_labels) and all(label_counts.get(label, 0) >= minimum_samples for label in required_labels)
        evaluable = qualification["sustained_load"] and enough_playlists and len(segments_frame) >= minimum_samples
        error_pct = float(run.steady["_error"].mean() * 100) if not run.steady.empty else None
        playlist_p95 = p95(playlists["elapsed"]) if not playlists.empty else None
        segment_p95 = p95(segments_frame["elapsed"]) if not segments_frame.empty else None
        passed = evaluable and all(by_label[label] <= slo["playlist_p95_ms"] for label in required_labels) and segment_p95 <= slo["segment_p95_ms"] and error_pct < slo["error_pct_strictly_less_than"]
        rows.append({**run_identity(run), **qualification,
            "status": "cumple" if passed else "no cumple" if evaluable else "no evaluable",
            "playlist_p95_ms": playlist_p95, "segment_p95_ms": segment_p95, "error_pct": error_pct,
            "playlist_target_ms": slo["playlist_p95_ms"], "segment_target_ms": slo["segment_p95_ms"],
            "error_target_strictly_below_pct": slo["error_pct_strictly_less_than"], "target_origin": slo["origin"],
            "playlist_p95_by_label": json.dumps({label: by_label.get(label) for label in required_labels}),
            "missing_playlist_evidence": not enough_playlists,
            "reason": qualification["reasons"] + (f"; Se requieren al menos {minimum_samples} muestras de cada playlist declarada" if not enough_playlists else "")})
    return pd.DataFrame(rows)


COMPARISON_FIELDS = ("video.id", "video.resolution_height", "video.duration_s", "video.mean_media_bitrate_mbps",
    "ramp_up_s", "steady_duration_s", "segment_interval_s", "playlist_refresh_segments", "cache_condition",
    "plan_sha256", "streaming_image_id", "dependencies_configuration", "generator_machine_id", "application_machine_id",
    "generator_configuration", "limits_per_replica.cpu_cores", "limits_per_replica.memory_bytes")


def compare_pairs(runs):
    rows = []
    for phase, other_phase in (("before", "after"), ("after", "before")):
        for run in [item for item in runs if item.manifest.get("phase") == phase]:
            m = run.manifest
            peers = [item for item in runs if item.manifest.get("phase") == other_phase and
                all(item.manifest.get(key) == m.get(key) for key in ("users_target", "repetition", "comparison_group"))]
            if not peers:
                rows.append({"before_run": run.identifier if phase == "before" else None,
                    "after_run": run.identifier if phase == "after" else None, "users_target": m.get("users_target"),
                    "status": "sin par", "differences": "", "missing_metadata": "Falta ejecución de la otra fase con igual grupo, carga y repetición"})
            if phase != "before":
                continue
            for peer in peers:
                missing = [key for key in COMPARISON_FIELDS if not known(nested(m, key)) or not known(nested(peer.manifest, key))]
                differences = [key for key in COMPARISON_FIELDS if key not in missing and nested(m, key) != nested(peer.manifest, key)]
                valid = run.valid and peer.valid and qualify_load(run)["sustained_load"] and qualify_load(peer)["sustained_load"]
                rows.append({"before_run": run.identifier, "after_run": peer.identifier, "users_target": m.get("users_target"),
                    "status": "comparable" if valid and not missing and not differences else "revisar",
                    "differences": ", ".join(differences), "missing_metadata": ", ".join(missing),
                    "resource_interpretation": "Replicación cambia presupuesto agregado; separar coste del proxy (LB+1) y recursos añadidos (LB+2)",
                    "comparison_basis": "Metadatos declarados y evidencia JTL; no demuestra causalidad ni sustituye capturas de recursos",
                    "data_and_load_valid": valid})
    return pd.DataFrame(rows)


def repetition_table(samples, metrics):
    if samples.empty or metrics.empty:
        return pd.DataFrame()
    metrics = metrics.loc[metrics["analysis_scope"].eq("performance")]
    samples = samples.loc[samples["analysis_scope"].eq("performance")]
    keys = ["phase", "condition", "comparison_group", "users_target", "request_type"]
    rows = []
    for values, group in metrics.loc[metrics["request_type"].ne("all_http")].groupby(keys, dropna=False):
        identity = dict(zip(keys, values))
        mask = pd.Series(True, index=samples.index)
        for key, value in identity.items():
            mask &= samples[key].eq(value)
        pooled = samples.loc[mask]
        rows.append({**identity, "repetitions": len(group), "p95_run_median_ms": float(group["p95_elapsed_ms"].median()),
            "p95_run_min_ms": float(group["p95_elapsed_ms"].min()), "p95_run_max_ms": float(group["p95_elapsed_ms"].max()),
            "p95_run_std_ms": float(group["p95_elapsed_ms"].std(ddof=1)) if len(group) > 1 else None,
            "pooled_requests_p95_ms": p95(pooled["elapsed"]), "pooled_requests_mean_ms": float(pooled["elapsed"].mean()),
            "rps_median": float(group["total_rps"].median()), "rps_min": float(group["total_rps"].min()), "rps_max": float(group["total_rps"].max()),
            "error_pct_median": float(group["unexpected_error_pct"].median()),
            "pooled_error_pct": float(pooled["_error"].mean() * 100),
            "pooled_rps": len(pooled) / group["observation_window_s"].sum(),
            "pooled_successful_rps": int(pooled["_successful"].sum()) / group["observation_window_s"].sum(),
            "request_count": len(pooled)})
    return pd.DataFrame(rows)


def temporal_table(runs, bin_seconds=10):
    if not number(bin_seconds, True):
        raise ValueError("bin_seconds debe ser positivo")
    rows = []
    for run in runs:
        if not run.valid or run.steady.empty or run.manifest.get("users_target") != 200 or run_identity(run)["analysis_scope"] != "performance":
            continue
        frame = run.steady.copy()
        frame["_bin"] = ((frame["_start"] - run.evidence["start"]).dt.total_seconds() // bin_seconds).astype(int)
        for kind, group in frame.groupby("request_type"):
            grouped = {index: value for index, value in group.groupby("_bin")}
            for index in range(math.ceil(run.evidence["window_s"] / bin_seconds)):
                width = min(bin_seconds, run.evidence["window_s"] - index * bin_seconds)
                data = grouped.get(index)
                rows.append({**run_identity(run), "request_type": kind, "seconds_from_steady_start": index * bin_seconds,
                    "bin_width_s": width,
                    "requests": len(data) if data is not None else None,
                    "rps": len(data) / width if data is not None else None,
                    "mean_elapsed_ms": float(data["elapsed"].mean()) if data is not None else None,
                    "p95_elapsed_ms": p95(data["elapsed"]) if data is not None else None,
                    "note": "Bin sin muestras = no disponible; no se rellena con cero" if data is None else "Cohorte según inicio de solicitud"})
    return pd.DataFrame(rows)


def elbow_signals(repetitions):
    """Heurística explícita, no estimación causal ni punto de saturación forzado."""
    if repetitions.empty:
        return pd.DataFrame()
    rows = []
    for keys, group in repetitions.groupby(["phase", "condition", "comparison_group", "request_type"]):
        previous = None
        for _, current in group.sort_values("users_target").iterrows():
            if previous is not None:
                load_ratio = current["users_target"] / previous["users_target"]
                latency_ratio = current["pooled_requests_p95_ms"] / previous["pooled_requests_p95_ms"] if previous["pooled_requests_p95_ms"] > 0 else None
                throughput_ratio = current["rps_median"] / previous["rps_median"] if previous["rps_median"] > 0 else None
                latency_signal = latency_ratio is not None and latency_ratio >= 1.5 and latency_ratio > load_ratio
                plateau_signal = throughput_ratio is not None and load_ratio >= 1.5 and throughput_ratio <= 1.1
                error_signal = current["error_pct_median"] - previous["error_pct_median"] >= 1
                rows.append(dict(zip(("phase", "condition", "comparison_group", "request_type"), keys),
                    lower_users=int(previous["users_target"]), upper_users=int(current["users_target"]),
                    latency_ratio=latency_ratio, throughput_ratio=throughput_ratio,
                    latency_growth_signal=latency_signal, throughput_plateau_signal=plateau_signal,
                    error_growth_signal=error_signal, observed_signal=latency_signal or plateau_signal or error_signal,
                    interpretation="Señal entre cargas observadas; comprobar repeticiones y recursos, no atribuye componente"))
            previous = current
    return pd.DataFrame(rows)


def architecture_inventory(root, phase=None):
    """Declaración leída del repositorio, separada de Docker HostConfig."""
    root = Path(root)
    config = (root / "compose.yaml").read_text(encoding="utf-8")
    section = config.split("  streaming-service:", 1)[1].split("  redis:", 1)[0]
    def default(pattern, text, fallback):
        match = re.search(pattern, text)
        return match.group(1) if match else fallback
    has_lb = "  streaming-load-balancer:" in config and phase != "before"
    return {"before": "Cliente -> Streaming único -> PostgreSQL / Redis / MinIO",
        "after": "Cliente -> HAProxy -> Streaming x2 -> mismas dependencias",
        "source": "Compose raíz y configuración de fase; defaults declarados, no límites observados",
        "load_balancer_enabled": has_lb,
        "streaming_replicas_default": "1" if phase == "before" else default(r"STREAMING_REPLICAS:-([^}]+)", section, "1"),
        "cpu_per_replica_default": default(r"STREAMING_CPU_CORES:-([^}]+)", section, "sin límite explícito"),
        "memory_per_replica_default": default(r"STREAMING_MEMORY_LIMIT:-([^}]+)", section, "sin límite explícito"),
        "load_balancer_cpu_default": default(r"STREAMING_LB_CPU_CORES:-([^}]+)", config, None) if has_lb else None,
        "load_balancer_memory_default": default(r"STREAMING_LB_MEMORY_LIMIT:-([^}]+)", config, None) if has_lb else None,
        "checks": "/health mide vida HTTP; no garantiza PostgreSQL, Redis o MinIO",
        "same_gateway_path": False, "network_speed_claimed": False}
