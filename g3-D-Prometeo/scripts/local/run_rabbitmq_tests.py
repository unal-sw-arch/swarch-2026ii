#!/usr/bin/env python3
"""Arnes de aceptacion aislado de P1 (broker RabbitMQ).

Ejecuta de cero, con recursos nuevos por corrida:

  1. suite unitaria del arnes (sin Docker, sin broker);
  2. material TLS y credenciales propios con `prepare_dev.py`;
  3. imagen de pruebas `prometeo-p1-<run_id>-tests`;
  4. solo el servicio `rabbitmq` del Compose con `--no-deps`;
  5. healthcheck, provision idempotente y fases (a)-(d);
  6. manifiesto saneado en `<PROMETEO_LOCAL_DIR>/manifest.json`.

Por defecto no limpia: deja contenedor, red, volumen y directorio para
revision. `--cleanup` elimina unicamente los recursos de esta corrida e imprime
cada eliminacion. Nunca ejecuta `down` sobre otro proyecto.

Uso:
  python3 -B scripts/local/run_rabbitmq_tests.py
  python3 -B scripts/local/run_rabbitmq_tests.py --cleanup
"""
import argparse
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
import rabbitmq_test_resources as orchestration  # noqa: E402
import rabbitmq_test_support as support  # noqa: E402


def arguments(argv=None):
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cleanup", action="store_true",
                        help="elimina al terminar solo los recursos de esta corrida")
    parser.add_argument("--base-dir", type=Path, default=support.RESOURCE_BASE,
                        help="base de PROMETEO_LOCAL_DIR (por defecto /tmp/opencode)")
    return parser.parse_args(argv)


def show(step, secrets):
    print(f"  [{step.name}] código {step.exit_code} en {step.duration_seconds:.1f}s")
    output = support.redact_text(
        (step.stdout or "") + (step.stderr or ""), secrets).strip()
    for line in output.splitlines():
        print(f"    {line}")


def record(manifest, step, secrets):
    manifest["phases"].append(step.manifest(secrets))
    show(step, secrets)
    return step


def phase(manifest, resources, module, **options):
    """Registra y muestra la fase antes de decidir si falló."""
    step = record(manifest, orchestration.run_phase(resources, module, **options),
                  resources.secrets)
    return orchestration.require(step, resources.secrets)


def unit_environment():
    environment = orchestration.clean_environment()
    environment.pop(support.IT_VARIABLE, None)
    return environment


def run_unit_suite():
    return orchestration.invoke("unit_tests", [
        sys.executable, "-B", "-m", "unittest", "discover",
        "-s", "infrastructure/rabbitmq/tests", "-p", "test_*.py", "-v",
    ], timeout=300, env=unit_environment())


def base_manifest(resources):
    return {
        "schema": 1,
        "harness": "prometeo-p1-rabbitmq-acceptance",
        "started_at": orchestration.utcnow(),
        "status": "running",
        "resources": resources.manifest(),
        "compose_file": str(orchestration.COMPOSE_FILE),
        "isolation": {
            "project": resources.project,
            "network": resources.network,
            "volume": resources.volume,
            "local_dir": str(resources.directory),
            "shell_environment_filtered": list(orchestration.INHERITED_PREFIXES),
            "host_ports": "ninguno; el broker y las pruebas solo usan la red del proyecto",
        },
        "images": {},
        "containers": {},
        "topology": {},
        "marker": {
            "body": support.marker_body(resources.run_id),
            "delivery_mode": 2,
            "queue": support.SMOKE_QUEUE,
            "interpretation": ("sobrevive a un reinicio ordenado con el mismo "
                               "volumen; no demuestra exactly-once ni entrega garantizada"),
        },
        "phases": [],
        "cleanup": {"requested": False, "performed": False, "actions": []},
        "failure": None,
    }


def record_images(manifest, resources, broker):
    reference = broker["image_reference"]
    manifest["images"] = {
        "rabbitmq": orchestration.image_report(resources, reference),
        "python_base": orchestration.image_report(resources, "python:3.11-slim"),
        "tests": orchestration.image_report(resources, resources.image_tag),
    }


def assert_isolation(manifest, resources, broker):
    if broker["project"] != resources.project:
        raise orchestration.CommandError("el broker no pertenece al proyecto de la corrida")
    if broker["published_host_ports"]:
        raise orchestration.CommandError("el broker publicó puertos al host")
    if broker["networks"] != [resources.network]:
        raise orchestration.CommandError(
            f"red inesperada del broker: {broker['networks']}")
    manifest["isolation"]["broker_networks"] = broker["networks"]
    manifest["isolation"]["published_host_ports"] = broker["published_host_ports"]


