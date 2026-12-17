"""Importar una ejecución del helper existente sin alterar su JTL ni ejecutar carga."""
import argparse
import json
from pathlib import Path
import re
import shutil

import pandas as pd

from analysis import digest


def register(base, source, repetition=1, video_report=None):
    base, source = Path(base).resolve(), Path(source).resolve()
    legacy = json.loads((source / "run.json").read_text(encoding="utf-8-sig"))
    jtl = source / "results.jtl"
    if not jtl.is_file():
        raise ValueError("Falta results.jtl; este comando no crea ni ejecuta mediciones")
    frame = pd.read_csv(jtl, dtype="string", encoding="utf-8-sig", keep_default_na=False)
    ids = [value for value in frame.get("run_id", pd.Series(dtype=str)).unique() if value and value != "null"]
    identifier = ids[0] if len(ids) == 1 else source.name
    if not re.fullmatch(r"[A-Za-z0-9_-]+", identifier):
        raise ValueError("Identificador de ejecución inválido")
    if len(ids) > 1:
        raise ValueError("El JTL mezcla identificadores de ejecución")
    architecture = legacy.get("architecture")
    if architecture not in {"baseline", "lb1", "lb2"}:
        raise ValueError("Se necesita architecture=baseline/lb1/lb2 en run.json")
    context_path = base / "analysis_context.json"
    phase = "before" if architecture == "baseline" else "after"
    if context_path.is_file():
        context = json.loads(context_path.read_text(encoding="utf-8"))
        if context.get("phase") != phase:
            raise ValueError(f"Este checkout registra {context.get('phase')}; importar {phase} en su rama correspondiente")
    if not isinstance(repetition, int) or repetition < 1:
        raise ValueError("La repetición debe ser positiva")
    template = base / "data/metadata/manifest.template.json"
    if not template.is_file():
        template = Path(__file__).parent / "templates/manifest.template.json"
    manifest = json.loads(template.read_text(encoding="utf-8"))
    manifest.update(run_id=identifier, repetition=repetition, phase=phase,
        condition=architecture, commit=legacy.get("baseline_commit") if architecture == "baseline" else legacy.get("feature_head"),
        replicas=2 if architecture == "lb2" else 1, users_target=legacy.get("users"),
        ramp_up_s=legacy.get("ramp_seconds"), steady_duration_s=legacy.get("steady_seconds"),
        measurement_type="functional" if legacy.get("functional_only") is True else "performance",
        cache_condition=legacy.get("cache_condition"), generator_configuration=legacy.get("generator"),
        jtl_file=f"data/raw/{identifier}.jtl", observations=[
            "Importado del helper existente. Arquitectura, commit y réplicas provienen de la etiqueta del operador: confirmar contra despliegue y captura de recursos.",
            "Completar capture_start_utc, capture_end_utc y log_complete con evidencia del log; no se infieren del último sample."])
    manifest["video"].update(id=legacy.get("video_id"), resolution_height=None)
    manifest["load_balancer"]["enabled"] = architecture != "baseline"
    manifest["plan_sha256"] = next((item.get("sha256") for item in legacy.get("plan_files", []) if item.get("file") == "streaming-playback.jmx"), None)
    epochs = pd.to_numeric(frame.get("test_start_ms", pd.Series(dtype=str)), errors="coerce").dropna().unique()
    if len(epochs) == 1 and isinstance(manifest["ramp_up_s"], (int, float)) and isinstance(manifest["steady_duration_s"], (int, float)):
        start = pd.to_datetime(epochs[0], unit="ms", utc=True) + pd.Timedelta(seconds=manifest["ramp_up_s"])
        manifest["steady_start_utc"] = start.isoformat()
        manifest["steady_end_utc"] = (start + pd.Timedelta(seconds=manifest["steady_duration_s"])).isoformat()
    else:
        manifest["observations"].append("No existe un único test_start_ms: definir la ventana estable manualmente con fechas verificadas.")
    if video_report is not None:
        video = json.loads(Path(video_report).read_text(encoding="utf-8-sig"))
        if video.get("video_id") != manifest["video"]["id"]:
            raise ValueError("El reporte de video tiene otro UUID")
        manifest["video"].update(resolution_height=720,
            duration_s=min(video["metadata_duration_s"], video["media_duration_s"]),
            mean_media_bitrate_mbps=video.get("exact_mean_media_mbps"))
    metadata = base / "data/metadata"
    metadata.mkdir(parents=True, exist_ok=True)
    raw = base / "data/raw"
    raw.mkdir(parents=True, exist_ok=True)
    registry = metadata / "runs.json"
    document = json.loads(registry.read_text(encoding="utf-8-sig")) if registry.exists() else {"schema_version": "1.0", "runs": []}
    destination = base / manifest["jtl_file"]
    if destination.exists() or any(item.get("run_id") == identifier for item in document["runs"]):
        raise ValueError("La ejecución ya está registrada; no se sobrescribe el JTL ni el manifiesto")
    checksum = digest(jtl)
    with jtl.open("rb") as original, destination.open("xb") as copied:
        shutil.copyfileobj(original, copied)
    if digest(destination) != checksum or digest(jtl) != checksum:
        raise RuntimeError("Cambió el JTL durante la copia; revisar antes de analizar")
    manifest["source_jtl_sha256"] = checksum
    document["runs"].append(manifest)
    registry.write_text(json.dumps(document, ensure_ascii=False, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    return manifest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--phase", choices=["before", "after"], required=True)
    parser.add_argument("--source", type=Path, required=True, help="Directorio artifacts/lab05/ID con run.json y results.jtl")
    parser.add_argument("--repetition", type=int, default=1)
    parser.add_argument("--video-report", type=Path)
    options = parser.parse_args()
    base = Path(__file__).resolve().parents[1] / options.phase
    result = register(base, options.source, options.repetition, options.video_report)
    print(f"Registrado {result['run_id']}. Completar metadatos pendientes antes de comparar; no se ejecutó carga.")
