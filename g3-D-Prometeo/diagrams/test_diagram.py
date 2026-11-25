#!/usr/bin/env python3
"""Prueba acotada del generador de la vista C&C.

Valida sobre diagrams/prometeo-cc-final.modelo.json la topología objetivo
aprobada (ADR 0001 y 0004) y la reproducibilidad del generador: no prueba
servicios ni hosts. Ejecución: python3 diagrams/test_diagram.py
"""

import hashlib
import json
import subprocess
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parent
MODEL = BASE / "prometeo-cc-final.modelo.json"
GENERATOR = BASE / "prometeo-cc-final.py"
SVG = Path("/tmp/opencode") / "prometeo-cc-final.svg"

SERVICES = {"identity", "catalog", "operation", "reports", "realtime"}
AMQP = "AMQP 0-9-1 / TLS"
CLIENTES = {"operational", "administrative"}

failures = []


def check(condition, message):
    print(("PASS  " if condition else "FAIL  ") + message)
    if not condition:
        failures.append(message)


def owner(ports, key):
    return ports[key]["owner"]


def is_inter_service(connector, ports):
    return (owner(ports, connector["required"]) in SERVICES
            and owner(ports, connector["provided"]) in SERVICES)


def check_topologia(model):
    nodes = model["nodes"]
    ports = model["ports"]
    conns = model["connectors"]
    by_id = {c["id"]: c for c in conns}

    check(len(nodes) == 18, "el modelo tiene 18 componentes")
    check(len(conns) == 25, f"el modelo tiene 25 conectores (hay {len(conns)})")
    check(len(ports) == 48, f"el modelo tiene 48 puertos (hay {len(ports)})")

    kinds = {k: n["type"] for k, n in nodes.items()}
    check(kinds["broker"] == "orchestration / broker", "RabbitMQ es el broker único")
    check(sum(t == "RDBMS" for t in kinds.values()) == 3, "hay 3 PostgreSQL de dominio")
    check(sum(t == "NoSQL / Document Store" for t in kinds.values()) == 1, "hay MongoDB de reportes")
    check(sum(t == "RDBMS / Cloudflare D1" for t in kinds.values()) == 3, "hay 3 copias D1")
    check(sum(t == "NoSQL / Key-value" for t in kinds.values()) == 1, "hay 1 copia Workers KV")

    inter = [c for c in conns if is_inter_service(c, ports)]
    check(all(c["type"] == AMQP for c in inter),
          "toda comunicación entre servicios es AMQP 0-9-1 / TLS por el broker")
    # C09 era el único interservicio directo; tras el cambio no debe existir
    # ningún conector directo realtime<->identidad.
    check(not any(owner(ports, c["required"]) == "identity"
                  and owner(ports, c["provided"]) == "realtime"
                  or owner(ports, c["required"]) == "realtime"
                  and owner(ports, c["provided"]) == "identity"
                  for c in conns),
          "no existe conector directo realtime<->identidad")
    check("C09" not in by_id, "el conector C09 (HTTPS directo realtime-identidad) fue retirado")

    def between(a, b):
        return [c for c in conns
                if {owner(ports, c["required"]), owner(ports, c["provided"])} == {a, b}]

    rt_broker = between("realtime", "broker")
    id_broker = between("identity", "broker")
    op_broker = between("operation", "broker")
    check(len(id_broker) == 1 and len(op_broker) == 1
          and len(between("catalog", "broker")) == 1
          and len(between("reports", "broker")) == 1,
          "cada servicio reutiliza exactamente un conector propio al broker")
    check(all(c["type"] == AMQP for c in rt_broker), "realtime-broker es AMQP 0-9-1 / TLS")
    check(any("requester" in c["roles"] for c in rt_broker),
          "realtime solicita request/reply (requester) por el broker")
    check(any("responder" in c["roles"] for c in id_broker),
          "identidad responde request/reply de sesión por el broker")
    check(any("responder" in c["roles"] for c in op_broker),
          "operación responde permisos request/reply por el broker")

    clientes_gw = [c for c in conns
                   if owner(ports, c["required"]) in CLIENTES
                   and owner(ports, c["provided"]) == "gateway"]
    clientes_rt = [c for c in conns
                   if owner(ports, c["required"]) in CLIENTES
                   and owner(ports, c["provided"]) == "realtime"]
    check(all(c["type"] == "HTTPS / TLS" for c in clientes_gw),
          "clientes Flutter -> gateway por HTTPS")
    check(all(c["type"] == "WebSocket / WSS" for c in clientes_rt),
          "clientes Flutter -> realtime por WSS directo")
    check(len(clientes_gw) == 2 and len(clientes_rt) == 2,
          "dos clientes con HTTPS al gateway y WSS directo a realtime")

    db_tipos = {"C10": "PostgreSQL / TLS", "C11": "PostgreSQL / TLS",
                "C12": "PostgreSQL / TLS", "C13": "MongoDB Wire / TLS"}
    for cid, tipo in db_tipos.items():
        check(cid in by_id and by_id[cid]["type"] == tipo,
              f"conector DB {cid} se conserva ({tipo})")
    copias = {"C19", "C20", "C21", "C22", "C23", "C24", "C25", "C26"}
    check(copias <= set(by_id), "los conectores de copia C19–C26 se conservan")

    gw_upstream = [c for c in conns if owner(ports, c["required"]) == "gateway"
                   and owner(ports, c["provided"]) in {"identity", "catalog",
                                                       "operation", "reports"}]
    check(all(c["type"] == "HTTPS / TLS" for c in gw_upstream),
          "el gateway sigue enrutando HTTPS a los servicios REST")


def check_reproducibilidad():
    hashes = []
    for run in range(2):
        proc = subprocess.run([sys.executable, str(GENERATOR)],
                              capture_output=True, text=True)
        check(proc.returncode == 0,
              f"corrida {run+1} del generador termina exit 0: "
              f"{proc.stdout.strip().splitlines()[-1] if proc.stdout.strip() else proc.stderr}")
        if proc.returncode != 0:
            return
        hashes.append(hashlib.sha256(SVG.read_bytes()).hexdigest())
    check(hashes[0] == hashes[1],
          f"SVG idéntico en dos corridas (sha256 {hashes[0][:16]}…)")
    svg = SVG.read_text(encoding="utf-8")
    check("«AMQP(TLS)»" in svg, "el SVG etiqueta los conectores AMQP")


model = json.loads(MODEL.read_text(encoding="utf-8"))
check_topologia(model)
check_reproducibilidad()

if failures:
    print(f"\nFALLAS: {len(failures)}")
    for f in failures:
        print(f" - {f}")
    raise SystemExit(1)
print("\nOK: topología objetivo y reproducibilidad verificadas.")
