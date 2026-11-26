# Contrato del servicio de reportes (v1)

**Estado: incremento implementado y probado de forma aislada.** Este documento
concreta la API de solo lectura y la proyección por eventos del servicio
`services/reports`. No amplía el alcance de operación, catálogo ni identidad y
no sustituye el historial operativo como fuente de los hechos.

## Transporte y autorización

- HTTPS por gateway; upstream TLS `reports:8080`, sin HTTP directo ni mTLS.
- Todas las rutas de negocio exigen `Authorization: DPoP <JWT>` y una única
  cabecera `DPoP: <proof>`.
- JWT RS256 con la misma clave pública, `kid`, `issuer` y `aud=admin`,
  `role=admin` que catálogo. Subject entero positivo, `iat` no futuro, `exp` no
  vencido y duración 43200 s; `cnf.jkt` SHA-256.
- DPoP ES256/P-256 con `typ=dpop+jwt`, firma, thumbprint RFC 7638, `htm`, `htu`
  (origen HTTPS externo configurado + path original, sin query) y `ath`.
  `iat` no futuro y antigüedad máxima configurable (60 s por defecto).
- **Decisión:** al exponer solo lecturas no se mantiene un registro persistente
  de anti-replay. Se valida la criptografía, la vigencia y la unión JWT/DPoP;
  repetir un proof solo repite una lectura y no produce efectos. Una futura
  ruta de escritura deberá añadir replay persistente.
- Errores JSON `{"error":"CODIGO"}`; 401 `INVALID_SESSION` o
  `INVALID_DPOP_PROOF` con `WWW-Authenticate: DPoP`; 400 `INVALID_QUERY`;
  404 `NOT_FOUND`; 503 `DATABASE_UNAVAILABLE`; 500 `INTERNAL_ERROR`.
- Todas las respuestas llevan `Cache-Control: no-store`.

## Lecturas

### `GET /health`

Sin autenticación. Hace ping a MongoDB.

- 200 `{"status":"ok","database":"ok"}` si la base responde.
- 503 `{"error":"DATABASE_UNAVAILABLE"}` si no.

El gateway expone `/api/v1/reports/health` reescribiendo a `/health`.

### `GET /api/v1/reports/summary?hallId=N&date=YYYY-MM-DD`

- `hallId` obligatorio, entero positivo.
- `date` opcional, día UTC `YYYY-MM-DD`; por defecto el día UTC actual.
- Parámetros desconocidos o repetidos, o valores inválidos: 400
  `INVALID_QUERY`.
- Un salón sin ventas devuelve el resumen vacío; reportes no valida la
  existencia del salón porque no es dueño de ese agregado.

```json
{
  "hallId": 1,
  "date": "2026-11-26",
  "orders": 2,
  "total": 18000,
  "tip": 500,
  "payments": {
    "count": 4,
    "total": 18000,
    "byMethod": {"card": 6000, "cash": 12000}
  },
  "topProducts": [
    {"productId": 5, "name": "Café", "quantity": 4, "total": 14000},
    {"productId": 6, "name": "Pan", "quantity": 4, "total": 4000}
  ]
}
```

`orders` cuenta ventas cerradas únicas del salón y fecha. `total` suma sus
totales de productos; `tip` suma las propinas, separada de `total`.
`payments.byMethod` agrupa los importes por el texto de método cobrado; no
normaliza métodos. `topProducts` agrupa por `productId`, conserva el primer
nombre proyectado y ordena por total descendente, cantidad descendente y
`productId` ascendente.

### `GET /api/v1/reports/sales?hallId=N&limit=50`

- `hallId` obligatorio, entero positivo.
- `limit` opcional, entero 1..200, 50 por defecto.
- Parámetros desconocidos o valores inválidos: 400 `INVALID_QUERY`.
- Devuelve ventas cerradas del salón ordenadas por `closedAt` descendente y
  `id` descendente, sin filtro por fecha.

