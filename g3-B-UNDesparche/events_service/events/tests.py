from concurrent.futures import ThreadPoolExecutor
import random
from contextlib import AbstractContextManager
from unittest.mock import patch
from threading import Barrier, Lock, local
from django.db import close_old_connections, connection, transaction
from django.test import TestCase, TransactionTestCase
from django.utils import timezone
from datetime import timedelta
from rest_framework.test import APIClient
from redis.exceptions import ConnectionError as RedisConnectionError

from events.models import Event, Subscription
from events.views import _anonymous_subscription_exists
from . import listener, scheduler


class AnonymousSubscriptionConcurrencyTests(TransactionTestCase):
    reset_sequences = True

    def setUp(self):
        start = timezone.now() + timedelta(days=2)
        self.event = Event.objects.create(
            name="Concurrent subscription test",
            description="Synthetic test event",
            published=True,
            place="Test location",
            latitude=4.7110,
            longitude=-74.0721,
            datetime_start=start,
            datetime_end=start + timedelta(hours=1),
            organizer_id="concurrency-test-owner",
            organizer_email="owner@example.test",
            status=Event.Status.PRO,
            category=Event.Category.ACA,
        )

    @patch("events.views.notifications.notify_subscribed")
    def test_reserved_domain_rejected_only_for_new_subscriptions(self, notify):
        client = APIClient()
        url = f"/events/{self.event.pk}/"
        for domain in ("example.TEST", "a.invalid", "a.local", "localhost", "a.onion", "a.arpa"):
            with self.subTest(domain=domain):
                response = client.post(
                    url + "subscribe/", {"email": "alice@" + domain},
                    format="json", HTTP_X_FROM_GATEWAY="true",
                )
                self.assertEqual(response.status_code, 400)
                self.assertIn("email", response.json())
        self.assertFalse(Subscription.objects.exists())
        notify.assert_not_called()
        email = "old@example.test"
        Subscription.objects.create(event=self.event, notification_email=email)
        response = client.post(
            url + "unsubscribe/", {"email": email}, format="json", HTTP_X_FROM_GATEWAY="true",
        )
        self.assertEqual(response.status_code, 200)
        self.assertFalse(Subscription.objects.exists())

    @patch("events.views.notifications.notify_subscribed")
    def test_duplicate_anonymous_posts_return_json_validation_errors(self, notify):
        request_count = 12
        email = "duplicate@example.com"
        barrier = Barrier(request_count)
        thread_state = local()

        def synchronized_exists(event, candidate_email):
            exists = _anonymous_subscription_exists(event, candidate_email)
            if not getattr(thread_state, "passed_initial_check", False):
                thread_state.passed_initial_check = True
                barrier.wait(timeout=15)
            return exists

        def subscribe_once(_):
            close_old_connections()
            try:
                client = APIClient()
                response = client.post(
                    f"/events/{self.event.pk}/subscribe/",
                    {"email": email},
                    format="json",
                    HTTP_X_FROM_GATEWAY="true",
                )
                return response.status_code, response["Content-Type"], response.json()
            finally:
                close_old_connections()

        with patch(
            "events.views._anonymous_subscription_exists",
            side_effect=synchronized_exists,
        ):
            with ThreadPoolExecutor(max_workers=request_count) as pool:
                responses = list(pool.map(subscribe_once, range(request_count)))

        statuses = [status for status, _, _ in responses]
        self.assertEqual(statuses.count(201), 1, responses)
        self.assertEqual(statuses.count(400), request_count - 1, responses)
        self.assertTrue(all(content_type.startswith("application/json") for _, content_type, _ in responses))
        self.assertEqual(Subscription.objects.filter(event=self.event).count(), 1)
        notify.assert_called_once()


