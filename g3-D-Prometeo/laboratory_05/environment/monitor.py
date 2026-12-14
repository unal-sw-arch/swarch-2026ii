"""Monitoreo del Lab 5 cada 5 segundos durante las corridas de JMeter (rol P3).

En el servidor guarda, por muestra:

- ``host.csv``: CPU total del host (de ``/proc/stat``), carga y memoria disponible.
- ``containers.csv``: ``docker stats --no-stream`` de cada contenedor del
  proyecto Compose (CPU en % de un núcleo, como lo da Docker; memoria y PIDs).
- ``postgres.csv``: conexiones de ``pg_stat_activity`` por base y estado.
- ``meta.json``: etiqueta, intervalo, núcleos, ``max_connections`` y horas.

En la máquina de JMeter (``--host-only``) guarda solo ``host.csv``. Al terminar
muestra la CPU media y máxima del host y avisa si alguna muestra supera el
umbral (70 % por defecto), porque una corrida así no es válida (sección 7.5).

Ejemplos:

    # servidor, durante la corrida "before-50" (Ctrl+C para terminar)
    python3 -B laboratory_05/environment/monitor.py --label before-50

    # máquina de JMeter (Linux), misma duración que el nivel: 30+30+120 s
    python3 -B laboratory_05/environment/monitor.py --label before-50-jmeter \
        --host-only --duration 180

Los archivos no contienen secretos. Por defecto se escriben en
``results/monitoring/<etiqueta>/`` de la copia desde la que se ejecuta.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
from pathlib import Path
import re
import signal
import socket
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from lab05_common import (  # noqa: E402
    ROOT, Lab05Error, Stack, add_stack_arguments, compose_containers, run, single_container,
)
from db_snapshot import Postgres  # noqa: E402

HOST_FIELDS = ["timestamp", "elapsed_s", "cpu_percent", "load1", "mem_total_mb",
               "mem_available_mb"]
CONTAINER_FIELDS = ["timestamp", "elapsed_s", "service", "container", "cpu_percent",
                    "mem_used_mb", "mem_limit_mb", "pids"]
POSTGRES_FIELDS = ["timestamp", "elapsed_s", "database", "state", "connections"]
CONNECTIONS_SQL = (
    "SELECT coalesce(datname, '(ninguna)'), coalesce(state, '(sin estado)'), count(*) "
    "FROM pg_stat_activity WHERE backend_type = 'client backend' "
    "AND pid <> pg_backend_pid() GROUP BY 1, 2 ORDER BY 1, 2"
)
SIZE_UNITS = {
    "b": 1, "kb": 1000, "mb": 1000 ** 2, "gb": 1000 ** 3, "tb": 1000 ** 4,
    "kib": 1024, "mib": 1024 ** 2, "gib": 1024 ** 3, "tib": 1024 ** 4,
}
LABEL_PATTERN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,60}$")


# --------------------------------------------------------------------------
# Lectura y conversión (funciones puras, probadas)
# --------------------------------------------------------------------------

def parse_size(text: str) -> float:
    """Convierte '123.4MiB' o '1.2GB' a bytes."""
    match = re.fullmatch(r"\s*([0-9.]+)\s*([A-Za-z]*)\s*", text)
    if not match:
        raise ValueError(f"tamaño no reconocido: {text!r}")
    unit = (match.group(2) or "B").lower()
    if unit not in SIZE_UNITS:
        raise ValueError(f"unidad no reconocida: {text!r}")
    return float(match.group(1)) * SIZE_UNITS[unit]


def parse_percent(text: str) -> float:
    return float(text.strip().rstrip("%") or 0)


def parse_docker_stats(output: str) -> list[dict]:
    """Interpreta ``docker stats --no-stream --format '{{json .}}'``."""
    rows = []
    for line in output.splitlines():
        if not line.strip():
            continue
        item = json.loads(line)
        used, _, limit = item.get("MemUsage", "0B / 0B").partition("/")
        rows.append({
            "id": item.get("ID", item.get("Container", "")),
            "name": item.get("Name", ""),
            "cpu_percent": parse_percent(item.get("CPUPerc", "0%")),
            "mem_used_mb": round(parse_size(used) / 1024 ** 2, 1),
            "mem_limit_mb": round(parse_size(limit or "0B") / 1024 ** 2, 1),
            "pids": int(item.get("PIDs", "0") or 0),
        })
    return rows


def parse_connections(output: str) -> list[tuple[str, str, int]]:
    rows = []
    for line in output.splitlines():
        if line.strip():
            database, state, count = line.split("|")
            rows.append((database, state, int(count)))
    return rows


def read_proc_stat(path="/proc/stat") -> tuple[int, int]:
    """Devuelve (tiempo ocupado, tiempo total) acumulados de todas las CPU."""
    with open(path, encoding="ascii") as handle:
        fields = [int(value) for value in handle.readline().split()[1:]]
    idle = fields[3] + (fields[4] if len(fields) > 4 else 0)
    total = sum(fields[:8])
    return total - idle, total


def cpu_percent(previous: tuple[int, int], current: tuple[int, int]) -> float:
    busy = current[0] - previous[0]
    total = current[1] - previous[1]
    return round(100.0 * busy / total, 1) if total > 0 else 0.0


def read_meminfo(path="/proc/meminfo") -> tuple[float, float]:
    values = {}
    with open(path, encoding="ascii") as handle:
        for line in handle:
            key, _, rest = line.partition(":")
            values[key] = int(rest.split()[0])
    return round(values["MemTotal"] / 1024, 1), round(values.get("MemAvailable", 0) / 1024, 1)


def summarize(values: list[float], threshold: float) -> dict:
    if not values:
        return {"samples": 0}
    ordered = sorted(values)
    p95 = ordered[min(len(ordered) - 1, int(round(0.95 * (len(ordered) - 1))))]
    return {
        "samples": len(values), "mean": round(sum(values) / len(values), 1),
        "p95": p95, "max": ordered[-1],
        "over_threshold": sum(1 for value in values if value > threshold),
    }


# --------------------------------------------------------------------------
# Muestreo
# --------------------------------------------------------------------------

class CsvSink:
    def __init__(self, path: Path, fields: list[str]):
        self.handle = path.open("w", encoding="utf-8", newline="")
        self.writer = csv.DictWriter(self.handle, fieldnames=fields, lineterminator="\n")
        self.writer.writeheader()

    def write(self, row: dict) -> None:
        self.writer.writerow(row)
        self.handle.flush()

    def close(self) -> None:
        self.handle.close()


class Monitor:
    def __init__(self, directory: Path, stack: Stack | None, threshold: float):
        self.directory = directory
        self.stack = stack
        self.threshold = threshold
        self.host = CsvSink(directory / "host.csv", HOST_FIELDS)
        self.containers = CsvSink(directory / "containers.csv", CONTAINER_FIELDS) if stack else None
        self.postgres_sink = CsvSink(directory / "postgres.csv", POSTGRES_FIELDS) if stack else None
        self.postgres = Postgres(single_container(stack.project, "postgres")) if stack else None
        self.previous_cpu = read_proc_stat()
        self.cpu_values: list[float] = []
        self.errors = 0

    def close(self):
        for sink in (self.host, self.containers, self.postgres_sink):
            if sink:
                sink.close()

    def sample(self, started: float) -> None:
        stamp = time.strftime("%Y-%m-%dT%H:%M:%S%z")
        elapsed = round(time.monotonic() - started, 1)
        current = read_proc_stat()
        cpu = cpu_percent(self.previous_cpu, current)
        self.previous_cpu = current
        self.cpu_values.append(cpu)
        total, available = read_meminfo()
        self.host.write({"timestamp": stamp, "elapsed_s": elapsed, "cpu_percent": cpu,
                         "load1": round(os.getloadavg()[0], 2), "mem_total_mb": total,
                         "mem_available_mb": available})
        if self.stack:
            self.sample_containers(stamp, elapsed)
            self.sample_postgres(stamp, elapsed)

    def sample_containers(self, stamp, elapsed):
        try:
            containers = {item["id"]: item for item in compose_containers(self.stack.project)
                          if item["state"] == "running"}
            if not containers:
                self.report("no hay contenedores del proyecto en ejecución")
                return
            output = run(["docker", "stats", "--no-stream", "--no-trunc", "--format",
                          "{{json .}}", *containers], timeout=30).stdout.decode("utf-8")
        except (Lab05Error, OSError, ValueError) as error:
            self.report(f"docker stats: {error}")
            return
        for row in parse_docker_stats(output):
            container = containers.get(row["id"], {})
            self.containers.write({
                "timestamp": stamp, "elapsed_s": elapsed,
                "service": container.get("service", ""), "container": row["name"],
                "cpu_percent": row["cpu_percent"], "mem_used_mb": row["mem_used_mb"],
                "mem_limit_mb": row["mem_limit_mb"], "pids": row["pids"],
            })

    def sample_postgres(self, stamp, elapsed):
        try:
            rows = parse_connections(self.postgres.sql("postgres", CONNECTIONS_SQL))
        except (Lab05Error, OSError, ValueError) as error:
            self.report(f"pg_stat_activity: {error}")
            return
        for database, state, count in rows:
            self.postgres_sink.write({"timestamp": stamp, "elapsed_s": elapsed,
                                      "database": database, "state": state,
                                      "connections": count})

    def report(self, message):
        self.errors += 1
        print(f"[monitor] aviso: {message}", file=sys.stderr, flush=True)


def write_meta(directory: Path, data: dict) -> None:
    (directory / "meta.json").write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n",
                                         encoding="utf-8")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    add_stack_arguments(parser)
    parser.add_argument("--label", required=True,
                        help="Nombre de la corrida, p. ej. before-50 o after-200-r2")
    parser.add_argument("--interval", type=float, default=5.0)
    parser.add_argument("--duration", type=float, default=0,
                        help="Segundos de monitoreo; 0 = hasta Ctrl+C")
    parser.add_argument("--output-dir", type=Path, default=ROOT / "results" / "monitoring")
    parser.add_argument("--host-only", action="store_true",
                        help="Solo CPU y memoria del host (máquina de JMeter)")
    parser.add_argument("--cpu-threshold", type=float, default=70.0)
    args = parser.parse_args(argv)

    if not LABEL_PATTERN.match(args.label):
        raise Lab05Error("--label solo admite letras, números, '.', '_' y '-'")
    if not Path("/proc/stat").is_file():
        raise Lab05Error("este script lee /proc; en Windows use el comando typeperf del README")
    directory = args.output_dir / args.label
    if directory.exists() and any(directory.iterdir()):
        raise Lab05Error(f"{directory} ya tiene datos; use otra etiqueta")
    directory.mkdir(parents=True, exist_ok=True)

    stack = None if args.host_only else Stack(args.stack_dir, args.local_dir)
    monitor = Monitor(directory, stack, args.cpu_threshold)
    meta = {
        "label": args.label, "hostname": socket.gethostname(), "cpus": os.cpu_count(),
        "intervalSeconds": args.interval, "hostOnly": args.host_only,
        "project": stack.project if stack else None,
        "startedAt": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
    }
    if stack:
        meta["postgresMaxConnections"] = int(monitor.postgres.sql(
            "postgres", "SHOW max_connections").strip())
        meta["operationReplicas"] = len([item for item in compose_containers(
            stack.project, "operation") if item["state"] == "running"])
    write_meta(directory, meta)

    stop = {"requested": False}

    def request_stop(*_):
        stop["requested"] = True

    signal.signal(signal.SIGINT, request_stop)
    signal.signal(signal.SIGTERM, request_stop)
    print(f"[monitor] guardando en {directory} cada {args.interval:g} s (Ctrl+C para terminar)",
          flush=True)
    started = time.monotonic()
    tick = 0
    try:
        while not stop["requested"]:
            tick += 1
            deadline = started + tick * args.interval
            while not stop["requested"] and time.monotonic() < deadline:
                time.sleep(min(0.2, max(0.0, deadline - time.monotonic())))
            if stop["requested"]:
                break
            monitor.sample(started)
            if args.duration and time.monotonic() - started >= args.duration:
                break
    finally:
        monitor.close()
        summary = summarize(monitor.cpu_values, args.cpu_threshold)
        meta.update({"finishedAt": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
                     "hostCpuPercent": summary, "sampleErrors": monitor.errors})
        write_meta(directory, meta)
    if summary["samples"]:
        print(f"[monitor] CPU del host: media {summary['mean']} %, p95 {summary['p95']} %, "
              f"máx {summary['max']} % en {summary['samples']} muestras")
        if summary["over_threshold"]:
            print(f"[monitor] AVISO: {summary['over_threshold']} muestras superan "
                  f"{args.cpu_threshold:g} %. Si es la máquina de JMeter, la corrida no es válida.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Lab05Error as error:
        print(f"Error: {error}", file=sys.stderr)
        sys.exit(1)
