"""Stack falso (HTTPS + WSS) para probar los scripts de entorno del Lab 5 sin Docker.

Imita solo lo que usan ``seed_load_data.py``, ``smoke_realtime.py`` y
``check_jmeter_host.py``: login, empleados de identidad, salones y asignaciones
de operación, menús/categorías/productos de catálogo con una proyección que
llega con retraso (como por RabbitMQ), el ciclo de pedido externo y el WSS de
realtime con ``subscribe`` y eventos ``order.*``. Comprueba la forma de las
pruebas DPoP (``htm``, ``htu``, ``ath`` y ``jti`` sin repetir), no su firma.
"""
from __future__ import annotations

import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import socket
import ssl
import struct
import subprocess
import sys
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from wss_client import OP_CLOSE, OP_PING, OP_TEXT, accept_key, decode_frame  # noqa: E402

PROJECTION_DELAY = 1.0


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


def unb64(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def make_certificates(directory: Path) -> tuple[Path, Path, Path]:
    def openssl(*args):
        subprocess.run(["openssl", *args], check=True, capture_output=True)
    ca_key, ca_crt = directory / "ca.key", directory / "ca.crt"
    key, csr, crt = directory / "srv.key", directory / "srv.csr", directory / "srv.crt"
    openssl("req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes",
            "-keyout", ca_key, "-out", ca_crt, "-days", "2", "-subj", "/CN=Lab5 test CA",
            "-addext", "basicConstraints=critical,CA:TRUE",
            "-addext", "keyUsage=critical,keyCertSign,cRLSign")
    openssl("req", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes",
            "-keyout", key, "-out", csr, "-subj", "/CN=prometeo")
    extensions = directory / "ext.cnf"
    extensions.write_text("subjectAltName=DNS:prometeo,DNS:localhost,IP:127.0.0.1\n"
                          "extendedKeyUsage=serverAuth\n"
                          "keyUsage=critical,digitalSignature\n"
                          "subjectKeyIdentifier=hash\n"
                          "authorityKeyIdentifier=keyid,issuer\n")
    openssl("x509", "-req", "-in", csr, "-CA", ca_crt, "-CAkey", ca_key, "-CAcreateserial",
            "-out", crt, "-days", "2", "-extfile", extensions)
    return ca_crt, crt, key


class State:
    def __init__(self):
        self.lock = threading.Lock()
        self.users = {1: {"id": 1, "fullName": "admin", "username": "admin", "password": "admin",
                          "role": "admin", "active": True}}
        self.halls: dict[int, dict] = {}
        self.assignments: set[tuple[int, int]] = set()
        self.menus: dict[int, dict] = {}
        self.categories: dict[int, dict] = {}
        self.products: dict[int, dict] = {}
        self.projection: dict[int, float] = {}  # producto -> momento en que llega a operación
        self.orders: dict[int, dict] = {}
        self.jtis: set[str] = set()
        self.next_id = 100
        self.subscribers: list = []
        self.counters = {"created_users": 0, "created_halls": 0, "created_products": 0}

    def new_id(self):
        self.next_id += 1
        return self.next_id

    def publish(self, hall_id, kind, entity_id):
        message = json.dumps({"type": "event", "event": {
            "hallId": hall_id, "kind": kind, "entityId": entity_id, "ordersVersion": 1}})
        for subscriber in list(self.subscribers):
            subscriber.send(message, hall_id)


def make_token(user):
    payload = {"sub": str(user["id"]), "role": user["role"]}
    return "h." + b64(json.dumps(payload).encode()) + ".s"


def token_user(state, token):
    try:
        claims = json.loads(unb64(token.split(".")[1]))
        return state.users[int(claims["sub"])]
    except (KeyError, ValueError, IndexError):
        return None


def check_proof(state, proof, method, url, token=None):
    try:
        header_b64, payload_b64, _ = proof.split(".")
        header, payload = json.loads(unb64(header_b64)), json.loads(unb64(payload_b64))
    except ValueError:
        return "malformed"
    if header.get("typ") != "dpop+jwt" or header.get("alg") != "ES256":
        return "header"
    if payload.get("htm") != method or payload.get("htu") != url:
        return f"htm/htu {payload.get('htm')} {payload.get('htu')} != {method} {url}"
    if token is not None and payload.get("ath") != b64(hashlib.sha256(token.encode()).digest()):
        return "ath"
    with state.lock:
        if payload["jti"] in state.jtis:
            return "replay"
        state.jtis.add(payload["jti"])
    return None


def make_api_handler(state: State, origin: str):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, status, body=None):
            data = b"" if body is None else json.dumps(body).encode()
            self.send_response(status)
            if body is not None:
                self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def body(self):
            length = int(self.headers.get("Content-Length", 0))
            return json.loads(self.rfile.read(length)) if length else None

        def do_GET(self):
            self.route("GET")

        def do_POST(self):
            self.route("POST")

        def do_PATCH(self):
            self.route("PATCH")

        def route(self, method):
            path = self.path
            if path == "/health":
                return self.reply(200, {"status": "ok"})
            body = self.body()
            if path == "/api/v1/auth/login":
                problem = check_proof(state, self.headers.get("DPoP", ""), method, origin + path)
                if problem:
                    return self.reply(401, {"error": "INVALID_DPOP_PROOF", "detail": problem})
                user = next((item for item in state.users.values()
                             if item["username"] == body["username"] and item["active"]), None)
                if not user or user["password"] != body["password"]:
                    return self.reply(401, {"error": "INVALID_CREDENTIALS"})
                expected = "admin" if user["role"] == "admin" else "operational"
                if body["client"] != expected:
                    return self.reply(403, {"error": "CLIENT_NOT_ALLOWED"})
                public = {key: user[key] for key in ("id", "fullName", "username", "role")}
                return self.reply(200, {"token": make_token(user), "user": public})
            authorization = self.headers.get("Authorization", "")
            token = authorization.removeprefix("DPoP ")
            user = token_user(state, token)
            problem = check_proof(state, self.headers.get("DPoP", ""), method, origin + path, token)
            if not authorization.startswith("DPoP ") or user is None or problem:
                return self.reply(401, {"error": "INVALID_DPOP_PROOF", "detail": problem})
            with state.lock:
                return self.dispatch(method, path, body, user)

        def dispatch(self, method, path, body, user):
            admin = user["role"] == "admin"
            if path == "/api/v1/identity/admin/employees" and admin:
                if method == "GET":
                    return self.reply(200, {"employees": [
                        {key: item[key] for key in ("id", "fullName", "username", "role", "active")}
                        for item in state.users.values()]})
                if any(item["username"] == body["username"] for item in state.users.values()):
                    return self.reply(409, {"error": "USERNAME_EXISTS"})
                new = dict(body, id=state.new_id(), active=True)
                state.users[new["id"]] = new
                state.counters["created_users"] += 1
                return self.reply(201, {"employee": {k: new[k] for k in ("id", "username", "role")}})
            match = re.fullmatch(r"/api/v1/identity/admin/employees/(\d+)", path)
            if match and method == "PATCH" and admin:
                state.users[int(match.group(1))]["password"] = body["password"]
                return self.reply(200, {"employee": {"id": int(match.group(1))}})
            if path == "/api/v1/operation/halls":
                if method == "GET":
                    halls = [hall for hall in state.halls.values()
                             if admin or (user["id"], hall["id"]) in state.assignments]
                    return self.reply(200, {"halls": halls})
                if any(hall["name"] == body["name"] for hall in state.halls.values()):
                    return self.reply(409, {"error": "HALL_EXISTS"})
                hall = {"id": state.new_id(), "name": body["name"], "hidden": False}
                state.halls[hall["id"]] = hall
                state.counters["created_halls"] += 1
                return self.reply(201, hall)
            match = re.fullmatch(r"/api/v1/operation/halls/(\d+)/employees", path)
            if match and admin:
                hall = int(match.group(1))
                if method == "POST":
                    state.assignments.add((body["userId"], hall))
                    return self.reply(204)
                return self.reply(200, {"userIds": sorted(
                    user_id for user_id, hall_id in state.assignments if hall_id == hall)})
            match = re.fullmatch(r"/api/v1/operation/halls/(\d+)/products", path)
            if match:
                hall = int(match.group(1))
                now = time.monotonic()
                visible = [product for product in state.products.values()
                           if state.projection.get(product["id"], now + 1) <= now
                           and hall in state.menus[product["menuId"]]["halls"]]
                return self.reply(200, {"hallId": hall, "products": [
                    {"id": p["id"], "name": p["name"], "value": p["value"]} for p in visible]})
            if path == "/api/v1/catalog/menus" and admin:
                return self.reply(200, {"menus": [self.menu_json(menu) for menu in state.menus.values()]})
            if path == "/api/v1/catalog/admin/menus" and admin:
                menu = {"id": state.new_id(), "name": body["name"],
                        "halls": [item["hallId"] for item in body["hallAssignments"]]}
                state.menus[menu["id"]] = menu
                return self.reply(201, {"menu": self.menu_json(menu)})
            match = re.fullmatch(r"/api/v1/catalog/admin/menus/(\d+)/(categories|products)", path)
            if match and admin:
                menu_id = int(match.group(1))
                if match.group(2) == "categories":
                    category = {"id": state.new_id(), "name": body["name"], "menuId": menu_id}
                    state.categories[category["id"]] = category
                    return self.reply(201, {"category": category})
                product = {"id": state.new_id(), "name": body["name"], "value": body["value"],
                           "menuId": menu_id, "categoryId": body["categoryId"], "isActive": True}
                state.products[product["id"]] = product
                state.projection[product["id"]] = time.monotonic() + PROJECTION_DELAY
                state.counters["created_products"] += 1
                return self.reply(201, {"product": product})
            match = re.fullmatch(r"/api/v1/operation/halls/(\d+)/orders", path)
            if match and method == "POST":
                hall = int(match.group(1))
                if not admin and (user["id"], hall) not in state.assignments:
                    return self.reply(403, {"error": "HALL_FORBIDDEN"})
                order = {"id": state.new_id(), "hallId": hall, "external": True, "items": []}
                state.orders[order["id"]] = order
                state.publish(hall, "order.created", order["id"])
                return self.reply(201, {"order": order})
            match = re.fullmatch(r"/api/v1/operation/orders/(\d+)/(items/batch|close)", path)
            if match and method == "POST":
                order = state.orders[int(match.group(1))]
                if match.group(2) == "close":
                    state.publish(order["hallId"], "order.closed", order["id"])
                else:
                    order["items"] += body["items"]
                    state.publish(order["hallId"], "order.item_added", order["id"])
                return self.reply(200, {"order": order})
            return self.reply(404, {"error": "NOT_FOUND"})

        def menu_json(self, menu):
            categories = []
            for category in state.categories.values():
                if category["menuId"] == menu["id"]:
                    products = [p for p in state.products.values()
                                if p["categoryId"] == category["id"]]
                    categories.append(dict(category, products=products, subcategories=[]))
            return {"id": menu["id"], "name": menu["name"], "categories": categories,
                    "hallAssignments": [{"hallId": hall, "isPrimary": True}
                                        for hall in menu["halls"]]}

    return Handler