class ConcurrentPartialEventUpdateTests(TransactionTestCase):
    reset_sequences = True

    def setUp(self):
        start = timezone.now() + timedelta(days=2)
        self.event = Event.objects.create(
            name="Original name",
            description="Synthetic test event",
            published=True,
            place="Test location",
            latitude=4.7110,
            longitude=-74.0721,
            datetime_start=start,
            datetime_end=start + timedelta(hours=1),
            organizer_id="concurrent-edit-owner",
            organizer_email="owner@example.com",
            status=Event.Status.PRO,
            category=Event.Category.ACA,
        )

    def patch_event(self, pk, fields):
        return APIClient().patch(
            f"/events/{pk}/", fields, format="json",
            HTTP_X_FROM_GATEWAY="true",
            HTTP_X_USER_ID=self.event.organizer_id,
            HTTP_X_USER_ROLE="EVENT_ADMIN",
        )

    def test_invalid_event_id_returns_404(self):
        response = self.patch_event("bad-id", {"name": "Test"})
        self.assertEqual(response.status_code, 404)

    def test_overlapping_partial_updates_preserve_both_changes(self):
        new_start = timezone.now() + timedelta(days=4)
        new_end = new_start + timedelta(hours=1)
        before_read = Barrier(2)
        fake = FakeRedis()

        def edit(fields):
            # Pause both requests at their first event query, before either can save.
            first_read = True

            def synchronize(execute, sql, params, many, context):
                nonlocal first_read
                if first_read and sql.startswith("SELECT") and Event._meta.db_table in sql:
                    first_read = False
                    self.assertIn("FOR UPDATE", sql)
                    before_read.wait(timeout=10)
                return execute(sql, params, many, context)

            close_old_connections()
            try:
                with connection.execute_wrapper(synchronize):
                    response = self.patch_event(self.event.pk, fields)
                self.assertFalse(first_read)
                return response.status_code
            finally:
                connection.close()

        with patch("events.views.notifications.notify_event_update"), patch.object(
            scheduler, "get_client", return_value=fake
        ), ThreadPoolExecutor(max_workers=2) as pool:
            statuses = list(pool.map(edit, [
                {"name": "Updated name"},
                {"datetime_start": new_start.isoformat(), "datetime_end": new_end.isoformat()},
            ]))

        self.assertEqual(statuses, [200, 200])
        self.event.refresh_from_db()
        self.assertEqual(self.event.name, "Updated name")
        self.assertEqual(self.event.datetime_start, new_start)
        self.assertEqual(self.event.datetime_end, new_end)
        self.assertEqual(self.event.status, Event.Status.PRO)
        for phase, moment in (("start", new_start), ("end", new_end)):
            self.assertAlmostEqual(
                fake.ttl(f"evt:{phase}:{self.event.pk}"), scheduler._ttl_until(moment), delta=1
            )


class FakeRedis:
    """Doble en memoria del subconjunto de Redis que usa el scheduler."""

    def __init__(self):
        self.store = {}  # key -> {"value": str, "ttl": int}
        self._lock = Lock()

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

    def pipeline(self, transaction=True):
        return FakePipeline(self)

    def ping(self):
        return True


class FakePipeline(AbstractContextManager):
    def __init__(self, client):
        self.client = client
        self.operations = []

    def __enter__(self):
        self.client._lock.acquire()
        return self

    def delete(self, *keys):
        self.operations.append(("delete", keys))
        return self

    def set(self, key, value, ex=None):
        self.operations.append(("set", key, value, ex))
        return self

    def execute(self):
        for operation in self.operations:
            if operation[0] == "delete":
                self.client.delete(*operation[1])
            else:
                _, key, value, ttl = operation
                self.client.set(key, value, ex=ttl)
        return []

    def __exit__(self, *_exc):
        self.client._lock.release()
        return False


def _event(published=True, status=Event.Status.PRO, starts_in=3600, ends_in=7200):
    now = timezone.now()
    return Event.objects.create(
        name="Charla",
        description="d",
        published=published,
        place="Aula",
        latitude="4.0000000",
        longitude="-74.0000000",
        datetime_start=now + timedelta(seconds=starts_in),
        datetime_end=now + timedelta(seconds=ends_in),
        organizer_id="org1",
        status=status,
    )


