"""Pruebas del asincronismo basado en Redis para Inventory.

No usan ni `fakeredis` ni librerías de mock: el scheduler recibe el cliente por
parámetro y aquí se le pasa `FakeRedis`, un doble en memoria escrito a mano.
"""

import math
import random
from datetime import timedelta

from django.test import TestCase, TransactionTestCase
from django.utils import timezone

from .models import Implement, Reserve
from . import scheduler


class FakeRedis:
    """Doble en memoria del subconjunto de Redis que usa el scheduler.

    Guarda, por clave, su TTL en segundos (lo que se pasó en `ex`). No simula el
    paso del tiempo: solo registra lo que el scheduler pidió, que es lo que estas
    pruebas verifican.
    """

    def __init__(self):
        self.store = {}  # key -> {"value": str, "ttl": int}

    def set(self, key, value, ex=None):
        self.store[key] = {"value": value, "ttl": ex}

    def delete(self, *keys):
        for key in keys:
            self.store.pop(key, None)

    def exists(self, key):
        return key in self.store

    def ttl(self, key):
        entry = self.store.get(key)
        return entry["ttl"] if entry else None


class SchedulerKeyExampleTests(TestCase):
    """Ejemplos: nombre de clave unívoco y borrado al cancelar."""

    def setUp(self):
        self.fake = FakeRedis()
        self.implement = Implement.objects.create(
            name="Balón", state=Implement.State.RESERVED, description=""
        )

    def _reserve(self, minutes=10):
        now = timezone.now()
        return Reserve.objects.create(
            user_id="u1",
            user_email="u1@unal.edu.co",
            implement=self.implement,
            datetime_reserved=now,
            datetime_expiration=now + timedelta(minutes=minutes),
            active=True,
        )

    def test_key_name_is_unique_per_reserve(self):
        reserve = self._reserve()
        scheduler.schedule_reserve_expiry(reserve, client=self.fake)
        self.assertTrue(self.fake.exists(f"inv:reserve:{reserve.id}"))

    def test_cancel_removes_the_key(self):
        reserve = self._reserve()
        scheduler.schedule_reserve_expiry(reserve, client=self.fake)
        scheduler.cancel_reserve_expiry(reserve.id, client=self.fake)
        self.assertFalse(self.fake.exists(f"inv:reserve:{reserve.id}"))

    def test_redis_failure_does_not_raise(self):
        class Boom:
            def set(self, *a, **k):
                raise RuntimeError("redis down")

            def delete(self, *a, **k):
                raise RuntimeError("redis down")

        reserve = self._reserve()
        # No debe propagar la excepción (R1.3).
        scheduler.schedule_reserve_expiry(reserve, client=Boom())
        scheduler.cancel_reserve_expiry(reserve.id, client=Boom())


class SchedulerTtlPropertyTests(TestCase):
    """Property 4 (Inventory): TTL entero >= 1 para futuro; sin clave si ya pasó."""

    def setUp(self):
        self.fake = FakeRedis()
        self.implement = Implement.objects.create(
            name="Balón", state=Implement.State.RESERVED, description=""
        )

    def _reserve_expiring_in(self, seconds):
        now = timezone.now()
        return Reserve.objects.create(
            user_id=f"u{random.random()}",
            user_email="u@unal.edu.co",
            implement=self.implement,
            datetime_reserved=now,
            datetime_expiration=now + timedelta(seconds=seconds),
            active=True,
        )

    def test_future_expiration_yields_ttl_at_least_one(self):
        # Muchos valores futuros representativos y aleatorios.
        samples = [1, 2, 5, 30, 60, 300, 600, 3600] + [
            random.randint(1, 86400) for _ in range(50)
        ]
        for secs in samples:
            with self.subTest(secs=secs):
                fake = FakeRedis()
                reserve = self._reserve_expiring_in(secs)
                scheduler.schedule_reserve_expiry(reserve, client=fake)
                ttl = fake.ttl(f"inv:reserve:{reserve.id}")
                self.assertIsNotNone(ttl)
                self.assertIsInstance(ttl, int)
                self.assertGreaterEqual(ttl, 1)
                # El TTL no excede el tiempo real hasta el vencimiento.
                self.assertLessEqual(ttl, secs + 1)

    def test_past_or_missing_expiration_writes_no_key(self):
        for secs in [0, -1, -5, -60, -3600] + [-random.randint(1, 10000) for _ in range(30)]:
            with self.subTest(secs=secs):
                fake = FakeRedis()
                reserve = self._reserve_expiring_in(secs)
                scheduler.schedule_reserve_expiry(reserve, client=fake)
                self.assertFalse(fake.exists(f"inv:reserve:{reserve.id}"))

    def test_none_expiration_writes_no_key(self):
        now = timezone.now()
        reserve = Reserve.objects.create(
            user_id="u-none",
            user_email="u@unal.edu.co",
            implement=self.implement,
            datetime_reserved=now,
            datetime_expiration=None,
            active=True,
        )
        scheduler.schedule_reserve_expiry(reserve, client=self.fake)
        self.assertFalse(self.fake.exists(f"inv:reserve:{reserve.id}"))


# --- Tarea 5.2: Property 1 - idempotencia de la liberación de reservas ---

from datetime import timedelta as _timedelta  # noqa: E402
from unittest.mock import patch  # noqa: E402

from . import services  # noqa: E402


