import importlib
import logging
import os
import sys
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

from fastapi import HTTPException
from fastapi.testclient import TestClient

GATEWAY_ROOT = Path(__file__).resolve().parents[1]
if str(GATEWAY_ROOT) not in sys.path:
    sys.path.insert(0, str(GATEWAY_ROOT))

from app import clients, config, deps, main  # noqa: E402
from app.cache import clear_user_cache  # noqa: E402
from app.schemas import CurrentUser  # noqa: E402


class DemoAuthToggleTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        clear_user_cache()
        self._orig_allow_demo = config.ALLOW_DEMO_AUTH

    def tearDown(self):
        config.ALLOW_DEMO_AUTH = self._orig_allow_demo
        clear_user_cache()

    def test_allow_demo_auth_defaults_to_false(self):
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("ALLOW_DEMO_AUTH", None)
            reloaded = importlib.reload(config)
            self.assertFalse(reloaded.ALLOW_DEMO_AUTH)

        with patch.dict(os.environ, {"ALLOW_DEMO_AUTH": "true"}, clear=False):
            reloaded = importlib.reload(config)
            self.assertTrue(reloaded.ALLOW_DEMO_AUTH)

        with patch.dict(os.environ, {"ALLOW_DEMO_AUTH": "false"}, clear=False):
            importlib.reload(config)

    async def test_demo_and_mock_tokens_rejected_when_disabled(self):
        config.ALLOW_DEMO_AUTH = False
        for token in ("demo_user_dbarragang@unal.edu.co", "mock_admin@unal.edu.co"):
            with self.subTest(token=token):
                with self.assertRaises(HTTPException) as ctx:
                    await deps._authenticate(token)
                self.assertEqual(ctx.exception.status_code, 401)
                self.assertEqual(ctx.exception.headers, {"WWW-Authenticate": "Bearer"})

    async def test_demo_token_allowed_only_when_explicitly_enabled(self):
        config.ALLOW_DEMO_AUTH = True
        expected_user = CurrentUser(
            firebase_uid="rQhOsctzA4YV6zMll9P9KnRxt513",
            email="dbarragang@unal.edu.co",
            name="Deibyd Barragán",
            role="SYS_ADMIN",
            faculty="ING",
            status="ACT",
            is_active=True,
        )
        with (
            patch.object(deps, "get_user_by_email", new=AsyncMock(return_value={
                "firebase_uid": expected_user.firebase_uid,
            })),
            patch.object(deps, "_load_or_create_user", new=AsyncMock(return_value=expected_user)),
        ):
            user = await deps._authenticate("demo_user_dbarragang@unal.edu.co")
        self.assertEqual(user, expected_user)

    async def test_get_user_by_email_uses_normalized_exact_filter(self):
        upstream = MagicMock()
        upstream.json.return_value = {
            "results": [{"email": "persona@unal.edu.co", "firebase_uid": "real-uid"}]
        }
        request = AsyncMock(return_value=upstream)
        with patch.object(clients.users_service, "request", new=request):
            user = await clients.get_user_by_email(" Persona@UNAL.EDU.CO ")

        self.assertEqual(user["firebase_uid"], "real-uid")
        request.assert_awaited_once_with(
            "GET", "/users/", params={"email": "persona@unal.edu.co"}
        )

    async def test_startup_logs_warning_only_when_demo_auth_enabled(self):
        with (
            patch.object(main, "validate_config"),
            patch.object(main, "init_firebase"),
            patch.object(main, "close_http_client", new=AsyncMock()),
        ):
            config.ALLOW_DEMO_AUTH = True
            with self.assertLogs(main.logger, level=logging.WARNING) as captured:
                async with main.lifespan(main.app):
                    pass
            self.assertTrue(any("ALLOW_DEMO_AUTH=true" in msg for msg in captured.output))

            config.ALLOW_DEMO_AUTH = False
            with self.assertNoLogs(main.logger, level=logging.WARNING):
                async with main.lifespan(main.app):
                    pass