class SchedulerKeyExampleTests(TestCase):
    def setUp(self):
        self.fake = FakeRedis()

    def test_keys_distinguish_event_and_start_end(self):
        event = _event()
        scheduler.reschedule_event(event, client=self.fake)
        self.assertTrue(self.fake.exists(f"evt:start:{event.id}"))
        self.assertTrue(self.fake.exists(f"evt:end:{event.id}"))

    def test_unpublished_event_has_no_keys(self):
        event = _event(published=False)
        scheduler.reschedule_event(event, client=self.fake)
        self.assertFalse(self.fake.exists(f"evt:start:{event.id}"))
        self.assertFalse(self.fake.exists(f"evt:end:{event.id}"))

    def test_cancelled_event_keys_removed_on_reschedule(self):
        event = _event()
        scheduler.reschedule_event(event, client=self.fake)
        event.status = Event.Status.CAN
        scheduler.reschedule_event(event, client=self.fake)
        self.assertFalse(self.fake.exists(f"evt:start:{event.id}"))
        self.assertFalse(self.fake.exists(f"evt:end:{event.id}"))

    def test_reschedule_rewrites_on_date_change(self):
        event = _event(starts_in=3600, ends_in=7200)
        scheduler.reschedule_event(event, client=self.fake)
        old_ttl = self.fake.ttl(f"evt:start:{event.id}")
        event.datetime_start = timezone.now() + timedelta(seconds=120)
        scheduler.reschedule_event(event, client=self.fake)
        new_ttl = self.fake.ttl(f"evt:start:{event.id}")
        self.assertLess(new_ttl, old_ttl)

    def test_clear_event_removes_both_keys(self):
        event = _event()
        scheduler.reschedule_event(event, client=self.fake)
        scheduler.clear_event(event.id, client=self.fake)
        self.assertFalse(self.fake.exists(f"evt:start:{event.id}"))
        self.assertFalse(self.fake.exists(f"evt:end:{event.id}"))

    def test_redis_failure_does_not_raise(self):
        event = _event()
        failure = RedisConnectionError("redis connection lost")
        with patch.object(FakePipeline, "execute", side_effect=failure) as execute, self.assertLogs(
            scheduler.logger, level="ERROR"
        ) as logs:
            self.assertFalse(scheduler.refresh_event(event.pk, client=self.fake))
            scheduler.reschedule_event(event, client=self.fake)
            scheduler.clear_event(event.pk, client=self.fake)
        self.assertEqual(execute.call_count, 3)
        self.assertEqual([record.exc_info[1] for record in logs.records], [failure] * 3)


class ConcurrentScheduleRefreshTests(TransactionTestCase):
    reset_sequences = True

    def test_concurrent_committed_edits_leave_keys_matching_latest_database_state(self):
        event = _event(starts_in=3600, ends_in=7200)
        fake = FakeRedis()
        workers = 2
        after_commit = Barrier(workers)
        starts = [timezone.now() + timedelta(seconds=120), timezone.now() + timedelta(seconds=240)]

        def concurrent_edit(index):
            close_old_connections()
            try:
                with transaction.atomic():
                    row = Event.objects.get(pk=event.pk)
                    row.datetime_start = starts[index]
                    row.datetime_end = starts[index] + timedelta(hours=1)
                    row.save(update_fields=["datetime_start", "datetime_end"])
                    transaction.on_commit(
                        lambda: (after_commit.wait(timeout=15), scheduler.refresh_event(event.pk, client=fake))
                    )
            finally:
                close_old_connections()

        with ThreadPoolExecutor(max_workers=workers) as pool:
            list(pool.map(concurrent_edit, range(workers)))

        current = Event.objects.get(pk=event.pk)
        expected_start = scheduler._ttl_until(current.datetime_start)
        expected_end = scheduler._ttl_until(current.datetime_end)
        self.assertAlmostEqual(fake.ttl(f"evt:start:{event.pk}"), expected_start, delta=1)
        self.assertAlmostEqual(fake.ttl(f"evt:end:{event.pk}"), expected_end, delta=1)


class SchedulerTtlPropertyTests(TestCase):
    """Property 4 (Events): TTL entero >= 1 para futuro; sin clave si ya pasó."""

    def test_future_moments_yield_ttl_at_least_one(self):
        samples = [1, 5, 60, 600, 3600, 86400] + [random.randint(1, 100000) for _ in range(40)]
        for secs in samples:
            with self.subTest(secs=secs):
                fake = FakeRedis()
                event = _event(starts_in=secs, ends_in=secs + 3600)
                scheduler.reschedule_event(event, client=fake)
                ttl_s = fake.ttl(f"evt:start:{event.id}")
                self.assertIsInstance(ttl_s, int)
                self.assertGreaterEqual(ttl_s, 1)
                self.assertLessEqual(ttl_s, secs + 1)

    def test_past_start_writes_no_start_key_but_future_end_key(self):
        # Inicio ya pasado, fin futuro: solo debe existir la clave de fin.
        for secs in [-1, -60, -3600] + [-random.randint(1, 10000) for _ in range(20)]:
            with self.subTest(secs=secs):
                fake = FakeRedis()
                event = _event(starts_in=secs, ends_in=3600)
                scheduler.reschedule_event(event, client=fake)
                self.assertFalse(fake.exists(f"evt:start:{event.id}"))
                self.assertTrue(fake.exists(f"evt:end:{event.id}"))

    def test_both_moments_past_writes_no_keys(self):
        fake = FakeRedis()
        event = _event(starts_in=-7200, ends_in=-3600)
        scheduler.reschedule_event(event, client=fake)
        self.assertFalse(fake.exists(f"evt:start:{event.id}"))
        self.assertFalse(fake.exists(f"evt:end:{event.id}"))


