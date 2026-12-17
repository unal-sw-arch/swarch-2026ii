"""Prueba de humo WSS del Lab 5 con varias réplicas de operation (rol P3).

Simula dos tablets del mismo salón con dos meseros creados por
``seed_load_data.py``: una escucha el salón por WSS (``realtime``) y la otra
crea, llena y cobra pedidos externos por HTTPS a través del gateway, que los
reparte entre las réplicas. Comprueba que, para cada pedido, llegan por WSS sus
eventos ``order.created`` y ``order.closed``, cualquiera que sea la réplica que
los publicó. Con ``--gateway-log`` cuenta además en el log del gateway qué
réplica atendió las peticiones de la prueba.

Sale con código 1 si falta algún evento o alguna respuesta no es la esperada.

    python3 -B laboratory_05/environment/smoke_realtime.py --connect 127.0.0.1 \
        --cycles 30 --workers 3 --gateway-log
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
import csv
import json
from pathlib import Path
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from lab05_common import (  # noqa: E402
    Lab05Error, Origin, Stack, add_stack_arguments, compose_containers, login, run,
)
from wss_client import WebSocket, WebSocketClosed, WebSocketError  # noqa: E402

REALTIME_PATH = "/api/v1/realtime"
REQUIRED_KINDS = ("order.created", "order.closed")


def load_waiters(private_dir: Path, hall_index: int):
    csv_path = private_dir / "waiters.csv"
    if not csv_path.is_file():
        raise Lab05Error(f"no existe {csv_path}; ejecute antes seed_load_data.py")
    with csv_path.open(encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle))
    halls = sorted({int(row["hall_id"]) for row in rows})
    if not halls or hall_index >= len(halls):
        raise Lab05Error(f"el CSV tiene {len(halls)} salones")
    hall = halls[hall_index]
    waiters = [row for row in rows if int(row["hall_id"]) == hall]
    if len(waiters) < 2:
        raise Lab05Error(f"el salón {hall} necesita al menos 2 meseros en el CSV")
    products = [int(waiters[0][key]) for key in sorted(waiters[0]) if key.startswith("product_id_")]
    return hall, waiters[0], waiters[1], products


class EventCollector(threading.Thread):
    """Lee el WSS en segundo plano y agrupa los eventos por pedido."""

    def __init__(self, socket: WebSocket, hall: int):
        super().__init__(daemon=True)
        self.socket, self.hall = socket, hall
        self.by_order: dict[int, dict[str, float]] = defaultdict(dict)
        self.kinds = Counter()
        self.errors: list[str] = []
        self.lock = threading.Lock()
        self.stop_requested = threading.Event()

    def run(self):
        while not self.stop_requested.is_set():
            try:
                text = self.socket.receive(timeout=0.5)
            except WebSocketClosed as closed:
                if not self.stop_requested.is_set():
                    self.errors.append(f"WSS cerrado con código {closed.code}")
                return
            except (OSError, WebSocketError) as error:
                if not self.stop_requested.is_set():
                    self.errors.append(f"WSS: {error}")
                return
            if text is None:
                continue
            message = json.loads(text)
            if message.get("type") == "error":
                self.errors.append(f"error WSS {message.get('error')}")
            if message.get("type") != "event":
                continue
            event = message["event"]
            if event.get("hallId") != self.hall:
                continue
            with self.lock:
                self.kinds[event.get("kind")] += 1
                if str(event.get("kind", "")).startswith("order."):
                    self.by_order[event.get("entityId")].setdefault(event["kind"], time.monotonic())

    def missing(self, order_ids):
        with self.lock:
            return {order: [kind for kind in REQUIRED_KINDS if kind not in self.by_order.get(order, {})]
                    for order in order_ids
                    if any(kind not in self.by_order.get(order, {}) for kind in REQUIRED_KINDS)}


def open_wss(stack: Stack, connect: str | None, session) -> WebSocket:
    origin = Origin(stack.realtime_origin, stack.ca_file, connect)
    sock = origin.tls_socket()
    headers = session.headers("GET", origin.url(REALTIME_PATH))
    headers.pop("X-Prometeo-Client")
    host_header = origin.host if origin.port == 443 else f"{origin.host}:{origin.port}"
    try:
        return WebSocket.connect(sock, host_header, REALTIME_PATH, headers)
    except Exception:
        sock.close()
        raise


def wait_message(socket: WebSocket, wanted_type: str, timeout: float) -> dict:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        text = socket.receive(timeout=max(0.1, deadline - time.monotonic()))
        if text is None:
            continue
        message = json.loads(text)
        if message.get("type") == wanted_type:
            return message
        if message.get("type") == "error":
            raise Lab05Error(f"WSS respondió error {message.get('error')}")
    raise Lab05Error(f"no llegó '{wanted_type}' por WSS en {timeout} s")


def order_cycle(session, hall, products, results, lock):
    order = session.call("POST", f"/api/v1/operation/halls/{hall}/orders", {"external": True})
    steps = [order[0]]
    order_id = None
    if order[0] == 201:
        order_id = order[2]["order"]["id"]
        batch = session.call("POST", f"/api/v1/operation/orders/{order_id}/items/batch",
                             {"items": [{"productId": product, "quantity": 1}
                                        for product in products[:3]]})
        steps.append(batch[0])
        if batch[0] == 200:
            steps.append(session.call("POST", f"/api/v1/operation/orders/{order_id}/close",
                                      {"paymentMethod": "cash"})[0])
    ok = steps == [201, 200, 200]
    with lock:
        results.append((order_id, ok, steps))


def gateway_distribution(project: str, since: str) -> Counter:
    counts = Counter()
    for gateway in compose_containers(project, "gateway"):
        output = run(["docker", "logs", "--since", since, gateway["id"]]).stdout.decode(
            "utf-8", "replace")
        for line in output.splitlines():
            start = line.find("{")
            if start < 0:
                continue
            try:
                entry = json.loads(line[start:])
            except ValueError:
                continue
            if str(entry.get("path", "")).startswith("/api/v1/operation/"):
                counts[entry.get("upstream", "(sin campo upstream)")] += 1
    return counts


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    add_stack_arguments(parser)
    parser.add_argument("--connect", help="Dirección a la que conectar (p. ej. 127.0.0.1) "
                        "conservando los nombres de PUBLIC_API_ORIGIN y REALTIME_PUBLIC_ORIGIN")
    parser.add_argument("--hall-index", type=int, default=0, help="Salón del CSV (0..3)")
    parser.add_argument("--cycles", type=int, default=30)
    parser.add_argument("--workers", type=int, default=3)
    parser.add_argument("--event-timeout", type=float, default=15.0)
    parser.add_argument("--gateway-log", action="store_true",
                        help="Cuenta en el log del gateway qué réplica atendió cada petición")
    args = parser.parse_args(argv)

    stack = Stack(args.stack_dir, args.local_dir)
    if not stack.realtime_origin:
        raise Lab05Error("dev.env no tiene REALTIME_PUBLIC_ORIGIN")
    hall, listener_row, actor_row, products = load_waiters(stack.private_dir, args.hall_index)
    api = Origin(stack.api_origin, stack.ca_file, args.connect)
    since = time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(time.time() - 1)) + "Z"

    with tempfile.TemporaryDirectory() as directory:
        listener = login(api, Path(directory), "listener", listener_row["username"],
                         listener_row["password"], "operational")
        actor = login(api, Path(directory), "actor", actor_row["username"],
                      actor_row["password"], "operational")
        try:
            socket = open_wss(stack, args.connect, listener)
        except (OSError, WebSocketError) as error:
            raise Lab05Error(f"no se pudo abrir el WSS en {stack.realtime_origin}: {error}")
        try:
            socket.send_text(json.dumps({"type": "ping"}))
            wait_message(socket, "pong", 10)
            socket.send_text(json.dumps({"type": "subscribe", "hallId": hall}))
            subscribed = wait_message(socket, "subscribed", 10)
            print(f"[wss] suscrito al salón {hall} (layoutVersion "
                  f"{subscribed.get('layoutVersion')}) como {listener_row['username']}")

            collector = EventCollector(socket, hall)
            collector.start()
            results, lock = [], threading.Lock()
            started = time.monotonic()
            with ThreadPoolExecutor(max_workers=args.workers) as pool:
                for _ in range(args.cycles):
                    pool.submit(order_cycle, actor, hall, products, results, lock)
            http_seconds = time.monotonic() - started
            failed = [steps for _, ok, steps in results if not ok]
            order_ids = [order_id for order_id, ok, _ in results if ok]

            deadline = time.monotonic() + args.event_timeout
            while collector.missing(order_ids) and time.monotonic() < deadline \
                    and not collector.errors:
                time.sleep(0.2)
            missing = collector.missing(order_ids)
            collector.stop_requested.set()
        finally:
            socket.close()

    print(f"[wss] ciclos HTTP correctos {len(order_ids)}/{args.cycles} en {http_seconds:.1f} s")
    print(f"[wss] eventos recibidos por tipo: {dict(sorted(collector.kinds.items()))}")
    print(f"[wss] pedidos con order.created y order.closed: "
          f"{len(order_ids) - len(missing)}/{len(order_ids)}")
    if args.gateway_log:
        replicas = [item for item in compose_containers(stack.project, "operation")
                    if item["state"] == "running"]
        distribution = gateway_distribution(stack.project, since)
        print(f"[wss] réplicas de operation en ejecución: {len(replicas)}")
        print(f"[wss] peticiones de operación por upstream: {dict(distribution)}")
    problems = []
    if failed:
        problems.append(f"{len(failed)} ciclos HTTP fallaron (estados {failed[:3]})")
    if missing:
        problems.append(f"faltan eventos en {len(missing)} pedidos, p. ej. "
                        f"{dict(list(missing.items())[:3])}")
    problems += collector.errors
    if problems:
        raise Lab05Error("; ".join(problems))
    print("[wss] correcto")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Lab05Error as error:
        print(f"Error: {error}", file=sys.stderr)
        sys.exit(1)
