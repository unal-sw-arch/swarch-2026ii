# Feature salones, layout y asignaciones (operación)

- `http_controller`: transporte HTTPS, autorización DPoP, consumo del replay,
  comprobación de rol admin y cuerpos JSON estrictos para las escrituras.
- `domain`: reglas puras de visibilidad por rol, serialización del layout y
  validación/parseo de los cuerpos de alta, ocultación y asignación.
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
cambio de la fila. No hay geometría, pedidos, eventos ni historial. La
asignación se guarda en `employee_halls`; no se consulta identidad ni se valida
que el usuario exista (bases separadas, sin FK).
