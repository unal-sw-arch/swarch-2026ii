"""Programa en Redis los cambios de estado de los eventos (claves con TTL).

Cada evento publicado y vigente escribe hasta dos claves:
  * `evt:start:{id}` con TTL hasta `datetime_start` (disparará PRO -> ECU).
  * `evt:end:{id}`   con TTL hasta `datetime_end`   (disparará -> FIN).
Cuando una clave caduca, Redis emite un evento `expired` que el listener
convierte en la transición de estado correspondiente.

`reschedule_event` es idempotente: siempre borra ambas claves y las reescribe
según el estado actual del evento, de modo que sirve para crear, editar, publicar
o cancelar. Estas funciones NUNCA lanzan excepciones hacia la vista: si Redis
está caído, se registra el error y se continúa. El cliente se recibe por
parámetro (con el cliente real por defecto) para inyectar un doble en pruebas.
"""

import logging
import math

from django.utils import timezone
from django.db import transaction

from core.redis_client import get_client

from .models import Event

logger = logging.getLogger(__name__)

# Estados en los que un evento ya no debe avanzar por reloj.
_TERMINAL = {Event.Status.CAN, Event.Status.FIN}


def _start_key(event_id) -> str:
    return f"evt:start:{event_id}"


def _end_key(event_id) -> str:
    return f"evt:end:{event_id}"


def _ttl_until(moment) -> int | None:
    """Segundos (redondeados hacia arriba) hasta `moment`, o None si ya pasó."""
    ttl = math.ceil((moment - timezone.now()).total_seconds())
    return ttl if ttl >= 1 else None


def _replace_keys(event_id, event, client) -> None:
    """Atomically replace an event's expiry keys in shared Redis."""
    with client.pipeline(transaction=True) as pipe:
        pipe.delete(_start_key(event_id), _end_key(event_id))
        if event is not None and event.published and event.status not in _TERMINAL:
            ttl_start = _ttl_until(event.datetime_start)
            ttl_end = _ttl_until(event.datetime_end)
            if ttl_start is not None:
                pipe.set(_start_key(event_id), "1", ex=ttl_start)
            if ttl_end is not None:
                pipe.set(_end_key(event_id), "1", ex=ttl_end)
        pipe.execute()


def refresh_event(event_id, client=None) -> bool:
    """Read the committed database state under a row lock before scheduling.

    Views call this after commit. The lock serializes concurrent modifications
    across both Events replicas until their Redis transaction has completed.
    Return False on failure so the worker can defer the rest of the batch.
    """
    try:
        client = client or get_client()
        with transaction.atomic():
            event = Event.objects.select_for_update().filter(pk=event_id).first()
            _replace_keys(event_id, event, client)
        return True
    except Exception:
        logger.exception("No se pudo actualizar la programación Redis del evento id=%s", event_id)
        return False


def reschedule_event(event, client=None) -> None:
    """Reescribe las claves de inicio y de fin según el estado actual del evento.

    Borra ambas claves primero; solo reescribe las de momentos futuros y únicamente
    si el evento está publicado y no está cancelado ni finalizado. Un momento ya
    pasado no se programa: lo cubre la reconciliación de arranque.
    """
    client = client or get_client()
    try:
        _replace_keys(event.id, event, client)
    except Exception:
        logger.exception("No se pudo reprogramar el evento id=%s", event.id)


def clear_event(event_id, client=None) -> None:
    """Borra las claves de inicio y de fin de un evento (p. ej. al eliminarlo)."""
    client = client or get_client()
    try:
        with client.pipeline(transaction=True) as pipe:
            pipe.delete(_start_key(event_id), _end_key(event_id))
            pipe.execute()
    except Exception:
        logger.exception("No se pudieron borrar las claves del evento id=%s", event_id)
