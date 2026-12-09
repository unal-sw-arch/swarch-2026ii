"""Carga los datos de la prueba de carga del Lab 5 a través del gateway (rol P3).

Crea, si no existen, 4 salones, 20 meseros (5 por salón) y 5 productos activos
en un menú primario de los 4 salones. Espera a que los productos lleguen a la
proyección de catálogo de ``operation`` (evento RabbitMQ) y, por último, inicia
sesión con cada mesero para comprobar sus credenciales y su salón.

Es idempotente: reutiliza salones, menú, categoría y productos con los mismos
nombres, y las contraseñas guardadas en el CSV privado. Solo usa la API pública
(no escribe en las bases).

Salidas privadas, fuera de Git (``<stack>/.local/lab05/``, modo 0600):

- ``waiters.csv``: ``username,password,user_id,hall_id,product_id_1..5``. La
  fila *k* pertenece al salón *k mod 4*, de modo que los primeros usuarios
  virtuales de JMeter quedan repartidos entre los salones.
- ``dataset.json``: los mismos datos sin contraseñas.

Uso típico en el servidor (la contraseña del admin se pide por consola o se
lee de ``PROMETEO_LAB05_ADMIN_PASSWORD``):

    python3 -B laboratory_05/environment/seed_load_data.py --connect 127.0.0.1
"""
from __future__ import annotations

import argparse
import csv
import getpass
import io
import json
import os
from pathlib import Path
import secrets
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from lab05_common import (  # noqa: E402
    Lab05Error, Origin, Stack, add_stack_arguments, expect, login, write_private_text,
)

HALL_COUNT = 4
WAITER_COUNT = 20
PRODUCTS = (
    ("Lab5 Producto 1", 3500),
    ("Lab5 Producto 2", 4200),
    ("Lab5 Producto 3", 5000),
    ("Lab5 Producto 4", 6500),
    ("Lab5 Producto 5", 8000),
)
MENU_NAME = "Lab5 Menu carga"
CATEGORY_NAME = "Lab5 Platos"
CSV_FIELDS = ["username", "password", "user_id", "hall_id"] + [
    f"product_id_{index}" for index in range(1, len(PRODUCTS) + 1)]


def hall_name(index: int) -> str:
    return f"Lab5 Salon {index + 1}"


def waiter_username(index: int) -> str:
    return f"lab5_mesero{index + 1:02d}"


def waiter_full_name(index: int) -> str:
    return f"Lab5 Mesero {index + 1:02d}"


def hall_for_waiter(index: int, hall_ids: list[int]) -> int:
    """Reparte meseros intercalados: 0→salón 1, 1→salón 2, … (5 por salón)."""
    return hall_ids[index % len(hall_ids)]


def new_password() -> str:
    """24 caracteres aleatorios (la API exige 12..4096)."""
    return secrets.token_urlsafe(18)


# --------------------------------------------------------------------------
# Adaptador de la API administrativa
# --------------------------------------------------------------------------

