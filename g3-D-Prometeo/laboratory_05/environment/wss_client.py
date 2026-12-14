"""Cliente WebSocket mínimo (RFC 6455) sobre TLS, solo con la biblioteca estándar.

Lo justo para la prueba WSS del Lab 5: handshake con cabeceras propias, marcos
de texto enmascarados, ping/pong, cierre y mensajes fragmentados. No implementa
extensiones ni subprotocolos.
"""
from __future__ import annotations

import base64
import hashlib
import os
import socket
import struct

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
OP_CONTINUATION, OP_TEXT, OP_BINARY, OP_CLOSE, OP_PING, OP_PONG = 0x0, 0x1, 0x2, 0x8, 0x9, 0xA


class WebSocketError(RuntimeError):
    pass


class WebSocketClosed(WebSocketError):
    def __init__(self, code):
        super().__init__(f"WSS cerrado por el servidor con código {code}")
        self.code = code


def accept_key(key: str) -> str:
    return base64.b64encode(hashlib.sha1((key + GUID).encode("ascii")).digest()).decode("ascii")


def encode_frame(opcode: int, payload: bytes, mask: bytes | None = None) -> bytes:
    """Marco con FIN; los marcos del cliente van siempre enmascarados."""
    mask = mask if mask is not None else os.urandom(4)
    header = bytes([0x80 | opcode])
    length = len(payload)
    if length < 126:
        header += bytes([0x80 | length])
    elif length < 1 << 16:
        header += bytes([0x80 | 126]) + struct.pack("!H", length)
    else:
        header += bytes([0x80 | 127]) + struct.pack("!Q", length)
    masked = bytes(byte ^ mask[index % 4] for index, byte in enumerate(payload))
    return header + mask + masked


def decode_frame(buffer: bytes):
    """Devuelve (fin, opcode, payload, consumidos) o None si faltan bytes."""
    if len(buffer) < 2:
        return None
    fin, opcode = bool(buffer[0] & 0x80), buffer[0] & 0x0F
    masked, length = bool(buffer[1] & 0x80), buffer[1] & 0x7F
    offset = 2
    if length == 126:
        if len(buffer) < 4:
            return None
        length, offset = struct.unpack("!H", buffer[2:4])[0], 4
    elif length == 127:
        if len(buffer) < 10:
            return None
        length, offset = struct.unpack("!Q", buffer[2:10])[0], 10
    mask = b""
    if masked:
        if len(buffer) < offset + 4:
            return None
        mask, offset = buffer[offset:offset + 4], offset + 4
    if len(buffer) < offset + length:
        return None
    payload = buffer[offset:offset + length]
    if masked:
        payload = bytes(byte ^ mask[index % 4] for index, byte in enumerate(payload))
    return fin, opcode, payload, offset + length


class WebSocket:
    def __init__(self, sock: socket.socket, leftover: bytes = b""):
        self.sock = sock
        self.buffer = leftover
        self.fragments: list[bytes] = []
        self.closed = False

    @classmethod
    def connect(cls, sock: socket.socket, host_header: str, path: str, headers: dict):
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        lines = [f"GET {path} HTTP/1.1", f"Host: {host_header}", "Upgrade: websocket",
                 "Connection: Upgrade", f"Sec-WebSocket-Key: {key}",
                 "Sec-WebSocket-Version: 13"]
        lines += [f"{name}: {value}" for name, value in headers.items()]
        sock.sendall(("\r\n".join(lines) + "\r\n\r\n").encode("ascii"))
        response = b""
        while b"\r\n\r\n" not in response:
            chunk = sock.recv(4096)
            if not chunk:
                raise WebSocketError("el servidor cerró la conexión durante el handshake")
            response += chunk
            if len(response) > 65536:
                raise WebSocketError("respuesta de handshake demasiado grande")
        head, leftover = response.split(b"\r\n\r\n", 1)
        status_line, *header_lines = head.decode("iso-8859-1").split("\r\n")
        parts = status_line.split(" ", 2)
        if len(parts) < 2 or parts[1] != "101":
            raise WebSocketError(f"handshake rechazado: {status_line}")
        received = {}
        for line in header_lines:
            name, _, value = line.partition(":")
            received[name.strip().lower()] = value.strip()
        if received.get("sec-websocket-accept") != accept_key(key):
            raise WebSocketError("Sec-WebSocket-Accept no coincide")
        return cls(sock, leftover)

    def send_text(self, text: str) -> None:
        self.sock.sendall(encode_frame(OP_TEXT, text.encode("utf-8")))

    def close(self, code: int = 1000) -> None:
        if not self.closed:
            self.closed = True
            try:
                self.sock.sendall(encode_frame(OP_CLOSE, struct.pack("!H", code)))
            except OSError:
                pass
        self.sock.close()

    def receive(self, timeout: float | None) -> str | None:
        """Devuelve el siguiente mensaje de texto, o None si vence ``timeout``."""
        self.sock.settimeout(timeout)
        while True:
            frame = decode_frame(self.buffer)
            if frame is None:
                try:
                    chunk = self.sock.recv(65536)
                except socket.timeout:
                    return None
                if not chunk:
                    raise WebSocketClosed(None)
                self.buffer += chunk
                continue
            fin, opcode, payload, used = frame
            self.buffer = self.buffer[used:]
            if opcode == OP_PING:
                self.sock.sendall(encode_frame(OP_PONG, payload))
            elif opcode == OP_CLOSE:
                code = struct.unpack("!H", payload[:2])[0] if len(payload) >= 2 else None
                self.closed = True
                raise WebSocketClosed(code)
            elif opcode in (OP_TEXT, OP_BINARY, OP_CONTINUATION):
                self.fragments.append(payload)
                if fin:
                    message = b"".join(self.fragments)
                    self.fragments = []
                    return message.decode("utf-8")
