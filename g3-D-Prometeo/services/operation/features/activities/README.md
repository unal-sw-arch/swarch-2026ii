# Feature actividades administrativas

- `domain`: fila `Activity`, serialización `{id,authorId,author,type,
  modification,hallId,createdAt}` y validación de `limit` 1..100.
- persistencia: `Repository::record_activity(...)` inserta una fila;
  `Repository::activities(limit)` lee las últimas por `created_at DESC, id DESC`.
  No hay lectura de identidad ni FK: el nombre del autor se copia desde los
  claims del JWT en el momento de la mutación.

## Registro

El controlador HTTP registra una actividad **después** de confirmar cada
mutación efectiva, con textos en español y los tipos `Pedidos`, `Salones`,
`Empleados` y `Layout`. Un no-op idempotente, un conflicto o una petición
rechazada no dejan actividad. Las lecturas no registran nada.

## Límite best-effort

El log es de mejor esfuerzo: la mutación ya está confirmada cuando se inserta la
actividad. Si esa inserción falla (por ejemplo, base no disponible), la
excepción se captura, se registra un mensaje genérico sin secretos y la
respuesta HTTPS conserva el resultado de la mutación. No hay reintento ni
transacción compartida entre mutación y actividad. Los `PATCH` de geometría de
mesa/pared no generan actividad en este incremento.

## Lectura

`GET /api/v1/operation/activities?limit=100` es exclusiva de administrador;
`limit` es 1..100 y por defecto 100. `createdAt` es RFC3339 UTC con precisión de
segundos. El nombre del autor sale de `fullName` (fallback `username`, fallback
`Usuario #<id>`).
