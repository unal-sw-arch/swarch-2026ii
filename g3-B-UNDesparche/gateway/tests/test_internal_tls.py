"""Pruebas del cliente mTLS interno del gateway (canal seguro).

Cubren la tarea 7.3: con INTERNAL_TLS_ENABLED=false el cliente HTTP se construye
sin contexto TLS; y la validación de configuración (R5.1) aborta el arranque si
faltan certificados cuando el canal seguro está activo.
"""

import importlib
import os
import ssl
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

GATEWAY_ROOT = Path(__file__).resolve().parents[1]
if str(GATEWAY_ROOT) not in sys.path:
    sys.path.insert(0, str(GATEWAY_ROOT))

# Importing app.clients creates the shared HTTP client immediately. Keep test
# collection independent of locally generated deployment certificates; the TLS
# enabled test supplies certificate paths explicitly when those certs exist.
with patch.dict(os.environ, {"INTERNAL_TLS_ENABLED": "false"}, clear=False):
    from app import clients, config  # noqa: E402


class _DummyClient:
    """Sustituto de httpx.AsyncClient para no abrir conexiones reales en el test."""

    async def aclose(self):
        return None


class InternalTlsClientTests(unittest.TestCase):
    def tearDown(self):
        # Restaura los módulos a su estado real tras cada recarga.
        with patch.dict(os.environ, {"INTERNAL_TLS_ENABLED": "false"}, clear=False):
            importlib.reload(config)
            importlib.reload(clients)

    def test_tls_disabled_builds_client_without_ssl_context(self):
        # Capturamos los kwargs con los que se construye httpx.AsyncClient.
        captured = {}

        def fake_async_client(*args, **kwargs):
            captured.update(kwargs)
            return _DummyClient()

        with patch.dict(os.environ, {"INTERNAL_TLS_ENABLED": "false"}, clear=False):
            reloaded_config = importlib.reload(config)
            reloaded_clients = importlib.reload(clients)
            self.assertFalse(reloaded_config.INTERNAL_TLS_ENABLED)
            with patch.object(reloaded_clients.httpx, "AsyncClient", fake_async_client):
                reloaded_clients._build_http_client()
        # Sin canal seguro no se pasa ningún SSLContext como verify.
        self.assertNotIsInstance(captured.get("verify"), ssl.SSLContext)

    def test_tls_enabled_builds_client_with_ssl_context(self):
        captured = {}

        def fake_async_client(*args, **kwargs):
            captured.update(kwargs)
            return _DummyClient()

        # Busca los certificados en las rutas del contenedor (/certs, por defecto en
        # config) o en el repo local (certs/), lo que exista.
        repo_certs = Path(__file__).resolve().parents[2] / "certs" \
            if len(Path(__file__).resolve().parents) > 2 else None
        candidates = [Path("/certs")]
        if repo_certs is not None:
            candidates.append(repo_certs)
        certs = next((c for c in candidates if (c / "ca.crt").exists()), None)
        if certs is None:
            self.skipTest("certificados no generados (ejecutar certs/generate_certs.sh)")
        env = {
            "INTERNAL_TLS_ENABLED": "true",
            "INTERNAL_CA_PATH": str(certs / "ca.crt"),
            "GATEWAY_CLIENT_CERT_PATH": str(certs / "gateway-client.crt"),
            "GATEWAY_CLIENT_KEY_PATH": str(certs / "gateway-client.key"),
        }
        with patch.dict(os.environ, env, clear=False):
            reloaded_config = importlib.reload(config)
            reloaded_clients = importlib.reload(clients)
            self.assertTrue(reloaded_config.INTERNAL_TLS_ENABLED)
            with patch.object(reloaded_clients.httpx, "AsyncClient", fake_async_client):
                reloaded_clients._build_http_client()
        ctx = captured.get("verify")
        self.assertIsInstance(ctx, ssl.SSLContext)
        self.assertEqual(ctx.verify_mode, ssl.CERT_REQUIRED)
        self.assertTrue(ctx.check_hostname)

    def test_validate_config_requires_certs_when_tls_enabled(self):
        env = {
            "INTERNAL_TLS_ENABLED": "true",
            "INTERNAL_CA_PATH": "/no/existe/ca.crt",
            "GATEWAY_CLIENT_CERT_PATH": "/no/existe/client.crt",
            "GATEWAY_CLIENT_KEY_PATH": "/no/existe/client.key",
            # Evita que falle antes por Firebase: apuntamos a un archivo existente.
            "FIREBASE_CREDENTIALS_PATH": str(Path(__file__).resolve()),
        }
        with patch.dict(os.environ, env, clear=False):
            reloaded_config = importlib.reload(config)
            with self.assertRaises(FileNotFoundError):
                reloaded_config.validate_config()


if __name__ == "__main__":
    unittest.main()