class RealtimeConnection(threading.Thread):
    def __init__(self, state, sock, origin):
        super().__init__(daemon=True)
        self.state, self.sock, self.origin = state, sock, origin
        self.halls: set[int] = set()
        self.write_lock = threading.Lock()

    def send(self, text, hall_id=None):
        if hall_id is not None and hall_id not in self.halls:
            return
        payload = text.encode()
        header = bytes([0x80 | OP_TEXT]) + (bytes([len(payload)]) if len(payload) < 126
                                             else bytes([126]) + struct.pack("!H", len(payload)))
        with self.write_lock:
            self.sock.sendall(header + payload)

    def run(self):
        try:
            request = b""
            while b"\r\n\r\n" not in request:
                request += self.sock.recv(4096)
            head, buffer = request.split(b"\r\n\r\n", 1)
            lines = head.decode().split("\r\n")
            headers = {k.strip().lower(): v.strip() for k, _, v in
                       (line.partition(":") for line in lines[1:])}
            token = headers.get("authorization", "").removeprefix("DPoP ")
            problem = check_proof(self.state, headers.get("dpop", ""), "GET",
                                  self.origin + "/api/v1/realtime", token)
            self.sock.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                               "Connection: Upgrade\r\nSec-WebSocket-Accept: "
                               f"{accept_key(headers['sec-websocket-key'])}\r\n\r\n").encode())
            if problem or token_user(self.state, token) is None:
                self.sock.sendall(bytes([0x80 | OP_CLOSE, 2]) + struct.pack("!H", 4401))
                return
            self.state.subscribers.append(self)
            while True:
                frame = decode_frame(buffer)
                if frame is None:
                    chunk = self.sock.recv(65536)
                    if not chunk:
                        return
                    buffer += chunk
                    continue
                _, opcode, payload, used = frame
                buffer = buffer[used:]
                if opcode == OP_CLOSE:
                    return
                if opcode == OP_PING:
                    continue
                message = json.loads(payload)
                if message["type"] == "ping":
                    self.send(json.dumps({"type": "pong"}))
                elif message["type"] == "subscribe":
                    self.halls.add(message["hallId"])
                    self.send(json.dumps({"type": "subscribed", "hallId": message["hallId"],
                                          "layoutVersion": 1, "permissionsVersion": 1}))
        except OSError:
            return
        finally:
            if self in self.state.subscribers:
                self.state.subscribers.remove(self)
            self.sock.close()


