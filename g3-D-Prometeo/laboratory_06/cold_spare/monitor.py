#!/usr/bin/env python3
"""Monitor del repuesto frío de ``reports`` (Lab 6, Parte B: Cold Spare).

Subcomandos:

* ``prepare``: construye y crea ``reports-spare`` sin arrancarlo (estado
  ``created``), para que el repuesto quede inactivo antes de la falla.
* ``status``: muestra el estado del activo y del repuesto.
* ``watch``: Ping/Echo a ``/api/v1/reports/health`` por el gateway cada
  ``--interval`` segundos. Tras ``--threshold`` fallos seguidos de transporte,
  502 o 504 arranca el repuesto y espera la primera respuesta 200. Un 503 no
  dispara el failover: significa que MongoDB no responde y el repuesto también
  respondería 503.
* ``failback``: vuelta manual al activo original (arranca ``reports``, espera
  200 y detiene ``reports-spare``).

Cada evento se registra en JSONL con marca de tiempo UTC, en la salida y en
``.local/lab06/cold-spare-<fecha>.jsonl``. Uso típico en el servidor:

    python3 -B laboratory_06/cold_spare/monitor.py --connect 127.0.0.1 prepare
    python3 -B laboratory_06/cold_spare/monitor.py --connect 127.0.0.1 watch
"""
from __future__ import annotations

import argparse
import http.client
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from lab06_common import (  # noqa: E402
    ACTIVE, SPARE, EventLog, Lab05Error, Origin, Stack, add_stack_arguments,
    compose_command, private_log_path, run, service_states,
)

HEALTH_PATH = "/api/v1/reports/health"
UNREACHABLE_STATUSES = frozenset({502, 504})
INACTIVE_STATES = frozenset({"created", "exited"})


def classify(status: int | None, error: str | None) -> str:
    """Traduce una respuesta del Ping/Echo a un estado del monitor.

    ``unreachable`` es la única señal de que el proceso activo no responde.
    """
    if error is not None:
        return "unreachable"
    if status == 200:
        return "ok"
    if status == 503:
        return "dependency_down"
    if status in UNREACHABLE_STATUSES:
        return "unreachable"
    return "unexpected"


def health_probe(origin: Origin):
    """Devuelve ``probe() -> (status, error)``; nunca lanza excepciones de red."""
    def probe():
        try:
            status, _, _ = origin.request("GET", HEALTH_PATH)
            return status, None
        except (OSError, ValueError, http.client.HTTPException) as exception:
            return None, type(exception).__name__
    return probe


class ColdSpareMonitor:
    """Detecta la caída del activo y arranca una sola vez el repuesto frío."""

    def __init__(self, probe, activate, log: EventLog, *, interval=2.0, threshold=3,
                 restore_timeout=120.0, sleep=time.sleep, monotonic=time.monotonic):
        if threshold < 1 or interval <= 0 or restore_timeout <= 0:
            raise ValueError("threshold, interval y restore_timeout deben ser positivos")
        self.probe, self.activate, self.log = probe, activate, log
        self.interval, self.threshold = interval, threshold
        self.restore_timeout = restore_timeout
        self.sleep, self.monotonic = sleep, monotonic

    def run(self) -> int:
        failures = 0
        activated_at = None
        self.log.write("watching", interval_s=self.interval, threshold=self.threshold)
        while True:
            status, error = self.probe()
            state = classify(status, error)
            if activated_at is not None:
                if state == "ok":
                    elapsed = round(self.monotonic() - activated_at, 3)
                    self.log.write("restored", status=status,
                                   seconds_since_activation=elapsed)
                    return 0
                if self.monotonic() - activated_at > self.restore_timeout:
                    self.log.write("restore_timeout", state=state, status=status, error=error)
                    return 1
                self.log.write("waiting_for_spare", state=state, status=status, error=error)
            elif state == "unreachable":
                failures += 1
                self.log.write("probe_failed", attempt=failures, status=status, error=error)
                if failures >= self.threshold:
                    self.log.write("fault_detected", consecutive_failures=failures)
                    self.log.write("spare_activation_started", service=SPARE)
                    try:
                        self.activate()
                    except Exception as exception:  # noqa: BLE001  (se registra y se sale)
                        self.log.write("spare_activation_failed", service=SPARE,
                                       error=str(exception)[-300:])
                        return 1
                    self.log.write("spare_activation_finished", service=SPARE)
                    activated_at = self.monotonic()
            else:
                if failures:
                    self.log.write("probe_recovered", state=state, status=status,
                                   after_failures=failures)
                elif state != "ok":
                    self.log.write("probe_ignored", state=state, status=status)
                failures = 0
            self.sleep(self.interval)


