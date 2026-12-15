"""Cliente Redis compartido para el asincronismo basado en TTL + keyspace notifications.

Es la única frontera real hacia Redis. La dirección (incluida la base de datos
lógica) viene de `settings.REDIS_URL`, p. ej. `redis://redis:6379/0`.

`scheduler.py` y el `dispatch` del listener reciben el cliente por parámetro con
`get_client()` como valor por defecto; en las pruebas se les pasa un doble en
memoria, de modo que no se necesita ni `fakeredis` ni ninguna librería de mock.
"""

import redis
from django.conf import settings

# Singleton por proceso: la conexión es perezosa y se reutiliza entre llamadas.
_client: redis.Redis | None = None


def get_client() -> redis.Redis:
    """Devuelve el cliente Redis del proceso, creándolo la primera vez.

    `decode_responses=True` hace que las claves y los mensajes del canal de
    expiración lleguen como `str` y no como `bytes`, que es lo que espera el
    `dispatch` del listener al parsear el nombre de la clave caducada.
    """
    global _client
    if _client is None:
        _client = redis.Redis.from_url(
            settings.REDIS_URL,
            decode_responses=True,
            socket_connect_timeout=3,
            socket_timeout=3,
            health_check_interval=30,
        )
    return _client


def reset_client() -> None:
    """Descarta el cliente cacheado. Pensado para pruebas y reconexiones."""
    global _client
    if _client is not None:
        try:
            _client.close()
        except Exception:
            pass
    _client = None