"""Validate a read-only TLS bind, then copy it into a private runtime directory."""
import os
from pathlib import Path
import ssl
import subprocess

FILES = ("postgres.crt", "postgres.key", "ca.crt")


class TlsError(RuntimeError):
    pass


def validate_tls(source):
    try:
        if not all((source / name).is_file() for name in FILES):
            raise TlsError("Faltan postgres.crt, postgres.key o ca.crt en /run/tls_source")
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(
            str(source / "postgres.crt"), str(source / "postgres.key"), password=lambda: "",
        )
        result = subprocess.run(
            ["openssl", "verify", "-CAfile", str(source / "ca.crt"),
             "-purpose", "sslserver", "-verify_hostname", "postgres",
             str(source / "postgres.crt")],
            capture_output=True, text=True,
        )
        if result.returncode:
            raise TlsError("Certificado PostgreSQL no válido para CA/servidor postgres")
    except (OSError, ssl.SSLError):
        raise TlsError("No se pudo validar el material TLS de PostgreSQL") from None


def prepare_tls(source, destination, uid, gid):
    source, destination = Path(source), Path(destination)
    validate_tls(source)
    try:
        destination.mkdir(mode=0o700, parents=True, exist_ok=True)
        if destination.is_symlink():
            raise TlsError("El directorio TLS de ejecución no puede ser un enlace")
        os.chmod(destination, 0o700)
        os.chown(destination, uid, gid)
        for name in FILES:
            descriptor = os.open(
                destination / name, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600,
            )
            with os.fdopen(descriptor, "wb") as output:
                os.fchmod(output.fileno(), 0o600)
                os.fchown(output.fileno(), uid, gid)
                output.write((source / name).read_bytes())
    except OSError:
        raise TlsError("No se pudo preparar el directorio TLS de ejecución") from None
