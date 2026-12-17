#!/usr/bin/env python3
"""Responde al descubrimiento LAN de los clientes Prometeo.

El servicio escucha UDP en todas las interfaces y solo responde a redes
privadas/link-local. La IP que anuncia es la que el sistema usaría para
responder a ese cliente concreto, así que funciona al cambiar de red sin IP
fija ni DNS.
"""
import ipaddress
import json
import os
import socket
import sys
import time
from urllib.parse import urlsplit

PROTOCOL = "prometeo-discovery-v1"
DEFAULT_PORT = 5354
MAX_DATAGRAM = 1024
RATE_LIMIT_SECONDS = 0.1
CGNAT = ipaddress.ip_network("100.64.0.0/10")


def origin_parts(value, scheme):
    """Valida un origen público y devuelve (host, puerto)."""
    parsed = urlsplit(value or "")
    if (parsed.scheme != scheme or not parsed.hostname or parsed.username
            or parsed.password or parsed.query or parsed.fragment
            or parsed.path not in ("", "/")):
        raise ValueError(f"origen {scheme} inválido")
    port = parsed.port or 443
    if not 1 <= port <= 65535:
        raise ValueError("puerto fuera de rango")
    return parsed.hostname.lower(), port


def config(environment):
    host, api_port = origin_parts(environment.get("PUBLIC_API_ORIGIN"), "https")
    wss_host, wss_port = origin_parts(
        environment.get("REALTIME_PUBLIC_ORIGIN"), "wss")
    if host != wss_host:
        raise ValueError("API y WSS deben compartir host")
    try:
        port = int(environment.get("PROMETEO_DISCOVERY_PORT", DEFAULT_PORT))
    except (TypeError, ValueError) as error:
        raise ValueError("PROMETEO_DISCOVERY_PORT inválido") from error
    if not 1 <= port <= 65535:
        raise ValueError("PROMETEO_DISCOVERY_PORT fuera de rango")
    return host, api_port, wss_port, port


def is_lan_source(value):
    """Solo responde a direcciones de una red local; nunca a Internet."""
    try:
        address = ipaddress.ip_address(value)
    except ValueError:
        return False
    if isinstance(address, ipaddress.IPv6Address):
        return False
    return (address.is_private or address.is_loopback or address.is_link_local
            or address in CGNAT)


def parse_request(data):
    """Devuelve el nonce de una petición válida o None."""
    if not data or len(data) > MAX_DATAGRAM:
        return None
    try:
        payload = json.loads(data.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return None
    if not isinstance(payload, dict) or payload.get("protocol") != PROTOCOL:
        return None
    nonce = payload.get("nonce")
    if not isinstance(nonce, str) or not 8 <= len(nonce) <= 128:
        return None
    return nonce


def local_ip_for(peer):
    """IP local que el sistema usaría para llegar al cliente."""
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        # connect() UDP solo consulta la tabla de rutas; no envía paquetes.
        probe.connect((peer, 9))
        return probe.getsockname()[0]
    finally:
        probe.close()


def reply(nonce, host, api_port, wss_port, ip):
    return json.dumps({
        "protocol": PROTOCOL,
        "nonce": nonce,
        "host": host,
        "apiPort": api_port,
        "wssPort": wss_port,
        "ip": ip,
    }, separators=(",", ":")).encode("utf-8")


def handle_datagram(sock, data, peer, host, api_port, wss_port):
    if not is_lan_source(peer[0]):
        return False
    nonce = parse_request(data)
    if nonce is None:
        return False
    ip = local_ip_for(peer[0])
    sock.sendto(reply(nonce, host, api_port, wss_port, ip), peer)
    return True


def serve(host, api_port, wss_port, port):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("0.0.0.0", port))
    print(f"discovery: udp/{port} host={host} api={api_port} wss={wss_port}",
          flush=True)
    last_seen = {}
    while True:
        data, peer = sock.recvfrom(MAX_DATAGRAM)
        now = time.monotonic()
        if now - last_seen.get(peer[0], 0.0) < RATE_LIMIT_SECONDS:
            continue
        if len(last_seen) >= 256:
            last_seen.clear()
        last_seen[peer[0]] = now
        try:
            handle_datagram(sock, data, peer, host, api_port, wss_port)
        except OSError:
            # Un cliente que desaparece no debe tumbar el anuncio.
            continue


def main():
    try:
        host, api_port, wss_port, port = config(os.environ)
    except ValueError as error:
        print(f"discovery: configuración inválida: {error}", file=sys.stderr)
        return 1
    try:
        serve(host, api_port, wss_port, port)
    except KeyboardInterrupt:
        return 0
    except OSError as error:
        print(f"discovery: no se pudo escuchar: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
