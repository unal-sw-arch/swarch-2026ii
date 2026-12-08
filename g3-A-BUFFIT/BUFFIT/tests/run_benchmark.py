"""Orquestador de pruebas de rendimiento y escalabilidad (k6) para BUFF/T.

Ejecuta niveles 1, 50, 150 y 250 VUs (Before sin throttling y After con throttling),
con reset completo (docker compose down -v + seed/verificación), warm-up previo,
repeticiones por nivel, muestreo de recursos (docker stats) y auditoría de inventario.
"""
import argparse
import ctypes
import datetime as dt
import json
import os
import platform
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

TESTS_DIR = Path(__file__).resolve().parent
BUFFIT_DIR = TESTS_DIR.parent
RESULTS_DIR = TESTS_DIR / "results"
K6_SCRIPT = TESTS_DIR / "throttling_test.js"
SEED_SCRIPT = TESTS_DIR / "seed_and_verify.py"
REPORT_SCRIPT = TESTS_DIR / "generate_report.py"


def find_k6() -> str:
    found = shutil.which("k6")
    if found:
        return found
    win_default = Path(r"C:\Program Files\k6\k6.exe")
    if win_default.exists():
        return str(win_default)
    raise FileNotFoundError("No se encontró el ejecutable de k6 en PATH ni en C:\\Program Files\\k6\\k6.exe")


def get_total_ram_gb() -> float | None:
    try:
        class MEMORYSTATUSEX(ctypes.Structure):
            _fields_ = [
                ("dwLength", ctypes.c_ulong),
                ("dwMemoryLoad", ctypes.c_ulong),
                ("ullTotalPhys", ctypes.c_ulonglong),
                ("ullAvailPhys", ctypes.c_ulonglong),
                ("ullTotalPageFile", ctypes.c_ulonglong),
                ("ullAvailPageFile", ctypes.c_ulonglong),
                ("ullTotalVirtual", ctypes.c_ulonglong),
                ("ullAvailVirtual", ctypes.c_ulonglong),
                ("sullAvailExtendedVirtual", ctypes.c_ulonglong),
            ]
        stat = MEMORYSTATUSEX()
        stat.dwLength = ctypes.sizeof(stat)
        if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(stat)):
            return round(stat.ullTotalPhys / (1024 ** 3), 2)
    except Exception:
        pass
    return None


def collect_environment(k6_bin: str, args) -> dict:
    def _cmd(cmd):
        try:
            return subprocess.check_output(cmd, text=True, stderr=subprocess.STDOUT).strip()
        except Exception as exc:
            return f"unavailable ({exc})"

    return {
        "captured_at": dt.datetime.now().isoformat(timespec="seconds"),
        "os": platform.platform(),
        "machine": platform.machine(),
        "cpu_logical_cores": os.cpu_count(),
        "ram_gb": get_total_ram_gb(),
        "python_version": platform.python_version(),
        "docker_version": _cmd(["docker", "--version"]),
        "k6_version": _cmd([k6_bin, "version"]),
        "network": "Docker bridge local (red_publica, red_logica, red_almacenamiento)",
        "replicas": {
            "api_gateway": 1,
            "gestor_pedidos": 1,
            "gestor_inventario": 1,
            "gestor_usuarios": 1,
            "bd_pedidos": "1 (postgres:15-alpine)",
            "bd_inventario": "1 (mongo:6.0)",
        },
        "workload": {
            "levels_vus": [int(x) for x in args.levels.split(",")],
            "repeats_per_level": args.repeats,
            "ramp_up": args.ramp_up,
            "steady_duration": args.steady,
            "ramp_down": args.ramp_down,
            "warmup_vus": args.warmup_vus,
            "warmup_duration": args.warmup_duration,
            "after_throttling": {
                "ORDER_USER_COOLDOWN_SEC": args.cooldown,
                "ORDER_GLOBAL_RATE_PER_SEC": args.rate,
                "ORDER_GLOBAL_BURST": args.burst,
            },
        },
    }


def reset_and_up(env_overrides: dict, build: bool) -> None:
    env = os.environ.copy()
    env.update(env_overrides)
    subprocess.run(["docker", "compose", "down", "-v"], cwd=BUFFIT_DIR, env=env, check=True)
    cmd = ["docker", "compose", "up", "-d"]
    if build:
        cmd.append("--build")
    subprocess.run(cmd, cwd=BUFFIT_DIR, env=env, check=True)


