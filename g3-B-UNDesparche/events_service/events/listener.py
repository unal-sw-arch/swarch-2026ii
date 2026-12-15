"""Escucha en Redis la expiración de las claves de evento y avanza su estado.

Reemplaza al antiguo hilo por reloj (`background.py`): el disparador ya no es un
`time.sleep`, sino el evento `expired` que Redis emite cuando caduca una clave
`evt:start:{id}` o `evt:end:{id}`. En cada conexión a Redis se ejecuta una
reconciliación que avanza lo que ya era debido y reprograma lo que aún es futuro.
Si Redis deja de responder, el hilo reintenta la conexión cada pocos segundos.
"""

import logging
import threading
import time

from django.db import connection

from core.redis_client import get_client

from . import scheduler, services
from .models import Event

logger = logging.getLogger(__name__)

# Canal de expiración de la base de datos lógica 0 (Events). El número debe
# coincidir con el de REDIS_URL (redis://redis:6379/0).
EXPIRED_CHANNEL = "__keyevent@0__:expired"
_START_PREFIX = "evt:start:"
_END_PREFIX = "evt:end:"

# Espera entre intentos de conexión cuando Redis no responde.
RECONNECT_DELAY_SECONDS = 5

_lock = threading.Lock()
_thread: threading.Thread | None = None


def dispatch(key: str, advance=services.advance_event) -> None:
    """Traduce una clave caducada en la transición de estado de su evento."""
    if key.startswith(_START_PREFIX):
        advance(key[len(_START_PREFIX):], "start")
    elif key.startswith(_END_PREFIX):
        advance(key[len(_END_PREFIX):], "end")


def reconcile() -> dict[str, int] | None:
    """Advance due states even when Redis is unavailable, then refresh future keys."""
    result = None
    try:
        result = services.advance_event_states()
        if result["started"] or result["finished"]:
            logger.info(
                "Reconciliación: eventos iniciados %d, finalizados %d",
                result["started"],
                result["finished"],
            )

        client = get_client()
        # Fail fast once per cycle. Do not wait on a Redis socket timeout for every
        # active event when Redis is already unavailable.
        client.ping()
        pending = Event.objects.filter(published=True).exclude(
            status__in=[Event.Status.CAN, Event.Status.FIN]
        ).values_list("pk", flat=True)
        for event_id in pending:
            # Redis can also fail after PING or partway through the batch.
            if not scheduler.refresh_event(event_id, client=client):
                break
        return result
    except Exception:
        logger.exception("Falló la reconciliación de eventos")
        return result
    finally:
        connection.close()


def start() -> None:
    """Arranca el hilo escucha (que reconcilia y luego consume). Idempotente: no hace nada si ya hay uno vivo."""
    global _thread
    with _lock:
        if _thread is not None and _thread.is_alive():
            return
        _thread = threading.Thread(target=_run, name="event-state-listener", daemon=True)
        _thread.start()
        logger.info("Listener de estados de eventos iniciado (%s)", EXPIRED_CHANNEL)


def _run() -> None:
    """Mantiene la suscripción activa y se reconecta si Redis deja de responder."""
    while True:
        try:
            get_client().ping()
        except Exception:
            logger.warning(
                "Redis no está disponible; nuevo intento en %d s", RECONNECT_DELAY_SECONDS
            )
            time.sleep(RECONNECT_DELAY_SECONDS)
            continue

        try:
            _listen()
        except Exception:
            logger.exception("Se perdió la suscripción a %s; reconectando", EXPIRED_CHANNEL)
        time.sleep(RECONNECT_DELAY_SECONDS)


def _listen() -> None:
    """Se suscribe, reconcilia y consume los avisos hasta que se pierde la conexión.

    La suscripción va antes de la reconciliación para que no se pierdan las claves
    que expiren mientras esta corre. La reconciliación se repite en cada conexión
    porque, mientras no hubo conexión, pudieron expirar claves sin que llegara el
    aviso o quedar eventos sin sus claves. Corre dentro del hilo y no en
    apps.ready() para no consultar la base de datos durante la inicialización.
    """
    pubsub = get_client().pubsub()
    try:
        pubsub.subscribe(EXPIRED_CHANNEL)
        reconcile()
        for message in pubsub.listen():
            if message.get("type") != "message":
                continue  # mensajes de control de la suscripción
            try:
                dispatch(message["data"])
            except Exception:
                # Un fallo puntual no debe matar el hilo: se registra y se sigue.
                logger.exception("Falló el procesamiento de una clave expirada")
            finally:
                connection.close()
    finally:
        pubsub.close()
