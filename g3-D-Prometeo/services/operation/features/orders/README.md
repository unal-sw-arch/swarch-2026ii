# Feature pedidos (orders v1)

- `domain`: modelo neutral `Order`/`OrderItem`, estados `waiting|eating|closed`,
  cálculo de `total`, serialización del snapshot y cuerpos estrictos de comando.
- `repository`: puerto `OrdersRepository`; las lecturas cuentan con resumen del
  salón para autorizar con la misma regla pura que layout.
- `postgres`: implementación libpq. Toda escritura bloquea primero la fila
  `hall` y después el pedido, recalcula el estado, incrementa
  `hall.orders_version` exactamente una vez y devuelve el pedido completo.
  Una creación de pedido de mesa concurrente reutiliza el pedido abierto; el
  índice único parcial es la última garantía.

## Reglas

- `waiting`: falta alguna unidad; un pedido vacío también es `waiting`.
- `eating`: todas las unidades entregadas y el pedido abierto.
- `closed`: cobrado; no es transitorio. Cerrar de nuevo es no-op 200.
- `external=true` implica `tableId=null`; un pedido normal ocupa su mesa hasta
  cerrarse.
- Añadir línea copia `name` y `unitValue` de la proyección local de catálogo;
  ese valor no se recalcula después.
- Trasladar exige una mesa libre del mismo salón. Trasladar a la misma mesa es
  no-op. Un pedido externo no se traslada (422 `VALIDATION_ERROR`).
- Los comandos sobre un pedido cerrado salvo `/close` responden 409
  `ORDER_CLOSED` (caso no enumerado explícitamente en el contrato v1; se elige
  el conflicto de estado conservador).
- No hay fusión de pedidos, edición de `productId`, pagos parciales, propina ni
  historial consultable en esta v1.
