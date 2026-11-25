"""Pruebas de provision_rabbitmq.py con un runner falso (sin Docker).

La prueba de integración solo se ejecuta con `PROMETEO_RABBITMQ_IT=1` y exige
las variables obligatorias `PROMETEO_RABBITMQ_IT_LOCAL_DIR` y
`PROMETEO_RABBITMQ_IT_PROJECT_NAME` apuntando a una corrida del arnés:
`.../p1-rabbitmq-<run_id>` y `prometeo-p1-<run_id>`. Nunca usa `.local/` ni un
proyecto compartido; si faltan las variables se omite. Escribe usuarios y ACL
reales en `prometeo-p1-lab`, por lo que no se ejecuta por defecto.
"""
from collections import namedtuple
from contextlib import redirect_stderr, redirect_stdout
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest


sys.path.insert(0, str(Path(__file__).resolve().parent))
import provision_rabbitmq  # noqa: E402

SCRIPT = Path(__file__).with_name("provision_rabbitmq.py")
IT_VARIABLE = "PROMETEO_RABBITMQ_IT"
IT_LOCAL_DIR_VARIABLE = "PROMETEO_RABBITMQ_IT_LOCAL_DIR"
IT_PROJECT_VARIABLE = "PROMETEO_RABBITMQ_IT_PROJECT_NAME"
RUN_DIRECTORY_PATTERN = re.compile(r"^p1-rabbitmq-([a-z0-9][a-z0-9-]{3,31})$")
PROJECT_PATTERN = re.compile(r"^prometeo-p1-([a-z0-9][a-z0-9-]{3,31})$")
CLIENT = provision_rabbitmq.CLIENT
WORKER = provision_rabbitmq.WORKER
VHOST = provision_rabbitmq.VHOST
PERMISSIONS = provision_rabbitmq.PERMISSIONS
SECRETS = {CLIENT: "c" * 32, WORKER: "0" * 32}
CREDENTIALS = (
    f"PROMETEO_RABBITMQ_CLIENT_USER={CLIENT}\n"
    f"PROMETEO_RABBITMQ_CLIENT_PASSWORD={SECRETS[CLIENT]}\n"
    f"PROMETEO_RABBITMQ_WORKER_USER={WORKER}\n"
    f"PROMETEO_RABBITMQ_WORKER_PASSWORD={SECRETS[WORKER]}\n"
)
Result = namedtuple("Result", "returncode stdout stderr")


def integration_environment(environ):
    """Destino de integración o None si faltan las variables obligatorias."""
    local_dir = environ.get(IT_LOCAL_DIR_VARIABLE, "")
    project = environ.get(IT_PROJECT_VARIABLE, "")
    if not local_dir or not project:
        return None
    return integration_target(local_dir, project)


def integration_target(local_dir, project):
    """Exige el par exacto de una corrida del arnés; rechaza recursos compartidos.

    El directorio debe ser `.../p1-rabbitmq-<run_id>` con `dev.env` y
    credenciales, y el proyecto `prometeo-p1-<mismo run_id>`. `.local/` y
    cualquier proyecto ajeno al arnés fallan, no se omiten.
    """
    directory = Path(local_dir)
    if not directory.is_absolute() or directory.is_symlink():
        raise ValueError("local-dir de integración debe ser absoluto y no simbólico")
    if ".local" in directory.parts:
        raise ValueError("local-dir de integración no puede ser .local")
    directory_match = RUN_DIRECTORY_PATTERN.fullmatch(directory.name)
    if directory_match is None:
        raise ValueError("local-dir debe terminar en p1-rabbitmq-<run_id>")
    run_id = directory_match.group(1)
    project_match = PROJECT_PATTERN.fullmatch(project)
    if project_match is None or project_match.group(1) != run_id:
        raise ValueError("project-name debe ser prometeo-p1-<mismo run_id>")
    if not (directory / "dev.env").is_file():
        raise ValueError("falta dev.env en el local-dir de integración")
    if not (directory / "rabbitmq" / "credentials.env").is_file():
        raise ValueError("faltan credenciales en el local-dir de integración")
    marker = directory / ".harness.json"
    if marker.is_symlink() or not marker.is_file():
        raise ValueError("falta el marcador .harness.json de la corrida")
    try:
        ownership = json.loads(marker.read_text())
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError("marcador de corrida inválido") from error
    if (not isinstance(ownership, dict)
            or ownership.get("run_id") != run_id
            or ownership.get("project") != project):
        raise ValueError("el marcador no corresponde a esta corrida")
    return directory, project


