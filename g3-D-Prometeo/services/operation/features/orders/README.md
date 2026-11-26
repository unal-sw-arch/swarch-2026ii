# Feature pedidos (orders v1 / v1.1)

- `domain`: modelo neutral `Order`/`OrderItem`/`OrderPayment`, estados
  `waiting|eating|closed`, cálculo de `total`, `totalPaid` y `remaining`,
  serialización del snapshot/historial y cuerpos estrictos de comando.
- `repository`: puerto `OrdersRepository`; las lecturas cuentan con resumen del
  salón para autorizar con la misma regla pura que layout.
- `postgres`: implementación libpq. Toda escritura bloquea primero la fila
  `hall` y después el pedido (y sus pagos cuando aplica), recalcula el estado,
  incrementa `hall.orders_version` exactamente una vez y devuelve el pedido
  completo. Una creación de pedido de mesa concurrente reutiliza el pedido
  abierto; el índice único parcial es la última garantía.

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
  `ORDER_CLOSED`.

## Pagos v1.1

- `order_payments` guarda cada pago con `method` (1..40), `amount > 0`,
  `created_by` y `created_at`. `totalPaid` es la suma y `remaining` es
  `total - totalPaid`.
- `POST /orders/{id}/payments` bloquea hall, pedido y pagos en una sola
  transacción. Un pedido cerrado responde 409 `ORDER_CLOSED`; un importe mayor
  que el pendiente, 422 `PAYMENT_EXCEEDS_TOTAL`.
- Un pago parcial deja el pedido abierto y publica `order.payment_added`; el
  pago que cubre el total lo cierra, libera la mesa y publica `order.closed`.
  En ambos casos hay un solo `orders_version++` y un solo evento con el pedido
  completo.
- `POST /orders/{id}/close` es el atajo del resto: con pendiente exige
  `paymentMethod` (422 `PAYMENT_METHOD_REQUIRED`), registra un pago por
  `remaining` y cierra. Un pedido abierto con `remaining=0` (por ejemplo total
  0, sin líneas) se considera pagado: cierra, libera la mesa, incrementa
  `orders_version` y publica `order.closed` sin insertar pago. Cerrar un pedido
  ya cerrado es idempotente 200 sin evento.
- La migración `0004` rellena un pago sintético `legacy` por el total de los
  pedidos cerrados por la v1 anterior, para que todo pedido cerrado tenga
  `totalPaid=total` y `remaining=0`.
- `GET /halls/{id}/orders/history?limit=50&status=closed` devuelve los pedidos
  filtrados por estado. `closed` (por defecto) usa `closed_at DESC, id DESC`;
  `waiting`, `eating` y `all` usan `COALESCE(closed_at, opened_at) DESC,
  id DESC`. `limit` es 1..200 y la autorización es la del snapshot. Cada pedido
  incluye `payments`, `totalPaid` y `remaining`. El resumen
  `/orders/history/summary` es exclusivo de administrador y cuenta todos los
  pedidos del salón por estado.
- Sin propina, devoluciones, desglose por productos ni change en v1.1.
