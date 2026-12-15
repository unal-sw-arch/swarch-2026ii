"""
Lab 6 - Parte B: prueba de failover de la BD de Pedidos bajo carga constante.

1. Prepara usuarios de prueba y stock en el comedor (vía API y kubectl exec).
2. Lanza N estudiantes virtuales que crean pedidos sin parar a través del API Gateway.
   Cada pedido lleva su propia cabecera Idempotency-Key; si la respuesta es 5xx, 429 o hay
   error de conexión, se reintenta con la MISMA clave (reintento idempotente).
3. A los --fault-at segundos mata el contenedor de PostgreSQL de la primaria con "docker kill"
   (o, con --fault-mode delete-pod, borra el Pod a la fuerza).
4. Al terminar compara las claves confirmadas al cliente contra la nueva primaria:
   clave confirmada y ausente en la BD = pedido perdido.

Solo usa la biblioteca estándar de Python. Ejemplo:
    py BUFFIT/k8s/pruebas/prueba_failover.py --users 30 --duration 90 --fault-at 40
"""
import argparse
import csv
import json
import os
import subprocess
import threading
import time
import urllib.error
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

NS = "buffit"
PASSWORD = "Password123!"
lock = threading.Lock()
rows = []          # un registro por intento HTTP
confirmed = {}     # idempotency_key -> datos del pedido confirmado al cliente
gave_up = []       # claves que agotaron reintentos
stop = threading.Event()


def now():
    return datetime.now(timezone.utc)


def iso(ts):
    return ts.isoformat(timespec="milliseconds")


def http(method, url, body=None, token=None, key=None, timeout=10):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    if key:
        req.add_header("Idempotency-Key", key)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read() or b"{}"), dict(resp.headers)
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            payload = json.loads(raw or b"{}")
        except ValueError:
            payload = {"raw": raw[:200].decode(errors="replace")}
        return e.code, payload, dict(e.headers)
    except Exception as e:  # conexión rechazada, timeout, reset
        return 0, {"error": type(e).__name__}, {}


def kubectl(*args, input_text=None):
    for attempt in range(3):
        res = subprocess.run(["kubectl", "-n", NS, *args], capture_output=True, text=True, input=input_text)
        if res.returncode == 0:
            return res.stdout
        print(f"kubectl {' '.join(args[:3])} falló (intento {attempt + 1}): {res.stderr.strip()[:300]}")
        time.sleep(3)
    raise RuntimeError("kubectl falló 3 veces")


def prepare(base, n_users, hall):
    def register(i):
        email = f"lab6_est_{i}@unal.edu.co"
        http("POST", f"{base}/users/register", {"email": email, "name": f"Estudiante Lab6 {i}",
             "password": PASSWORD, "role": "Usuario", "user_type": "ESTUDIANTE"}, timeout=30)
        for _ in range(4):  # el hash de contraseñas es costoso: se reintenta si el gateway corta por tiempo
            status, body, _ = http("POST", f"{base}/users/login", {"email": email, "password": PASSWORD}, timeout=30)
            if status == 200:
                return body["token"]
            time.sleep(2)
        raise RuntimeError(f"login {email}: {status} {body}")

    with ThreadPoolExecutor(max_workers=2) as pool:
        tokens = list(pool.map(register, range(1, n_users + 1)))
    script = (
        "from datetime import datetime, timezone\n"
        "from app.database import get_db\n"
        "from app import inventory_service as svc\n"
        "db = get_db(); svc.seed_demo_data(db)\n"
        f"r = db.items.update_many({{'dining_hall': {hall!r}}}, {{'$set': {{'quantity': 100000, "
        "'updated_at': datetime.now(timezone.utc)}})\n"
        "print('stock reabastecido en', r.matched_count, 'productos')\n"
    )
    print(kubectl("exec", "-i", "deploy/gestor-inventario", "--", "python", "-", input_text=script).strip())
    return tokens


