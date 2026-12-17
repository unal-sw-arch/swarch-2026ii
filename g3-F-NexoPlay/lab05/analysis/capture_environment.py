"""Captura de hardware y límites Docker de solo lectura, sin secretos."""
import argparse
from datetime import datetime, timezone
import json
from importlib.metadata import version, PackageNotFoundError
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys

import psutil

NA = "no disponible"
SERVICES = ("streaming-service", "streaming-load-balancer", "metadataba-db", "redis", "videos-db")


def command(arguments, timeout=15):
    """No shell ni dump de entorno. Las órdenes se construyen con listas."""
    try:
        executable = shutil.which(arguments[0])
        if not executable:
            return None
        args = [executable, *arguments[1:]]
        if os.name == "nt" and Path(executable).suffix.lower() in {".cmd", ".bat"}:
            args = ["cmd.exe", "/d", "/c", *args]
        result = subprocess.run(args, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)
        if result.returncode != 0:
            return None
        return (result.stdout.strip() or result.stderr.strip()) or None
    except (OSError, subprocess.SubprocessError):
        return None


def cpu_model():
    if platform.system() == "Windows":
        value = command(["powershell", "-NoProfile", "-Command",
                         "(Get-CimInstance Win32_Processor | Select-Object -ExpandProperty Name) -join '; '"])
        return value or platform.processor() or NA
    if platform.system() == "Darwin":
        return command(["sysctl", "-n", "machdep.cpu.brand_string"]) or NA
    try:
        for line in Path("/proc/cpuinfo").read_text().splitlines():
            if line.lower().startswith("model name"):
                return line.split(":", 1)[1].strip()
    except OSError:
        pass
    return platform.processor() or NA


def safe_manual(path):
    if path is None or not Path(path).exists():
        return {}
    value = json.loads(Path(path).read_text(encoding="utf-8-sig"))
    if not isinstance(value, dict):
        raise ValueError("El registro manual debe ser un objeto JSON")
    forbidden = re.compile(r"password|passwd|secret|token|authorization|cookie|env_vars|environment_variables|private_key", re.I)
    def check(node):
        if isinstance(node, dict):
            for key, item in node.items():
                if forbidden.search(key):
                    raise ValueError("Campo sensible no permitido en metadatos manuales")
                check(item)
        elif isinstance(node, list):
            for item in node:
                check(item)
    check(value)
    return value


def docker_inventory(project="mvp1"):
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", project):
        raise ValueError("Nombre de proyecto inválido")
    template = ('{"logical_cpus":{{.NCPU}},"memory_bytes":{{.MemTotal}},'
                '"operating_system":{{json .OperatingSystem}},"os_type":{{json .OSType}},'
                '"architecture":{{json .Architecture}},"server_version":{{json .ServerVersion}}}')
    info = command(["docker", "info", "--format", template])
    try:
        engine = json.loads(info) if info else None
    except (TypeError, ValueError):
        engine = None
    if engine is None:
        return {"status": NA, "reason": "Docker no accesible; completar manualmente si corresponde",
                "engine_or_vm": NA, "project": project, "components": []}
    # Deliberately do NOT use docker inspect without a format: Config.Env has credentials.
    fields = ('{"id":{{json .Id}},"name":{{json .Name}},"image_id":{{json .Image}},'
              '"nano_cpus":{{.HostConfig.NanoCpus}},"cpu_quota":{{.HostConfig.CpuQuota}},'
              '"cpu_period":{{.HostConfig.CpuPeriod}},"cpuset_cpus":{{json .HostConfig.CpusetCpus}},'
              '"memory_bytes":{{.HostConfig.Memory}},"running":{{.State.Running}}}')
    components = []
    for service in SERVICES:
        found = command(["docker", "ps", "-q", "--filter", f"label=com.docker.compose.project={project}",
                         "--filter", f"label=com.docker.compose.service={service}"])
        for identifier in (found or "").splitlines():
            data = command(["docker", "inspect", "--format", fields, identifier])
            try:
                item = json.loads(data)
            except (ValueError, TypeError):
                continue
            nano, quota, period = item.pop("nano_cpus"), item.pop("cpu_quota"), item.pop("cpu_period")
            item["cpu_limit_cores"] = nano / 1e9 if nano > 0 else quota / period if quota > 0 and period > 0 else None
            if item["memory_bytes"] == 0:
                item["memory_bytes"] = None
            item.update(service=service, source="Docker HostConfig: límites aplicados; null = sin límite explícito")
            components.append(item)
    return {"status": "detectado", "project": project, "engine_or_vm": engine, "components": components,
            "streaming_running_replicas": sum(row["service"] == "streaming-service" for row in components),
            "note": "NCPU/MemTotal son del motor Docker/VM, no necesariamente del equipo físico. No se midió uso ni velocidad de red."}


