"""Lógica de Inventory que se dispara por el paso del tiempo (sin petición HTTP)."""

import logging
from functools import partial

from django.db import transaction
from django.utils import timezone

from . import notifications
from .models import Implement, Reserve

logger = logging.getLogger(__name__)


def release_reserve(reserve_id) -> bool:
    """Libera una reserva vencida por id. Devuelve si efectivamente la liberó.

    Es la unidad que invoca el listener al expirar `inv:reserve:{id}` y también
    la que usa el barrido de reconciliación. Idempotente: si la reserva ya no está
    activa, su plazo aún no vence o su implemento ya no está "Reservado", no hace
    nada y no notifica.
    """
    with transaction.atomic():
        # Se bloquea la fila y se vuelve a validar: entre el disparo y este punto
        # un administrador pudo confirmar o cancelar la reserva.
        try:
            reserve = (
                Reserve.objects.select_for_update()
                .select_related("implement")
                .get(pk=reserve_id)
            )
        except Reserve.DoesNotExist:
            return False

        if (
            not reserve.active
            or reserve.datetime_expiration is None
            or reserve.datetime_expiration >= timezone.now()
        ):
            return False

        reserve.active = False
        reserve.save(update_fields=["active"])

        implement = reserve.implement
        # Solo se libera si sigue "Reservado": otro flujo pudo haberlo cambiado.
        if implement.state == Implement.State.RESERVED:
            implement.state = Implement.State.AVAILABLE
            implement.save(update_fields=["state"])

        # La notificación sale solo si el commit tuvo éxito. Se usa partial y no un
        # lambda para fijar la reserva actual y no la última del bucle.
        transaction.on_commit(partial(notifications.notify_reserve_expired, reserve))
        return True


def release_expired_reserves() -> int:
    """Libera todas las reservas vencidas (RN-02). Devuelve cuántas liberó.

    Barrido usado por la reconciliación de arranque: busca las reservas activas ya
    vencidas y delega cada una en `release_reserve`, que aplica el bloqueo de fila,
    la revalidación y la notificación. Es idempotente por esa misma vía.
    """
    expired_ids = list(
        Reserve.objects.filter(
            active=True, datetime_expiration__lt=timezone.now()
        ).values_list("pk", flat=True)
    )

    return sum(1 for reserve_id in expired_ids if release_reserve(reserve_id))