def student(worker, token, base, hall, max_attempts):
    body = {"user_type": "ESTUDIANTE", "dining_hall": hall, "pickup_time_slot": "12:45 PM - 01:00 PM",
            "items": [{"product_name": "Pechuga a la plancha", "category": "proteinas", "quantity": 1},
                      {"product_name": "Arroz blanco", "category": "carbohidratos", "quantity": 1}]}
    while not stop.is_set():
        key = f"lab6-{worker}-{uuid.uuid4().hex[:12]}"
        ok = False
        for attempt in range(1, max_attempts + 1):
            t0 = now()
            status, payload, headers = http("POST", f"{base}/pedidos/crearOrden", body, token, key)
            t1 = now()
            with lock:
                rows.append({"ts_inicio": iso(t0), "ts_fin": iso(t1), "worker": worker, "clave": key,
                             "intento": attempt, "status": status,
                             "latencia_ms": round((t1 - t0).total_seconds() * 1000, 1),
                             "pedido_id": payload.get("id", ""),
                             "replay": headers.get("Idempotent-Replay", headers.get("idempotent-replay", "")),
                             "error": payload.get("error", "")[:80] if isinstance(payload.get("error"), str) else ""})
            if status in (200, 201):
                with lock:
                    confirmed[key] = {"id": payload.get("id"), "ts": iso(t1), "intentos": attempt}
                ok = True
                break
            if status == 429:
                time.sleep(float(payload.get("retry_after", 1)) + 0.2)
            else:
                time.sleep(0.5 * attempt)   # 0 (conexión), 5xx, 400 por inventario: reintento con la MISMA clave
        if not ok:
            with lock:
                gave_up.append(key)
        time.sleep(1.2)  # el gateway exige 1 s entre pedidos del mismo usuario


