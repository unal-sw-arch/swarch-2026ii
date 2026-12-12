"""Programa en Redis la expiración de las reservas (clave con TTL).

Cada reserva activa escribe una clave `inv:reserve:{id}` con un TTL igual a los
segundos que faltan para su `datetime_expiration`. Cuando la clave caduca, Redis
emite un evento `expired` que el listener convierte en una liberación de reserva.

Estas funciones NUNCA lanzan excepciones hacia la vista: si Redis está caído, se
registra el error y se continúa, de modo que la respuesta HTTP no se ve afectada.
El cliente se recibe por parámetro (con el cliente real por defecto) para poder
inyectar un doble en memoria en las pruebas, sin librerías de mock.
"""

import logging
import math

from django.utils import timezone

from core.redis_client import get_client

logger = logging.getLogger(__name__)


def _reserve_key(reserve_id) -> str:
    return f"inv:reserve:{reserve_id}"


def schedule_reserve_expiry(reserve, client=None) -> None:
    """Escribe la clave de expiración de una reserva con TTL hasta su vencimiento.

    No escribe nada si la reserva no tiene `datetime_expiration` o si ese momento
    ya pasó: ese caso lo cubre la reconciliación de arranque, no una clave con TTL
    inválido (Redis no admite `EX` <= 0).
    """
    expiration = getattr(reserve, "datetime_expiration", None)
    if expiration is None:
        return

    ttl = math.ceil((expiration - timezone.now()).total_seconds())
    if ttl < 1:
        return

    client = client or get_client()
    try:
        client.set(_reserve_key(reserve.id), "1", ex=ttl)
    except Exception:
        logger.exception(
            "No se pudo programar la expiración de la reserva id=%s", reserve.id
        )


def cancel_reserve_expiry(reserve_id, client=None) -> None:
    """Borra la clave de expiración de una reserva confirmada o cancelada a tiempo."""
    client = client or get_client()
    try:
        client.delete(_reserve_key(reserve_id))
    except Exception:
        logger.exception(
            "No se pudo cancelar la expiración de la reserva id=%s", reserve_id
        )