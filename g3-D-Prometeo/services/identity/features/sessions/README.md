# Sessions

Persistencia de sesiones autorizadas de identidad, ampliación de
[0002](../../../../docs/arquitectura/decisiones/0002_login_local_y_dispositivos.md)
y [0004](../../../../docs/arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md).

## Alcance

- Cada login registra una fila en `public.sessions` con `sid`, usuario, cliente,
  `jkt`, `issued_at`, `expires_at` y `revoked_at` opcional.
- El pase JWT incluye `sid`; `/api/v1/auth/session` y `/api/v1/auth/logout`
  exigen que esa fila exista, esté vigente, no revocada y coincida en usuario,
  cliente y `jkt`.
- Logout revoca únicamente el `sid` presentado, de forma atómica e idempotente.
  Otras sesiones del mismo usuario siguen válidas.
- No implementa AMQP, WSS ni propagación de logout a otros servicios.

## Puntos de entrada

- `session_repository.h`: puerto `SessionRepository` y `StoredSession`.
- `session_service.h`: identificador CSPRNG, regla pura `session_is_active`,
  alta, comprobación de actividad y revocación.
- `postgres_session_repository.*`: libpq parametrizado, una conexión por
  operación y conflicto de `sid` reportado sin duplicar.
- `database/postgres/migrations/identity/0003_sessions.sql`: tabla e índices.

`sid` son 32 bytes de `RAND_bytes` en base64url sin padding (43 caracteres).
Un choque de clave se reintenta un número acotado y termina en error; nunca se
devuelve un pase con una fila distinta.
