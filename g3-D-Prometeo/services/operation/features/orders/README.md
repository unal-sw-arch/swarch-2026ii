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

## Cuentas divididas, propina y cambio (v1.2)

- `order_accounts` divide un pedido en cuentas `products` (asignaciones de
  línea y cantidad entera) o `amount` (importe exacto sin producto). La suma de
  subtotales nunca supera el total del pedido; `unassigned` es lo que falta.
- `POST /orders/{id}/accounts` acepta `{kind:"products",items:[...]}` o
  `{kind:"amount",amount}`. La propina no forma parte del alta: viaja en el
  cobro de la cuenta (`/accounts/{id}/pay`).
- Una cuenta de productos solo asigna unidades disponibles (descontando todas
  las cuentas, pagadas o no). Una cuenta `amount` exige importe positivo.
- Mientras el pedido tenga cuentas, añadir, cambiar o quitar líneas responde
  409 `ACCOUNTS_EXIST`; entregar y trasladar siguen permitidos.
- `DELETE /orders/{id}/accounts/{accountId}` solo borra cuentas `open` y
  devuelve el snapshot 200; una cuenta pagada responde 409 `ACCOUNT_PAID`.
- `POST /orders/{id}/accounts/{accountId}/pay` cobra el subtotal completo de la
  cuenta. Efectivo admite `tendered` opcional y devuelve `change`; tarjeta y
  transferencia exigen importe exacto. La propina del pago no cubre el total.
- El pago de la última cuenta cierra el pedido solo si `totalPaid == total`;
  si no, publica `order.account_paid`. `close` con cuentas exige todas pagadas
  (`ACCOUNTS_OPEN`) y `accountsTotal == total` (`ACCOUNTS_INCOMPLETE`) y nunca
  crea un pago nuevo.
- En pedidos sin cuentas, `payments` y `close` aceptan `tip?` y `tendered?`.
  Un pago directo con cuentas existentes responde 409 `ACCOUNTS_REQUIRED`.
  El sobrepago solo se representa en efectivo mediante `tendered`; `amount`
  sigue limitado por `PAYMENT_EXCEEDS_TOTAL`.
- `totalPaid` suma solo importes aplicados; `totalTip` suma las propinas y el
  cambio no es venta ni propina. `payments` expone `accountId`, `tip`,
  `tendered` y `change`.
- La migración `0006` añade cuentas, asignaciones y los metadatos de pago con
  `tip=0`, `account_id=NULL` y `tendered/change=NULL` para pagos previos.

## Personalización, jerarquía y deshacer entrega (v1.3)

- La migración `0007` añade `orders.description` (nota general, <=1000),
  `order_items.specifications` (<=1000), `parent_order_item_id` (FK a la misma
  tabla, `ON DELETE CASCADE`, sin autoparentesco), `category_name`,
  `category_special` y `order_item_removed_ingredients`.
- La proyección `catalog_products` incorpora `description`, `category_name`,
  `category_special` e `ingredients` (`[{id,name}]` ordenado por id). Los
  eventos antiguos se aceptan con `NULL`, `''`, `false` y `[]`.
- `POST /orders/{id}/items` acepta `specifications`, `removedIngredientIds` y
  `parentItemId`. Los ingredientes deben pertenecer al producto. Una línea hija
  exige categoría especial; el padre debe existir en el mismo pedido, no ser la
  misma línea y no ser especial. Los errores de ingrediente/parentesco son 422
  `VALIDATION_ERROR`; un padre inexistente es 404 `ITEM_NOT_FOUND`.
- `POST /orders/{id}/items/batch` acepta `description?` e `items` con
  `parentIndex` (índice anterior del mismo array). Inserta todo o nada en una
  transacción y publica un único `order.item_added` con el snapshot completo; no
  reemplaza líneas existentes.
- `PATCH /orders/{id}` actualiza solo `description` (string recortado <=1000 o
  null). Si el valor cambia incrementa la versión y publica `order.updated`; el
  mismo valor es un no-op 200. `PATCH /orders/{id}/items/{itemId}` acepta al
  menos uno de `quantity`, `specifications`, `removedIngredientIds` y
  `parentItemId`, revalida ingredientes/parentesco y devuelve el snapshot.
- Quitar una línea padre con hijos responde 409 `ITEM_HAS_CHILDREN`. No existe
  índice histórico de unidad/fecha: `POST /orders/{id}/items/{itemId}/undo-delivery`
  resta una unidad entregada y publica `order.delivery_undone`; sin unidades
  entregadas responde 409 `ITEM_NOT_DELIVERED`.
- `GET /halls/{id}/orders/history` admite `from`/`to` RFC3339 UTC
  (`from <= closed_at < to`) y `paymentMethod` 1..40, que coincide con
  `orders.payment_method` o con cualquier pago del pedido. `from`, `to` y
  `paymentMethod` ausentes no filtran; un valor inválido responde 400
  `VALIDATION_ERROR`. El resumen no cambia.
- El total sigue siendo la suma de `unitValue * quantity` de todas las líneas,
  padres e hijos. El snapshot y el historial incluyen `description` y, por
  línea, `specifications`, `parentOrderItemId`, `removedIngredientIds`,
  `categoryName` y `categorySpecial`.
