#!/usr/bin/env python3
"""Real AMQP session acceptance, using only cached images on NEW retained resources.

Run: python3 -B scripts/tests/run_session_amqp_e2e.py
No installation, pulls, cleanup, shared destinations or production-code changes.
The internal --probe mode runs in the already available P1 Python/pika image.
"""
import argparse
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import shlex
import socket
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
PREFIX = r"session-amqp-e2e-[0-9a-f]{12}"
LABEL = "prometeo.session-amqp-e2e"
IMAGES = {
    "identity": "prometeo-identity-p2b2-final:local",
    "postgres": "identity-sessions-f2533e96b1ea-postgres:acceptance",
    "rabbitmq": "rabbitmq:4.4.1@sha256:aa82e78ca0dfa59f4eeb9e8086ac7b5c8e0b31a7bb978d948c6d32756802fb27",
    "probe": "prometeo-p1-8765f99a7a-tests:latest",
}
REQUEST = "prometeo.p2b.session.request"
REPLY_QUEUE = "prometeo.p2b.session.reply.q"
BUILD = "/build-p2b"  # The accepted cached image retains /build as the old P2a build.
ROLES = ("identity", "postgres", "rabbitmq", "api", "db", "messaging", "data", "broker")


def guard_target(prefix, target):
    if not re.fullmatch(PREFIX, prefix):
        raise ValueError("only a fresh E2E namespace is allowed")
    if target not in {prefix + "-" + role for role in ROLES}:
        raise ValueError("shared or unknown destination rejected")


def require_fresh(prefix, existing):
    guard_target(prefix, prefix + "-identity")
    if {prefix + "-" + role for role in ROLES} & set(existing):
        raise ValueError("existing resources must never be adopted")


def guard_folder(folder):
    if (folder.parent != Path("/tmp/opencode")
            or not folder.name.startswith("session-amqp-e2e-")
            or folder.resolve() != folder or folder.is_symlink()):
        raise ValueError("only a private E2E fixture under /tmp/opencode is allowed")


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate reply key")
        result[key] = value
    return result


def validate_reply(body, property_correlation, expected):
    reply = json.loads(body, object_pairs_hook=unique_object)
    if not isinstance(reply, dict):
        raise ValueError("reply must be an object")
    if property_correlation != expected or reply.get("correlation_id") != expected:
        raise ValueError("reply correlation mismatch")
    status = reply.get("status")
    fields = {"status", "correlation_id"}
    if status == "ACTIVE":
        fields |= {"user_id", "username", "client", "expires_at"}
        if (type(reply.get("user_id")) is not int or reply["user_id"] <= 0
                or not isinstance(reply.get("username"), str) or not reply["username"]
                or reply.get("client") not in ("admin", "operational")
                or type(reply.get("expires_at")) is not int):
            raise ValueError("invalid active reply")
    elif status not in ("INVALID_SESSION", "UNAVAILABLE", "INVALID_REQUEST"):
        raise ValueError("unknown reply status")
    if set(reply) != fields:
        raise ValueError("unexpected reply fields")
    return reply


def closed_result(reason):
    return {"authorized": False, "error": "TEMPORARY_CONNECTION_ERROR", "reason": reason}


def check_deadline(elapsed, limit):
    if not 0 <= elapsed <= limit:
        raise AssertionError("bounded connection deadline exceeded")


def isolated_subnets(occupied):
    occupied = [ipaddress.ip_network(value, strict=False) for value in occupied
                if value not in ("default", "0.0.0.0/0", "::/0")]
    selected = []
    for subnet in ipaddress.ip_network("10.231.0.0/16").subnets(new_prefix=28):
        if not any(subnet.version == other.version and subnet.overlaps(other)
                   for other in occupied):
            selected.append(str(subnet))
        if len(selected) == 3:
            return dict(zip(("api", "db", "messaging"), selected))
    raise ValueError("no demonstrably isolated subnet available")