def capture(project_root, project="mvp1", machine_id="equipo-local", manual_path=None, include_docker=True):
    captured = datetime.now(timezone.utc).isoformat()
    try:
        memory = psutil.virtual_memory()  # Available memory at capture start, before external commands.
        memory_total, memory_available = memory.total, memory.available
    except (OSError, RuntimeError):
        memory_total = memory_available = NA
    try:
        disk = psutil.disk_usage(str(project_root))
        disk_total, disk_free = disk.total, disk.free
    except (OSError, RuntimeError):
        disk_total = disk_free = NA
    try:
        physical, logical = psutil.cpu_count(logical=False) or NA, psutil.cpu_count(logical=True) or NA
    except (OSError, RuntimeError):
        physical = logical = NA
    manual = safe_manual(manual_path)
    versions = {"python": platform.python_version()}
    for name, args in {"java": ["java", "-version"], "jmeter": ["jmeter", "-v"],
                       "docker": ["docker", "--version"], "docker_compose": ["docker", "compose", "version", "--short"]}.items():
        output = command(args)
        versions[name] = "\n".join(output.splitlines()[:5]) if output else NA
    libraries = {}
    for package in ("pandas", "matplotlib", "psutil", "nbformat", "nbclient", "ipykernel", "jupyterlab"):
        try:
            libraries[package] = version(package)
        except PackageNotFoundError:
            libraries[package] = NA
    context = "contenedor: no representa directamente el host físico" if Path("/.dockerenv").exists() else "entorno del kernel; confirmar si corre dentro de una VM"
    return {"schema_version": "1.0", "captured_at_utc": captured,
            "captured_machine_id": manual.get("captured_machine_id") or machine_id,
            "kernel_host": {"os": platform.system(), "os_version": platform.version(),
                "architecture": platform.machine(), "cpu_model": cpu_model(),
                "physical_cores": physical, "logical_cores": logical,
                "ram_total_bytes": memory_total, "ram_available_at_capture_bytes": memory_available,
                "working_disk_total_bytes": disk_total, "working_disk_free_bytes": disk_free,
                "execution_context": context},
            "versions_detected": versions,
            "analysis_dependencies": libraries,
            "docker": docker_inventory(project) if include_docker else {"status": "omitido explícitamente", "components": []},
            "roles": {"application_machine_id": manual.get("application_machine_id") or NA,
                      "generator_machine_id": manual.get("generator_machine_id") or NA,
                      "load_generator_shares_application_machine": manual.get("load_generator_shares_application_machine")},
            "manual_declarations": manual,
            "limitations": ["El equipo del kernel no se asume automáticamente anfitrión de la aplicación ni generador.",
                "Java/JMeter locales no equivalen a las versiones de una imagen Docker; declararlas por separado con evidencia.",
                "Si generador y aplicación comparten host, compiten por CPU, memoria y red.",
                "No se infiere velocidad de red del modelo de interfaz. Un dato ausente no bloquea el análisis."]}


def save_capture(destination, **kwargs):
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    result = capture(**kwargs)
    destination.write_text(json.dumps(result, ensure_ascii=False, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--project", default="mvp1")
    parser.add_argument("--machine-id", default="equipo-local")
    parser.add_argument("--manual", type=Path)
    options = parser.parse_args()
    result = save_capture(options.output, project_root=Path(__file__).resolve().parents[2], project=options.project,
                          machine_id=options.machine_id, manual_path=options.manual)
    print(f"Captura guardada: {options.output}; Docker: {result['docker']['status']}")
