"""Utilidades compartidas por las herramientas del repuesto frío (Lab 6, Parte B).

Reutiliza ``laboratory_05/environment/lab05_common.py`` (orígenes HTTPS con DPoP,
datos del stack preparado y contenedores de Compose) y añade el registro de
eventos JSONL con marcas de tiempo UTC y la orden de Compose del perfil
``cold-spare``. Solo usa la biblioteca estándar y la CLI de Docker.
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import sys
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "laboratory_05" / "environment"))
from lab05_common import (  # noqa: E402,F401  (reexportados)
    Lab05Error, Origin, Stack, add_stack_arguments, compose_containers,
    ensure_private_dir, error_code, login, run,
)

ACTIVE = "reports"
SPARE = "reports-spare"
PROFILE = "cold-spare"
PRIVATE_DIR_NAME = "lab06"


def utc_now() -> str:
    """Marca de tiempo UTC con milisegundos, p. ej. ``2026-12-14T15:04:05.123Z``."""
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def private_log_path(stack, prefix: str) -> Path:
    """Ruta nueva ``.local/lab06/<prefix>-<fecha>.jsonl`` (ignorada por Git)."""
    stamp = time.strftime("%Y%m%d-%H%M%S")
    return ensure_private_dir(Path(stack.local_dir) / PRIVATE_DIR_NAME) / f"{prefix}-{stamp}.jsonl"


class EventLog:
    """Escribe un evento JSON por línea en la salida estándar y, opcionalmente, en un archivo 0600."""

    def __init__(self, path: Path | None = None, stream=None, clock=utc_now):
        self.path = Path(path) if path else None
        self.stream = stream if stream is not None else sys.stdout
        self.clock = clock
        self.records: list[dict] = []
        if self.path:
            descriptor = os.open(self.path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
            os.close(descriptor)

    def write(self, event: str, **fields) -> dict:
        record = {"ts": self.clock(), "event": event, **fields}
        self.records.append(record)
        line = json.dumps(record, ensure_ascii=False, sort_keys=False)
        print(line, file=self.stream, flush=True)
        if self.path:
            with self.path.open("a", encoding="utf-8") as handle:
                handle.write(line + "\n")
        return record


def compose_command(stack, *arguments) -> list[str]:
    """``docker compose`` del stack preparado con el perfil del repuesto frío."""
    stack_dir = Path(stack.stack_dir)
    return ["docker", "compose",
            "--file", str(stack_dir / "docker-compose.yml"),
            "--env-file", str(Path(stack.local_dir) / "dev.env"),
            "--project-name", stack.project,
            "--profile", PROFILE, *map(str, arguments)]


def service_states(project: str) -> dict[str, str]:
    """Estado de Docker (``running``, ``created``, ``exited``…) del activo y del repuesto."""
    states = {ACTIVE: "absent", SPARE: "absent"}
    for container in compose_containers(project, all_states=True):
        if container["service"] in states:
            states[container["service"]] = container["state"]
    return states
