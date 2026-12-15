"""Pruebas del circuit breaker con reloj simulado. No requieren red ni dependencias externas."""
from app.circuit_breaker import CLOSED, HALF_OPEN, OPEN, CircuitBreaker


class Clock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t


def make(threshold=3, cooldown=10):
    clk = Clock()
    return CircuitBreaker(threshold, cooldown, clock=clk), clk


def test_opens_after_threshold_failures():
    cb, _ = make(3)
    for _ in range(2):
        cb.record_failure(cb.allow_request())
    assert cb.state == CLOSED
    cb.record_failure(cb.allow_request())
    assert cb.state == OPEN
    assert cb.allow_request() is None


def test_success_resets_failure_count():
    cb, _ = make(3)
    cb.record_failure(cb.allow_request())
    cb.record_failure(cb.allow_request())
    cb.record_success(cb.allow_request())
    cb.record_failure(cb.allow_request())
    cb.record_failure(cb.allow_request())
    assert cb.state == CLOSED


def test_open_waits_cooldown_then_single_probe_closes_on_success():
    cb, clk = make(1, 10)
    cb.record_failure(cb.allow_request())
    assert cb.state == OPEN
    clk.t = 9.9
    assert cb.allow_request() is None
    clk.t = 10.0
    probe = cb.allow_request()
    assert probe is not None and cb.state == HALF_OPEN
    assert cb.allow_request() is None  # solo una prueba a la vez
    cb.record_success(probe)
    assert cb.state == CLOSED
    assert cb.allow_request() is not None


def test_failed_probe_reopens_and_waits_again():
    cb, clk = make(1, 10)
    cb.record_failure(cb.allow_request())
    clk.t = 10
    probe = cb.allow_request()
    cb.record_failure(probe)
    assert cb.state == OPEN
    clk.t = 19.9
    assert cb.allow_request() is None
    clk.t = 20
    assert cb.allow_request() is not None


def test_stale_result_from_previous_generation_is_ignored():
    cb, clk = make(1, 10)
    old = cb.allow_request()               # admitida en CLOSED
    cb.record_failure(cb.allow_request())  # abre el breaker
    clk.t = 10
    probe = cb.allow_request()             # HALF_OPEN
    cb.record_failure(old)                 # respuesta tardía de la época anterior
    assert cb.state == HALF_OPEN
    cb.record_success(probe)
    assert cb.state == CLOSED


def test_stuck_probe_expires_after_cooldown():
    cb, clk = make(1, 10)
    cb.record_failure(cb.allow_request())
    clk.t = 10
    cb.allow_request()                     # prueba que nunca reporta resultado
    clk.t = 19
    assert cb.allow_request() is None
    clk.t = 21
    assert cb.allow_request() is not None


def test_abandoning_half_open_probe_releases_slot_without_reopening():
    cb, clk = make(1, 10)
    cb.record_failure(cb.allow_request())
    clk.t = 10
    first_probe = cb.allow_request()
    assert cb.state == HALF_OPEN
    cb.abandon(first_probe)
    assert cb.state == HALF_OPEN
    assert cb.allow_request() is not None


if __name__ == "__main__":
    for _name, _fn in list(globals().items()):
        if _name.startswith("test_") and callable(_fn):
            _fn()
            print("ok", _name)