def seed_and_verify(users: int, stock: int) -> dict:
    out = subprocess.check_output(
        [sys.executable, str(SEED_SCRIPT), "--users", str(users), "--stock", str(stock)],
        text=True,
    )
    return json.loads(out.strip().splitlines()[-1])


def start_stats_sampler(csv_path: Path, stop_event: threading.Event) -> threading.Thread:
    containers = ["gestor_pedidos", "gestor_inventario", "api_gateway", "bd_pedidos", "bd_inventario"]
    fmt = "{{.Name}},{{.CPUPerc}},{{.MemUsage}},{{.MemPerc}}"

    def _worker():
        with csv_path.open("w", encoding="utf-8") as fh:
            fh.write("timestamp,container,cpu_pct,mem_usage,mem_pct\n")
            while not stop_event.is_set():
                ts = dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
                try:
                    out = subprocess.check_output(
                        ["docker", "stats", "--no-stream", "--format", fmt, *containers],
                        text=True,
                        stderr=subprocess.DEVNULL,
                    )
                    for line in out.strip().splitlines():
                        fh.write(f"{ts},{line}\n")
                    fh.flush()
                except Exception:
                    pass
                stop_event.wait(5.0)

    t = threading.Thread(target=_worker, daemon=True)
    t.start()
    return t


def audit_inventory(initial_stock: int) -> dict:
    pg_sql = (
        "SELECT oi.product_name || '|' || SUM(oi.quantity) "
        "FROM order_items oi JOIN orders o ON o.id = oi.order_id "
        "WHERE o.status <> 'CANCELLED' GROUP BY oi.product_name;"
    )
    pg_out = subprocess.check_output(
        ["docker", "exec", "-i", "bd_pedidos", "psql", "-U", "user_buffit", "-d", "bd_pedidos", "-t", "-A", "-c", pg_sql],
        text=True,
    )
    sold = {}
    for line in pg_out.strip().splitlines():
        if "|" in line:
            name, qty = line.split("|", 1)
            sold[name] = int(qty)

    orders_count = int(subprocess.check_output(
        ["docker", "exec", "-i", "bd_pedidos", "psql", "-U", "user_buffit", "-d", "bd_pedidos", "-t", "-A",
         "-c", "SELECT COUNT(*) FROM orders WHERE status <> 'CANCELLED';"],
        text=True,
    ).strip())

    mongo_script = (
        "import json; from app.database import get_db; db = get_db(); "
        "print(json.dumps(list(db.items.find({'dining_hall': 'Comedor Central'}, {'_id': 0, 'product_name': 1, 'quantity': 1}))))"
    )
    inv_items = json.loads(subprocess.check_output(
        ["docker", "exec", "gestor_inventario", "python", "-c", mongo_script],
        text=True,
    ).strip())

    discrepancies = []
    for item in inv_items:
        name = item["product_name"]
        deducted = initial_stock - int(item["quantity"])
        sold_qty = sold.get(name, 0)
        if deducted != sold_qty or int(item["quantity"]) < 0:
            discrepancies.append({"product": name, "sold_pg": sold_qty, "deducted_mongo": deducted, "remaining": item["quantity"]})

    return {
        "orders_confirmed_pg": orders_count,
        "sold_by_product": sold,
        "discrepancies": discrepancies,
        "consistent": len(discrepancies) == 0,
    }


def run_k6(k6_bin: str, vus: int, ramp_up: str, steady: str, ramp_down: str, summary_path: Path, user_count: int) -> int:
    cmd = [
        k6_bin, "run",
        "-e", f"TARGET_VUS={vus}",
        "-e", f"RAMP_UP={ramp_up}",
        "-e", f"STEADY_DURATION={steady}",
        "-e", f"RAMP_DOWN={ramp_down}",
        "-e", f"USER_COUNT={user_count}",
        "-e", "APPLY_THRESHOLDS=false",
        "--summary-export", str(summary_path),
        str(K6_SCRIPT),
    ]
    proc = subprocess.run(cmd, cwd=BUFFIT_DIR)
    return proc.returncode


