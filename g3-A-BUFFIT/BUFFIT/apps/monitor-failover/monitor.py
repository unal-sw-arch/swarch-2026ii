"""
Monitor de failover de la BD de Pedidos (Lab 6 - Passive Redundancy / Warm Spare).

Qué hace:
  1. Heartbeat: cada HEARTBEAT_INTERVAL segundos abre una conexión a la primaria y ejecuta
     una consulta. Registra también el retraso de replicación de la réplica (pg_stat_replication).
  2. Detección: tras FAILURE_THRESHOLD heartbeats fallidos seguidos hace un último intento de
     confirmación con más margen (CONFIRM_TIMEOUT); si también falla, declara caída la primaria.
  3. Promoción: ejecuta pg_promote() en la réplica (solo si sigue en modo recuperación).
  4. Reconfiguración (en paralelo con la promoción): cambia el selector del Service "db-pedidos"
     para que apunte a la nueva primaria. El gestor de pedidos sigue usando el nombre "db-pedidos".

El Service es la única fuente de verdad sobre quién es la primaria: si el monitor se reinicia,
lee el selector y continúa. No hay failback automático: la primaria caída debe reconstruirse
como réplica de la nueva primaria (ver BUFFIT/k8s/README.md).
"""
import json
import os
import ssl
import sys
import threading
import time
import urllib.request
from datetime import datetime, timezone

import psycopg2

NAMESPACE = os.getenv("NAMESPACE", "buffit")
SERVICE = os.getenv("CLIENT_SERVICE", "db-pedidos")
MEMBERS = os.getenv("MEMBERS", "a,b").split(",")
HOST_TEMPLATE = os.getenv("MEMBER_HOST_TEMPLATE", "bd-pedidos-{member}")
DB_NAME = os.getenv("POSTGRES_DB", "bd_pedidos")
DB_USER = os.getenv("POSTGRES_USER", "user_buffit")
DB_PASSWORD = os.getenv("POSTGRES_PASSWORD", "")
INTERVAL = float(os.getenv("HEARTBEAT_INTERVAL", "1"))
THRESHOLD = int(os.getenv("FAILURE_THRESHOLD", "3"))
CONNECT_TIMEOUT = int(os.getenv("CONNECT_TIMEOUT", "2"))
CONFIRM_TIMEOUT = int(os.getenv("CONFIRM_TIMEOUT", "5"))  # último intento, con más margen, antes de promover
STATUS_EVERY = int(os.getenv("STATUS_EVERY", "5"))  # cada cuántos heartbeats se registra el estado de la réplica

SA_DIR = "/var/run/secrets/kubernetes.io/serviceaccount"
API = "https://kubernetes.default.svc"


def log(event, **fields):
    now = datetime.now(timezone.utc)
    record = {"ts": now.isoformat(timespec="milliseconds"), "event": event, **fields}
    print(json.dumps(record, ensure_ascii=False), flush=True)


# ---------------------------------------------------------------- Kubernetes API
def _k8s(method, path, body=None, content_type="application/json"):
    with open(f"{SA_DIR}/token") as f:
        token = f.read().strip()
    ctx = ssl.create_default_context(cafile=f"{SA_DIR}/ca.crt")
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(f"{API}{path}", data=data, method=method)
    req.add_header("Authorization", f"Bearer {token}")
    if data is not None:
        req.add_header("Content-Type", content_type)
    with urllib.request.urlopen(req, context=ctx, timeout=5) as resp:
        return json.loads(resp.read())


def current_primary():
    svc = _k8s("GET", f"/api/v1/namespaces/{NAMESPACE}/services/{SERVICE}")
    return svc["spec"]["selector"]["member"]


def route_service_to(member):
    _k8s("PATCH", f"/api/v1/namespaces/{NAMESPACE}/services/{SERVICE}",
         {"spec": {"selector": {"member": member}}}, "application/merge-patch+json")


# ---------------------------------------------------------------- PostgreSQL
def connect(member, timeout=None):
    timeout = timeout or CONNECT_TIMEOUT
    return psycopg2.connect(host=HOST_TEMPLATE.format(member=member), dbname=DB_NAME, user=DB_USER,
                            password=DB_PASSWORD, connect_timeout=timeout,
                            options=f"-c statement_timeout={timeout * 1000}")


def heartbeat(member, timeout=None):
    """Conecta a la primaria y devuelve su estado de replicación. Lanza excepción si no responde."""
    conn = connect(member, timeout)
    try:
        conn.autocommit = True
        with conn.cursor() as cur:
            cur.execute("SELECT pg_is_in_recovery()")
            in_recovery = cur.fetchone()[0]
            cur.execute("""
                SELECT application_name, state,
                       pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS lag_bytes,
                       EXTRACT(EPOCH FROM replay_lag) * 1000 AS replay_lag_ms
                FROM pg_stat_replication""")
            replicas = [
                {"replica": r[0], "state": r[1], "lag_bytes": int(r[2] or 0),
                 "replay_lag_ms": round(float(r[3]), 1) if r[3] is not None else 0.0}
                for r in cur.fetchall()
            ]
        return in_recovery, replicas
    finally:
        conn.close()


