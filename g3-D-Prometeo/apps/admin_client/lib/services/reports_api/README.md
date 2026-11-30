# reports_api

Transporte de solo lectura del dominio reportes del cliente administrativo:
GET `/api/v1/reports/summary?hallId=N&date=YYYY-MM-DD`,
GET `/api/v1/reports/sales?hallId=N&limit=M` y
GET `/api/v1/reports/overview?period=P&range=R`. No contiene UI ni estado de
aplicación.

## Puntos de entrada

- `ReportsApi(token: ..., identity: ...).overview({period = 'day', range = 7})`:
  `ReportOverview` (`period`, `range`, `salesToday`, `tipToday`, `ordersToday`,
  `averageTicket`, `points`, `topProduct` y `categories`). `tipToday` es la
  propina del día y no se suma a `salesToday`. `period` admite
  `minute`, `hour`, `day`, `month` y `year`; `range` se valida antes de enviar
  como 2..30 (minuto), 2..31 (día), 2..24 (mes) y 2..10 (año). En `hour` el
  rango se ignora y no se valida. El servidor debe devolver el mismo `period` y
  `range`. `topProduct` puede ser `null` y `categories` puede venir vacía.
- `ReportsApi(token: ..., identity: ...).summary(hallId: ..., date: ...)`:
  `ReportSummary` (`hallId`, `date`, `orders`, `total`, `tip`, `ReportPayments`
  y `topProducts`). `tip` es la suma diaria de propinas, separada de `total`,
  que sigue siendo solo productos. `date` se valida como fecha real
  `YYYY-MM-DD` antes de enviar y el servidor debe devolver el mismo `hallId` y
  la misma `date`.
- `ReportsApi(...).sales(hallId: ..., limit: 50)`: `HallSales` (`hallId` y
  `sales`). Cada `ReportSale` incluye `tip`, separado de `total`. `limit` se
  valida 1..200 antes de enviar y el servidor debe devolver el mismo `hallId`.
- `ReportsApiException(code, statusCode)`: código del servidor
  (`INVALID_QUERY`, `INVALID_SESSION`, `INVALID_DPOP_PROOF`,
  `DATABASE_UNAVAILABLE`, ...) o local (`INVALID_RESPONSE`, `HTTP_<estado>`).

## Modelo estricto

- `ReportOverview` exige `period` no vacío, `range` entero no negativo,
  contadores e importes enteros no negativos, `points` con etiqueta no vacía y
  valor no negativo, y `topProduct`/`categories` con nombre no vacío y valores
  enteros no negativos. `topProduct` nulo y `categories` vacía son válidos.
  `tipToday` ausente o nulo vale 0; si aparece debe ser entero no negativo.
- `ReportSummary` exige importes y contadores enteros no negativos, `tip`
  ausente o nulo vale 0 (y si aparece debe ser entero no negativo),
  `payments.byMethod` con valores enteros no negativos y `topProducts` con
  `productId > 0`, nombre no vacío (sin límite de longitud, el contrato no lo
  fija), `quantity >= 1` y `total >= 0`.
- `HallSales` exige ids de pedido únicos y que cada venta pertenezca al salón
  solicitado. Cada `ReportSale` usa el snapshot `order`: `id > 0`, `hallId`,
  `status == "closed"`, `closedAt` RFC3339 expuesto en UTC, `external` booleano,
  `tableId` positivo o nulo coherente con `external`, `customerName` nulo o de
  1..80 caracteres, `total` igual al de la venta y `tip` no negativo (ausente o
  nulo vale 0).
- `ReportSale.payments` puede estar vacía solo cuando `total == 0` y
  `totalPaid == 0` (pedido vacío cerrado). En cualquier otro caso cada
  `method` mide 1..40 caracteres, cada `amount` es positivo y la suma debe
  igualar `totalPaid`.

Reutiliza la instancia única `adminIdentity` (`device_auth`) para la cabecera
`Authorization: DPoP <jwt>`, la prueba DPoP con `htm=GET` y `htu` sin query, y
`X-Prometeo-Client: admin`; no crea sesión ni clave propias. `identity` solo se
inyecta en pruebas. Los argumentos locales inválidos lanzan `ArgumentError`
antes de enviar; un 200 mal formado o un campo ausente/con otro tipo producen
`INVALID_RESPONSE`.

Cualquier otro endpoint no documentado queda fuera de este transporte.