def ok(text=""):
    return Result(0, text, "")


def fail(message="error", code=1):
    return Result(code, "", message)


class FakeBroker:
    """Simula `docker compose exec -T rabbitmq ...` y la tabla de rabbitmqctl."""

    def __init__(self, vhosts=(), users=None, permissions=None, passwords=None):
        self.vhosts = set(vhosts)
        self.users = {user: tags for user, tags in (users or {}).items()}
        self.permissions = {name: dict(rows) for name, rows in (permissions or {}).items()}
        self.passwords = dict(passwords or {})
        self.argv = []
        self.stdin = []
        self.mutations = []
        self.fail_on = {}

    def run(self, argv, stdin=None):
        self.argv.append(list(argv))
        self.stdin.append(stdin)
        assert argv[:2] == ["docker", "compose"], argv
        payload = argv[argv.index("exec") + 3:]
        if payload[0] == "sh":
            return self._secret(payload[-2], payload[-1], (stdin or "").rstrip("\n"))
        return self._ctl(payload[1:])

    def _secret(self, command, user, secret):
        if command in self.fail_on:
            code, message = self.fail_on[command]
            return fail(message, code)
        if command == "authenticate_user":
            return ok() if self.passwords.get(user) == secret else fail("auth", 70)
        self.mutations.append((command, user))
        if command == "add_user":
            if user in self.users:
                return fail("user exists", 70)
            self.users[user] = ""
        elif user not in self.users:
            return fail(f"user {user} not found", 70)
        self.passwords[user] = secret
        return ok()

    def _ctl(self, args):
        command, rest = args[0], args[1:]
        if command in self.fail_on:
            code, message = self.fail_on[command]
            return fail(message, code)
        vhost = rest[rest.index("-p") + 1] if "-p" in rest else "/"
        if command == "list_vhosts":
            return ok("name\n" + "".join(f"{name}\n" for name in sorted(self.vhosts)))
        if command == "list_users":
            rows = "".join(
                f"{user}\t[{tags.strip(', ')}]\n" if tags.strip(", ") else f"{user}\t[]\n"
                for user, tags in self.users.items())
            return ok("user\ttags\n" + rows)
        if command == "list_permissions":
            rows = "".join(f"{user}\t{cfg}\t{wr}\t{rd}\n" for user, (cfg, wr, rd) in
                           sorted(self.permissions.get(vhost, {}).items()))
            return ok("user\tconfigure\twrite\tread\n" + rows)
        if command == "add_vhost":
            if rest[0] in self.vhosts:
                return fail("vhost already exists", 70)
            self.mutations.append((command, rest[0]))
            self.vhosts.add(rest[0])
            return ok()
        if command == "set_user_tags":
            user = rest[0]
            if user not in self.users:
                return fail("no user", 70)
            tags = "".join(rest[1:])
            self.mutations.append((command, user, tags))
            self.users[user] = tags
            return ok()
        if command == "set_permissions":
            position = rest.index("-p")
            target, *regexes = rest[position + 2:]
            if target not in self.users:
                return fail("no user", 70)
            self.mutations.append((command, vhost, target, *regexes))
            self.permissions.setdefault(vhost, {})[target] = tuple(regexes)
            return ok()
        if command == "delete_user":
            user = rest[0]
            if user not in self.users:
                return fail("no user", 70)
            self.mutations.append((command, user))
            del self.users[user]
            self.passwords.pop(user, None)
            for rows in self.permissions.values():
                rows.pop(user, None)
            return ok()
        return fail(f"unexpected {command}", 64)


class ProvisionTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        root = Path(self.temporary.name)
        self.local = root / ".local"
        self.local.mkdir(mode=0o700)
        (self.local / "dev.env").write_text("COMPOSE_PROJECT_NAME=prometeotest\n")
        (self.local / "dev.env").chmod(0o600)
        self.compose = root / "docker-compose.yml"
        self.compose.write_text("name: prometeotest\nservices: {}\n")
        self.credentials = self.local / "rabbitmq/credentials.env"
        self.credentials.parent.mkdir(mode=0o700)
        self.write_credentials(CREDENTIALS)
        self.broker = FakeBroker()
        self.base = ["--local-dir", str(self.local), "--compose-file", str(self.compose)]

    def tearDown(self):
        self.temporary.cleanup()

    def write_credentials(self, text, mode=0o600):
        self.credentials.write_text(text)
        self.credentials.chmod(mode)

    def invoke(self, *extra):
        output, errors = io.StringIO(), io.StringIO()
        with redirect_stdout(output), redirect_stderr(errors):
            code = provision_rabbitmq.main([*self.base, *extra], runner=self.broker.run)
        return code, output.getvalue(), errors.getvalue()

    def provisioned(self, guest=False):
        users = {CLIENT: "", WORKER: ""}
        if guest:
            users["guest"] = "administrator"
        return FakeBroker(vhosts={VHOST}, users=users,
                          permissions={VHOST: dict(PERMISSIONS)},
                          passwords=dict(SECRETS))

    def assert_expected_state(self, broker):
        self.assertEqual(broker.vhosts, {VHOST})
        self.assertEqual(broker.users, {CLIENT: "", WORKER: ""})
        self.assertEqual(broker.permissions[VHOST], dict(PERMISSIONS))
        self.assertEqual(broker.passwords, SECRETS)

    def test_initial_provisioning_creates_exact_state(self):
        self.broker.users["guest"] = "administrator"
        code, out, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assert_expected_state(self.broker)
        commands = [mutation[0] for mutation in self.broker.mutations]
        self.assertEqual(commands, ["add_vhost", "add_user", "set_permissions",
                                    "add_user", "set_permissions", "delete_user"])
        self.assertEqual(self.broker.mutations[5], ("delete_user", "guest"))
        self.assertTrue(out.startswith("Provisionado:"))

    def test_second_run_reports_no_changes(self):
        self.broker = self.provisioned(guest=True)
        code, out, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual([m for m in self.broker.mutations], [("delete_user", "guest")])
        mutations = list(self.broker.mutations)
        code, out, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(mutations, self.broker.mutations)
        self.assertIn("Sin cambios:", out)
        self.assertIn("sin cambios", out)

    def test_existing_user_with_other_password_is_synchronized(self):
        self.broker = self.provisioned()
        self.broker.passwords[CLIENT] = "f" * 32
        code, _, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.broker.mutations, [("change_password", CLIENT)])
        self.assertEqual(self.broker.passwords, SECRETS)

    def test_existing_user_with_empty_tags_is_not_retagged(self):
        self.broker = self.provisioned()
        code, _, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.broker.mutations, [])

    def test_administrator_tags_are_cleared(self):
        self.broker = self.provisioned()
        self.broker.users[CLIENT] = "administrator,management"
        code, _, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.broker.mutations, [("set_user_tags", CLIENT, "")])
        self.assertEqual(self.broker.users[CLIENT], "")

    def test_incorrect_permissions_are_corrected(self):
        self.broker = self.provisioned()
        self.broker.permissions[VHOST] = {CLIENT: (".*", ".*", ".*"),
                                          WORKER: ("^$", "^x$", "^$")}
        code, _, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual([m[0] for m in self.broker.mutations], ["set_permissions"] * 2)
        self.assertEqual(self.broker.permissions[VHOST], dict(PERMISSIONS))

    def test_alternative_vhost_and_other_users_are_untouched(self):
        other = {"someone": (".*", ".*", ".*")}
        self.broker = self.provisioned(guest=True)
        self.broker.permissions[VHOST][CLIENT] = (".*", ".*", ".*")
        self.broker.vhosts.add("another-lab")
        self.broker.permissions["another-lab"] = dict(other)
        self.broker.users["someone"] = ""
        code, _, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.broker.permissions["another-lab"], other)
        self.assertEqual(self.broker.users["someone"], "")
        self.assertNotIn("another-lab", " ".join(" ".join(argv) for argv in self.broker.argv))
        targets = [mutation[1] for mutation in self.broker.mutations
                   if mutation[0] == "set_permissions"]
        self.assertEqual(targets, [VHOST])

    def test_dry_run_shows_actions_without_effects(self):
        self.broker.users["guest"] = "administrator"
        before = (set(self.broker.vhosts), dict(self.broker.users), dict(self.broker.passwords))
        code, out, err = self.invoke("--dry-run")
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(before, (set(self.broker.vhosts), dict(self.broker.users),
                                  dict(self.broker.passwords)))
        self.assertEqual(self.broker.mutations, [])
        self.assertIn("dry-run, sin efectos", out)
        self.assertIn("add_vhost", out)
        self.assertIn("add_user " + CLIENT, out)

    def test_check_fails_with_differences_and_passes_when_converged(self):
        self.broker.users["guest"] = "administrator"
        code, out, err = self.invoke("--check")
        self.assertEqual((code, err), (provision_rabbitmq.EXIT_MISMATCH, ""))
        self.assertIn("Diferencias detectadas:", out)
        self.assertEqual(self.broker.mutations, [])
        self.assertEqual(self.invoke()[0], 0)
        code, out, err = self.invoke("--check")
        self.assertEqual((code, err), (0, ""))
        self.assertIn("Sin diferencias:", out)
        for secret in SECRETS.values():
            self.assertNotIn(secret, out)
        code, out, err = self.invoke("--dry-run")
        self.assertEqual((code, err), (0, ""))
        for secret in SECRETS.values():
            self.assertNotIn(secret, out)

    def test_check_detects_a_mismatched_password(self):
        self.broker = self.provisioned()
        self.broker.passwords[WORKER] = "9" * 32
        code, out, _ = self.invoke("--check")
        self.assertEqual(code, provision_rabbitmq.EXIT_MISMATCH)
        self.assertIn("change_password " + WORKER, out)
        self.assertEqual(self.broker.mutations, [])

    def test_invalid_credentials_fail_closed_without_broker_calls(self):
        cases = {
            "missing": None,
            "open-permissions": (CREDENTIALS, 0o644),
            "wrong-user": (CREDENTIALS.replace(CLIENT, "intruso", 1), 0o600),
            "bad-secret": (CREDENTIALS.replace(SECRETS[CLIENT], "not-hex"), 0o600),
            "duplicate-secret": (CREDENTIALS.replace(SECRETS[WORKER], SECRETS[CLIENT]), 0o600),
            "malformed": ("PROMETEO_RABBITMQ_CLIENT_USER\n", 0o600),
            "extra-key": (CREDENTIALS + "EXTRA=1\n", 0o600),
        }
        for name, content in cases.items():
            with self.subTest(name):
                self.broker.argv.clear()
                if content is None:
                    self.credentials.unlink()
                else:
                    self.write_credentials(*content)
                code, _, err = self.invoke()
                self.assertEqual(code, provision_rabbitmq.EXIT_CREDENTIALS)
                self.assertEqual(self.broker.argv, [])
                self.assertNotIn(SECRETS[CLIENT], err)
                self.assertNotIn(SECRETS[WORKER], err)
        self.write_credentials(CREDENTIALS)

    def test_missing_environment_is_a_configuration_error(self):
        self.compose.unlink()
        code, _, err = self.invoke()
        self.assertEqual(code, provision_rabbitmq.EXIT_CONFIG)
        self.assertIn("Compose", err)

    def test_unavailable_container_is_a_broker_error(self):
        self.broker.fail_on["list_vhosts"] = (125, "service rabbitmq is not running")
        code, _, err = self.invoke()
        self.assertEqual(code, provision_rabbitmq.EXIT_BROKER)
        self.assertIn("service rabbitmq is not running", err)

    def test_broker_error_does_not_leak_the_secret(self):
        self.broker = self.provisioned()
        self.broker.passwords[CLIENT] = "f" * 32
        self.broker.fail_on["change_password"] = (
            1, f"Error: refused value {SECRETS[CLIENT]}")
        code, out, err = self.invoke()
        self.assertEqual(code, provision_rabbitmq.EXIT_BROKER)
        self.assertNotIn(SECRETS[CLIENT], err + out)
        self.assertIn("<oculto>", err)

    def test_missing_docker_executable_is_a_broker_error(self):
        def missing(argv, stdin=None):
            raise FileNotFoundError("docker")
        output, errors = io.StringIO(), io.StringIO()
        with redirect_stdout(output), redirect_stderr(errors):
            code = provision_rabbitmq.main(self.base, runner=missing)
        self.assertEqual(code, provision_rabbitmq.EXIT_BROKER)
        self.assertIn("Docker", errors.getvalue())

    def test_secrets_travel_only_through_stdin(self):
        self.broker.users["guest"] = "administrator"
        code, out, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        joined = " ".join(" ".join(argv) for argv in self.broker.argv)
        for secret in SECRETS.values():
            self.assertNotIn(secret, joined)
            self.assertNotIn(secret, out)
        secret_inputs = [stdin for argv, stdin in zip(self.broker.argv, self.broker.stdin)
                         if argv[argv.index("exec") + 3] == "sh"]
        self.assertEqual(sorted(filter(None, secret_inputs)),
                         sorted(secret + "\n" for secret in SECRETS.values()))

    def test_each_command_targets_the_selected_project_and_service(self):
        self.assertEqual(self.invoke()[0], 0)
        argv = self.broker.argv[0]
        self.assertEqual(argv[:2], ["docker", "compose"])
        self.assertEqual(Path(argv[argv.index("--file") + 1]).resolve(),
                         self.compose.resolve())
        self.assertEqual(argv[argv.index("--project-name") + 1], "prometeotest")
        self.assertEqual(argv[argv.index("exec"):argv.index("exec") + 3],
                         ["exec", "-T", "rabbitmq"])
        self.assertEqual(argv[argv.index("exec") + 3], "rabbitmqctl")

    def test_password_input_reaches_the_fake_through_stdin(self):
        self.broker.users["guest"] = "administrator"
        self.assertEqual(self.invoke()[0], 0)
        payloads = [stdin for argv, stdin in zip(self.broker.argv, self.broker.stdin)
                    if argv[-1] in (CLIENT, WORKER) and stdin]
        self.assertEqual(len(payloads), 2)
        self.assertEqual(self.broker.passwords, dict(SECRETS))

    def test_project_name_falls_back_to_compose_and_is_validated(self):
        (self.local / "dev.env").write_text("")
        code, _, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.broker.argv[0][self.broker.argv[0].index("--project-name") + 1],
                         "prometeotest")
        self.broker.argv.clear()
        code, _, err = self.invoke("--project-name", "Bad Name")
        self.assertEqual(code, provision_rabbitmq.EXIT_CONFIG)
        self.assertIn("project-name", err)