```json
{
  "hallId": 1,
  "sales": [
    {
      "order": {"id": 7, "hallId": 1, "status": "closed", "...": "snapshot completo"},
      "total": 8000,
      "totalPaid": 8000,
      "tip": 500,
      "payments": [
        {"method": "cash", "amount": 5000},
        {"method": "card", "amount": 3000}
      ]
    }
  ]
}
```

`order` es el snapshot recibido en `order.closed`, sin recortes ni
recomposición. `payments` repite método/importe para comodidad del cliente.
No hay paginación por cursor ni búsqueda por rango de fechas en v1.

### `GET /api/v1/reports/overview?period=...&range=N`

Resumen agregado para el dashboard administrativo. Solo admin, con el mismo
transporte JWT/DPoP y `Cache-Control: no-store` que el resto de lecturas.

- `period` opcional: `minute|hour|day|month|year`; por defecto `day`.
- `range` opcional: `minute` 2..30 (30), `day` 2..31 (7), `month` 2..24 (6),
  `year` 2..10 (5). En `hour` se ignora `range` y siempre se devuelven 24
  franjas.
- Parámetros desconocidos, repetidos o valores inválidos: 400 `INVALID_QUERY`.
- Zona horaria **America/Bogota** modelada como offset fijo UTC-5, sin DST ni
  `tzdata`; el día local empieza a las 05:00 UTC.
- `salesToday`, `ordersToday`, `tipToday` y `averageTicket` usan el día local
  actual; `points` contiene las franjas del periodo y `topProduct` agrega las
  ventas del rango. `tipToday` es solo propina y no altera las ventas ni los
  puntos.

```json
{
  "period": "day",
  "range": 7,
  "salesToday": 21000,
  "ordersToday": 4,
  "tipToday": 1500,
  "averageTicket": 5250,
  "points": [{"label": "20/11", "value": 3000}],
  "topProduct": {"name": "Café", "value": 3500, "quantity": 6},
  "categories": []
}
```

`topProduct.value` es el `unitValue` del producto y `quantity` la suma de
unidades; se ordena por total descendente, cantidad descendente y `productId`
ascendente. `categories` siempre es `[]` porque la proyección `sales` no guarda
categorías y no se consulta catálogo.

## Eventos de operación

- Exchange `prometeo.operation.events` (topic, durable), vhost
  `prometeo-operation-lab`.
- Cola durable `prometeo.reports.operation.q`, binding
  `prometeo.operation.hall.*`.
- Consumidor AMQP 0-9-1/TLS con CA y hostname verificados, prefetch 1, ack
  manual y reconexión con backoff exponencial de 1 a 30 s. No declara
  exchange, cola ni bindings: la topología la aprovisiona
  `scripts/local/provision_operation_amqp.py`.
- Usuario técnico `prometeo_reports_consumer`: solo lectura de su cola, sin
  escritura ni configuración.

Solo se procesa `kind=order.closed` con `fields.order` completo:

- `hallId` del envelope coincide con `order.hallId`;
- `entityId` coincide con `order.id`;
- `status=closed`, `closedAt` RFC3339 UTC y `date` = sus primeros 10 caracteres;
- `total`, `totalPaid`, `remaining=0`, suma de líneas y suma de pagos
  consistentes;
- `occurredAt` RFC3339 UTC válido.

El upsert usa `_id=order.id`; un evento duplicado no duplica la venta ni infla
el agregado diario. Tras guardar la venta se recalcula `daily` para el salón y
la fecha UTC del cierre a partir de las ventas almacenadas, por lo que la
operación es idempotente. Otros `kind` y cuerpos mal formados se **ack** y se
descartan. Un fallo de almacenamiento deja el mensaje sin ack y fuerza
reconexión; el broker puede reentregarlo. No hay outbox ni replay.

## MongoDB