class AdminApi:
    """Llamadas administrativas usadas por la carga de datos."""

    def __init__(self, session):
        self.session = session

    def halls(self):
        body = expect(self.session.call("GET", "/api/v1/operation/halls"), 200, "listar salones")
        return body["halls"]

    def create_hall(self, name):
        response = self.session.call("POST", "/api/v1/operation/halls", {"name": name})
        if response[0] == 409:
            return None
        return expect(response, 201, f"crear salón {name}")

    def assign(self, hall_id, user_id):
        expect(self.session.call("POST", f"/api/v1/operation/halls/{hall_id}/employees",
                                 {"userId": user_id}), 204, f"asignar {user_id} al salón {hall_id}")

    def hall_employees(self, hall_id):
        body = expect(self.session.call("GET", f"/api/v1/operation/halls/{hall_id}/employees"),
                      200, f"leer meseros del salón {hall_id}")
        return body["userIds"]

    def employees(self):
        body = expect(self.session.call("GET", "/api/v1/identity/admin/employees"), 200,
                      "listar empleados")
        return body["employees"]

    def create_employee(self, username, full_name, password):
        body = expect(self.session.call("POST", "/api/v1/identity/admin/employees", {
            "fullName": full_name, "username": username, "password": password, "role": "waiter",
        }), 201, f"crear mesero {username}")
        return body["employee"]

    def set_password(self, user_id, password):
        expect(self.session.call("PATCH", f"/api/v1/identity/admin/employees/{user_id}",
                                 {"password": password}), 200, f"cambiar contraseña de {user_id}")

    def menus(self):
        body = expect(self.session.call("GET", "/api/v1/catalog/menus"), 200, "listar menús")
        return body["menus"]

    def create_menu(self, name, hall_ids):
        body = expect(self.session.call("POST", "/api/v1/catalog/admin/menus", {
            "name": name,
            "hallAssignments": [{"hallId": hall, "isPrimary": True} for hall in hall_ids],
        }), 201, "crear menú")
        return body["menu"]

    def create_category(self, menu_id, name):
        body = expect(self.session.call("POST", f"/api/v1/catalog/admin/menus/{menu_id}/categories",
                                        {"name": name}), 201, "crear categoría")
        return body["category"]

    def create_product(self, menu_id, category_id, name, value):
        body = expect(self.session.call("POST", f"/api/v1/catalog/admin/menus/{menu_id}/products", {
            "name": name, "value": value, "categoryId": category_id,
            "ingredientIds": [], "hallIds": [],
        }), 201, f"crear producto {name}")
        return body["product"]

    def hall_products(self, hall_id):
        body = expect(self.session.call("GET", f"/api/v1/operation/halls/{hall_id}/products"),
                      200, f"leer productos del salón {hall_id}")
        return body["products"]


# --------------------------------------------------------------------------
# Lógica de carga (independiente del transporte, probada con una API falsa)
# --------------------------------------------------------------------------

def ensure_halls(api, log):
    wanted = [hall_name(index) for index in range(HALL_COUNT)]
    for name in wanted:
        if api.create_hall(name):
            log(f"salón creado: {name}")
    by_name = {hall["name"]: hall for hall in api.halls()}
    missing = [name for name in wanted if name not in by_name]
    if missing:
        raise Lab05Error(f"no se encontraron los salones {missing}")
    hidden = [name for name in wanted if by_name[name].get("hidden")]
    if hidden:
        raise Lab05Error(f"los salones {hidden} están ocultos; muéstrelos desde el cliente admin")
    return [{"id": by_name[name]["id"], "name": name} for name in wanted]


def ensure_waiters(api, saved_passwords, reset_passwords, log, password_factory=new_password):
    existing = {employee["username"]: employee for employee in api.employees()}
    waiters = []
    for index in range(WAITER_COUNT):
        username = waiter_username(index)
        password = saved_passwords.get(username)
        employee = existing.get(username)
        if employee is None:
            password = password or password_factory()
            employee = api.create_employee(username, waiter_full_name(index), password)
            log(f"mesero creado: {username}")
        else:
            if not employee.get("active", True):
                raise Lab05Error(f"{username} existe pero está dado de baja; use otro entorno")
            if employee.get("role") != "waiter":
                raise Lab05Error(f"{username} existe con rol {employee.get('role')!r}")
            if password is None:
                if not reset_passwords:
                    raise Lab05Error(
                        f"{username} ya existe y su contraseña no está en el CSV privado. "
                        "Recupere el CSV o repita con --reset-passwords")
                password = password_factory()
                api.set_password(employee["id"], password)
                log(f"contraseña regenerada: {username}")
        waiters.append({"index": index, "username": username, "password": password,
                        "userId": employee["id"]})
    return waiters


