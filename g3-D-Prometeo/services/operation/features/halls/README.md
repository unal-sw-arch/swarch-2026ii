# Feature salones, layout y asignaciones (operación)

- `http_controller`: transporte HTTPS, autorización DPoP, consumo del replay,
  comprobación de rol y de permiso de edición por salón, y cuerpos JSON
  estrictos para las escrituras.
- `domain`: reglas puras de visibilidad por rol, serialización del layout y de
  cada entidad, y validación/parseo de los cuerpos de salón, asignación y
  estructura del layout.
- `repository`: puerto de persistencia de salones, layout y mutaciones. Cada
  método que muta devuelve las versiones y la entidad resultantes tras el
  COMMIT, o marca un no-op efectivo, para que el transporte construya el evento
  sin releer ni publicar antes de confirmar.
- `postgres`: consultas libpq TLS verify-full, flags de oculto/asignado,
  snapshot transaccional de solo lectura y escrituras paramétricas con
  transacción y bloqueo de fila.

Reglas de lectura: el administrador lista todos los salones, incluidos los
ocultos con `hidden=true`; el mesero solo ve asignados y no ocultos. El layout
sigue la misma regla y distingue salón inexistente (404) de existente no
autorizado (403).

Recuperación: `GET /halls/{id}/layout` añade `layoutVersion` y
`permissionsVersion` positivos; hall, autorización, colecciones y versiones se
leen en la misma transacción `REPEATABLE READ READ ONLY`.
`GET /halls/{id}/versions` devuelve solo `{hallId,layoutVersion,permissionsVersion}`
con el mismo acceso y protección JWT/DPoP/replay. La comprobación no carga las
colecciones. `tests/recovery_tests.cpp` usa un observador de lectura opcional y
barreras para confirmar que un PATCH concurrente no mezcle snapshot/versiones;
requiere PostgreSQL TLS nuevo mediante `OPERATION_TEST_DATABASE_URL` y no se
ejecuta sobre servicios preexistentes. No hay replay ni outbox.

Consulta P3-5: `GET /halls/{id}/employees` es exclusiva de administrador y
devuelve `{"userIds":[...]}` ordenado, sin nombres ni otra identidad. Un mesero
válido recibe 403 `ADMIN_REQUIRED`; un salón inexistente o id mal formado,
404 `HALL_NOT_FOUND`. La lectura usa una transacción de solo lectura y una
consulta paramétrica con scoping por salón; no hay escrituras nuevas.

P8 añade `GET /api/v1/operation/employees` (exclusiva de administrador), que
agrupa `employee_halls` por `userId` con `hallIds` únicos y ascendentes. Solo
incluye usuarios con asignaciones y no consulta identidad ni añade nombres. Es
una lectura `REPEATABLE READ READ ONLY`; los `POST`/`DELETE` de asignación no
cambian.

Escrituras P3-3a, solo administrador: alta de salón (201, nombre único),
ocultación lógica con `hidden_at` (PATCH 200), asignación idempotente (POST 204)
y desasignación idempotente (DELETE 204). `permissions_version` se incrementa
solo cuando la ocultación o la asignación cambia; `updated_at` refleja cualquier
cambio de la fila. La asignación se guarda en `employee_halls`; no se consulta
identidad ni se valida que el usuario exista (bases separadas, sin FK).

Estructura P3-3b, solo administrador: alta (201) y borrado (204) de mesas y
paredes, alta (201) y borrado (204) de grupos, y alta/baja idempotente (204) de
enlaces mesa-grupo. `layout_version` sube exactamente una vez por entidad o
enlace efectivo; `permissions_version` no cambia; `updated_at` cambia con la
misma condición. Una mesa enlazada no se borra (409 `RESOURCE_IN_USE`), un
grupo se borra con sus enlaces en la misma transacción y las entidades de otro
salón no se alcanzan.

Comandos parciales P4a: `PATCH` de mesa y pared con al menos un campo de `x`,
`y`, `width`, `height`, `rotation` y una `version` opcional e informativa. Solo
cambian los campos enviados. La transacción bloquea la fila de `hall` con
`FOR UPDATE` antes de leer o escribir, así que los comandos del mismo salón se
serializan y los de salones distintos no comparten bloqueo. `layout_version`
sube una vez por cambio efectivo en la misma transacción y no cambia en un
no-op; `permissions_version` permanece intacta. Las respuestas devuelven la
entidad resultante y `layoutVersion`; las entidades de otro salón no se
alcanzan.

Edición por mesero P4c: solo esos dos `PATCH` de geometría admiten `waiter`. El
administrador conserva el acceso a cualquier salón, incluido uno oculto. El
mesero requiere una asignación en `employee_halls` para su `sub` y que el salón
no esté oculto; si no está asignado u oculto responde 403 `HALL_FORBIDDEN`. La
visibilidad se consulta con el resumen de salón justo antes del comando y la
decisión se toma con la regla pura `can_edit_layout`; después se ejecuta el
mismo `UPDATE` transaccional de P4a. Una desasignación u ocultación simultánea
no revoca la petición ya autorizada: se aplica en la siguiente petición. Altas,
bajas, ocultación, asignaciones y grupos siguen siendo exclusivos de
administrador (403 `ADMIN_REQUIRED` para un mesero).