Base `prometeo_reports`, usuario de aplicación separado del root, sin puerto
publicado al host y volumen nombrado `reports_data`.

### `sales`

```json
{
  "_id": 7,
  "hallId": 1,
  "closedAt": "2026-11-26T12:00:00Z",
  "date": "2026-11-26",
  "total": 8000,
  "totalPaid": 8000,
  "tip": 500,
  "orderJson": "<snapshot completo como texto JSON>",
  "updatedAt": "2026-11-26T12:00:05Z"
}
```

Índice `{hallId: 1, closedAt: -1}` (`hall_closed`). `orderJson` conserva el
objeto recibido sin conversiones de tipos. `tip` es la propina separada; los
documentos antiguos sin el campo se leen como 0.

### `daily`

```json
{
  "_id": "1:2026-11-26",
  "hallId": 1,
  "date": "2026-11-26",
  "orders": 2,
  "total": 18000,
  "tip": 500,
  "payload": "<objeto summary serializado>",
  "updatedAt": "2026-11-26T12:00:05Z"
}
```

Índice único `{hallId: 1, date: 1}` (`hall_date`). `payload` es el mismo
documento que devuelve `summary`.

La fecha es siempre el día UTC de `closedAt`; no se aplica zona horaria local.
Los índices y el usuario de aplicación los crea
`infrastructure/mongo/init.js` al inicializar un volumen nuevo; el servicio
también garantiza los índices de forma idempotente al primer uso.

## Configuración

| Variable | Uso |
|---|---|
| `REPORTS_MONGO_URL` | URI `mongodb://usuario:secreto@mongo:27017/prometeo_reports?authSource=prometeo_reports` |
| `REPORTS_MONGO_DATABASE` | `prometeo_reports` |
| `REPORTS_TLS_CERT_FILE` / `REPORTS_TLS_KEY_FILE` | Listener TLS |
| `JWT_PUBLIC_KEY_FILE`, `JWT_KEY_ID`, `JWT_ISSUER`, `PUBLIC_API_ORIGIN` | Mismos valores que catálogo |
| `DPOP_MAX_AGE_SECONDS` | 1..3600, 60 por defecto |
| `REPORTS_RABBITMQ_URL` / `USER` / `PASSWORD` / `TLS_CA` | Opcionales y todas o nada; sin ellas la API de lectura sigue disponible y no hay consumidor |

`prepare_dev.py` genera `REPORTS_MONGO_*` y `REPORTS_RABBITMQ_*` en
`rabbitmq/services.env` (0600). No se imprimen secretos.

## Consumo desde el cliente administrativo

El cliente administrativo Flutter consume estas mismas rutas mediante
`apps/admin_client/lib/services/reports_api/`. La pantalla
`apps/admin_client/lib/features/dashboard/reports/` es de solo lectura: lista
los salones con `OperationApi.halls()`, envía el día UTC visible como
`YYYY-MM-DD` y muestra el resumen y las ventas cerradas recientes. El dashboard
usa `overview` para las métricas del periodo, `OperationApi.activities` para la
actividad y `OperationApi.history` para el historial de solo lectura. No añade
endpoints, campos ni acciones de escritura; reutiliza `adminIdentity` para
JWT/DPoP y no crea sesión ni clave propias.

## Límites de esta v1

- Sin escrituras ni anti-replay persistente; solo lecturas autenticadas.
- Sin paginación por cursor, devoluciones ni reconstrucción histórica fuera de
  los eventos recibidos. El overview agrupa por periodo y usa America/Bogota;
  `categories` queda vacío hasta que la proyección guarde categorías. La
  propina se agrega aparte (`tip`/`tipToday`) y no infla las ventas.
- Sin TLS en el wire de MongoDB dentro de la red interna; el acceso está
  aislado por red y autenticación.
- Sin outbox, exactly-once ni replay de eventos perdidos; la proyección se
  corrige solo con nuevos `order.closed`.
