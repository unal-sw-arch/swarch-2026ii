"""Comprueba que la máquina de JMeter está lista para el Lab 5 (rol P3).

Se ejecuta en la máquina de JMeter (Linux, macOS o Windows; solo biblioteca
estándar). Necesita una copia de ``ca.crt`` del servidor (no la clave privada).

Comprueba, en orden:

1. Que el nombre de ``PUBLIC_API_ORIGIN`` (p. ej. ``prometeo``) resuelve a la IP
   del servidor. Si no, muestra la línea que hay que añadir al archivo hosts.
   JMeter debe usar ese nombre: el ``htu`` de cada prueba DPoP se valida contra
   ``PUBLIC_API_ORIGIN``.
2. TLS verificado con la CA y ``GET /health`` del gateway con respuesta 200.
3. Reloj sincronizado: compara la cabecera ``Date`` del servidor con el reloj
   local. Las pruebas DPoP caducan a los 60 s y se rechazan si vienen del
   futuro, así que un desfase de pocos segundos ya es un riesgo.
4. Latencia TCP al gateway (mediana de 10 conexiones), útil para documentar la
   red (cable o Wi-Fi) en la tabla 7.3.
5. Opcional: el listener WSS (``--realtime-origin``).
6. Opcional: ``--truststore`` crea un almacén PKCS12 con la CA usando
   ``keytool`` (viene con Java) e imprime las propiedades para JMeter.

    python3 check_jmeter_host.py --origin https://prometeo:8443 --ca ca.crt \
        --expected-ip 192.168.1.50
"""
from __future__ import annotations

import argparse
from email.utils import parsedate_to_datetime
import http.client
import os
from pathlib import Path
import platform
import secrets
import shutil
import socket
import ssl
import statistics
import subprocess
import sys
import time
from urllib.parse import urlsplit

MAX_CLOCK_SKEW_SECONDS = 5


def hosts_file() -> str:
    if platform.system() == "Windows":
        return r"C:\Windows\System32\drivers\etc\hosts (abrir el Bloc de notas como administrador)"
    return "/etc/hosts (con sudo)"


def parse_origin(value: str):
    parsed = urlsplit(value.rstrip("/"))
    if parsed.scheme not in ("https", "wss") or not parsed.hostname or parsed.path:
        raise SystemExit(f"origen inválido: {value!r}")
    return parsed.hostname, parsed.port or 443


def resolve(host: str) -> list[str]:
    try:
        return sorted({item[4][0] for item in socket.getaddrinfo(host, None, socket.AF_INET)})
    except socket.gaierror:
        return []


def tls_connection(host, port, context, timeout=10):
    raw = socket.create_connection((host, port), timeout=timeout)
    return context.wrap_socket(raw, server_hostname=host)


def clock_skew(date_header: str) -> float:
    """Segundos que el reloj del servidor va por delante del local."""
    return parsedate_to_datetime(date_header).timestamp() - time.time()


def tcp_latency_ms(host, port, samples=10) -> float:
    values = []
    for _ in range(samples):
        started = time.perf_counter()
        with socket.create_connection((host, port), timeout=5):
            values.append((time.perf_counter() - started) * 1000)
    return round(statistics.median(values), 2)