def assign_waiters(api, waiters, halls, log):
    hall_ids = [hall["id"] for hall in halls]
    for waiter in waiters:
        waiter["hallId"] = hall_for_waiter(waiter["index"], hall_ids)
        api.assign(waiter["hallId"], waiter["userId"])
    for hall in halls:
        assigned = set(api.hall_employees(hall["id"]))
        expected = {waiter["userId"] for waiter in waiters if waiter["hallId"] == hall["id"]}
        if not expected <= assigned:
            raise Lab05Error(f"faltan asignaciones en el salón {hall['id']}")
        extra = assigned - expected
        if extra:
            log(f"aviso: el salón {hall['name']} tiene además los usuarios {sorted(extra)}")
    log(f"{len(waiters)} meseros asignados ({WAITER_COUNT // HALL_COUNT} por salón)")


def walk_products(categories):
    for category in categories:
        yield category, category.get("products", [])
        yield from walk_products(category.get("subcategories", []))


def ensure_catalog(api, halls, log):
    hall_ids = sorted(hall["id"] for hall in halls)
    menu = next((item for item in api.menus() if item["name"] == MENU_NAME), None)
    if menu is None:
        menu = api.create_menu(MENU_NAME, hall_ids)
        log(f"menú creado: {MENU_NAME}")
    primary = sorted(item["hallId"] for item in menu.get("hallAssignments", [])
                     if item.get("isPrimary"))
    if primary != hall_ids:
        raise Lab05Error(f"el menú {MENU_NAME!r} es primario en {primary}, se esperaba {hall_ids}")
    category = next((item for item, _ in walk_products(menu.get("categories", []))
                     if item["name"] == CATEGORY_NAME), None)
    if category is None:
        category = api.create_category(menu["id"], CATEGORY_NAME)
        log(f"categoría creada: {CATEGORY_NAME}")
    current = {}
    for _, products in walk_products(menu.get("categories", [])):
        for product in products:
            current[product["name"]] = product
    products = []
    for name, value in PRODUCTS:
        product = current.get(name)
        if product is None:
            product = api.create_product(menu["id"], category["id"], name, value)
            log(f"producto creado: {name}")
        elif product.get("isActive") is False:
            raise Lab05Error(f"el producto {name!r} está inactivo")
        products.append({"id": product["id"], "name": name, "value": product.get("value", value)})
    return menu["id"], category["id"], products


def wait_for_projection(api, halls, products, timeout, log, sleep=time.sleep, clock=time.monotonic):
    wanted = {product["id"] for product in products}
    deadline = clock() + timeout
    pending = {hall["id"] for hall in halls}
    while pending:
        for hall_id in sorted(pending):
            present = {item["id"] for item in api.hall_products(hall_id)}
            if wanted <= present:
                pending.discard(hall_id)
        if not pending:
            break
        if clock() >= deadline:
            raise Lab05Error(
                f"los productos no llegaron a operation en los salones {sorted(pending)} "
                f"tras {timeout} s. Revise RabbitMQ y la provisión AMQP")
        sleep(1)
    log("los 5 productos están en la proyección de operation de los 4 salones")


def check_waiter_logins(origin, waiters, log):
    """Inicia sesión una vez con cada mesero (scrypt, en serie) y revisa su salón."""
    with tempfile.TemporaryDirectory() as directory:
        for waiter in waiters:
            session = login(origin, Path(directory), waiter["username"], waiter["username"],
                            waiter["password"], "operational")
            body = expect(session.call("GET", "/api/v1/operation/halls"), 200,
                          f"salones de {waiter['username']}")
            visible = [hall["id"] for hall in body["halls"]]
            if visible != [waiter["hallId"]]:
                raise Lab05Error(f"{waiter['username']} ve los salones {visible}, "
                                 f"se esperaba [{waiter['hallId']}]")
    log(f"login comprobado para los {len(waiters)} meseros")


# --------------------------------------------------------------------------
# Archivos privados
# --------------------------------------------------------------------------

def read_saved_passwords(path: Path) -> dict[str, str]:
    if not path.is_file():
        return {}
    with path.open(encoding="utf-8", newline="") as handle:
        return {row["username"]: row["password"] for row in csv.DictReader(handle)
                if row.get("username") and row.get("password")}