class ReleaseReservePropertyTests(TestCase):
    """Property 1: N liberaciones producen a lo sumo una desactivación y una notificación."""

    def _expired_reserve(self):
        now = timezone.now()
        implement = Implement.objects.create(
            name="Balón", state=Implement.State.RESERVED, description=""
        )
        return Reserve.objects.create(
            user_id=f"u{random.random()}",
            user_email="u@unal.edu.co",
            implement=implement,
            datetime_reserved=now - _timedelta(minutes=20),
            datetime_expiration=now - _timedelta(minutes=10),
            active=True,
        )

    def test_repeated_release_is_idempotent(self):
        for n in [1, 2, 3, 5, 10] + [random.randint(1, 8) for _ in range(10)]:
            with self.subTest(n=n):
                reserve = self._expired_reserve()
                with patch.object(services.notifications, "notify_reserve_expired") as notify:
                    with self.captureOnCommitCallbacks(execute=True):
                        results = [services.release_reserve(reserve.id) for _ in range(n)]
                reserve.refresh_from_db()
                reserve.implement.refresh_from_db()
                # Exactamente una invocación efectiva, el resto no hace nada.
                self.assertEqual(sum(results), 1)
                self.assertFalse(reserve.active)
                self.assertEqual(reserve.implement.state, Implement.State.AVAILABLE)
                # A lo sumo una notificación (una, tras el on_commit de la pasada efectiva).
                self.assertEqual(notify.call_count, 1)

    def test_inactive_reserve_is_not_released_nor_notified(self):
        reserve = self._expired_reserve()
        reserve.active = False
        reserve.save(update_fields=["active"])
        with patch.object(services.notifications, "notify_reserve_expired") as notify:
            with self.captureOnCommitCallbacks(execute=True):
                changed = services.release_reserve(reserve.id)
        self.assertFalse(changed)
        self.assertEqual(notify.call_count, 0)

    def test_not_yet_expired_reserve_is_not_released(self):
        now = timezone.now()
        implement = Implement.objects.create(
            name="Balón", state=Implement.State.RESERVED, description=""
        )
        reserve = Reserve.objects.create(
            user_id="u-future",
            user_email="u@unal.edu.co",
            implement=implement,
            datetime_reserved=now,
            datetime_expiration=now + _timedelta(minutes=5),
            active=True,
        )
        with patch.object(services.notifications, "notify_reserve_expired") as notify:
            with self.captureOnCommitCallbacks(execute=True):
                changed = services.release_reserve(reserve.id)
        self.assertFalse(changed)
        self.assertEqual(notify.call_count, 0)

    def test_implement_not_reserved_state_is_left_untouched(self):
        # La reserva vencida se desactiva, pero si el implemento ya no está "Reservado"
        # (otro flujo lo cambió), no se fuerza a "Disponible".
        reserve = self._expired_reserve()
        reserve.implement.state = Implement.State.BORROWED
        reserve.implement.save(update_fields=["state"])
        with patch.object(services.notifications, "notify_reserve_expired"):
            changed = services.release_reserve(reserve.id)
        reserve.implement.refresh_from_db()
        self.assertTrue(changed)
        self.assertEqual(reserve.implement.state, Implement.State.BORROWED)

    def test_release_expired_reserves_sweep_delegates(self):
        r1 = self._expired_reserve()
        r2 = self._expired_reserve()
        with patch.object(services.notifications, "notify_reserve_expired"):
            count = services.release_expired_reserves()
        r1.refresh_from_db(); r2.refresh_from_db()
        self.assertEqual(count, 2)
        self.assertFalse(r1.active)
        self.assertFalse(r2.active)


# --- Tarea 8.4: dispatch del listener y reconciliación de arranque ---

from . import listener  # noqa: E402


class DispatchTests(TestCase):
    """El nombre de la clave caducada invoca release_reserve con el id correcto."""

    def test_reserve_key_routes_to_release_with_id(self):
        calls = []
        listener.dispatch("inv:reserve:42", release=lambda rid: calls.append(rid))
        self.assertEqual(calls, ["42"])

    def test_unknown_key_prefix_is_ignored(self):
        calls = []
        listener.dispatch("evt:start:7", release=lambda rid: calls.append(rid))
        self.assertEqual(calls, [])


class ReconcileTests(TransactionTestCase):
    """La reconciliación libera lo vencido y reprograma lo activo futuro."""

    def _implement(self):
        return Implement.objects.create(
            name="Balón", state=Implement.State.RESERVED, description=""
        )

    def test_reconcile_releases_expired_and_reschedules_future(self):
        now = timezone.now()
        expired = Reserve.objects.create(
            user_id="u-exp", user_email="e@unal.edu.co", implement=self._implement(),
            datetime_reserved=now - timedelta(minutes=20),
            datetime_expiration=now - timedelta(minutes=10), active=True,
        )
        future = Reserve.objects.create(
            user_id="u-fut", user_email="f@unal.edu.co", implement=self._implement(),
            datetime_reserved=now, datetime_expiration=now + timedelta(minutes=5),
            active=True,
        )
        fake = FakeRedis()
        from unittest.mock import patch
        # El scheduler usa get_client() por defecto en reconcile; se inyecta el doble.
        with patch.object(listener, "get_client", return_value=fake):
            with patch.object(listener.services.notifications, "notify_reserve_expired"):
                listener.reconcile()
        expired.refresh_from_db(); future.refresh_from_db()
        # La vencida quedó liberada.
        self.assertFalse(expired.active)
        self.assertEqual(expired.implement.state, Implement.State.AVAILABLE)
        # La futura sigue activa y se reprogramó su clave.
        self.assertTrue(future.active)
        self.assertTrue(fake.exists(f"inv:reserve:{future.id}"))
        # La vencida ya no debe tener clave reprogramada.
        self.assertFalse(fake.exists(f"inv:reserve:{expired.id}"))
