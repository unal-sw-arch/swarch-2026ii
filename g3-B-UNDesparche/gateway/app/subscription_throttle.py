"""Límite global de suscripciones para el único proceso del Gateway."""

import asyncio
import logging
import math
import re
import time
from collections import deque

from fastapi import Request
from fastapi.responses import JSONResponse
from starlette.middleware.base import BaseHTTPMiddleware

# Uvicorn configura este logger en INFO dentro del contenedor.
logger = logging.getLogger("uvicorn.error")
SUBSCRIBE_PATH = re.compile(r"^/events/[^/]+/subscribe/$")


class SubscriptionThrottleMiddleware(BaseHTTPMiddleware):
    def __init__(self, app, max_requests: int = 15):
        super().__init__(app)
        if max_requests <= 0:
            raise ValueError("SUBSCRIPTION_RATE_LIMIT debe ser mayor que cero")
        self.max_requests = max_requests
        self._admitted_at: deque[float] = deque()
        self._lock = asyncio.Lock()
        self._admitted = 0
        self._rejected = 0
        self._log_window_start = time.monotonic()

    async def dispatch(self, request: Request, call_next):
        if request.method != "POST" or not SUBSCRIBE_PATH.fullmatch(request.url.path):
            return await call_next(request)

        async with self._lock:
            now = time.monotonic()
            while self._admitted_at and now - self._admitted_at[0] >= 1.0:
                self._admitted_at.popleft()

            admitted = len(self._admitted_at) < self.max_requests
            if admitted:
                self._admitted_at.append(now)
                self._admitted += 1
                retry_after = 0
            else:
                self._rejected += 1
                retry_after = max(1, math.ceil(1.0 - (now - self._admitted_at[0])))

            if now - self._log_window_start >= 1.0:
                logger.info(
                    "subscription_throttle admitted=%d rejected=%d interval_seconds=%.3f",
                    self._admitted,
                    self._rejected,
                    now - self._log_window_start,
                )
                self._admitted = 0
                self._rejected = 0
                self._log_window_start = now

        if not admitted:
            return JSONResponse(
                status_code=429,
                headers={"Retry-After": str(retry_after)},
                content={
                    "detail": "Hay muchas solicitudes de suscripción. Inténtalo de nuevo en unos segundos.",
                    "retry_after_seconds": retry_after,
                },
            )
        return await call_next(request)
