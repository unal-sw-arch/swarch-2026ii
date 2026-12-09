"""Reúne los datos de la tabla 7.3 del README del Lab 5 (rol P3).

``--role server`` (por defecto), en el servidor del stack: CPU, RAM, sistema,
kernel, Docker Engine y Compose, commit del stack, réplicas de ``operation`` en
ejecución y versión y ``max_connections`` de PostgreSQL.

``--role jmeter``, en la máquina de JMeter: CPU, RAM, sistema, Java y JMeter.
Funciona en Linux, macOS y Windows (lo que no se pueda leer queda como
"no disponible") y, en este modo, el archivo se puede copiar solo.

Imprime filas Markdown listas para pegar en la tabla 7.3 y, con ``--json``,
guarda los mismos datos. No lee ni imprime secretos.

    python3 -B laboratory_05/environment/collect_environment.py --role server
    python3 -B laboratory_05/environment/collect_environment.py --role jmeter \
        --jmeter /opt/apache-jmeter-5.6.3/bin/jmeter
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))

UNAVAILABLE = "no disponible"


def command_output(command, timeout=60) -> str:
    try:
        result = subprocess.run(command, capture_output=True, text=True, timeout=timeout,
                                check=False)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    if result.returncode != 0:
        return ""
    return (result.stdout or "") + (result.stderr or "")


def cpu_description() -> str:
    model = ""
    cpuinfo = Path("/proc/cpuinfo")
    if cpuinfo.is_file():
        for line in cpuinfo.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.lower().startswith("model name"):
                model = line.split(":", 1)[1].strip()
                break
    if not model and platform.system() == "Darwin":
        model = command_output(["sysctl", "-n", "machdep.cpu.brand_string"]).strip()
    if not model:
        model = platform.processor() or UNAVAILABLE
    return f"{model}, {os.cpu_count()} CPU lógicas"


def memory_description() -> str:
    meminfo = Path("/proc/meminfo")
    if meminfo.is_file():
        for line in meminfo.read_text(encoding="ascii").splitlines():
            if line.startswith("MemTotal:"):
                return f"{int(line.split()[1]) / 1024 ** 2:.1f} GiB"
    if platform.system() == "Darwin":
        value = command_output(["sysctl", "-n", "hw.memsize"]).strip()
        if value.isdigit():
            return f"{int(value) / 1024 ** 3:.1f} GiB"
    if platform.system() == "Windows":
        output = command_output(["powershell", "-NoProfile", "-Command",
                                 "(Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory"])
        digits = re.search(r"\d+", output)
        if digits:
            return f"{int(digits.group()) / 1024 ** 3:.1f} GiB"
    return UNAVAILABLE


def os_description() -> str:
    # En el contenedor de herramientas, lab05-docker.sh monta el del host aquí.
    release = Path(os.environ.get("PROMETEO_HOST_OS_RELEASE", "/etc/os-release"))
    if release.is_file():
        for line in release.read_text(encoding="utf-8").splitlines():
            if line.startswith("PRETTY_NAME="):
                return f"{line.split('=', 1)[1].strip(chr(34))}, kernel {platform.release()}"
    return f"{platform.system()} {platform.release()} ({platform.version()})"


def first_line(text: str) -> str:
    return next((line.strip() for line in text.splitlines() if line.strip()), UNAVAILABLE)


def java_version() -> str:
    lines = [line for line in command_output(["java", "-version"]).splitlines()
             if not line.startswith("Picked up ")]
    return first_line("\n".join(lines))


def jmeter_version(executable: str) -> str:
    """``jmeter --version`` imprime un banner y luego la versión (p. ej. 5.6.3)."""
    output = command_output([executable, "--version"], timeout=120).split("Copyright")[0]
    versions = re.findall(r"\b\d+\.\d+(?:\.\d+)?\b", output)
    return versions[-1] if versions else UNAVAILABLE


def server_data(args) -> dict:
    from lab05_common import Stack, compose_containers, single_container  # noqa: E402
    from db_snapshot import Postgres  # noqa: E402

    stack = Stack(args.stack_dir, args.local_dir)
    git = ["git", "-C", str(stack.stack_dir)]
    commit = command_output([*git, "rev-parse", "--short", "HEAD"]).strip() or UNAVAILABLE
    branch = command_output([*git, "rev-parse", "--abbrev-ref", "HEAD"]).strip()
    dirty = command_output([*git, "status", "--porcelain", "--untracked-files=no"]).strip()
    postgres = Postgres(single_container(stack.project, "postgres"))
    replicas = [item for item in compose_containers(stack.project, "operation")
                if item["state"] == "running"]
    return {
        "Servidor: CPU": cpu_description(),
        "Servidor: RAM": memory_description(),
        "Servidor: sistema operativo": os_description(),
        "Servidor: Docker Engine / Compose": (
            first_line(command_output(["docker", "version", "--format", "{{.Server.Version}}"]))
            + " / " + first_line(command_output(["docker", "compose", "version", "--short"]))),
        "Commit del stack en ejecución": (
            commit + (f" ({branch})" if branch else "")
            + (" con cambios sin commit" if dirty else "")),
        "Réplicas de operation en ejecución": str(len(replicas)),
        "PostgreSQL": (postgres.sql("postgres", "SHOW server_version").strip()
                       + ", max_connections="
                       + postgres.sql("postgres", "SHOW max_connections").strip()),
    }


def jmeter_data(args) -> dict:
    return {
        "JMeter: equipo": platform.node(),
        "JMeter: CPU": cpu_description(),
        "JMeter: RAM": memory_description(),
        "JMeter: sistema operativo": os_description(),
        "JMeter: Java": java_version(),
        "JMeter: versión": jmeter_version(args.jmeter),
    }


def markdown(data: dict) -> str:
    return "\n".join(f"| {key} | {value.replace('|', '/')} |" for key, value in data.items())


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    here = Path(__file__).resolve()
    parser.add_argument("--stack-dir", type=Path,
                        default=here.parents[2] if len(here.parents) > 2 else Path.cwd(),
                        help="Copia del repositorio que levantó el stack (solo --role server)")
    parser.add_argument("--local-dir", type=Path, default=None)
    parser.add_argument("--role", choices=("server", "jmeter"), default="server")
    parser.add_argument("--jmeter", default="jmeter", help="Ejecutable de JMeter")
    parser.add_argument("--json", type=Path, help="Guarda también los datos en este archivo")
    args = parser.parse_args(argv)
    if args.role == "server":
        from lab05_common import Lab05Error  # noqa: E402  (solo en el servidor)
        try:
            data = server_data(args)
        except Lab05Error as error:
            print(f"Error: {error}", file=sys.stderr)
            return 1
    else:
        data = jmeter_data(args)
    print(markdown(data))
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n",
                             encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
