# Feature salones, layout y asignaciones (operación)

- `http_controller`: transporte HTTPS, autorización DPoP, consumo del replay,
  comprobación de rol admin y cuerpos JSON estrictos para las escrituras.
- `domain`: reglas puras de visibilidad por rol, serialización del layout y de
  cada entidad, y validación/parseo de los cuerpos de salón, asignación y
  estructura del layout.
- `repository`: puerto de persistencia de salones, layout y mutaciones.
- `postgres`: consultas libpq TLS verify-full, flags de oculto/asignado,
  snapshot transaccional de solo lectura y escrituras paramétricas con
  transacción y bloqueo de fila.

Reglas de lectura: el administrador lista todos los salones, incluidos los
ocultos con `hidden=true`; el mesero solo ve asignados y no ocultos. El layout
sigue la misma regla y distingue salón inexistente (404) de existente no
autorizado (403).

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

Comandos parciales P4a, solo administrador: `PATCH` de mesa y pared con al menos
un campo de `x`, `y`, `width`, `height`, `rotation` y una `version` opcional e
informativa. Solo cambian los campos enviados. La transacción bloquea la fila de
`hall` con `FOR UPDATE` antes de leer o escribir, así que los comandos del mismo
salón se serializan y los de salones distintos no comparten bloqueo.
`layout_version` sube una vez por cambio efectivo en la misma transacción y no
cambia en un no-op; `permissions_version` permanece intacta. Las respuestas
devuelven la entidad resultante y `layoutVersion`; las entidades de otro salón
no se alcanzan.
