# Servicio de reportes C++20 / Drogon

HTTPS/TLS en `8080`, MongoDB propio `prometeo_reports` y consumidor de
`order.closed`. Contrato: [`../../docs/contratos/reportes.md`](../../docs/contratos/reportes.md).

## Configuración requerida

| Variable | Uso |
|---|---|
| `REPORTS_MONGO_URL` | URI de MongoDB con usuario de app y `authSource` |
| `REPORTS_MONGO_DATABASE` | `prometeo_reports` |
| `REPORTS_TLS_CERT_FILE` / `REPORTS_TLS_KEY_FILE` | Certificado/clave TLS montados |
| `JWT_PUBLIC_KEY_FILE` | PEM RSA pública >=2048 bits; nunca la privada |
| `JWT_KEY_ID` / `JWT_ISSUER` | Deben coincidir con identidad |
| `PUBLIC_API_ORIGIN` | Origen HTTPS externo sin path, query ni barra final |
| `DPOP_MAX_AGE_SECONDS` | Opcional, 60 por defecto, rango 1..3600 |
| `REPORTS_RABBITMQ_URL` / `USER` / `PASSWORD` / `TLS_CA` | Opcionales y todas o nada; cola `prometeo.reports.operation.q` |

Sin secretos por defecto. Configuración inválida impide abrir el listener. Sin
`REPORTS_RABBITMQ_*` la API de lectura sigue disponible; si MongoDB no
responde, `/health` y las lecturas devuelven 503.

## Rutas

- `GET /health`: ping MongoDB; 200 `{status:"ok",database:"ok"}` o 503.
- `GET /api/v1/reports/summary?hallId=N&date=YYYY-MM-DD`.
- `GET /api/v1/reports/sales?hallId=N&limit=50` (1..200).
- `GET /api/v1/reports/overview?period=minute|hour|day|month|year&range=N`.

Todas las rutas de negocio usan JWT RS256/DPoP admin con la misma pública y
origen que catálogo. No se persiste anti-replay porque solo hay lecturas; se
documenta en el contrato.

`overview` es de solo lectura y agrega la proyección `sales` para el dashboard:

- `period` opcional, `day` por defecto. `range` opcional con límites
  `minute` 2..30 (30), `day` 2..31 (7), `month` 2..24 (6), `year` 2..10 (5).
  En `hour` se ignora `range` y siempre se devuelven 24 franjas.
- Parámetros desconocidos, repetidos o valores inválidos: 400 `INVALID_QUERY`.
- Zona horaria **America/Bogota** modelada como offset fijo UTC-5, sin DST ni
  `tzdata`; el día local empieza a las 05:00 UTC.
- `salesToday`, `ordersToday`, `tipToday` y `averageTicket` usan el día local
  actual; `points` usa las franjas del periodo y `topProduct` las ventas del
  rango.
- `categories` siempre es `[]`: la proyección no guarda categorías y no se
  consulta el catálogo. Ver el README de la feature.

## Propina

Ventas y propina van separadas. `summary` expone `tip` (suma diaria de
propinas) junto a `total`, que sigue siendo solo productos; `sales` añade
`tip` por venta. `overview` añade `tipToday`, separado de `salesToday`, y sus
`points` siguen sumando solo ventas. El dominio usa `totalTip` cuando el
snapshot lo trae y, para eventos antiguos, suma `payments[].tip` (ausente = 0).
`sales` y `daily` guardan `tip`; los documentos previos se leen con propina 0,
sin migración destructiva. Ver el README de la feature.

## Consumidor

Conexión AMQP/TLS al vhost `prometeo-operation-lab`, prefetch 1, ack manual y
backoff 1..30 s. Procesa `order.closed`, hace upsert idempotente en `sales`
(`_id=order.id`) y recalcula `daily` por `hallId` y fecha UTC del cierre.
Mensajes de otros tipos o mal formados se ack y descartan. Un fallo de
MongoDB deja el mensaje sin ack para reentrega. No declara recursos de broker.

## Construcción y pruebas

```sh
docker build --target test -t prometeo-reports:test services/reports
docker build -t prometeo-reports:local services/reports
sh services/reports/tests/run_isolated_mongo.sh prometeo-reports:test \
  prometeo-reports-test-UNIQUE
```

La imagen es multi-stage Debian bookworm: build con `libmongoc-dev` y
`pkg-config`, runtime con `libmongoc-1.0-0`, usuario no root `10001`. No usa
`mongocxx`; solo la API C de `libmongoc`/`libbson`.

CTest incluye dominio/parseo, configuración, HTTP con JWT/DPoP de fixture,
consumidor con enlace falso (válido, duplicado, mal formado, fallo de
almacenamiento y reconexión) y MongoDB real opt-in. `reports_mongo` devuelve
**77/omitido** si falta `REPORTS_TEST_MONGO_URL`; el arnés crea un contenedor
nuevo sin puertos, con tmpfs, y lo elimina al terminar.

## Repuesto frío (Lab 6)

Compose define `reports-spare` en el perfil `cold-spare`: mismo build, secretos
y redes, con el alias de red `reports`. Se crea apagado y solo lo arranca el
monitor de `laboratory_06/cold_spare` cuando el activo deja de responder. El
servicio no cambia: no guarda estado propio y la cola durable conserva los
`order.closed` hasta que una instancia los confirma. Ver la
[decisión 0008](../../docs/arquitectura/decisiones/0008_cold_spare_reports_lab06.md).

## Límites operativos

Dos workers de persistencia, 32 trabajos en espera, rechazo por saturación 503;
un cliente MongoDB con mutex y timeout de selección de servidor de 3 s. HTTP:
dos threads, cuerpo 64 KiB, 256 conexiones e inactividad 30 s. Sin pool de
conexiones MongoDB y sin reintentos de comandos HTTP.