def render_csv(waiters, products) -> str:
    buffer = io.StringIO()
    writer = csv.DictWriter(buffer, fieldnames=CSV_FIELDS, lineterminator="\n")
    writer.writeheader()
    for waiter in sorted(waiters, key=lambda item: item["index"]):
        row = {"username": waiter["username"], "password": waiter["password"],
               "user_id": waiter["userId"], "hall_id": waiter["hallId"]}
        for position, product in enumerate(products, start=1):
            row[f"product_id_{position}"] = product["id"]
        writer.writerow(row)
    return buffer.getvalue()


def dataset(origin, halls, menu_id, category_id, products, waiters) -> dict:
    return {
        "origin": origin,
        "generatedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "halls": halls,
        "menuId": menu_id,
        "categoryId": category_id,
        "products": products,
        "waiters": [{"username": waiter["username"], "userId": waiter["userId"],
                     "hallId": waiter["hallId"]}
                    for waiter in sorted(waiters, key=lambda item: item["index"])],
    }


def seed(api, saved_passwords, *, reset_passwords, projection_timeout, log):
    halls = ensure_halls(api, log)
    waiters = ensure_waiters(api, saved_passwords, reset_passwords, log)
    assign_waiters(api, waiters, halls, log)
    menu_id, category_id, products = ensure_catalog(api, halls, log)
    wait_for_projection(api, halls, products, projection_timeout, log)
    return halls, menu_id, category_id, products, waiters


def admin_password() -> str:
    value = os.environ.get("PROMETEO_LAB05_ADMIN_PASSWORD")
    if value:
        return value
    if not sys.stdin.isatty():
        raise Lab05Error("defina PROMETEO_LAB05_ADMIN_PASSWORD o ejecute en una terminal")
    return getpass.getpass("Contraseña del admin: ")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    add_stack_arguments(parser)
    parser.add_argument("--connect", help="Dirección a la que conectar (p. ej. 127.0.0.1) "
                        "conservando el nombre de PUBLIC_API_ORIGIN para TLS y DPoP")
    parser.add_argument("--admin-user", default="admin")
    parser.add_argument("--reset-passwords", action="store_true",
                        help="Regenera la contraseña de meseros existentes que no estén en el CSV")
    parser.add_argument("--skip-login-check", action="store_true",
                        help="No inicia sesión con los 20 meseros al final")
    parser.add_argument("--projection-timeout", type=int, default=60)
    args = parser.parse_args(argv)

    stack = Stack(args.stack_dir, args.local_dir)
    csv_path = stack.private_dir / "waiters.csv"
    json_path = stack.private_dir / "dataset.json"
    origin = Origin(stack.api_origin, stack.ca_file, args.connect)
    log = lambda message: print(f"[seed] {message}", flush=True)  # noqa: E731

    saved = read_saved_passwords(csv_path)
    with tempfile.TemporaryDirectory() as directory:
        admin = login(origin, Path(directory), "admin", args.admin_user, admin_password(), "admin")
        halls, menu_id, category_id, products, waiters = seed(
            AdminApi(admin), saved, reset_passwords=args.reset_passwords,
            projection_timeout=args.projection_timeout, log=log)

    # El CSV se guarda antes de comprobar los logins: si algo falla después,
    # las contraseñas nuevas no se pierden.
    write_private_text(csv_path, render_csv(waiters, products))
    write_private_text(json_path, json.dumps(
        dataset(stack.api_origin, halls, menu_id, category_id, products, waiters),
        indent=2, ensure_ascii=False) + "\n")
    log(f"CSV privado: {csv_path}")
    log(f"resumen sin contraseñas: {json_path}")

    if not args.skip_login_check:
        check_waiter_logins(origin, waiters, log)
    log("salones: " + ", ".join(f"{hall['name']}={hall['id']}" for hall in halls))
    log("productos: " + ", ".join(str(product["id"]) for product in products))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Lab05Error as error:
        print(f"Error: {error}", file=sys.stderr)
        sys.exit(1)