def probe(config):
    """Independent AMQP client: strict CA/hostname, existing ACL, no declarations."""
    import pika  # Available only in the cached P1 probe image.
    import ssl

    started = time.monotonic()
    deadline = started + 5
    connection = None
    context = ssl.create_default_context(cafile="/fixture/ca/ca.crt")
    try:
        params = pika.ConnectionParameters(
            host="rabbitmq", port=5671, virtual_host="prometeo-p2b-lab",
            credentials=pika.PlainCredentials("prometeo_p2b_client", config["password"]),
            ssl_options=pika.SSLOptions(context, "rabbitmq"),
            socket_timeout=2, stack_timeout=4, blocked_connection_timeout=2,
            connection_attempts=1, heartbeat=0)
        try:
            connection = pika.BlockingConnection(params)
        except (pika.exceptions.AMQPError, OSError):
            return {**closed_result("broker_unavailable"),
                    "elapsed": time.monotonic() - started}
        channel = connection.channel()
        correlation = config["correlation"]
        channel.confirm_delivery()
        channel.basic_publish(
            exchange=REQUEST, routing_key="prometeo.p2b.session.query",
            body=json.dumps(config["body"]),
            properties=pika.BasicProperties(correlation_id=correlation,
                                            content_type="application/json"),
            mandatory=True)
        while time.monotonic() < deadline:
            method, properties, body = channel.basic_get(REPLY_QUEUE, auto_ack=False)
            if method:
                reply = validate_reply(body, properties.correlation_id, correlation)
                channel.basic_ack(method.delivery_tag)
                return {"reply": reply, "elapsed": time.monotonic() - started}
            connection.process_data_events(time_limit=0.05)
        return {**closed_result("identity_timeout"), "elapsed": time.monotonic() - started}
    except (pika.exceptions.AMQPError, OSError):
        return {**closed_result("broker_unavailable"), "elapsed": time.monotonic() - started}
    finally:
        if connection and connection.is_open:
            connection.close()


def private(path, text):
    path.write_text(text)
    path.chmod(0o600)
    return path


def inventory():
    """No env, command lines, credentials, tokens or file contents."""
    def output(args):
        return subprocess.run(["docker", *args], check=True, capture_output=True,
                              text=True, timeout=30).stdout
    ids = output(["ps", "-aq"]).split()
    containers = []
    for ident in ids:
        row = json.loads(output(["inspect", ident]))[0]
        containers.append({key: row[key] for key in ("Id", "Name", "Image", "Mounts")})
        containers[-1]["state"] = {key: row["State"][key] for key in
                                   ("Status", "Running", "StartedAt", "FinishedAt")}
        containers[-1]["networks"] = sorted(row["NetworkSettings"]["Networks"])
        containers[-1]["ports"] = row["HostConfig"]["PortBindings"]
        containers[-1]["restarts"] = row["RestartCount"]
    return {"containers": containers,
            "networks": sorted(output(["network", "ls", "-q", "--no-trunc"]).split()),
            "volumes": sorted(output(["volume", "ls", "-q"]).split())}


