# Empleados (identidad, administración)

Gestión administrativa de usuarios de identidad. Solo identidad escribe
`public.users` y `public.sessions`; operación no consulta esta feature.

## Alcance

- `GET /api/v1/identity/admin/employees`: lista activos e inactivos por `id`.
- `POST /api/v1/identity/admin/employees`: alta con `fullName`, `username`,
  `password` y `role` (`waiter` o `admin`).
- `PATCH /api/v1/identity/admin/employees/{id}`: cambia `fullName`, `role` y/o
  `password`; el `username` no es mutable.
- `DELETE /api/v1/identity/admin/employees/{id}`: baja **lógica**
  (`active=false`), conserva filas, asignaciones externas e historial y revoca
  todas las sesiones del usuario en la misma transacción.
- Un administrador no puede darse de baja a sí mismo (`409
  SELF_DEACTIVATION`) ni dejar el sistema sin ningún administrador activo
  (`409 LAST_ADMIN`, también al degradar el último rol `admin` a `waiter`).
- Un cambio efectivo de `role` revoca todas las sesiones del usuario en la misma
  transacción, para que un pase con el rol anterior no siga vigente hasta `exp`.

## Contrato HTTP

Autenticación JWT/DPoP idéntica al resto de identidad mediante
`AuthService::authenticate`; después se exige rol `admin` (`403
ADMIN_REQUIRED`). Cabecera `X-Prometeo-Client` como en `/auth/session`.
Respuestas `Cache-Control: no-store`; los errores usan `{"error":"CODIGO"}`.

| Método y ruta | Resultado |
|---|---|
| `GET .../employees` | 200 `{employees:[{id,fullName,username,role,active}]}` |
| `POST .../employees` | 201 `{employee:{...}}`; `409 USERNAME_EXISTS` |
| `PATCH .../employees/{id}` | 200 `{employee:{...}}`; `404 EMPLOYEE_NOT_FOUND` |
| `DELETE .../employees/{id}` | 204; `404 EMPLOYEE_NOT_FOUND`, `409` |

Validación: `fullName` 2..80, `username` normalizado 3..80, `password` 12..4096,
rol cerrado. JSON mal formado o `Content-Type` incorrecto: 400 `INVALID_JSON`;
cuerpo inválido: 422 `VALIDATION_ERROR`.

## Persistencia

`postgres_employee_repository.*` usa libpq TLS y SQL parametrizado. La migración
`database/postgres/migrations/identity/0004_user_active.sql` añade
`users.active BOOLEAN NOT NULL DEFAULT TRUE`. El login (`PostgresRepository::find`)
filtra `active=TRUE`; el listado administrativo incluye ambos estados. La
desactivación actualiza `users.active` y `sessions.revoked_at` en una única
transacción, serializada con un advisory lock para que dos bajas concurrentes no
dejen cero administradores.

## Límites

- `password.*` implementa `hash_password` con el formato scrypt del origen
  (`scrypt$131072$8$1$saltB64$keyB64`, salt 16, key 64).
- La baja y los cambios de rol no publican evento realtime en esta fase. Un WSS
  ya abierto puede sobrevivir hasta su siguiente control de sesión/permiso. Los
  JWT ya emitidos siguen siendo criptográficamente válidos hasta `exp`; otros
  servicios no consultan `users.active` en línea.
- No hay registro público ni cambios en login, session o logout.

## Pruebas

`tests/employees_tests.cpp` cubre validación, hash de ida y vuelta, listado,
alta, actualización, baja lógica, auto-baja, último administrador, login de
inactivo, revocación de sesiones y el contrato HTTP con JWT/DPoP de fixture.
`tests/postgres_tests.cpp` añade, con opt-in y una base aislada migrada, la
proyección PostgreSQL de empleados y sesiones.