def wait_for_health(probe, log: EventLog, timeout: float, *, interval=1.0,
                    sleep=time.sleep, monotonic=time.monotonic) -> bool:
    deadline = monotonic() + timeout
    while monotonic() < deadline:
        status, error = probe()
        if classify(status, error) == "ok":
            log.write("health_ok", status=status)
            return True
        sleep(interval)
    log.write("health_timeout")
    return False


def prepare(stack, log: EventLog) -> int:
    log.write("prepare_started", service=SPARE)
    run(compose_command(stack, "create", "--build", SPARE), stdout=None)
    states = service_states(stack.project)
    log.write("prepare_finished", states=states)
    if states[SPARE] not in INACTIVE_STATES:
        raise Lab05Error(f"{SPARE} quedó en estado {states[SPARE]!r}; debe estar inactivo")
    return 0


def watch(stack, origin: Origin, log: EventLog, args) -> int:
    states = service_states(stack.project)
    log.write("baseline", states=states)
    if states[ACTIVE] != "running":
        raise Lab05Error(f"el activo {ACTIVE} no está en ejecución ({states[ACTIVE]})")
    if states[SPARE] not in INACTIVE_STATES:
        raise Lab05Error(f"{SPARE} debe estar creado y detenido (está {states[SPARE]!r}); "
                         "ejecute el subcomando prepare")

    def activate():
        run(compose_command(stack, "up", "--detach", "--no-deps", "--no-build",
                            "--no-recreate", SPARE))

    monitor = ColdSpareMonitor(health_probe(origin), activate, log, interval=args.interval,
                               threshold=args.threshold, restore_timeout=args.restore_timeout)
    try:
        result = monitor.run()
    except KeyboardInterrupt:
        log.write("stopped")
        return 130
    log.write("final_states", states=service_states(stack.project))
    return result


def failback(stack, origin: Origin, log: EventLog, timeout: float) -> int:
    log.write("failback_started", states=service_states(stack.project))
    run(compose_command(stack, "up", "--detach", "--no-deps", "--no-build", ACTIVE))
    if not wait_for_health(health_probe(origin), log, timeout):
        return 1
    run(compose_command(stack, "stop", SPARE))
    log.write("failback_finished", states=service_states(stack.project))
    return 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    add_stack_arguments(parser)
    parser.add_argument("--connect", help="Dirección a la que conectar (p. ej. 127.0.0.1) "
                        "conservando el nombre de PUBLIC_API_ORIGIN para TLS")
    parser.add_argument("--log", type=Path, help="Archivo JSONL (por defecto, en .local/lab06)")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("prepare", help="Crea el repuesto sin arrancarlo")
    commands.add_parser("status", help="Estado del activo y del repuesto")
    watcher = commands.add_parser("watch", help="Vigila el activo y arranca el repuesto")
    watcher.add_argument("--interval", type=float, default=2.0)
    watcher.add_argument("--threshold", type=int, default=3)
    watcher.add_argument("--restore-timeout", type=float, default=120.0)
    back = commands.add_parser("failback", help="Vuelve manualmente al activo original")
    back.add_argument("--timeout", type=float, default=120.0)
    args = parser.parse_args(argv)

    try:
        stack = Stack(args.stack_dir, args.local_dir)
        if args.command == "status":
            EventLog().write("status", states=service_states(stack.project))
            return 0
        log = EventLog(args.log or private_log_path(stack, "cold-spare"))
        origin = Origin(stack.api_origin, stack.ca_file, args.connect, timeout=2)
        if args.command == "prepare":
            return prepare(stack, log)
        if args.command == "watch":
            return watch(stack, origin, log, args)
        return failback(stack, origin, log, args.timeout)
    except Lab05Error as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