# --- Tarea 7.2: Property 2 (idempotencia) y Property 3 (monotonía/orden) ---

from unittest.mock import patch  # noqa: E402

from . import services  # noqa: E402


def _due_event(status=Event.Status.PRO, published=True, started_ago=3600, ends_in=3600):
    """Evento cuyo inicio ya pasó y cuyo fin puede estar en el futuro o pasado."""
    now = timezone.now()
    return Event.objects.create(
        name="Charla",
        description="d",
        published=published,
        place="Aula",
        latitude="4.0000000",
        longitude="-74.0000000",
        datetime_start=now - timedelta(seconds=started_ago),
        datetime_end=now + timedelta(seconds=ends_in),
        organizer_id="org1",
        status=status,
    )


class AdvanceEventPropertyTests(TestCase):

    def test_repeated_start_is_idempotent(self):
        # Property 2: N aplicaciones de "start" => mismo estado final y una notificación.
        for n in [1, 2, 3, 5] + [random.randint(1, 6) for _ in range(8)]:
            with self.subTest(n=n):
                event = _due_event(ends_in=3600)  # inicio pasado, fin futuro
                with patch.object(services.notifications, "notify_event_update") as notify:
                    with self.captureOnCommitCallbacks(execute=True):
                        results = [services.advance_event(event.id, "start") for _ in range(n)]
                event.refresh_from_db()
                self.assertEqual(sum(results), 1)
                self.assertEqual(event.status, Event.Status.ECU)
                self.assertEqual(notify.call_count, 1)

    def test_repeated_end_is_idempotent(self):
        for n in [1, 2, 4] + [random.randint(1, 6) for _ in range(8)]:
            with self.subTest(n=n):
                event = _due_event(ends_in=-10)  # inicio y fin pasados
                with patch.object(services.notifications, "notify_event_update") as notify:
                    with self.captureOnCommitCallbacks(execute=True):
                        results = [services.advance_event(event.id, "end") for _ in range(n)]
                event.refresh_from_db()
                self.assertEqual(sum(results), 1)
                self.assertEqual(event.status, Event.Status.FIN)
                self.assertEqual(notify.call_count, 1)

    def test_unpublished_cancelled_finished_do_not_change(self):
        # Property 2: estados que no deben avanzar.
        cases = [
            _due_event(published=False),
            _due_event(status=Event.Status.CAN),
            _due_event(status=Event.Status.FIN),
        ]
        for event in cases:
            with self.subTest(status=event.status, published=event.published):
                before = event.status
                with patch.object(services.notifications, "notify_event_update") as notify:
                    with self.captureOnCommitCallbacks(execute=True):
                        changed_s = services.advance_event(event.id, "start")
                        changed_e = services.advance_event(event.id, "end")
                event.refresh_from_db()
                self.assertFalse(changed_s)
                self.assertFalse(changed_e)
                self.assertEqual(event.status, before)
                self.assertEqual(notify.call_count, 0)

    def test_order_independent_reaches_fin_and_never_regresses(self):
        # Property 3: cualquier orden de start/end lleva a FIN sin retroceder.
        orders = [["start", "end"], ["end", "start"], ["end"], ["start", "end", "start"]]
        for order in orders:
            with self.subTest(order=order):
                event = _due_event(ends_in=-10)  # ambos momentos ya pasaron
                with patch.object(services.notifications, "notify_event_update"):
                    seen = []
                    for which in order:
                        services.advance_event(event.id, which)
                        event.refresh_from_db()
                        seen.append(event.status)
                # Estado final siempre FIN.
                self.assertEqual(event.status, Event.Status.FIN)
                # Nunca retrocede: el orden PRO < ECU < FIN se respeta en la secuencia.
                rank = {Event.Status.PRO: 0, Event.Status.ECU: 1, Event.Status.FIN: 2}
                ranks = [rank[s] for s in seen]
                self.assertEqual(ranks, sorted(ranks))

    def test_advance_event_rejects_invalid_which(self):
        event = _due_event()
        with self.assertRaises(ValueError):
            services.advance_event(event.id, "middle")

    def test_advance_event_states_sweep_still_works(self):
        e_start = _due_event(ends_in=3600)   # debe pasar a ECU
        e_end = _due_event(ends_in=-10)      # debe pasar a FIN
        with patch.object(services.notifications, "notify_event_update"):
            result = services.advance_event_states()
        e_start.refresh_from_db(); e_end.refresh_from_db()
        self.assertEqual(e_start.status, Event.Status.ECU)
        self.assertEqual(e_end.status, Event.Status.FIN)
        self.assertEqual(result["started"], 1)
        self.assertEqual(result["finished"], 1)