class FakeStack:
    """Arranca el API y el WSS falsos en 127.0.0.1 con nombres ``prometeo``."""

    def __init__(self, directory: Path):
        self.directory = directory
        self.ca, certificate, key = make_certificates(directory)
        self.context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self.context.load_cert_chain(certificate, key)
        self.state = State()
        self.api = ThreadingHTTPServer(("127.0.0.1", 0), None)
        self.api_port = self.api.server_address[1]
        self.api_origin = f"https://prometeo:{self.api_port}"
        self.api.RequestHandlerClass = make_api_handler(self.state, self.api_origin)
        self.api.socket = self.context.wrap_socket(self.api.socket, server_side=True)
        self.realtime = socket.create_server(("127.0.0.1", 0))
        self.rt_port = self.realtime.getsockname()[1]
        self.rt_origin = f"wss://prometeo:{self.rt_port}"

    def start(self):
        threading.Thread(target=self.api.serve_forever, daemon=True).start()
        threading.Thread(target=self.accept_realtime, daemon=True).start()
        local = self.directory / "stack" / ".local"
        (local / "ca").mkdir(parents=True)
        (local / "ca" / "ca.crt").write_bytes(self.ca.read_bytes())
        (local / "dev.env").write_text(
            "COMPOSE_PROJECT_NAME=fakeproj\n"
            f"PUBLIC_API_ORIGIN={self.api_origin}\n"
            f"REALTIME_PUBLIC_ORIGIN={self.rt_origin}\n")
        return self.directory / "stack"

    def accept_realtime(self):
        while True:
            try:
                raw, _ = self.realtime.accept()
                sock = self.context.wrap_socket(raw, server_side=True)
            except OSError:
                return
            RealtimeConnection(self.state, sock, self.rt_origin).start()

    def stop(self):
        self.api.shutdown()
        self.api.server_close()
        self.realtime.close()