class IntegrationTargetTests(unittest.TestCase):
    """Validación pura del destino de la integración, sin broker ni Docker."""

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(dir="/tmp/opencode")

    def tearDown(self):
        self.temporary.cleanup()

    def make_run_directory(self, run_id="abcd1234", material=True):
        directory = Path(self.temporary.name) / f"p1-rabbitmq-{run_id}"
        if material:
            (directory / "rabbitmq").mkdir(parents=True)
            (directory / "dev.env").write_text("COMPOSE_PROJECT_NAME=ignored\n")
            (directory / "rabbitmq" / "credentials.env").write_text(CREDENTIALS)
            (directory / ".harness.json").write_text(json.dumps({
                "run_id": run_id,
                "project": f"prometeo-p1-{run_id}",
            }))
        else:
            directory.mkdir()
        return directory

    def test_matching_run_target_is_accepted(self):
        directory = self.make_run_directory()
        expected = (directory, "prometeo-p1-abcd1234")
        self.assertEqual(
            integration_target(str(directory), "prometeo-p1-abcd1234"), expected)
        self.assertEqual(integration_environment({
            IT_LOCAL_DIR_VARIABLE: str(directory),
            IT_PROJECT_VARIABLE: "prometeo-p1-abcd1234",
        }), expected)

    def test_missing_variables_mean_skip(self):
        self.assertIsNone(integration_environment({}))
        self.assertIsNone(integration_environment({IT_LOCAL_DIR_VARIABLE: "/tmp/x"}))
        self.assertIsNone(integration_environment({
            IT_PROJECT_VARIABLE: "prometeo-p1-abcd1234"}))

    def test_shared_foreign_or_mismatched_targets_are_rejected(self):
        directory = self.make_run_directory()
        foreign = Path(self.temporary.name) / "p1-rabbitmq-ffffffff"
        cases = [
            (str(Path("/home/usuario/repo/.local")), "prometeologin"),
            (str(Path(self.temporary.name) / ".local"), "prometeo-p1-abcd1234"),
            (str(directory), "prometeologin"),
            (str(directory), "prometeo-p1-ffffffff"),
            (str(foreign), "prometeo-p1-ffffffff"),
            ("relativo/p1-rabbitmq-abcd1234", "prometeo-p1-abcd1234"),
        ]
        for local_dir, project in cases:
            with self.subTest(local_dir=local_dir, project=project):
                with self.assertRaises(ValueError):
                    integration_target(local_dir, project)

    def test_missing_prepared_material_is_rejected(self):
        empty = self.make_run_directory(material=False)
        with self.assertRaises(ValueError):
            integration_target(str(empty), "prometeo-p1-abcd1234")
        directory = self.make_run_directory()
        (directory / "rabbitmq" / "credentials.env").unlink()
        with self.assertRaises(ValueError):
            integration_target(str(directory), "prometeo-p1-abcd1234")

    def test_foreign_or_missing_run_marker_is_rejected(self):
        directory = self.make_run_directory()
        (directory / ".harness.json").write_text(json.dumps({
            "run_id": "ffffffff", "project": "prometeo-p1-ffffffff"}))
        with self.assertRaises(ValueError):
            integration_target(str(directory), "prometeo-p1-abcd1234")
        (directory / ".harness.json").unlink()
        with self.assertRaises(ValueError):
            integration_target(str(directory), "prometeo-p1-abcd1234")