# --- Tarea 8.4: dispatch del listener y reconciliación de arranque ---

from . import listener  # noqa: E402


class DispatchTests(TestCase):
    """El nombre de la clave caducada invoca advance_event con id y fase correctos."""

    def test_start_key_routes_to_advance_start(self):
        calls = []
        listener.dispatch("evt:start:9", advance=lambda eid, which: calls.append((eid, which)))
        self.assertEqual(calls, [("9", "start")])

    def test_end_key_routes_to_advance_end(self):
        calls = []
        listener.dispatch("evt:end:9", advance=lambda eid, which: calls.append((eid, which)))
        self.assertEqual(calls, [("9", "end")])

    def test_unknown_key_prefix_is_ignored(self):
        calls = []
        listener.dispatch("inv:reserve:1", advance=lambda eid, which: calls.append((eid, which)))
        self.assertEqual(calls, [])


class ReconcileTests(TransactionTestCase):
    """La reconciliación avanza lo debido y reprograma lo publicado futuro."""

    def test_reconcile_advances_due_and_reschedules_future(self):
        now = timezone.now()
        # Fin ya pasado -> debe finalizar.
        due = Event.objects.create(
            name="Due", description="d", published=True, place="A",
            latitude="4.0000000", longitude="-74.0000000",
            datetime_start=now - timedelta(hours=2),
            datetime_end=now - timedelta(hours=1),
            organizer_id="o", status=Event.Status.PRO,
        )
        # Totalmente futuro -> debe reprogramarse, sin cambiar de estado.
        future = Event.objects.create(
            name="Future", description="d", published=True, place="A",
            latitude="4.0000000", longitude="-74.0000000",
            datetime_start=now + timedelta(hours=1),
            datetime_end=now + timedelta(hours=2),
            organizer_id="o", status=Event.Status.PRO,
        )
        fake = FakeRedis()
        from unittest.mock import patch
        with patch.object(listener, "get_client", return_value=fake):
            with patch.object(listener.services.notifications, "notify_event_update"):
                listener.reconcile()
        due.refresh_from_db(); future.refresh_from_db()
        self.assertEqual(due.status, Event.Status.FIN)
        self.assertEqual(future.status, Event.Status.PRO)
        # El futuro tiene ambas claves reprogramadas; el finalizado no.
        self.assertTrue(fake.exists(f"evt:start:{future.id}"))
        self.assertTrue(fake.exists(f"evt:end:{future.id}"))
        self.assertFalse(fake.exists(f"evt:start:{due.id}"))
        self.assertFalse(fake.exists(f"evt:end:{due.id}"))

    def test_redis_outage_advances_due_events_and_skips_key_refresh(self):
        due = _due_event(started_ago=60, ends_in=3600)

        class UnavailableRedis:
            ping_calls = 0

            def ping(self):
                self.ping_calls += 1
                raise RedisConnectionError("redis down")

        redis = UnavailableRedis()
        with patch.object(listener, "get_client", return_value=redis), patch.object(
            listener.services.notifications, "notify_event_update"
        ), patch.object(listener.scheduler, "refresh_event") as refresh, self.assertLogs(listener.logger, level="ERROR"):
            result = listener.reconcile()

        due.refresh_from_db()
        self.assertEqual(due.status, Event.Status.ECU)
        self.assertEqual(result, {"started": 1, "finished": 0})
        self.assertEqual(redis.ping_calls, 1)
        refresh.assert_not_called()

    def test_outage_after_ping_stops_batch_and_next_cycle_recovers(self):
        events = [_event() for _ in range(5)]
        fake = FakeRedis()
        with patch.object(listener, "get_client", return_value=fake):
            with patch.object(
                FakePipeline, "execute", side_effect=RedisConnectionError("redis down")
            ) as execute, self.assertLogs(scheduler.logger, level="ERROR"):
                listener.reconcile()
            execute.assert_called_once()
            self.assertFalse(fake.store)
            listener.reconcile()

        for event in events:
            self.assertTrue(fake.exists(f"evt:start:{event.pk}"))
            self.assertTrue(fake.exists(f"evt:end:{event.pk}"))
