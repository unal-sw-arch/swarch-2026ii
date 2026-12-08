import asyncio
import math
import time
from app.config import settings


class OrderThrottler:
    def __init__(self, user_cooldown: float, rate_per_sec: float, burst: int):
        self.user_cooldown = user_cooldown
        self.rate_per_sec = rate_per_sec
        self.burst = float(burst)

        self._lock = asyncio.Lock()
        self._user_last_req: dict[str, float] = {}
        self._tokens = float(burst)
        self._last_refill = time.monotonic()

    async def check(self, user_id: str) -> tuple[bool, int, str, str]:
        """Devuelve (permitido, retry_after_seg, mensaje, reason)."""
        now = time.monotonic()
        async with self._lock:
            # 1. Anti-doble clic / múltiples envíos seguidos del mismo estudiante
            last = self._user_last_req.get(user_id)
            if last is not None:
                elapsed = now - last
                if elapsed < self.user_cooldown:
                    wait = max(1, math.ceil(self.user_cooldown - elapsed))
                    return (
                        False,
                        wait,
                        f"Ya enviaste un pedido hace un momento. Intenta de nuevo en {wait} segundos.",
                        "user_cooldown",
                    )

            # 2. Control de capacidad global
            delta = now - self._last_refill
            self._tokens = min(self.burst, self._tokens + delta * self.rate_per_sec)
            self._last_refill = now

            if self._tokens < 1.0:
                wait = max(1, math.ceil((1.0 - self._tokens) / self.rate_per_sec))
                return (
                    False,
                    wait,
                    "Hay muchos pedidos en este momento. Intenta de nuevo en unos segundos.",
                    "global_capacity",
                )

            # Solo si entra dentro de la capacidad se consume token y se marca al usuario
            self._tokens -= 1.0
            self._user_last_req[user_id] = now

            if len(self._user_last_req) > 2000:
                cutoff = now - self.user_cooldown
                self._user_last_req = {
                    uid: ts for uid, ts in self._user_last_req.items() if ts > cutoff
                }

            return True, 0, "", "ok"


order_throttler = OrderThrottler(
    user_cooldown=settings.ORDER_USER_COOLDOWN_SEC,
    rate_per_sec=settings.ORDER_GLOBAL_RATE_PER_SEC,
    burst=settings.ORDER_GLOBAL_BURST,
)