def main():
    parser = argparse.ArgumentParser(description="Benchmark automatizado Lab 05 en k6 para BUFF/T.")
    parser.add_argument("--phases", default="before,after", help="Fases a ejecutar: before,after")
    parser.add_argument("--levels", default="1,50,150,250", help="Niveles de VUs separados por coma")
    parser.add_argument("--repeats", type=int, default=3, help="Repeticiones por nivel")
    parser.add_argument("--ramp-up", default="20s")
    parser.add_argument("--steady", default="1m")
    parser.add_argument("--ramp-down", default="10s")
    parser.add_argument("--warmup-vus", type=int, default=10)
    parser.add_argument("--warmup-duration", default="20s")
    parser.add_argument("--users", type=int, default=250)
    parser.add_argument("--stock", type=int, default=100000)
    parser.add_argument("--rate", type=float, default=20.0, help="ORDER_GLOBAL_RATE_PER_SEC para fase after")
    parser.add_argument("--burst", type=int, default=35, help="ORDER_GLOBAL_BURST para fase after")
    parser.add_argument("--cooldown", type=float, default=1.0, help="ORDER_USER_COOLDOWN_SEC para fase after")
    parser.add_argument("--skip-build", action="store_true")
    args = parser.parse_args()

    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    k6_bin = find_k6()
    env_doc = collect_environment(k6_bin, args)
    (RESULTS_DIR / "environment.json").write_text(json.dumps(env_doc, indent=2, ensure_ascii=False), encoding="utf-8")

    phases = [p.strip().lower() for p in args.phases.split(",") if p.strip()]
    levels = [int(x.strip()) for x in args.levels.split(",") if x.strip()]
    first_build = not args.skip_build

    for phase in phases:
        throttling_enabled = "false" if phase == "before" else "true"
        env_overrides = {
            "THROTTLING_ENABLED": throttling_enabled,
            "ORDER_USER_COOLDOWN_SEC": str(args.cooldown),
            "ORDER_GLOBAL_RATE_PER_SEC": str(args.rate),
            "ORDER_GLOBAL_BURST": str(args.burst),
        }
        for vus in levels:
            for rep in range(1, args.repeats + 1):
                tag = f"{phase}-{vus}vu-run{rep}"
                print(f"\n=== [{tag}] Reset + Seed + Warm-up + Medición ===")
                reset_and_up(env_overrides, build=first_build)
                first_build = False

                seed_info = seed_and_verify(users=max(args.users, vus), stock=args.stock)
                print(f"[{tag}] Seed verificado: {seed_info}")

                # Warm-up (descartado de métricas finales)
                if args.warmup_vus > 0:
                    warmup_summary = RESULTS_DIR / f"_warmup-{tag}.json"
                    run_k6(k6_bin, min(args.warmup_vus, max(1, vus)), "5s", args.warmup_duration, "5s", warmup_summary, max(args.users, vus))
                    # Reabastecer tras warm-up para auditoría limpia de la corrida medida
                    seed_and_verify(users=max(args.users, vus), stock=args.stock)

                # Reset BD pedidos justo tras warm-up para que auditoría corresponda solo a la corrida medida
                subprocess.run(
                    ["docker", "exec", "-i", "bd_pedidos", "psql", "-U", "user_buffit", "-d", "bd_pedidos", "-c", "TRUNCATE order_items, orders RESTART IDENTITY;"],
                    check=True,
                )

                stop_event = threading.Event()
                sampler = start_stats_sampler(RESULTS_DIR / f"{tag}-stats.csv", stop_event)
                try:
                    summary_file = RESULTS_DIR / f"{tag}.json"
                    run_k6(k6_bin, vus, args.ramp_up, args.steady, args.ramp_down, summary_file, max(args.users, vus))
                finally:
                    stop_event.set()
                    sampler.join(timeout=5)

                audit = audit_inventory(args.stock)
                (RESULTS_DIR / f"{tag}-audit.json").write_text(json.dumps(audit, indent=2, ensure_ascii=False), encoding="utf-8")
                print(f"[{tag}] Auditoría inventario consistente={audit['consistent']} (órdenes PG={audit['orders_confirmed_pg']})")

    subprocess.run([sys.executable, str(REPORT_SCRIPT)], check=True)


if __name__ == "__main__":
    main()
