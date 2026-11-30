# Feature: reportes

Proyección de solo lectura de pedidos cerrados en MongoDB y API administrativa
del servicio `services/reports`. El contrato HTTP vive en
[`docs/contratos/reportes.md`](../../../../docs/contratos/reportes.md).

## Alcance

- `GET /api/v1/reports/summary?hallId=N&date=YYYY-MM-DD`: agregado diario UTC.
- `GET /api/v1/reports/sales?hallId=N&limit=50`: ventas cerradas recientes.
- `GET /api/v1/reports/overview?period=...&range=N`: overview del dashboard.
- Consumidor `order.closed` que mantiene `sales` y `daily` de forma idempotente.

Todas las rutas de negocio exigen JWT RS256/DPoP admin; el transporte, los
errores y la autorización los aplica `http_controller.*`.

## Propina

Ventas y propina se reportan separadas. `Sale.tip` (y `tip` en `sale_json`)
acumula solo propinas; `total`, `totalPaid` y `payments` siguen cubriendo
únicamente productos e importes cobrados.

- Si el snapshot trae `totalTip` entero >= 0, se usa ese valor.
- Si no existe (eventos anteriores a propina), se suman los `payments[].tip`;
  un pago sin `tip` aporta 0.
- `summary_json.tip` suma las propinas de las ventas del día y `overview_json`
  expone `tipToday` separado de `salesToday`. `points`, `orders` y `total` no
  cambian: siguen siendo solo ventas.
- `daily.tip` se guarda junto a `orders`/`total` y `daily.payload` conserva
  `tip`. Las ventas y agregados antiguos sin el campo se leen con propina 0;
  no hay migración destructiva. En `sales`, el `tip` se guarda y además se
  reconstruye desde `orderJson` al leer, por lo que el backfill es por defaults.

## Overview

`overview(period, range, now)` lee `sales` por `closedAt` en el intervalo UTC
equivalente, proyecta `orderJson` y reconstruye cada venta con
`parse_closed_order`. La función pura `overview_json` (en `domain.*`) decide los
cortes, las etiquetas y el top product; el repositorio Mongo solo aporta las
ventas y el reloj.

- `period`: `minute`, `hour`, `day`, `month` o `year`; por defecto `day`.
- `range`: `minute` 2..30 (30), `day` 2..31 (7), `month` 2..24 (6),
  `year` 2..10 (5). `hour` ignora `range` y devuelve 24 franjas.
- Etiquetas: `HH:mm`, `HH:00`, `dd/MM`, `MM/yyyy` y `yyyy`.
- `salesToday`, `ordersToday`, `tipToday` y `averageTicket` corresponden al día
  local actual; `averageTicket` redondea al entero y vale 0 sin pedidos;
  `tipToday` es la suma de propinas y no altera `salesToday` ni `points`.
- `topProduct` agrega `items` de las ventas del rango por `productId`; `value`
  es el `unitValue` y `quantity` la suma. Ordena por total descendente,
  cantidad descendente y `productId` ascendente; `null` sin ventas.
- Zona horaria **America/Bogota** con offset fijo UTC-5, sin DST y sin
  `tzdata`/variables `TZ`. El día local comienza a las 05:00 UTC.
- `categories` es `[]`: la proyección no guarda categorías y esta versión no
  consulta el catálogo; el límite se documenta en el README del servicio.

## Puntos de entrada

- `domain.*`: parseo, buckets locales, `overview_window` y `overview_json`.
- `repository.h`: interfaz `ReportRepository` (`summary`, `sales`, `overview`,
  `record_sale`).
- `mongo_repository.*`: consultas Mongo, proyección y upsert idempotente.
- `http_controller.*`: rutas, parámetros, JWT/DPoP y mapeo de errores.
- `consumer.*`: consumo AMQP de `order.closed`.

## Pruebas

`tests/domain_tests.cpp` cubre buckets, top product puro y propina (`totalTip`,
fallback por pagos, snapshots sin campos y suma diaria); `tests/http_tests.cpp`
cubre defaults, límites, parámetros inválidos/repetidos y la forma de la
respuesta, incluidos `tip`/`tipToday`; `tests/mongo_tests.cpp` ejerce la
consulta real con un Mongo aislado opt-in.