class GatewayHeaderSecurityTests(unittest.TestCase):
    def setUp(self):
        clear_user_cache()
        self._orig_allow_demo = config.ALLOW_DEMO_AUTH
        config.ALLOW_DEMO_AUTH = False

    def tearDown(self):
        config.ALLOW_DEMO_AUTH = self._orig_allow_demo
        clear_user_cache()

    def test_build_headers_from_validated_user(self):
        self.assertEqual(clients._build_gateway_headers(), {"X-From-Gateway": "true"})
        self.assertEqual(clients._build_user_headers(None), {})

        user = CurrentUser(
            firebase_uid="uid-123",
            email="estudiante@unal.edu.co",
            name="Estudiante",
            role="COMMUNITY",
            faculty="ING",
            status="ACT",
            is_active=True,
        )
        self.assertEqual(
            clients._build_user_headers(user),
            {
                "X-User-Id": "uid-123",
                "X-User-Email": "estudiante@unal.edu.co",
                "X-User-Role": "COMMUNITY",
                "X-User-Faculty": "ING",
                "X-User-Status": "ACT",
            },
        )

    def test_spoofed_headers_without_token_do_not_grant_access(self):
        spoof_headers = {
            "X-From-Gateway": "true",
            "X-User-Id": "admin-uid",
            "X-User-Email": "admin@unal.edu.co",
            "X-User-Role": "SYS_ADMIN",
            "X-User-Faculty": "ING",
            "X-User-Status": "ACT",
        }
        with (
            patch.object(main, "validate_config"),
            patch.object(main, "init_firebase"),
            patch.object(main, "close_http_client", new=AsyncMock()),
            TestClient(main.app) as client,
        ):
            resp_me = client.get("/users/me/", headers=spoof_headers)
            self.assertEqual(resp_me.status_code, 401)

            resp_demo = client.get(
                "/users/me/",
                headers={**spoof_headers, "Authorization": "Bearer demo_user_admin@unal.edu.co"},
            )
            self.assertEqual(resp_demo.status_code, 401)

            fake_upstream = MagicMock()
            fake_upstream.content = b"[]"
            fake_upstream.status_code = 200
            fake_upstream.headers = {"content-type": "application/json"}
            mock_req = AsyncMock(return_value=fake_upstream)
            with patch.object(clients._http_client, "request", new=mock_req):
                resp_events = client.get("/events/", headers=spoof_headers)
            self.assertEqual(resp_events.status_code, 200)
            sent_headers = mock_req.call_args.kwargs["headers"]
            self.assertEqual(sent_headers, {"X-From-Gateway": "true"})

    def test_gateway_overwrites_spoofed_headers_using_validated_identity(self):
        validated_user = {
            "firebase_uid": "real-uid-999",
            "email": "real@unal.edu.co",
            "name": "Usuario Real",
            "role": "COMMUNITY",
            "faculty": "CIE",
            "status": "ACT",
            "is_active": True,
        }
        fake_upstream = MagicMock()
        fake_upstream.content = b"[]"
        fake_upstream.status_code = 200
        fake_upstream.headers = {"content-type": "application/json"}
        mock_req = AsyncMock(return_value=fake_upstream)

        with (
            patch.object(main, "validate_config"),
            patch.object(main, "init_firebase"),
            patch.object(main, "close_http_client", new=AsyncMock()),
            patch.object(
                deps,
                "verify_firebase_id_token",
                return_value={
                    "uid": "real-uid-999",
                    "email": "real@unal.edu.co",
                    "name": "Usuario Real",
                    "email_verified": True,
                },
            ),
            patch.object(deps, "get_user_by_firebase_uid", new=AsyncMock(return_value=validated_user)),
            patch.object(clients._http_client, "request", new=mock_req),
            TestClient(main.app) as client,
        ):
            resp = client.get(
                "/events/",
                headers={
                    "Authorization": "Bearer valid.firebase.jwt",
                    "X-From-Gateway": "false",
                    "X-User-Id": "admin-uid",
                    "X-User-Role": "SYS_ADMIN",
                    "X-User-Email": "attacker@unal.edu.co",
                },
            )

        self.assertEqual(resp.status_code, 200)
        sent_headers = mock_req.call_args.kwargs["headers"]
        self.assertEqual(
            sent_headers,
            {
                "X-From-Gateway": "true",
                "X-User-Id": "real-uid-999",
                "X-User-Email": "real@unal.edu.co",
                "X-User-Role": "COMMUNITY",
                "X-User-Faculty": "CIE",
                "X-User-Status": "ACT",
            },
        )


if __name__ == "__main__":
    unittest.main()
