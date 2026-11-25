"""Generación de certificados de desarrollo; nunca modifica truststores."""
import ipaddress
from pathlib import Path
import secrets
import shutil
import subprocess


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
    for service, names in [
        ("gateway", gateway_hosts), ("identity", ["identity"]),
        ("postgres", ["postgres"]),
    ]:
        make_service(root, service, names, ca_key, ca_cert)
    jwt = private_directory(root / "jwt")
    openssl("genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:3072",
            "-out", jwt / "private.pem")
    for path in root.rglob("*"):
        path.chmod(0o700 if path.is_dir() else 0o600)