def spare_status(member):
    """Estado de la réplica: si sigue en recuperación (no acepta escrituras) y cuántos pedidos tiene."""
    conn = connect(member)
    try:
        conn.autocommit = True
        with conn.cursor() as cur:
            cur.execute("SELECT pg_is_in_recovery(), pg_last_wal_replay_lsn()::text, "
                        "pg_last_xact_replay_timestamp()")
            in_recovery, replay_lsn, replay_ts = cur.fetchone()
            orders = None
            cur.execute("SELECT to_regclass('public.orders') IS NOT NULL")
            if cur.fetchone()[0]:
                cur.execute("SELECT COUNT(*) FROM orders")
                orders = cur.fetchone()[0]
        return {"in_recovery": in_recovery, "replay_lsn": replay_lsn,
                "last_replayed_tx": replay_ts.isoformat() if replay_ts else None, "orders": orders}
    finally:
        conn.close()


def promote(member):
    conn = connect(member)
    try:
        conn.autocommit = True
        with conn.cursor() as cur:
            cur.execute("SET statement_timeout = 15000")
            cur.execute("SELECT pg_is_in_recovery()")
            if not cur.fetchone()[0]:
                return "ya_era_primaria"
            cur.execute("SELECT pg_promote(true, 10)")
            return "promovida" if cur.fetchone()[0] else "timeout"
    finally:
        conn.close()


def other(member):
    return next(m for m in MEMBERS if m != member)


# ---------------------------------------------------------------- Bucle principal
def main():
    while True:
        try:
            primary = current_primary()
            break
        except Exception as exc:
            log("esperando_api_kubernetes", error=str(exc))
            time.sleep(2)
    spare = other(primary)
    log("inicio", primaria=primary, replica=spare, intervalo_s=INTERVAL, umbral_fallos=THRESHOLD)

    misses = 0
    first_miss_at = None
    beats = 0
    while True:
        started = time.monotonic()
        beats += 1
        try:
            in_recovery, replicas = heartbeat(primary)
            if misses:
                log("heartbeat_recuperado", primaria=primary, fallos_previos=misses)
            misses, first_miss_at = 0, None
            log("heartbeat_ok", primaria=primary, latencia_ms=round((time.monotonic() - started) * 1000, 1),
                replicacion=replicas)
            if beats % STATUS_EVERY == 0:
                try:
                    log("estado_replica", replica=spare, **spare_status(spare))
                except Exception as exc:
                    log("replica_no_disponible", replica=spare, error=str(exc).strip())
        except Exception as exc:
            misses += 1
            first_miss_at = first_miss_at or datetime.now(timezone.utc)
            log("heartbeat_fallido", primaria=primary, fallos=misses, error=str(exc).strip()[:160])

            if misses >= THRESHOLD:
                # Confirmación con más margen: evita promover por una lentitud pasajera del nodo
                # (falso positivo observado en la v1 del monitor). Una caída real responde
                # "connection refused" al instante, así que esto casi no suma tiempo.
                try:
                    heartbeat(primary, timeout=CONFIRM_TIMEOUT)
                    log("falso_positivo_descartado", primaria=primary, fallos=misses)
                    misses, first_miss_at = 0, None
                    continue
                except Exception as confirm_exc:
                    log("confirmacion_fallida", primaria=primary, error=str(confirm_exc).strip()[:160])
                log("DETECCION_falla_primaria", primaria=primary, fallos=misses,
                    primer_fallo=first_miss_at.isoformat(timespec="milliseconds"))
                try:
                    status = spare_status(spare)
                except Exception as spare_exc:
                    log("FAILOVER_abortado_sin_replica", replica=spare, error=str(spare_exc).strip())
                    time.sleep(INTERVAL)
                    continue
                if not status["in_recovery"]:
                    log("FAILOVER_abortado_replica_no_es_standby", replica=spare, **status)
                    time.sleep(INTERVAL)
                    continue
                log("replica_antes_de_promover", replica=spare, **status)
                # Promoción y reconfiguración en paralelo: la llamada a la API de Kubernetes y el
                # pg_promote() tardan cada una varios segundos. Si una petición llega a la réplica
                # antes de que termine de promoverse, falla como solo-lectura y el cliente reintenta.
                patch_error = []

                def reroute(target=spare):
                    try:
                        route_service_to(target)
                        log("RECONFIGURACION_service", service=SERVICE, nueva_primaria=target)
                    except Exception as exc:  # se reintenta abajo
                        patch_error.append(exc)

                patcher = threading.Thread(target=reroute)
                patcher.start()
                result = promote(spare)
                log("PROMOCION", replica=spare, resultado=result)
                patcher.join()
                if patch_error:
                    log("reconfiguracion_reintento", error=str(patch_error[0])[:160])
                    route_service_to(spare)
                    log("RECONFIGURACION_service", service=SERVICE, nueva_primaria=spare)
                in_recovery, _ = heartbeat(spare)
                log("FAILOVER_completo", nueva_primaria=spare, acepta_escrituras=not in_recovery,
                    duracion_desde_primer_fallo_s=round(
                        (datetime.now(timezone.utc) - first_miss_at).total_seconds(), 3))
                primary, spare = spare, primary
                misses, first_miss_at = 0, None
        time.sleep(max(0.0, INTERVAL - (time.monotonic() - started)))


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