class Stack:
    def __init__(self):
        os.umask(0o077)
        self.folder = Path(tempfile.mkdtemp(prefix="session-amqp-e2e-", dir="/tmp/opencode"))
        guard_folder(self.folder)
        self.prefix = "session-amqp-e2e-" + secrets.token_hex(6)
        self.names = {role: self.prefix + "-" + role for role in ROLES}
        for name in self.names.values():
            guard_target(self.prefix, name)
        self.records, self.results, self.probes, self.sensitive = [], {}, [], []
        with socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            self.port = reservation.getsockname()[1]
        self.origin = f"https://localhost:{self.port}"
        self.before = inventory()
        private(self.folder / "inventory-before.json", json.dumps(self.before, indent=2))
        self.manifest = {"project": self.prefix, "folder": str(self.folder),
                         "names": self.names, "images": {}, "probe_containers": self.probes,
                         "cleanup": "NOT performed; all resources retained"}
        self.save()

    def save(self):
        for name, value in (("manifest", self.manifest), ("commands", self.records),
                            ("results", self.results)):
            private(self.folder / (name + ".json"), json.dumps(value, indent=2))

    def command(self, args, *, label=None, stdin=None, timeout=180, cwd=ROOT):
        label = label or f"command-{len(self.records):03}"
        started = time.monotonic()
        result = subprocess.run(list(map(str, args)), input=stdin, cwd=cwd,
                                capture_output=True, text=True, timeout=timeout)
        text = result.stdout + result.stderr
        for secret in self.sensitive:
            text = text.replace(secret, "<redacted>")
        private(self.folder / (label + ".log"), text)
        self.records.append({"command": shlex.join(map(str, args)), "cwd": str(cwd),
                             "exit": result.returncode, "elapsed": time.monotonic() - started,
                             "log": label + ".log"})
        self.save()
        if result.returncode:
            raise RuntimeError(f"{label}: exit {result.returncode}; private log retained")
        return result.stdout

    def compose(self, *args, **kwargs):
        return self.command(["docker", "compose", "-f", self.folder / "compose.json",
                             "-p", self.prefix, *args], **kwargs)

    def prepare(self):
        # Resolve every tag to an already present immutable image ID, before creating resources.
        for role, image in IMAGES.items():
            ident = self.command(["docker", "image", "inspect", image, "--format", "{{.Id}}"])
            self.manifest["images"][role] = ident.strip()
        sys.path.insert(0, str(ROOT / "scripts/local"))
        import dev_tls
        dev_tls.generate_material(self.folder, ["localhost"])
        # A direct HTTPS client entrypoint avoids adding a gateway to this AMQP-only stack.
        # Replace only this new fixture's identity cert with a cert valid for localhost too.
        alternate = self.folder / "direct"
        alternate.mkdir()
        dev_tls.make_service(alternate, "identity", ["identity", "localhost"],
                             self.folder / "ca/private.key", self.folder / "ca/ca.crt")
        self.client_password, self.worker_password = secrets.token_hex(16), secrets.token_hex(16)
        self.sensitive += [self.client_password, self.worker_password]
        credentials = "".join(f"PROMETEO_P2B_{role}_{key}={value}\n"
                              for role, user, password in
                              (("CLIENT", "prometeo_p2b_client", self.client_password),
                               ("WORKER", "prometeo_p2b_worker", self.worker_password))
                              for key, value in (("USER", user), ("PASSWORD", password)))
        private(self.folder / "p2b.env", credentials)
        private(self.folder / "dev.env", f"COMPOSE_PROJECT_NAME={self.prefix}\n")
        pg = {"POSTGRES_USER": "postgres", "POSTGRES_DB": "postgres",
              "POSTGRES_PASSWORD": secrets.token_hex(24), "PROMETEO_ENV": "development",
              "PROMETEO_ENABLE_DEVELOPMENT_FIXTURES": "1"}
        for domain in ("identity", "catalog", "operation"):
            pg[f"PROMETEO_{domain.upper()}_DB_USER"] = f"amqp_{domain}"
            pg[f"PROMETEO_{domain.upper()}_DB_PASSWORD"] = secrets.token_hex(24)
        self.sensitive.extend(v for k, v in pg.items() if "PASSWORD" in k)
        private(self.folder / "postgres.env", "".join(f"{k}={v}\n" for k, v in pg.items()))
        self.database_url = ("host=postgres dbname=prometeo_identity user=amqp_identity "
                             f"password={pg['PROMETEO_IDENTITY_DB_PASSWORD']} "
                             "sslmode=verify-full sslrootcert=/run/tls/ca.crt")
        self.make_compose()
        self.save()

    def make_compose(self):
        network_ids = self.before["networks"]
        networks = json.loads(self.command(["docker", "network", "inspect", *network_ids]))
        require_fresh(self.prefix,
                      [row["Name"].lstrip("/") for row in self.before["containers"]]
                      + [network["Name"] for network in networks] + self.before["volumes"])
        routes = json.loads(self.command(["ip", "-j", "route", "show", "table", "all"]))
        occupied = [entry["Subnet"] for network in networks
                    for entry in (network["IPAM"]["Config"] or []) if entry.get("Subnet")]
        occupied += [route["dst"] for route in routes if route.get("dst")]
        subnets = isolated_subnets(occupied)
        self.manifest["subnets"] = subnets
        def bind(source, destination):
            return f"{source}:{destination}:ro"
        def service(role, networks):
            return {"image": self.manifest["images"][role], "pull_policy": "never",
                    "container_name": self.names[role], "labels": {LABEL: self.prefix},
                    "networks": networks}
        pg = service("postgres", ["db"])
        pg.update(env_file=[str(self.folder / "postgres.env")], volumes=[
            f"{self.names['data']}:/var/lib/postgresql/data",
            bind(self.folder / "tls/postgres", "/run/tls_source")])
        broker = service("rabbitmq", ["messaging"])
        rabbit = ROOT / "infrastructure/rabbitmq"
        broker.update(hostname="rabbitmq", entrypoint=["/bin/sh", "/e2e-entrypoint.sh"],
                      volumes=[f"{self.names['broker']}:/var/lib/rabbitmq",
                               bind(rabbit / "entrypoint.sh", "/e2e-entrypoint.sh"),
                               bind(rabbit / "rabbitmq.conf", "/etc/rabbitmq/rabbitmq.conf"),
                               bind(rabbit / "enabled_plugins", "/etc/rabbitmq/enabled_plugins"),
                               bind(rabbit / "service_definitions.json", "/etc/rabbitmq/definitions.json"),
                               bind(self.folder / "tls/rabbitmq", "/run/tls-in")])
        identity = service("identity", ["api", "db", "messaging"])
        identity.update(user=f"{os.getuid()}:{os.getgid()}", entrypoint=[BUILD + "/identity"],
                        ports=[f"127.0.0.1:{self.port}:8080"], volumes=[
                            bind(self.folder / "direct/tls/identity", "/run/tls"),
                            bind(self.folder / "jwt/private.pem", "/run/secrets/jwt.pem")])
        identity["env_file"] = [str(self.folder / "identity.env")]
        config = {"name": self.prefix, "services": {
            "postgres": pg, "rabbitmq": broker, "identity": identity},
            "networks": {role: {"name": self.names[role], "internal": role != "api",
                                "ipam": {"config": [{"subnet": subnets[role]}]},
                                "labels": {LABEL: self.prefix}}
                         for role in ("api", "db", "messaging")},
            "volumes": {self.names[role]: {"name": self.names[role],
                                          "labels": {LABEL: self.prefix}}
                        for role in ("data", "broker")}}
        private(self.folder / "compose.json", json.dumps(config, indent=2))
        self.identity_env(self.origin)

    def identity_env(self, origin):
        values = {"IDENTITY_DATABASE_URL": self.database_url,
                  "IDENTITY_TLS_CERT_FILE": "/run/tls/identity.crt",
                  "IDENTITY_TLS_KEY_FILE": "/run/tls/identity.key",
                  "JWT_PRIVATE_KEY_FILE": "/run/secrets/jwt.pem", "JWT_KEY_ID": self.prefix,
                  "JWT_ISSUER": self.prefix, "PUBLIC_API_ORIGIN": origin,
                  "IDENTITY_RABBITMQ_URL": "amqps://rabbitmq:5671/prometeo-p2b-lab",
                  "IDENTITY_RABBITMQ_USER": "prometeo_p2b_worker",
                  "IDENTITY_RABBITMQ_PASSWORD": self.worker_password,
                  "IDENTITY_RABBITMQ_TLS_CA": "/run/tls/ca.crt"}
        private(self.folder / "identity.env", "".join(f"{k}={v}\n" for k, v in values.items()))

    def wait(self, args, label):
        deadline = time.monotonic() + 90
        while time.monotonic() < deadline:
            try:
                self.command(args, label=label, timeout=15)
                return
            except RuntimeError:
                time.sleep(1)
        raise RuntimeError(f"readiness failed: {label}")

    def owned(self, role):
        target = self.names[role]
        guard_target(self.prefix, target)
        owner = self.command(["docker", "inspect", target, "--format",
                              '{{index .Config.Labels "' + LABEL + '"}}']).strip()
        if owner != self.prefix:
            raise ValueError("refusing to mutate an unowned container")
        return target

    def start(self):
        self.compose("up", "-d", "--pull", "never", "postgres", "rabbitmq")
        self.wait(["docker", "exec", "-u", "postgres", self.names["postgres"], "sh", "-c",
                   'test -f "$PGDATA/.prometeo_initialized" && pg_isready -q'], "postgres-ready")
        self.wait(["docker", "exec", self.names["rabbitmq"],
                   "rabbitmq-diagnostics", "-q", "ping"], "rabbitmq-ready")
        self.command([sys.executable, "-B", ROOT / "scripts/local/provision_identity_amqp.py",
                      "--local-dir", self.folder, "--compose-file", self.folder / "compose.json",
                      "--project-name", self.prefix, "--credentials-file", self.folder / "p2b.env"],
                     label="provision-p2b")
        # A port collision fails closed; never stop another listener or retry on a shared target.
        self.compose("up", "-d", "--pull", "never", "identity")
        self.manifest["origin"] = self.origin
        sys.path.insert(0, str(ROOT / "scripts/tests"))
        from dpop_client import IdentityClient
        self.client = IdentityClient(self.origin, self.folder / "ca/ca.crt")
        deadline = time.monotonic() + 90
        while time.monotonic() < deadline:
            try:
                if self.client.request("GET", "/health")[0] == 200:
                    self.save()
                    return
            except OSError:
                pass
            time.sleep(1)
        raise RuntimeError("identity HTTPS readiness failed")

    def rpc(self, sid=None, *, missing=False):
        correlation = "e2e-" + secrets.token_hex(12)
        body = {"correlation_id": correlation}
        if not missing:
            body["sid"] = sid
        name = self.prefix + "-probe-" + str(len(self.probes))
        self.probes.append(name)
        started = time.monotonic()
        output = self.command([
            "docker", "run", "--pull=never", "--name", name, "--label", f"{LABEL}={self.prefix}",
            "--user", f"{os.getuid()}:{os.getgid()}",
            "--network", self.names["messaging"], "--entrypoint", "python3", "-i",
            "-v", f"{Path(__file__).resolve()}:/e2e/scripts/tests/probe.py:ro",
            "-v", f"{self.folder}:/fixture:ro", self.manifest["images"]["probe"],
            "-B", "/e2e/scripts/tests/probe.py", "--probe"],
            stdin=json.dumps({"correlation": correlation, "body": body,
                              "password": self.client_password}),
            label=f"probe-{len(self.probes)-1}", timeout=12)
        elapsed = time.monotonic() - started
        check_deadline(elapsed, 12)
        result = json.loads(output)
        check_deadline(result["elapsed"], 8)
        result["wall_elapsed"] = elapsed
        return result

    def cases(self):
        from dpop_client import Installation, decode_segment
        installation = Installation(self.folder, "device")
        proof_origin = self.origin
        login_path = "/api/v1/auth/login"
        status, _, body = self.client.request("POST", login_path,
            {"username": "admin", "password": "admin", "client": "admin"},
            {"DPoP": installation.proof("POST", proof_origin + login_path)})
        if status != 200:
            raise AssertionError("real HTTPS login failed")
        self.results["https_session"] = {"login": status}
        token = body["token"]
        claims = json.loads(decode_segment(token.split(".")[1]))
        sid = claims["sid"]
        self.sensitive += [token, sid]
        active = self.rpc(sid)
        expected = {"status": "ACTIVE", "correlation_id": active["reply"]["correlation_id"],
                    "user_id": int(claims["sub"]), "username": "admin",
                    "client": "admin", "expires_at": claims["exp"]}
        if active["reply"] != expected:
            raise AssertionError("ACTIVE identity/expiry differs from real login")
        self.results["active"] = active
        path = "/api/v1/auth/logout"
        status = self.client.request("POST", path, headers={
            "Authorization": "DPoP " + token, "X-Prometeo-Client": "admin",
            "DPoP": installation.proof("POST", proof_origin + path, token)})[0]
        if status != 204:
            raise AssertionError("real HTTPS logout failed")
        self.results["https_session"].update(logout=status, same_sid_queried=True)
        self.expect_status("after_logout", self.rpc(sid), "INVALID_SESSION")
        self.expect_status("missing_sid", self.rpc(missing=True), "INVALID_REQUEST")
        self.command(["docker", "stop", "--time", "10", self.owned("postgres")])
        self.expect_status("database_unavailable", self.rpc(sid), "UNAVAILABLE")
        self.command(["docker", "start", self.owned("postgres")])
        self.wait(["docker", "exec", "-u", "postgres", self.names["postgres"],
                   "pg_isready", "-q"], "postgres-restored")
        self.command(["docker", "stop", "--time", "10", self.owned("identity")])
        self.expect_closed("identity_unavailable", self.rpc(sid), "identity_timeout")
        self.command(["docker", "stop", "--time", "10", self.owned("rabbitmq")])
        self.expect_closed("rabbitmq_unavailable", self.rpc(sid), "broker_unavailable")

    def expect_status(self, name, result, status):
        if result.get("reply", {}).get("status") != status:
            raise AssertionError(f"{name}: expected {status}")
        self.results[name] = result
        self.save()

    def expect_closed(self, name, result, reason):
        expected = closed_result(reason)
        if any(result.get(key) != value for key, value in expected.items()):
            raise AssertionError(f"{name}: expected closed temporary error")
        self.results[name] = result
        self.save()

    def verify_build(self):
        # Cached image must contain exactly this production source, not an old adapter.
        source = ROOT / "services/identity"
        files = sorted(p for p in source.rglob("*") if p.is_file()
                       and (p.suffix in (".cpp", ".h", ".cmake") or p.name == "CMakeLists.txt")
                       and "build" not in p.relative_to(source).parts)
        for path in files:
            relative = path.relative_to(source)
            digest = self.command(["docker", "exec", self.names["identity"], "sha256sum",
                                   "/src/" + str(relative)]).split()[0]
            if digest != hashlib.sha256(path.read_bytes()).hexdigest():
                raise RuntimeError("cached identity image differs from current source")
        self.results["identity_source_files_matched"] = len(files)
        self.command(["docker", "exec", "-u", "0", self.names["identity"],
                      "cmake", "-S", "/src", "-B", BUILD,
                      "-DFETCHCONTENT_FULLY_DISCONNECTED=ON",
                      f"-DFETCHCONTENT_SOURCE_DIR_RABBITMQ_C={BUILD}/_deps/rabbitmq_c-src"],
                     label="identity-configure-offline")
        self.command(["docker", "exec", "-u", "0", self.names["identity"],
                      "cmake", "--build", BUILD, "--parallel", "2"], label="identity-build")
        private(self.folder / "ctest.env", "IDENTITY_ALLOW_DATABASE_TESTS=1\n"
                f"IDENTITY_TEST_DATABASE_URL={self.database_url}\n")
        self.command(["docker", "exec", "-u", "0", "--env-file", self.folder / "ctest.env",
                      self.names["identity"], "ctest", "--test-dir", BUILD,
                      "--output-on-failure"], label="identity-ctest")
        self.command(["docker", "exec", "-u", "0", self.names["identity"], "ctest", "--test-dir",
                      BUILD, "-R", "identity_session_amqp", "--output-on-failure"],
                     label="identity-amqp")

    def finish(self):
        after = inventory()
        private(self.folder / "inventory-after.json", json.dumps(after, indent=2))
        by_id = {row["Id"]: row for row in after["containers"]}
        unchanged = all(by_id.get(row["Id"]) == row for row in self.before["containers"])
        unchanged &= set(self.before["networks"]) <= set(after["networks"])
        unchanged &= set(self.before["volumes"]) <= set(after["volumes"])
        self.results["preserved_resources_unchanged"] = unchanged
        self.manifest["retained_inventory"] = {
            "containers": [row for row in after["containers"]
                           if row["Name"].startswith("/" + self.prefix + "-")],
            "networks": sorted(set(after["networks"]) - set(self.before["networks"])),
            "volumes": sorted(set(after["volumes"]) - set(self.before["volumes"]))}
        existing = {row["Name"] for row in after["containers"]}
        for role in ("identity", "rabbitmq", "postgres"):
            if "/" + self.names[role] in existing:
                self.command(["docker", "logs", self.names[role]], label="service-" + role)
        self.save()
        if not unchanged:
            raise AssertionError("preserved-resource inventory changed; review required")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.probe:
        print(json.dumps(probe(json.load(sys.stdin))))
        return
    stack = Stack()
    print(f"MANIFEST {stack.folder}/manifest.json", flush=True)
    try:
        stack.prepare()
        stack.start()
        stack.verify_build()
        stack.cases()
        stack.results["outcome"] = "passed"
    except Exception:
        stack.results["outcome"] = "failed"
        raise
    finally:
        try:
            stack.finish()
        except Exception:
            stack.results["outcome"] = "failed"
            raise
        finally:
            stack.save()
            print(f"RETAINED {stack.folder}/manifest.json", flush=True)


if __name__ == "__main__":
    main()
