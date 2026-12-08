"""Prepara y verifica usuarios e inventario"""
import argparse
import concurrent.futures
import json
import subprocess
import sys
import time
import urllib.error
import urllib.request


def wait_for_gateway(base_url: str, timeout_sec: int = 90) -> None:
    """Espera hasta que api-gateway y gestor-usuarios respondan."""
    deadline = time.time() + timeout_sec
    last_err = None
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(f"{base_url}/health", timeout=3) as resp:
                if resp.status == 200:
                    return
        except Exception as exc:
            last_err = exc
        time.sleep(2)
    raise RuntimeError(f"api-gateway no respondió en {timeout_sec}s: {last_err}")


def _register_one(base_url: str, idx: int) -> str:
    payload = json.dumps({
        "email": f"k6_est_{idx}@unal.edu.co",
        "name": f"Estudiante K6 {idx}",
        "password": "Password123!",
        "role": "Usuario",
        "user_type": "ESTUDIANTE",
    }).encode("utf-8")
    req = urllib.request.Request(
        f"{base_url}/users/register",
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                if resp.status in (200, 201):
                    return "created"
        except urllib.error.HTTPError as e:
            body = e.read().decode("utf-8", errors="replace")
            if e.code == 400 and "ya existe" in body:
                return "exists"
            if attempt == 2:
                return f"http_{e.code}:{body}"
        except Exception as e:
            if attempt == 2:
                return f"err:{e}"
        time.sleep(1)
    return "err:unknown"


def seed_users(base_url: str, user_count: int) -> dict:
    """Registra user_count estudiantes de prueba y valida su conteo en bd_usuarios."""
    counts = {"created": 0, "exists": 0, "failed": 0}
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        results = list(pool.map(lambda i: _register_one(base_url, i), range(1, user_count + 1)))
    for res in results:
        if res == "created":
            counts["created"] += 1
        elif res == "exists":
            counts["exists"] += 1
        else:
            counts["failed"] += 1
            print(f"[seed_users] Fallo registro: {res}", file=sys.stderr)

    # Verificación directa en PostgreSQL (bd_usuarios)
    out = subprocess.check_output(
        [
            "docker", "exec", "-i", "bd_usuarios",
            "psql", "-U", "user_buffit", "-d", "bd_usuarios", "-t", "-A",
            "-c", "SELECT COUNT(*) FROM users WHERE email LIKE 'k6_est_%';",
        ],
        text=True,
    ).strip()
    db_count = int(out)
    counts["db_verified_users"] = db_count
    if db_count < user_count:
        raise RuntimeError(f"Se esperaban >= {user_count} usuarios en bd_usuarios, hay {db_count}")
    return counts


def replenish_inventory(dining_hall: str, stock_per_item: int) -> dict:
    """Reabastece el inventario del comedor y verifica que todos los ítems tengan stock exacto."""
    py_script = (
        "import json; "
        "from datetime import datetime, timezone; "
        "from app.database import get_db; "
        "from app import inventory_service as svc; "
        "db = get_db(); "
        "svc.seed_demo_data(db); "
        f"res = db.items.update_many({{'dining_hall': {dining_hall!r}}}, "
        f"{{'$set': {{'quantity': {stock_per_item}, 'updated_at': datetime.now(timezone.utc)}}}}); "
        f"items = list(db.items.find({{'dining_hall': {dining_hall!r}}}, {{'_id': 0, 'product_name': 1, 'quantity': 1}})); "
        "print(json.dumps({'matched': res.matched_count, 'items': items}))"
    )
    out = subprocess.check_output(
        ["docker", "exec", "gestor_inventario", "python", "-c", py_script],
        text=True,
    ).strip()
    data = json.loads(out)
    items = data.get("items", [])
    if not items:
        raise RuntimeError(f"No se encontraron ítems en inventario para {dining_hall}")
    mismatched = [i for i in items if i["quantity"] != stock_per_item]
    if mismatched:
        raise RuntimeError(f"Ítems con stock distinto a {stock_per_item}: {mismatched}")
    return {"items_count": len(items), "stock_per_item": stock_per_item}


def main():
    parser = argparse.ArgumentParser(description="Prepara y verifica usuarios e inventario para pruebas k6.")
    parser.add_argument("--base-url", default="http://localhost:8000")
    parser.add_argument("--users", type=int, default=250)
    parser.add_argument("--dining-hall", default="Comedor Central")
    parser.add_argument("--stock", type=int, default=100000)
    args = parser.parse_args()

    wait_for_gateway(args.base_url)
    user_info = seed_users(args.base_url, args.users)
    inv_info = replenish_inventory(args.dining_hall, args.stock)
    print(json.dumps({"users": user_info, "inventory": inv_info}, ensure_ascii=False))


if __name__ == "__main__":
    main()
