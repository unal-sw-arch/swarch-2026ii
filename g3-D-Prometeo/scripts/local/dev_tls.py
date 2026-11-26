"""Generación de certificados de desarrollo; nunca modifica truststores."""
import ipaddress
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import tempfile
import uuid


def openssl(*arguments):
    subprocess.run(["openssl", *map(str, arguments)], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)


def private_directory(path):
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    path.chmod(0o700)
    return path


def write_private(path, content):
    path.write_text(content)
    path.chmod(0o600)


def san(host):
    try:
        return f"IP:{ipaddress.ip_address(host)}"
    except ValueError:
        return f"DNS:{host}"


def make_ca(root):
    folder = private_directory(root / "ca")
    key = folder / "private.key"
    cert = folder / "ca.crt"
    openssl("req", "-x509", "-newkey", "rsa:3072", "-nodes",
            "-keyout", key, "-out", cert, "-days", "3650", "-sha256",
             "-subj", "/CN=Prometeo local development CA",
             "-addext", "subjectKeyIdentifier=hash",
             "-addext", "basicConstraints=critical,CA:TRUE,pathlen:0",
            "-addext", "keyUsage=critical,keyCertSign,cRLSign")
    return key, cert


def make_service(root, service, hosts, ca_key, ca_cert):
    folder = private_directory(root / "tls" / service)
    key, cert = folder / f"{service}.key", folder / f"{service}.crt"
    csr, extensions = folder / "request.csr", folder / "extensions.cnf"
    write_private(extensions, "\n".join([
        "basicConstraints=critical,CA:FALSE",
        "subjectKeyIdentifier=hash",
        "authorityKeyIdentifier=keyid:always",
        "keyUsage=critical,digitalSignature",
        "extendedKeyUsage=serverAuth",
        "subjectAltName=" + ",".join(san(host) for host in hosts), "",
    ]))
    openssl("req", "-new", "-newkey", "ec", "-pkeyopt",
            "ec_paramgen_curve:P-256", "-nodes", "-keyout", key, "-out", csr,
            "-subj", f"/CN={service}")
    openssl("x509", "-req", "-in", csr, "-CA", ca_cert, "-CAkey", ca_key,
            "-set_serial", secrets.randbits(159) or 1, "-out", cert,
            "-days", "365", "-sha256", "-extfile", extensions)
    shutil.copyfile(ca_cert, folder / "ca.crt")
    csr.unlink()
    extensions.unlink()


def generate_material(root, hosts):
    ca_key, ca_cert = make_ca(root)
    gateway_hosts = list(dict.fromkeys([*hosts, "localhost", "127.0.0.1", "::1"]))
    realtime_hosts = list(dict.fromkeys(["realtime", "localhost", *hosts]))
    for service, names in [
        ("gateway", gateway_hosts), ("identity", ["identity"]),
        ("postgres", ["postgres"]), ("catalog", ["catalog"]),
        ("operation", ["operation"]),
        ("realtime", realtime_hosts),
        ("rabbitmq", ["rabbitmq"]),
    ]:
        make_service(root, service, names, ca_key, ca_cert)
    jwt = private_directory(root / "jwt")
    openssl("genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:3072",
            "-out", jwt / "private.pem")
    openssl("pkey", "-in", jwt / "private.pem", "-pubout", "-out", jwt / "public.pem")
    for path in root.rglob("*"):
        path.chmod(0o700 if path.is_dir() else 0o600)


def require_private(path, kind):
    if path.is_symlink() or not path.is_file() or path.stat().st_mode & 0o777 != 0o600:
        raise ValueError(f"{kind} incompleto/no privado; no se sobrescribe")


def reissue_service(root, service, hosts):
    """Reissue gateway/realtime material under the existing CA, keeping secrets."""
    folder = root / "tls" / service
    if (folder.is_symlink() or not folder.is_dir()
            or folder.stat().st_mode & 0o777 != 0o700):
        raise ValueError(f"directorio {service} no privado; no se reemite")
    for name in (f"{service}.key", f"{service}.crt", "ca.crt"):
        path = folder / name
        if (path.is_symlink() or not path.is_file()
                or path.stat().st_mode & 0o777 != 0o600):
            raise ValueError(f"material {service} incompleto/no privado; no se reemite")
    with tempfile.TemporaryDirectory(prefix=f".{service}-", dir=root) as temporary:
        staging = Path(temporary)
        make_service(staging, service, hosts, root / "ca/private.key",
                     root / "ca/ca.crt")
        fresh = staging / "tls" / service
        backup = private_directory(root / "backups" / uuid.uuid4().hex / "tls" / service)
        for name in (f"{service}.key", f"{service}.crt"):
            (fresh / name).chmod(0o600)
            shutil.copyfile(folder / name, backup / name)
            (backup / name).chmod(0o600)
            os.replace(fresh / name, folder / name)


def add_service_material(root, service, hosts):
    """Add only absent service material, signed by the existing CA."""
    folder = root / "tls" / service
    if folder.exists() or folder.is_symlink():
        if folder.is_symlink() or not folder.is_dir() or folder.stat().st_mode & 0o777 != 0o700:
            raise ValueError(f"directorio {service} no privado; no se sobrescribe")
        for name in (f"{service}.key", f"{service}.crt", "ca.crt"):
            require_private(folder / name, f"material {service}")
        return
    with tempfile.TemporaryDirectory(prefix=f".{service}-", dir=root) as temporary:
        staging = Path(temporary)
        make_service(staging, service, hosts, root / "ca/private.key", root / "ca/ca.crt")
        for path in (staging / "tls" / service).iterdir():
            path.chmod(0o600)
        private_directory(root / "tls")
        (staging / "tls" / service).rename(folder)


def extend_catalog_material(root):
    """Add only absent catalog material, signed by the existing CA."""
    public = root / "jwt/public.pem"
    if public.exists() or public.is_symlink():
        require_private(public, "clave pública existente")
    # Called under preparation_lock; existing secrets are never regenerated.
    with tempfile.TemporaryDirectory(prefix=".catalog-", dir=root) as temporary:
        staging = Path(temporary)
        generated = staging / "public.pem"
        openssl("pkey", "-in", root / "jwt/private.pem", "-pubout", "-out", generated)
        generated.chmod(0o600)
        if public.exists() and public.read_bytes() != generated.read_bytes():
            raise ValueError("clave pública distinta de la privada existente; no se sobrescribe")
        add_service_material(root, "catalog", ["catalog"])
        if not public.exists():
            generated.rename(public)


def extend_rabbitmq_material(root):
    """Add only absent broker server material, signed by the existing CA."""
    add_service_material(root, "rabbitmq", ["rabbitmq"])


def extend_operation_material(root):
    """Add only absent operation material, signed by the existing CA."""
    add_service_material(root, "operation", ["operation"])


def extend_realtime_material(root, hosts=()):
    """Add only absent WSS listener material, signed by the existing CA."""
    add_service_material(root, "realtime",
                         list(dict.fromkeys(["realtime", "localhost", *hosts])))
