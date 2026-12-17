"""Internal process and dependency health endpoints for Events."""

import os
import socket

from django.db import connection, transaction
from django.http import JsonResponse
from django.views.decorators.http import require_GET

INSTANCE_NAME = os.getenv("EVENTS_INSTANCE_NAME") or socket.gethostname()
DB_STATEMENT_TIMEOUT_MS = int(os.getenv("HEALTHCHECK_DB_TIMEOUT_MS", "1000"))


@require_GET
def health_live(_request):
    """Report that Django can serve HTTP without depending on other services."""
    return JsonResponse({"status": "live", "instance": INSTANCE_NAME})


@require_GET
def health_ready(_request):
    """Report readiness only while a bounded PostgreSQL probe succeeds."""
    try:
        with transaction.atomic():
            with connection.cursor() as cursor:
                cursor.execute(
                    "SELECT set_config('statement_timeout', %s, true)",
                    [f"{DB_STATEMENT_TIMEOUT_MS}ms"],
                )
                cursor.execute("SELECT 1")
                cursor.fetchone()
    except Exception:
        return JsonResponse(
            {"status": "not_ready", "instance": INSTANCE_NAME}, status=503
        )

    return JsonResponse({"status": "ready", "instance": INSTANCE_NAME})
