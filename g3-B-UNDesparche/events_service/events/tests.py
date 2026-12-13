from concurrent.futures import ThreadPoolExecutor
from threading import Barrier, local
from unittest.mock import patch

from django.db import close_old_connections
from django.test import TransactionTestCase
from django.utils import timezone
from datetime import timedelta
from rest_framework.test import APIClient

from events.models import Event, Subscription
from events.views import _anonymous_subscription_exists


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