def current_primary():
    member = kubectl("get", "svc", "db-pedidos", "-o", "jsonpath={.spec.selector.member}").strip()
    return f"bd-pedidos-{member}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://localhost:30800")
    ap.add_argument("--users", type=int, default=30)
    ap.add_argument("--duration", type=int, default=90)
    ap.add_argument("--fault-at", type=int, default=40, help="segundo en que se mata la primaria (0 = sin falla)")
    ap.add_argument("--fault-mode", choices=["docker-kill", "delete-pod"], default="docker-kill")
    ap.add_argument("--hall", default="Comedor Central")
    ap.add_argument("--max-attempts", type=int, default=8)
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "evidencias"))
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)

    print(f"[{iso(now())}] preparando {args.users} usuarios y stock...")
    tokens = prepare(args.base, args.users, args.hall)
    victim = current_primary()
    print(f"[{iso(now())}] primaria actual: {victim}. Carga durante {args.duration}s")

    start = now()
    threads = [threading.Thread(target=student, args=(i + 1, t, args.base, args.hall, args.max_attempts), daemon=True)
               for i, t in enumerate(tokens)]
    for th in threads:
        th.start()

    fault_ts = None
    if args.fault_at:
        time.sleep(args.fault_at)
        fault_ts = now()
        if args.fault_mode == "docker-kill":
            # Igual que el plan del Workshop 3: SIGKILL al contenedor de PostgreSQL. Como el Pod tiene
            # restartPolicy: Never, el proceso no vuelve (falla permanente hasta la restauración).
            cid = subprocess.run(["docker", "ps", "-q", "--filter", f"name=k8s_postgres_{victim}_{NS}_"],
                                 capture_output=True, text=True).stdout.split()
            fault_ts = now()
            print(f"[{iso(fault_ts)}] FALLA INYECTADA: docker kill {cid} (postgres de {victim})")
            subprocess.run(["docker", "kill", *cid], capture_output=True, text=True)
        else:
            print(f"[{iso(fault_ts)}] FALLA INYECTADA: kubectl delete pod {victim} --grace-period=0 --force")
            subprocess.run(["kubectl", "-n", NS, "delete", "pod", victim, "--grace-period=0", "--force"],
                           capture_output=True, text=True)
        time.sleep(max(0, args.duration - args.fault_at))
    else:
        time.sleep(args.duration)
    stop.set()
    for th in threads:
        th.join(timeout=60)
    end = now()

    # ------------------------------------------------ verificación contra la nueva primaria
    new_primary = current_primary()
    keys_in_db = set(kubectl("exec", new_primary, "-c", "postgres", "--", "psql", "-U", "user_buffit", "-d",
                             "bd_pedidos", "-t", "-A", "-c",
                             "SELECT idempotency_key FROM orders WHERE idempotency_key LIKE 'lab6-%'").split())
    lost = sorted(k for k in confirmed if k not in keys_in_db)
    replays = sum(1 for r in rows if r["replay"])

    stamp = start.strftime("%Y%m%d-%H%M%S")
    csv_path = os.path.join(args.out, f"failover-{stamp}-peticiones.csv")
    with open(csv_path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(sorted(rows, key=lambda r: r["ts_inicio"]))

    summary = {
        "inicio_carga": iso(start), "fin_carga": iso(end), "usuarios_virtuales": args.users,
        "primaria_inicial": victim, "primaria_final": new_primary,
        "falla_inyectada": iso(fault_ts) if fault_ts else None,
        "intentos_http": len(rows), "pedidos_confirmados_al_cliente": len(confirmed),
        "pedidos_abandonados_tras_reintentos": len(gave_up),
        "respuestas_replay_idempotente": replays,
        "claves_confirmadas_presentes_en_bd": len(confirmed) - len(lost),
        "pedidos_perdidos": len(lost), "claves_perdidas": lost[:20],
    }
    if fault_ts:
        after = [r for r in rows if r["ts_inicio"] >= iso(fault_ts)]
        # 429 = control de admisión del Throttling (Lab 5), no es una falla del servicio
        fails = [r for r in after if r["status"] not in (200, 201, 429)]
        first_fail = min((r["ts_inicio"] for r in fails), default=None)
        last_fail = max((r["ts_fin"] for r in fails), default=None)
        first_ok_after = min((r["ts_fin"] for r in after if r["status"] in (200, 201)
                              and (last_fail is None or r["ts_fin"] > last_fail)), default=None)
        # Primer pedido confirmado cuya petición empezó después del primer error (el flujo volvió)
        first_ok_after_fail = min((r["ts_fin"] for r in after if r["status"] in (200, 201)
                                   and first_fail and r["ts_inicio"] > first_fail), default=None)
        window_start = fault_ts.timestamp() - 15
        window_end = fault_ts.timestamp() + 15
        in_window = [k for k, v in confirmed.items()
                     if window_start <= datetime.fromisoformat(v["ts"]).timestamp() <= window_end]
        lost_window = [k for k in in_window if k in lost]
        summary.update({
            "intentos_fallidos_despues_de_la_falla": len(fails),
            "status_fallidos": sorted({str(r["status"]) for r in fails}),
            "primer_intento_fallido": first_fail, "ultimo_intento_fallido": last_fail,
            "ventana_de_errores_s": round(datetime.fromisoformat(last_fail).timestamp()
                                          - fault_ts.timestamp(), 3) if last_fail else 0,
            "primera_respuesta_exitosa_tras_ventana": first_ok_after,
            "primer_pedido_exitoso_tras_primer_error": first_ok_after_fail,
            "recuperacion_del_flujo_s": round(datetime.fromisoformat(first_ok_after_fail).timestamp()
                                              - fault_ts.timestamp(), 3) if first_ok_after_fail else None,
            "respuestas_429_tras_la_falla": sum(1 for r in after if r["status"] == 429),
            "confirmados_en_ventana_falla_+-15s": len(in_window),
            "perdidos_en_ventana": len(lost_window),
            "porcentaje_perdido_en_ventana": round(100 * len(lost_window) / len(in_window), 2) if in_window else 0,
        })
    json_path = os.path.join(args.out, f"failover-{stamp}-resumen.json")
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(summary, f, ensure_ascii=False, indent=2)
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    print("CSV:", os.path.abspath(csv_path))


if __name__ == "__main__":
    main()
