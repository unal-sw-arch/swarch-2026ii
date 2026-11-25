# Feature salones y layout (operación)

- `http_controller`: transporte HTTPS, autorización DPoP y consumo del replay.
- `domain`: reglas puras de visibilidad por rol y serialización del layout.
- `repository`: puerto de persistencia de salones y layout.
- `postgres`: consultas libpq TLS verify-full, flags de oculto/asignado y
  snapshot transaccional de solo lectura.

Reglas de este incremento: el administrador lista todos los salones, incluidos
los ocultos con `hidden=true`; el mesero solo ve asignados y no ocultos. El
layout sigue la misma regla y distingue salón inexistente (404) de existente no
autorizado (403). No hay escrituras, pedidos, eventos ni historial. La
asignación se lee de `employee_halls`; no se consulta identidad ni sesiones.
