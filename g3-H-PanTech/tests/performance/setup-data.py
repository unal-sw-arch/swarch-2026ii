#!/usr/bin/env python3
"""Crea usuarios de cliente para el experimento de carga del Laboratorio 5.

Registra N usuarios `perf-XXX@panaderia.test` a través del API Gateway y
escribe un CSV compatible con `flow.jmx` (sin cabecera: el plan declara
`variableNames=email,password`).

El registro es idempotente: si el usuario ya existe (409) se valida con login
y se reutiliza. Pensado para ejecutarse UNA vez por fase, antes de las pruebas;
su tráfico no se mide.

Uso:
    python tests/performance/setup-data.py --users 50 \
        --out tests/performance/data/users-bulk.csv

Requisitos: Python 3.10+ (solo biblioteca estándar).
"""
from __future__ import annotations

import argparse
import csv
import json
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

DEFAULT_PASSWORD = "Perf1234!"
DEFAULT_PREFIX = "perf"


def call(method: str, url: str, payload: dict | None, token: str | None = None) -> tuple[int, dict]:
    data = None
    headers = {"Accept": "application/json"}
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = f"Bearer {token}"

    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            body = response.read().decode("utf-8") or "{}"
            return response.status, json.loads(body)
    except urllib.error.HTTPError as error:
        raw = error.read().decode("utf-8") or "{}"
        try:
            return error.code, json.loads(raw)
        except json.JSONDecodeError:
            return error.code, {"raw": raw}


def register_or_login(base: str, email: str, password: str, full_name: str) -> bool:
    status, _ = call("POST", f"{base}/auth/register", {
        "email": email,
        "password": password,
        "full_name": full_name,
    })
    if status in (200, 201):
        return True
    if status == 409:
        status, body = call("POST", f"{base}/auth/login", {"email": email, "password": password})
        if status == 200 and body.get("access_token"):
            return True
        print(f"  ! {email} existe pero no se pudo autenticar (status {status})", file=sys.stderr)
        return False
    if status == 429:
        # El entorno de laboratorio eleva el límite; si aun así aparece, reintenta.
        time.sleep(2)
        return register_or_login(base, email, password, full_name)
    print(f"  ! {email}: status {status}", file=sys.stderr)
    return False


def main() -> int:
    parser = argparse.ArgumentParser(description="Crea usuarios de carga para Lab 5")
    parser.add_argument("--base", default="http://localhost:8080", help="URL del API Gateway")
    parser.add_argument("--users", type=int, default=1, help="cantidad de usuarios a crear")
    parser.add_argument("--start", type=int, default=1, help="primer índice (perf-001...)")
    parser.add_argument("--prefix", default=DEFAULT_PREFIX, help="prefijo del correo")
    parser.add_argument("--password", default=DEFAULT_PASSWORD)
    parser.add_argument("--out", default="tests/performance/data/users-bulk.csv")
    parser.add_argument("--dry-run", action="store_true", help="no registra, solo escribe el CSV")
    args = parser.parse_args()

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)

    rows: list[tuple[str, str]] = []
    failures = 0
    for index in range(args.start, args.start + args.users):
        email = f"{args.prefix}-{index:03d}@panaderia.test"
        full_name = f"Usuario de carga {index:03d}"
        if args.dry_run or register_or_login(args.base, email, args.password, full_name):
            rows.append((email, args.password))
            if not args.dry_run:
                print(f"  ok {email}")
        else:
            failures += 1

    with out.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerows(rows)

    print(f"\nUsuarios en {out}: {len(rows)} (fallos: {failures})")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
