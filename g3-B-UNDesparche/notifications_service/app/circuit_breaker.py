"""Circuit breaker para la dependencia externa Brevo.

Estados:
  CLOSED    las llamadas pasan. Cada fallo transitorio suma; un éxito reinicia el conteo.
  OPEN      las llamadas se rechazan sin salir a la red durante `cooldown_s` segundos.
  HALF_OPEN pasa una sola llamada de prueba. Éxito: CLOSED. Fallo: OPEN otra vez.

Cada llamada admitida recibe un ticket con la generación del breaker en ese momento.
Los resultados de llamadas admitidas antes de un cambio de estado se ignoran, para que
una respuesta tardía de la época CLOSED no abra ni cierre el breaker en HALF_OPEN.

Si la prueba de HALF_OPEN no reporta resultado en `cooldown_s`, se admite otra prueba.

El breaker es local a cada proceso: la instancia activa y la de espera tienen cada una el suyo.
"""
import logging
import time
from collections.abc import Callable

logger = logging.getLogger(__name__)

CLOSED = "closed"
OPEN = "open"
HALF_OPEN = "half_open"


class CircuitBreaker:
    def __init__(
        self,
        threshold: int,
        cooldown_s: float,
        name: str = "breaker",
        clock: Callable[[], float] = time.monotonic,
    ):
        if threshold < 1:
            raise ValueError("threshold debe ser >= 1")
        if cooldown_s <= 0:
            raise ValueError("cooldown_s debe ser > 0")
        self.name = name
        self._threshold = threshold
        self._cooldown_s = cooldown_s
        self._clock = clock
        self._state = CLOSED
        self._failures = 0
        self._opened_at = 0.0
        self._generation = 0
        self._probe_in_flight = False
        self._probe_started_at = 0.0

    @property
    def state(self) -> str:
        return self._state

    def allow_request(self) -> int | None:
        """Devuelve un ticket si la llamada puede hacerse; None si debe diferirse."""
        now = self._clock()
        if self._state == OPEN:
            if now - self._opened_at < self._cooldown_s:
                return None
            self._transition(HALF_OPEN)
        if self._state == HALF_OPEN:
            if self._probe_in_flight and now - self._probe_started_at < self._cooldown_s:
                return None
            self._probe_in_flight = True
            self._probe_started_at = now
        return self._generation

    def record_success(self, ticket: int) -> None:
        if ticket != self._generation:
            return
        if self._state == HALF_OPEN:
            self._transition(CLOSED)
        elif self._state == CLOSED:
            self._failures = 0

    def record_failure(self, ticket: int) -> None:
        if ticket != self._generation:
            return
        if self._state == HALF_OPEN:
            self._open()
        elif self._state == CLOSED:
            self._failures += 1
            if self._failures >= self._threshold:
                self._open()

    def abandon(self, ticket: int) -> None:
        """Libera una prueba cancelada sin tratarla como fallo del proveedor."""
        if ticket != self._generation or self._state != HALF_OPEN:
            return
        self._probe_in_flight = False
        self._probe_started_at = 0.0

    def _open(self) -> None:
        self._opened_at = self._clock()
        self._transition(OPEN)

    def _transition(self, new_state: str) -> None:
        old = self._state
        self._state = new_state
        self._generation += 1
        self._failures = 0
        self._probe_in_flight = False
        if old != new_state:
            logger.warning("Circuit breaker %s: %s -> %s", self.name, old, new_state)
