"""Orquestación en el host del arnés de aceptación P1 (broker RabbitMQ).

Crea recursos nuevos y aislados por corrida, levanta solo el servicio
`rabbitmq` con Compose, espera el healthcheck, provisiona usuarios/ACL con el
script aprobado y ejecuta las fases dentro de la red del proyecto. No publica
puertos al host ni reutiliza `.local/` ni contenedores ajenos.

La limpieza es opt-in (`--cleanup`), se limita al proyecto
`prometeo-p1-<run_id>` y exige el marcador `.harness.json` de esta corrida.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
TESTS_DIR = ROOT / "infrastructure" / "rabbitmq" / "tests"
COMPOSE_FILE = ROOT / "docker-compose.yml"
PREPARE_DEV = ROOT / "scripts" / "local" / "prepare_dev.py"
PROVISION = ROOT / "scripts" / "local" / "provision_rabbitmq.py"

sys.path.insert(0, str(TESTS_DIR))
import rabbitmq_test_support as support  # noqa: E402


class CommandError(support.HarnessError):
    """Una orden del host falló; el mensaje ya está saneado."""


def utcnow():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def tail(text, limit=600):
    text = (text or "").strip()
    return text[-limit:] if len(text) > limit else text


@dataclass(frozen=True)
class Step:
    name: str
    command: tuple
    exit_code: int
    duration_seconds: float
    stdout: str = ""
    stderr: str = ""

    def manifest(self, secrets=()):
        return support.sanitize_manifest({
            "name": self.name,
            "command": list(self.command),
            "exit_code": self.exit_code,
            "status": "passed" if self.exit_code == 0 else "failed",
            "duration_seconds": round(self.duration_seconds, 3),
            "stdout_tail": tail(self.stdout),
            "stderr_tail": tail(self.stderr),
        }, secrets)


@dataclass
class Resources:
    run_id: str
    project: str
    directory: Path
    state_dir: Path
    image_tag: str
    base: Path
    secrets: tuple = field(default_factory=tuple)

    @property
    def env_file(self):
        return self.directory / "dev.env"

    @property
    def credentials_file(self):
        return self.directory / "rabbitmq" / "credentials.env"

    @property
    def ca_file(self):
        return self.directory / "tls" / "rabbitmq" / "ca.crt"

    @property
    def network(self):
        return f"{self.project}_messaging"

    @property
    def volume(self):
        return f"{self.project}_rabbitmq_data"

    def manifest(self):
        return support.sanitize_manifest({
            "run_id": self.run_id,
            "project": self.project,
            "directory": str(self.directory),
            "state_directory": str(self.state_dir),
            "image_tag": self.image_tag,
            "network": self.network,
            "volume": self.volume,
            "dev_env": str(self.env_file),
            "credentials_file": str(self.credentials_file),
            "ca_file": str(self.ca_file),
        }, self.secrets)


def create(base=support.RESOURCE_BASE, run_id=None):
    """Reserva nombres nuevos; no crea todavía el directorio ni contenedores."""
    base = Path(base)
    run_id = support.new_run_id(run_id)
    project = support.project_name(run_id)
    directory = support.resource_directory(run_id, base)
    support.validate_resource_directory(directory, run_id, base)
    if directory.exists() or directory.is_symlink():
        raise CommandError(f"el directorio de la corrida ya existe: {directory}")
    if not base.is_dir():
        raise CommandError(f"falta el directorio base {base}")
    return Resources(
        run_id=run_id,
        project=project,
        directory=directory,
        state_dir=directory / "state",
        image_tag=f"{project}-tests",
        base=base,
    )


INHERITED_PREFIXES = ("PROMETEO_", "POSTGRES_", "PUBLIC_", "JWT_", "DPOP_", "COMPOSE_")


def clean_environment():
    """Copia del entorno sin variables que puedan desviar el material o el proyecto.

    Compose da prioridad al entorno del shell sobre `--env-file`; limpiarlo es
    lo que garantiza que esta corrida no use `.local/` ni otro proyecto.
    """
    environment = os.environ.copy()
    for name in list(environment):
        if name.startswith(INHERITED_PREFIXES):
            del environment[name]
    return environment


def invoke(name, command, *, timeout=600, env=None):
    """Ejecuta y captura; un código distinto de cero lo decide el llamador."""
    command = [str(part) for part in command]
    started = time.monotonic()
    try:
        completed = subprocess.run(
            command, cwd=str(ROOT), capture_output=True, text=True,
            timeout=timeout, env=env or clean_environment())
    except FileNotFoundError as error:
        raise CommandError(f"{name}: ejecutable no encontrado: {command[0]}") from error
    except subprocess.TimeoutExpired as error:
        raise CommandError(f"{name}: tiempo agotado ({timeout}s)") from error
    return Step(name, tuple(command), completed.returncode,
                time.monotonic() - started, completed.stdout, completed.stderr)


def require(step, secrets=()):
    if step.exit_code != 0:
        detail = support.redact_text(tail(step.stderr or step.stdout), secrets)
        raise CommandError(
            f"{step.name} falló con código {step.exit_code}: {detail}")
    return step


def docker(*arguments):
    return ["docker", *arguments]


def compose_argv(resources, *arguments):
    return [
        "docker", "compose",
        "--file", str(COMPOSE_FILE),
        "--env-file", str(resources.env_file),
        "--project-name", resources.project,
        *arguments,
    ]


def prepare_material(resources):
    """prepare_dev.py genera material nuevo bajo el directorio de la corrida."""
    step = invoke("prepare_dev", [
        sys.executable, "-B", str(PREPARE_DEV),
        "--host", "localhost", "--output-dir", str(resources.directory),
    ], timeout=240)
    require(step)
    environment = support.read_env_file(resources.env_file)
    if Path(environment.get("PROMETEO_LOCAL_DIR", "")) != resources.directory:
        raise CommandError("prepare_dev no apuntó PROMETEO_LOCAL_DIR a la corrida")
    for path, mode in ((resources.directory, 0o700), (resources.env_file, 0o600),
                       (resources.credentials_file, 0o600)):
        if path.is_symlink() or stat.S_IMODE(path.stat().st_mode) != mode:
            raise CommandError(f"permisos inesperados en {path.name}")
    resources.state_dir.mkdir(mode=0o700)
    resources.state_dir.chmod(0o700)
    record = resources.directory / ".harness.json"
    record.write_text(json.dumps({
        "run_id": resources.run_id,
        "project": resources.project,
        "created_at": utcnow(),
    }, sort_keys=True) + "\n")
    record.chmod(0o600)
    resources.secrets = support.credential_secrets(resources.credentials_file)
    return step


def build_test_image(resources):
    return require(invoke("build_tests_image", [
        "docker", "build", "--tag", resources.image_tag, str(TESTS_DIR),
    ], timeout=1800), resources.secrets)


def broker_up(resources):
    """Arranca solo rabbitmq con --no-deps y comprueba que el contenedor es propio."""
    started = invoke("broker_up", compose_argv(
        resources, "up", "--detach", "--no-deps", "rabbitmq"), timeout=300)
    require(started, resources.secrets)
    listed = require(invoke("broker_ps", compose_argv(
        resources, "ps", "--quiet", "rabbitmq"), timeout=60), resources.secrets)
    identifiers = listed.stdout.split()
    if len(identifiers) != 1:
        raise CommandError(f"se esperaba un contenedor rabbitmq y hay {len(identifiers)}")
    container = identifiers[0]
    labels = json.loads(require(invoke(
        "broker_labels", docker("inspect", "--format", "{{json .Config.Labels}}",
                                container), timeout=60), resources.secrets).stdout)
    if labels.get("com.docker.compose.project") != resources.project:
        raise CommandError("el contenedor no pertenece al proyecto de esta corrida")
    if labels.get("com.docker.compose.service") != "rabbitmq":
        raise CommandError("el contenedor no es el servicio rabbitmq")
    return started, container


def wait_healthy(resources, container, timeout=300):
    """Espera running+healthy; el healthcheck real es rabbitmq-diagnostics ping."""
    started = time.monotonic()
    observed = ""
    deadline = started + timeout
    template = ("{{.State.Status}}|"
                "{{if .State.Health}}{{.State.Health.Status}}{{else}}sin-healthcheck{{end}}")
    while time.monotonic() < deadline:
        probe = invoke("wait_healthy", docker(
            "inspect", "--format", template, container), timeout=60)
        if probe.exit_code == 0:
            observed = probe.stdout.strip()
            if observed == "running|healthy":
                return Step("wait_healthy", probe.command, 0,
                            time.monotonic() - started, observed, "")
        time.sleep(2)
    raise CommandError(f"el broker no llegó a healthy en {timeout}s ({observed})")


def provision(resources):
    command = [
        sys.executable, "-B", str(PROVISION),
        "--local-dir", str(resources.directory),
        "--compose-file", str(COMPOSE_FILE),
        "--project-name", resources.project,
    ]
    applied = invoke("provision", command, timeout=240)
    checked = invoke("provision_check", [*command, "--check"], timeout=240)
    return [applied, checked]


SNAPSHOT_COMMANDS = {
    "vhosts": ("list_vhosts", "--formatter", "json", "name"),
    "users": ("list_users", "--formatter", "json"),
    "permissions": ("list_permissions", "--formatter", "json", "-p", support.VHOST),
    "exchanges": ("list_exchanges", "--formatter", "json", "-p", support.VHOST,
                  "name", "type", "durable", "auto_delete", "internal"),
    "queues": ("list_queues", "--formatter", "json", "-p", support.VHOST,
               "name", "type", "durable", "auto_delete", "arguments"),
    "bindings": ("list_bindings", "--formatter", "json", "-p", support.VHOST,
                 "source_name", "destination_name", "destination_kind",
                 "routing_key", "arguments"),
}


def snapshot(resources, label):
    """Captura topología, usuarios y ACL con rabbitmqctl; fuera de AMQP."""
    raw, steps = {}, []
    for section, arguments in SNAPSHOT_COMMANDS.items():
        step = require(invoke(f"snapshot_{label}_{section}", compose_argv(
            resources, "exec", "-T", "rabbitmq", "rabbitmqctl", *arguments),
            timeout=120), resources.secrets)
        raw[section] = step.stdout
        steps.append(step)
    normalized = support.build_snapshot(raw)
    path = resources.state_dir / f"topology-{label}.json"
    path.write_text(json.dumps(normalized, indent=2, sort_keys=True) + "\n")
    path.chmod(0o600)
    return normalized, steps


def restart_broker(resources, container):
    return require(invoke("broker_restart", docker("restart", container),
                          timeout=180), resources.secrets)


def phase_argv(resources, module, state_read_only=True):
    environment = {
        "PROMETEO_RABBITMQ_IT": "1",
        "PROMETEO_P1_RUN_ID": resources.run_id,
        "PROMETEO_P1_HOST": support.HOST,
        "PROMETEO_P1_PORT": str(support.PORT),
        "PROMETEO_P1_VHOST": support.VHOST,
        "PROMETEO_P1_CA_FILE": "/tls/ca.crt",
        "PROMETEO_P1_CREDENTIALS_FILE": "/creds/credentials.env",
        "PROMETEO_P1_MARKER": support.marker_body(resources.run_id),
        "PROMETEO_P1_STATE_DIR": "/state",
        "PROMETEO_P1_SNAPSHOT_BEFORE": "/state/topology-before.json",
        "PROMETEO_P1_SNAPSHOT_AFTER": "/state/topology-after.json",
        "PYTHONDONTWRITEBYTECODE": "1",
    }
    state_mount = (f"type=bind,source={resources.state_dir},target=/state"
                   + (",readonly" if state_read_only else ""))
    command = [
        "docker", "run", "--rm",
        "--network", resources.network,
        "--user", f"{os.getuid()}:{os.getgid()}",
        "--read-only", "--tmpfs", "/tmp:rw,size=32m",
        "--mount", f"type=bind,source={resources.ca_file},target=/tls/ca.crt,readonly",
        "--mount", ("type=bind,source=" + str(resources.credentials_file)
                    + ",target=/creds/credentials.env,readonly"),
        "--mount", state_mount,
    ]
    for key, value in environment.items():
        command.extend(["--env", f"{key}={value}"])
    command.extend([resources.image_tag, module, "-v"])
    return command


def run_phase(resources, module, *, state_read_only=True, timeout=300):
    return invoke(module, phase_argv(resources, module, state_read_only),
                  timeout=timeout)


def image_report(resources, reference):
    step = require(invoke("image_inspect", docker(
        "image", "inspect", reference), timeout=60), resources.secrets)
    data = json.loads(step.stdout)[0]
    return {
        "reference": reference,
        "id": data.get("Id"),
        "repo_digests": sorted(data.get("RepoDigests") or []),
        "size_bytes": data.get("Size"),
    }


def container_report(resources, container):
    step = require(invoke("container_inspect", docker("inspect", container),
                          timeout=60), resources.secrets)
    data = json.loads(step.stdout)[0]
    labels = (data.get("Config") or {}).get("Labels") or {}
    state = data.get("State") or {}
    health = (state.get("Health") or {}).get("Status")
    return {
        "id": data.get("Id"),
        "name": (data.get("Name") or "").lstrip("/"),
        "image_reference": (data.get("Config") or {}).get("Image"),
        "image_id": data.get("Image"),
        "project": labels.get("com.docker.compose.project"),
        "service": labels.get("com.docker.compose.service"),
        "status": state.get("Status"),
        "health": health,
        "published_host_ports": (data.get("HostConfig") or {}).get("PortBindings") or {},
        "networks": sorted(((data.get("NetworkSettings") or {}).get("Networks") or {})),
        "mounts": [
            {"type": mount.get("Type"), "name": mount.get("Name"),
             "destination": mount.get("Destination"), "read_write": mount.get("RW")}
            for mount in data.get("Mounts") or []
        ],
    }


def write_manifest(resources, manifest):
    clean = support.sanitize_manifest(manifest, resources.secrets)
    path = resources.directory / "manifest.json"
    path.write_text(json.dumps(clean, indent=2, sort_keys=True) + "\n")
    path.chmod(0o600)
    return path, clean


def cleanup(resources, log=print):
    """Elimina solo lo creado por esta corrida, con guardas de propiedad."""
    support.validate_resource_directory(resources.directory, resources.run_id,
                                        resources.base)
    record = resources.directory / ".harness.json"
    if not record.is_file() or record.is_symlink():
        raise CommandError("no se limpia: falta el marcador de esta corrida")
    ownership = json.loads(record.read_text())
    if (ownership.get("run_id") != resources.run_id
            or ownership.get("project") != resources.project):
        raise CommandError("no se limpia: el marcador no corresponde a esta corrida")
    actions = []
    log(f"Se elimina: contenedor, red y volumen del proyecto {resources.project}")
    down = invoke("cleanup_compose_down", compose_argv(
        resources, "down", "--volumes", "--remove-orphans"), timeout=240)
    actions.append(down.manifest(resources.secrets))
    if down.exit_code != 0:
        raise CommandError("no se pudo detener el proyecto de esta corrida")

    log(f"Se elimina: imagen {resources.image_tag}")
    removed = invoke("cleanup_image", docker("image", "rm", resources.image_tag),
                     timeout=120)
    actions.append(removed.manifest(resources.secrets))
    if removed.exit_code != 0:
        log(f"Aviso: la imagen no se eliminó (código {removed.exit_code})")

    log(f"Se elimina: directorio {resources.directory}")
    shutil.rmtree(resources.directory)
    return actions
