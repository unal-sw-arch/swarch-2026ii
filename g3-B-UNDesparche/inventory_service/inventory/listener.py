"""Escucha en Redis la expiración de las claves de reserva y libera cada reserva.

Reemplaza al antiguo hilo por reloj (`background.py`): el disparador ya no es un
`time.sleep`, sino el evento `expired` que Redis emite cuando caduca una clave
`inv:reserve:{id}`. En cada conexión a Redis se ejecuta una reconciliación que
corrige lo que venció sin aviso y reprograma lo que aún es futuro. Si Redis deja
de responder, el hilo reintenta la conexión cada pocos segundos.
"""

import logging
import threading
import time

from django.db import connection

from core.redis_client import get_client

from . import scheduler, services
from .models import Reserve

logger = logging.getLogger(__name__)

# Canal de expiración de la base de datos lógica 1 (Inventory). El número debe
# coincidir con el de REDIS_URL (redis://redis:6379/1).
EXPIRED_CHANNEL = "__keyevent@1__:expired"
_KEY_PREFIX = "inv:reserve:"

# Espera entre intentos de conexión cuando Redis no responde.
RECONNECT_DELAY_SECONDS = 5

_lock = threading.Lock()
_thread: threading.Thread | None = None


def dispatch(key: str, release=services.release_reserve) -> None:
    """Traduce una clave caducada en la liberación de su reserva."""
    if not key.startswith(_KEY_PREFIX):
        return
    reserve_id = key[len(_KEY_PREFIX):]
    release(reserve_id)


def reconcile() -> None:
    """Corrige lo vencido y reprograma lo futuro al arrancar y al reconectar (R5.1)."""
    try:
        released = services.release_expired_reserves()
        if released:
            logger.info("Reconciliación: reservas vencidas liberadas: %d", released)

        client = get_client()
        for reserve in Reserve.objects.filter(active=True):
            scheduler.schedule_reserve_expiry(reserve, client=client)
    except Exception:
        logger.exception("Falló la reconciliación de reservas")
    finally:
        connection.close()


def start() -> None:
    """Arranca el hilo escucha (que reconcilia y luego consume). Idempotente: no hace nada si ya hay uno vivo."""
    global _thread
    with _lock:
        if _thread is not None and _thread.is_alive():
            return
        _thread = threading.Thread(target=_run, name="reserve-expiry-listener", daemon=True)
        _thread.start()
        logger.info("Listener de expiración de reservas iniciado (%s)", EXPIRED_CHANNEL)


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
    aviso o quedar reservas sin su clave. Corre dentro del hilo y no en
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
                # Cada hilo tiene su propia conexión a la BD; cerrarla evita reutilizar
                # una que el servidor ya haya descartado por inactividad.
                connection.close()
    finally:
        pubsub.close()