def create_truststore(ca: Path, target: Path) -> str:
    keytool = shutil.which("keytool")
    if not keytool:
        raise RuntimeError("no se encontró keytool (instale Java 17+ y agréguelo al PATH)")
    if target.exists():
        raise RuntimeError(f"{target} ya existe; bórrelo o use otro nombre")
    password = secrets.token_urlsafe(12)
    subprocess.run([keytool, "-importcert", "-noprompt", "-alias", "prometeo-lab05-ca",
                    "-file", str(ca), "-keystore", str(target), "-storetype", "PKCS12",
                    "-storepass", password], check=True, capture_output=True)
    return password


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--origin", required=True, help="PUBLIC_API_ORIGIN del servidor")
    parser.add_argument("--ca", required=True, type=Path, help="Copia de .local/ca/ca.crt")
    parser.add_argument("--expected-ip", help="IP LAN del servidor")
    parser.add_argument("--realtime-origin", help="REALTIME_PUBLIC_ORIGIN, si se quiere probar")
    parser.add_argument("--truststore", type=Path, help="Crea este PKCS12 con la CA (keytool)")
    args = parser.parse_args(argv)

    failures = []
    host, port = parse_origin(args.origin)
    print(f"Equipo: {platform.node()} ({platform.system()} {platform.release()}), "
          f"{os.cpu_count()} CPU lógicas, Python {platform.python_version()}")

    addresses = resolve(host)
    if not addresses:
        line = f"{args.expected_ip or '<IP-del-servidor>'}  {host}"
        print(f"[FALLA] {host} no resuelve. Añada a {hosts_file()}:\n        {line}")
        return 1
    if args.expected_ip and args.expected_ip not in addresses:
        failures.append(f"{host} resuelve a {addresses}, no a {args.expected_ip}")
        print(f"[FALLA] {failures[-1]}. Corrija la línea en {hosts_file()}")
    else:
        print(f"[ok] {host} resuelve a {', '.join(addresses)}")

    context = ssl.create_default_context(cafile=str(args.ca))
    try:
        connection = http.client.HTTPSConnection(host, port, timeout=10, context=context)
        connection.request("GET", "/health")
        response = connection.getresponse()
        response.read()
        date_header = response.getheader("Date")
        connection.close()
        if response.status == 200:
            print(f"[ok] TLS verificado con la CA y GET /health = 200 en {args.origin}")
        else:
            failures.append(f"GET /health respondió {response.status}")
            print(f"[FALLA] {failures[-1]}")
        if date_header:
            skew = clock_skew(date_header)
            if abs(skew) > MAX_CLOCK_SKEW_SECONDS:
                failures.append(f"desfase de reloj de {skew:+.0f} s")
                print(f"[FALLA] el reloj del servidor va {skew:+.0f} s respecto a este equipo. "
                      "Active la sincronización NTP en ambos (timedatectl set-ntp true / "
                      "w32tm /resync)")
            else:
                print(f"[ok] desfase de reloj {skew:+.1f} s (resolución de 1 s; "
                      f"máximo aceptado ±{MAX_CLOCK_SKEW_SECONDS} s)")
    except ssl.SSLCertVerificationError as error:
        failures.append(f"certificado no válido para {host}: {error.verify_message}")
        print(f"[FALLA] {failures[-1]}. ¿El servidor se preparó con --host {host}?")
    except OSError as error:
        failures.append(f"sin conexión a {host}:{port}: {error}")
        print(f"[FALLA] {failures[-1]}. Revise firewall y que el stack esté arriba")

    if not failures:
        print(f"[ok] latencia TCP mediana al gateway: {tcp_latency_ms(host, port)} ms")

    if args.realtime_origin:
        rt_host, rt_port = parse_origin(args.realtime_origin)
        try:
            tls_connection(rt_host, rt_port, context).close()
            print(f"[ok] TLS verificado en el WSS {args.realtime_origin}")
        except OSError as error:
            failures.append(f"WSS {args.realtime_origin}: {error}")
            print(f"[FALLA] {failures[-1]}")

    if args.truststore:
        try:
            password = create_truststore(args.ca, args.truststore)
        except (RuntimeError, subprocess.CalledProcessError) as error:
            failures.append(f"truststore: {error}")
            print(f"[FALLA] {failures[-1]}")
        else:
            print(f"[ok] truststore creado en {args.truststore}. Si se quiere que JMeter "
                  "verifique el certificado, agregue a bin/system.properties:\n"
                  f"        javax.net.ssl.trustStore={args.truststore.resolve()}\n"
                  "        javax.net.ssl.trustStoreType=PKCS12\n"
                  f"        javax.net.ssl.trustStorePassword={password}\n"
                  "        (la contraseña solo protege la integridad del almacén; "
                  "no lo suba al repositorio)")

    if failures:
        print(f"\n{len(failures)} problema(s): " + "; ".join(failures))
        return 1
    print("\nMáquina de JMeter lista.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