@unittest.skipUnless(os.environ.get(IT_VARIABLE) == "1",
                     "requiere broker levantado y PROMETEO_RABBITMQ_IT=1")
class ProvisionIntegrationTests(unittest.TestCase):
    """Integración real: aplica dos veces y verifica con --check.

    Requiere las variables obligatorias `PROMETEO_RABBITMQ_IT_LOCAL_DIR` y
    `PROMETEO_RABBITMQ_IT_PROJECT_NAME`, apuntando al directorio
    `.../p1-rabbitmq-<run_id>` y al proyecto `prometeo-p1-<mismo run_id>` de
    una corrida del arnés. Sin ambas se omite; un par que no coincida, `.local/`
    o un proyecto compartido falla y nunca se usan por defecto.
    """

    @classmethod
    def setUpClass(cls):
        target = integration_environment(os.environ)
        if target is None:
            raise unittest.SkipTest(
                "faltan PROMETEO_RABBITMQ_IT_LOCAL_DIR y PROMETEO_RABBITMQ_IT_PROJECT_NAME")
        cls.local_dir, cls.project = target
        cls.root = SCRIPT.parents[2]
        cls.compose_file = cls.root / "docker-compose.yml"

    def command(self, *extra):
        return subprocess.run([
            sys.executable, "-B", str(SCRIPT),
            "--local-dir", str(self.local_dir),
            "--compose-file", str(self.compose_file),
            "--project-name", self.project,
            *extra,
        ], cwd=self.root, capture_output=True, text=True, timeout=120)

    def test_apply_check_and_idempotency(self):
        probe = subprocess.run([
            "docker", "compose",
            "--env-file", str(self.local_dir / "dev.env"),
            "--project-name", self.project,
            "exec", "-T", "rabbitmq", "rabbitmq-diagnostics", "-q", "ping",
        ], cwd=self.root, capture_output=True, text=True, timeout=60)
        if probe.returncode != 0:
            self.skipTest("broker de la corrida no disponible")
        credentials = (self.local_dir / "rabbitmq/credentials.env").read_text()
        secrets = re.findall(r"PASSWORD=([0-9a-f]{32})", credentials)
        applied = self.command()
        self.assertEqual(applied.returncode, 0, applied.stdout + applied.stderr)
        checked = self.command("--check")
        self.assertEqual(checked.returncode, 0, checked.stdout + checked.stderr)
        again = self.command()
        self.assertEqual(again.returncode, 0, again.stdout + again.stderr)
        self.assertIn("sin cambios", again.stdout)
        for secret in secrets:
            self.assertNotIn(secret, applied.stdout + applied.stderr + checked.stdout)


if __name__ == "__main__":
    unittest.main()