def run_phases(manifest, resources):
    """Fases (a)-(d) con el marcador y las instantaneas en el orden aprobado."""
    phase(manifest, resources, "test_rabbitmq_transport")
    phase(manifest, resources, "test_rabbitmq_amqp")
    phase(manifest, resources, "test_rabbitmq_before_restart",
          state_read_only=False)
    before, steps = orchestration.snapshot(resources, "before")
    for step in steps:
        record(manifest, step, resources.secrets)
    return before


def restart_and_verify(manifest, resources, container, before):
    record(manifest, orchestration.restart_broker(resources, container),
           resources.secrets)
    record(manifest, orchestration.wait_healthy(resources, container),
           resources.secrets)
    after, steps = orchestration.snapshot(resources, "after")
    for step in steps:
        record(manifest, step, resources.secrets)
    differences = support.topology_differences(before, after)
    manifest["topology"] = {
        "equal_before_after": not differences,
        "differences": differences,
        "gaps_after": support.topology_gaps(after),
    }
    phase(manifest, resources, "test_rabbitmq_after_restart")
    if differences:
        raise orchestration.CommandError(
            "la topología, usuarios o ACL cambiaron tras el reinicio")


def run(args):
    resources = orchestration.create(args.base_dir)
    manifest = base_manifest(resources)
    manifest["cleanup"]["requested"] = bool(args.cleanup)
    status, failure, container = "failed", None, None
    print(f"Corrida P1: proyecto={resources.project} directorio={resources.directory}")
    try:
        record(manifest, orchestration.require(
            run_unit_suite(), resources.secrets), resources.secrets)
        record(manifest, orchestration.prepare_material(resources), resources.secrets)
        record(manifest, orchestration.build_test_image(resources), resources.secrets)

        started, container = orchestration.broker_up(resources)
        record(manifest, started, resources.secrets)
        record(manifest, orchestration.wait_healthy(resources, container),
               resources.secrets)
        broker = orchestration.container_report(resources, container)
        assert_isolation(manifest, resources, broker)
        record_images(manifest, resources, broker)

        for step in orchestration.provision(resources):
            record(manifest, step, resources.secrets)
            orchestration.require(step, resources.secrets)

        before = run_phases(manifest, resources)
        restart_and_verify(manifest, resources, container, before)
        status = "passed"
    except Exception as error:  # noqa: BLE001 - el manifiesto debe registrarse siempre
        failure = support.redact_text(f"{type(error).__name__}: {error}",
                                      resources.secrets)
    finally:
        manifest["finished_at"] = orchestration.utcnow()
        manifest["status"] = status
        manifest["failure"] = failure
        if container is not None:
            try:
                manifest["containers"]["broker"] = orchestration.container_report(
                    resources, container)
            except Exception as error:  # noqa: BLE001
                manifest["containers"]["broker"] = {
                    "error": support.redact_text(str(error), resources.secrets)}
        manifest["cleanup"]["performed"] = False
        path, clean = write_manifest(resources, manifest)
        print_summary(resources, clean, path)
        if args.cleanup:
            print("Manifiesto impreso; el directorio se elimina con --cleanup.")
            print(json.dumps(clean, indent=2, sort_keys=True))
            try:
                manifest["cleanup"]["actions"] = orchestration.cleanup(resources)
                print("Limpieza completada para esta corrida.")
            except support.HarnessError as error:
                print(f"No se limpió: {support.redact_text(str(error), resources.secrets)}")
                status = "failed"
    return 0 if status == "passed" else 1


def write_manifest(resources, manifest):
    if not resources.directory.is_dir():
        clean = support.sanitize_manifest(manifest, resources.secrets)
        return None, clean
    return orchestration.write_manifest(resources, manifest)


def print_summary(resources, manifest, path):
    print("")
    print(f"Resultado: {manifest['status']}")
    if manifest["failure"]:
        print(f"Fallo: {manifest['failure']}")
    print(f"Proyecto Compose: {resources.project}")
    print(f"Directorio: {resources.directory}")
    print(f"Manifiesto: {path if path else 'no escrito (falló antes de preparar)'}")
    if path:
        if manifest["cleanup"]["requested"]:
            print("Recursos: se eliminan a continuación por --cleanup")
        else:
            print(f"Contenedor y volumen conservados: {resources.project}-rabbitmq-1, "
                  f"{resources.volume}")
            print(f"Red conservada: {resources.network}")


def main(argv=None):
    args = arguments(argv)
    return run(args)


if __name__ == "__main__":
    sys.exit(main())
