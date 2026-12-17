#!/usr/bin/env bash
# Creates the Lab 6 Kubernetes Secrets from the local material prepared by
# scripts/local/prepare_dev.py. It never prints secret values.
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
LOCAL_DIR="${PROMETEO_LOCAL_DIR:-$ROOT/.local}"
NAMESPACE="prometeo-lab06"

[[ -f "$LOCAL_DIR/dev.env" ]] || {
    echo "Falta $LOCAL_DIR/dev.env; ejecute scripts/local/prepare_dev.py primero" >&2
    exit 1
}

python3 -B - "$LOCAL_DIR" "$NAMESPACE" <<'PY'
from pathlib import Path
import subprocess
import sys

local_dir, namespace = Path(sys.argv[1]), sys.argv[2]
values = dict(
    line.split("=", 1)
    for line in (local_dir / "dev.env").read_text().splitlines()
    if "=" in line
)
operation_url = (
    "host=postgres port=5432 dbname=prometeo_operation "
    f"user={values['PROMETEO_OPERATION_DB_USER']} "
    f"password={values['PROMETEO_OPERATION_DB_PASSWORD']} "
    "sslmode=verify-full sslrootcert=/run/tls/ca.crt connect_timeout=5"
)
operation_credentials = {
    "OPERATION_DATABASE_URL": operation_url,
    "JWT_KEY_ID": values["JWT_KEY_ID"],
    "JWT_ISSUER": values["JWT_ISSUER"],
    "PUBLIC_API_ORIGIN": values["PUBLIC_API_ORIGIN"],
}
postgres_credentials = {
    key: values[key]
    for key in (
        "POSTGRES_PASSWORD",
        "PROMETEO_IDENTITY_DB_USER",
        "PROMETEO_IDENTITY_DB_PASSWORD",
        "PROMETEO_CATALOG_DB_USER",
        "PROMETEO_CATALOG_DB_PASSWORD",
        "PROMETEO_OPERATION_DB_USER",
        "PROMETEO_OPERATION_DB_PASSWORD",
    )
}


def apply_secret(name, literals=None, files=None):
    args = ["kubectl", "-n", namespace, "create", "secret", "generic", name]
    for key, value in (literals or {}).items():
        args.extend(["--from-literal", f"{key}={value}"])
    for key, path in (files or {}).items():
        args.extend(["--from-file", f"{key}={path}"])
    rendered = subprocess.run(
        [*args, "--dry-run=client", "-o", "yaml"],
        check=True, capture_output=True, text=True,
    ).stdout
    subprocess.run(
        ["kubectl", "-n", namespace, "apply", "-f", "-"],
        input=rendered, check=True, text=True, capture_output=True,
    )


apply_secret("postgres-credentials", literals=postgres_credentials)
apply_secret("operation-credentials", literals=operation_credentials)
apply_secret("postgres-tls", files={
    name: local_dir / "tls" / "postgres" / name
    for name in ("postgres.crt", "postgres.key", "ca.crt")
})
apply_secret("operation-tls", files={
    name: local_dir / "tls" / "operation" / name
    for name in ("operation.crt", "operation.key", "ca.crt")
})
apply_secret("operation-jwt", files={"public.pem": local_dir / "jwt" / "public.pem"})
PY
