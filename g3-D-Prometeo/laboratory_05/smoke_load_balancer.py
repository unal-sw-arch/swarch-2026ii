"""Smoke test del Lab 5: flujo real de pedidos a través del gateway balanceado.

Usa el stack ya levantado con fixtures de desarrollo (admin/admin y el mesero
daguilastro). No es la prueba de carga: comprueba que el flujo que medirá
JMeter funciona con las réplicas y deja datos para revisar el reparto en el log
del gateway (campo "upstream").

Uso:
  python3 -B laboratory_05/smoke_load_balancer.py \
      --origin https://localhost:8443 --ca .local/ca/ca.crt [--cycles 30] [--workers 6]

Pasos: login admin y mesero, salón nuevo con el mesero asignado, menú,
categoría y producto en catálogo, espera a que el producto llegue a la
proyección de operación (evento RabbitMQ) y ciclos concurrentes de pedido
externo, lote de 3 productos y cobro en efectivo. Sale con código 1 ante
cualquier respuesta inesperada.
"""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts" / "tests"))
from dpop_client import IdentityClient, Installation  # noqa: E402

ADMIN = ("admin", "admin", "admin")
WAITER = ("daguilastro", "1234567890@Bc", "operational")


class Session:
    def __init__(self, http, installation, token, client):
        self.http, self.installation = http, installation
        self.token, self.client = token, client

    def call(self, method, path, body=None):
        proof = self.installation.proof(method, self.http.origin + path, self.token)
        return self.http.request(method, path, body, {
            "Authorization": "DPoP " + self.token,
            "DPoP": proof,
            "X-Prometeo-Client": self.client,
        })


def expect(response, status, step):
    if response[0] != status:
        raise RuntimeError(f"{step}: se esperaba {status} y llegó {response[0]} {response[2]!r}")
    return response[2]


def login(http, directory, name, credentials):
    username, password, client = credentials
    installation = Installation(directory, name)
    body = expect(http.login(installation, username, password, client), 200, f"login {username}")
    return Session(http, installation, body["token"], client), body["user"]["id"]


def prepare(admin, waiter_id):
    stamp = time.strftime("%H%M%S")
    hall = expect(admin.call("POST", "/api/v1/operation/halls",
                             {"name": f"Lab5 {stamp}"}), 201, "crear salón")["id"]
    expect(admin.call("POST", f"/api/v1/operation/halls/{hall}/employees",
                      {"userId": waiter_id}), 204, "asignar mesero")
    menu = expect(admin.call("POST", "/api/v1/catalog/admin/menus", {
        "name": f"Lab5 menu {stamp}",
        "hallAssignments": [{"hallId": hall, "isPrimary": True}],
    }), 201, "crear menú")["menu"]["id"]
    category = expect(admin.call("POST", f"/api/v1/catalog/admin/menus/{menu}/categories",
                                 {"name": f"Lab5 cat {stamp}"}), 201,
                      "crear categoría")["category"]["id"]
    product = expect(admin.call("POST", f"/api/v1/catalog/admin/menus/{menu}/products", {
        "name": f"Lab5 producto {stamp}", "value": 3500, "categoryId": category,
        "ingredientIds": [], "hallIds": [],
    }), 201, "crear producto")["product"]["id"]
    return hall, product


def wait_for_product(waiter, hall, product, timeout=30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        body = expect(waiter.call("GET", f"/api/v1/operation/halls/{hall}/products"),
                      200, "leer productos del salón")
        if any(item["id"] == product for item in body["products"]):
            return
        time.sleep(1)
    raise RuntimeError("el producto no llegó a la proyección de operación por RabbitMQ")


def order_cycle(waiter, hall, product, statuses, lock):
    steps = []
    order = waiter.call("POST", f"/api/v1/operation/halls/{hall}/orders", {"external": True})
    steps.append(("crear", order[0]))
    if order[0] == 201:
        order_id = order[2]["order"]["id"]
        batch = waiter.call("POST", f"/api/v1/operation/orders/{order_id}/items/batch",
                            {"items": [{"productId": product, "quantity": 1}] * 3})
        steps.append(("lote", batch[0]))
        if batch[0] == 200:
            closed = waiter.call("POST", f"/api/v1/operation/orders/{order_id}/close",
                                 {"paymentMethod": "cash"})
            steps.append(("cobrar", closed[0]))
    with lock:
        statuses.update(steps)
    return all(status in (200, 201) for _, status in steps) and len(steps) == 3


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--origin", required=True, help="PUBLIC_API_ORIGIN del stack")
    parser.add_argument("--ca", required=True, type=Path, help="CA de desarrollo (.local/ca/ca.crt)")
    parser.add_argument("--cycles", type=int, default=30)
    parser.add_argument("--workers", type=int, default=6)
    args = parser.parse_args()

    http = IdentityClient(args.origin, args.ca)
    with tempfile.TemporaryDirectory() as directory:
        admin, _ = login(http, directory, "admin", ADMIN)
        waiter, waiter_id = login(http, directory, "waiter", WAITER)
        hall, product = prepare(admin, waiter_id)
        print(f"salón={hall} producto={product}: esperando la proyección de catálogo")
        wait_for_product(waiter, hall, product)

        statuses, lock = Counter(), threading.Lock()
        started = time.monotonic()
        with ThreadPoolExecutor(max_workers=args.workers) as pool:
            results = list(pool.map(
                lambda _: order_cycle(waiter, hall, product, statuses, lock),
                range(args.cycles)))
        elapsed = time.monotonic() - started

    ok = sum(results)
    print(f"ciclos completos {ok}/{args.cycles} en {elapsed:.1f} s; respuestas {dict(statuses)}")
    if ok != args.cycles:
        sys.exit(1)


if __name__ == "__main__":
    main()
