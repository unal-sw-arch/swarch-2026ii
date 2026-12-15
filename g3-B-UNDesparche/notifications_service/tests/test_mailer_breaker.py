"""Prueba de integración del breaker con Mailer. Requiere httpx y aiosmtplib (correr dentro de Docker)."""
import asyncio
from types import SimpleNamespace

from app.mailer import DeferredEmailError, Mailer, OutgoingEmail, TransientEmailError


class Resp:
    def __init__(self, code):
        self.status_code = code
        self.text = "unavailable"


class FakeBrevo:
    def __init__(self, code):
        self.code = code
        self.calls = 0

    async def post(self, url, json, headers):
        self.calls += 1
        return Resp(self.code)

    async def aclose(self):
        pass


def settings(threshold=2, cooldown=60):
    return SimpleNamespace(
        provider="brevo", brevo_api_key="k", brevo_base_url="http://fake", brevo_timeout_s=5,
        breaker_failure_threshold=threshold, breaker_cooldown_s=cooldown,
        mail_from_name="U", mail_from_email="a@b.co", mail_reply_to=None,
        smtp_host=None, smtp_port=587, smtp_user=None, smtp_password=None, smtp_starttls=True,
        sandbox_to=None, dry_run=False,
    )


def test_breaker_opens_and_stops_calling_brevo():
    async def scenario():
        m = Mailer(settings(threshold=2))
        fake = FakeBrevo(503)
        m._client = fake
        results = []
        for i in range(4):  # de uno en uno para que el orden sea determinista
            res = await m.send_all([OutgoingEmail(f"u{i}@x.co", "s", "<p/>")])
            results.append(res[0])
        assert isinstance(results[0], TransientEmailError)
        assert isinstance(results[1], TransientEmailError)
        assert isinstance(results[2], DeferredEmailError)
        assert isinstance(results[3], DeferredEmailError)
        assert fake.calls == 2  # Brevo no recibió llamadas mientras el breaker estuvo abierto
        await m.close()

    asyncio.run(scenario())


def test_http_408_is_transient_and_opens_breaker():
    async def scenario():
        m = Mailer(settings(threshold=1))
        fake = FakeBrevo(408)
        m._client = fake
        result = (await m.send_all([OutgoingEmail("u@example.test", "s", "<p/>")]))[0]
        assert isinstance(result, TransientEmailError)
        assert m.breaker.state == "open"
        assert fake.calls == 1
        await m.close()

    asyncio.run(scenario())


def test_cancelling_brevo_request_does_not_count_as_provider_failure():
    async def scenario():
        m = Mailer(settings(threshold=1))

        class HangingBrevo:
            def __init__(self):
                self.started = asyncio.Event()

            async def post(self, *args, **kwargs):
                self.started.set()
                await asyncio.Future()

            async def aclose(self):
                pass

        fake = HangingBrevo()
        m._client = fake
        task = asyncio.create_task(m.send_all([OutgoingEmail("u@example.test", "s", "<p/>")]))
        await fake.started.wait()
        task.cancel()
        try:
            await task
        except asyncio.CancelledError:
            pass
        else:
            raise AssertionError("la cancelación debe propagarse")
        assert m.breaker.state == "closed"
        await m.close()

    asyncio.run(scenario())


if __name__ == "__main__":
    test_breaker_opens_and_stops_calling_brevo()
    print("ok test_breaker_opens_and_stops_calling_brevo")
