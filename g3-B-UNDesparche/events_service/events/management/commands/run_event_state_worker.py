"""Run the periodic event state transition task as a single Compose service."""

import logging
import signal
import threading

from django.core.management.base import BaseCommand
from django.db import close_old_connections, connections

from events import listener

logger = logging.getLogger(__name__)
RECONCILIATION_INTERVAL_SECONDS = 30


class Command(BaseCommand):
    help = "Advance published event states every 30 seconds."

    def handle(self, *args, **options):
        stop = threading.Event()

        def request_stop(signum, _frame):
            logger.info("Events state worker received signal %s; shutting down", signum)
            stop.set()

        previous_sigterm = signal.signal(signal.SIGTERM, request_stop)
        previous_sigint = signal.signal(signal.SIGINT, request_stop)
        listener.start()
        self.stdout.write(
            self.style.SUCCESS(
                f"Events state worker started; reconciliation_interval={RECONCILIATION_INTERVAL_SECONDS}s"
            )
        )

        try:
            while not stop.wait(RECONCILIATION_INTERVAL_SECONDS):
                close_old_connections()
                try:
                    result = listener.reconcile()
                    if result and (result["started"] or result["finished"]):
                        logger.info(
                            "Events started=%d finished=%d",
                            result["started"],
                            result["finished"],
                        )
                except Exception:
                    logger.exception("Event state update failed; will retry next cycle")
                finally:
                    connections.close_all()
        finally:
            connections.close_all()
            signal.signal(signal.SIGTERM, previous_sigterm)
            signal.signal(signal.SIGINT, previous_sigint)
            logger.info("Events state worker stopped")
