# Servicio operación C++20 / Drogon

Lecturas HTTPS/TLS de layout y escrituras acotadas de salón en `8080`,
PostgreSQL propio `prometeo_operation`, tablas `public`. P3-2a expone listas y
layout; P3-3a añade alta de salón, ocultación/desocultación y
asignación/desasignación de meseros; P3-3b añade alta/borrado de mesas, paredes
y grupos, y enlaces mesa-grupo; P4a añade comandos parciales de geometría de
mesas y paredes con serialización por salón; P4-events publica eventos de
operación por RabbitMQ después del COMMIT. El mesero asignado a un salón visible
también edita geometría; el resto de escrituras son exclusivas de administrador.
La recuperación añade `layoutVersion`, `permissionsVersion` y `ordersVersion` al
layout/versiones y `GET /api/v1/operation/halls/{id}/versions` con igual
autorización. Pedidos v1 añade snapshots de pedidos abiertos y productos del
salón, comandos de pedido y un consumidor de la proyección de catálogo por AMQP.
Ambas lecturas usan `REPEATABLE READ READ ONLY`; datos, permisos y versiones
pertenecen al mismo snapshot. No hay outbox (descartado definitivamente) ni
replay; la reparación es HTTPS+versiones.
Pedidos v1.1 añade pagos parciales, cierre por resto e historial de pedidos
cerrados. P7 añade historial filtrado por estado, resumen administrativo y un
registro de actividades best-effort. No hay WSS ni migración automática al
arrancar. Contrato:
[`../../docs/contratos/operacion.md`](../../docs/contratos/operacion.md) y
[`../../docs/contratos/pedidos.md`](../../docs/contratos/pedidos.md).

## Configuración requerida

| Variable | Uso |
|---|---|
| `OPERATION_DATABASE_URL` | libpq conninfo/URI, dbname=prometeo_operation, host TCP, sslmode=verify-full, sslrootcert explícita |
| `OPERATION_TLS_CERT_FILE` / `OPERATION_TLS_KEY_FILE` | Certificado/clave TLS montados y legibles por UID 10001 |
| `JWT_PUBLIC_KEY_FILE` | PEM RSA pública >=2048 bits montada; nunca clave privada JWT |
| `JWT_KEY_ID` / `JWT_ISSUER` | Deben coincidir con identidad |
| `PUBLIC_API_ORIGIN` | Origen HTTPS externo sin path, query ni barra final; incluye puerto externo si aplica |
| `DPOP_MAX_AGE_SECONDS` | Opcional, 60 por defecto, rango 1..3600, sin tolerancia de futuro |
| `OPERATION_RABBITMQ_URL` / `_USER` / `_PASSWORD` / `_TLS_CA` | Opcionales en conjunto: si falta alguna, todas son obligatorias. URL `amqps://host:5671/<vhost>` con vhost `prometeo-operation-lab`; CA legible por el proceso |
| `OPERATION_PERMISSIONS_RABBITMQ_URL` / `_USER` / `_PASSWORD` / `_TLS_CA` | Opcionales en conjunto e independientes del publicador: habilitan el consumidor P5b de permisos; usuario `prometeo_operation_service`. Si faltan las cuatro, solo se deshabilita ese consumidor |
| `OPERATION_CATALOG_RABBITMQ_URL` / `_USER` / `_PASSWORD` / `_TLS_CA` | Opcionales en conjunto e independientes: habilitan el consumidor de la proyección de catálogo (`prometeo.operation.catalog.q`). Si faltan, la proyección queda vacía y añadir líneas falla cerrado con 422 `PRODUCT_UNAVAILABLE` |

Sin secretos por defecto. No se imprime conninfo, tokens, cuerpos ni excepciones
de bibliotecas. Configuración inválida impide abrir el listener. Rol técnico de
operación sin privilegios DDL; migraciones las aplica el componente DB aparte.
Si las cuatro variables de RabbitMQ están ausentes, el publicador queda
deshabilitado y el servicio HTTPS funciona igual. Lo mismo aplica por separado
al consumidor de permisos: sin sus cuatro variables solo se deshabilita ese
consumidor. Un broker caído no impide el arranque ni provoca errores al cliente:
solo se registra el fallo de publicación.

## Rutas

| Método y ruta | Rol | Resultado |
|---|---|---|
| GET `/api/v1/operation/halls` | admin, waiter | Lista filtrada por rol |
| GET `/api/v1/operation/halls/{id}/layout` | admin, waiter | Layout del salón |
| GET `/api/v1/operation/halls/{id}/employees` | admin | 200 `{userIds:[...]}` ordenados |
| GET `/api/v1/operation/employees` | admin | 200 `{employees:[{userId,hallIds:[...]}]}` ordenados |
| GET `/api/v1/operation/halls/{id}/products` | admin, waiter | 200 `{hallId,products:[...]}`; solo activos del salón |
| GET `/api/v1/operation/halls/{id}/orders` | admin, waiter | 200 snapshot de pedidos abiertos y `ordersVersion` |
| GET `/api/v1/operation/halls/{id}/orders/history?limit=50&status=closed` | admin, waiter | 200 `{hallId,orders:[...]}` filtrados, `limit` 1..200 |
| GET `/api/v1/operation/halls/{id}/orders/history/summary` | admin | 200 `{hallId,waiting,eating,closed}` |
| GET `/api/v1/operation/activities?limit=100` | admin | 200 `{activities:[...]}` por `createdAt` y `id` descendente |
| GET `/api/v1/operation/orders/{id}` | admin, waiter | 200 `{order:{...}}` (abierto o cerrado) |
| POST `/api/v1/operation/halls/{id}/tables/{tableId}/orders` | admin, waiter | 201 pedido creado / 200 reutilizado |
| POST `/api/v1/operation/halls/{id}/orders` | admin, waiter | 201 pedido externo |
| POST `/api/v1/operation/orders/{id}/items` | admin, waiter | 200 añadir línea |
| PATCH `/api/v1/operation/orders/{id}/items/{itemId}` | admin, waiter | 200 cambiar cantidad |
| DELETE `/api/v1/operation/orders/{id}/items/{itemId}` | admin, waiter | 200 quitar línea |
| POST `/api/v1/operation/orders/{id}/items/{itemId}/deliver` | admin, waiter | 200 entregar unidades |
| POST `/api/v1/operation/orders/{id}/deliver-all` | admin, waiter | 200 entregar todo |
| POST `/api/v1/operation/orders/{id}/transfer` | admin, waiter | 200 trasladar a mesa libre |
| POST `/api/v1/operation/orders/{id}/payments` | admin, waiter | 200 pago parcial o total; cierra al cubrir |
| POST `/api/v1/operation/orders/{id}/close` | admin, waiter | 200 cobrar el resto/cerrar; idempotente sin pendiente |
| POST `/api/v1/operation/orders/{id}/accounts` | admin, waiter | 200 alta de cuenta por productos o importe |
| DELETE `/api/v1/operation/orders/{id}/accounts/{accountId}` | admin, waiter | 200 borrar cuenta abierta y devolver snapshot |
| POST `/api/v1/operation/orders/{id}/accounts/{accountId}/pay` | admin, waiter | 200 cobrar cuenta completa, propina y cambio |
| POST `/api/v1/operation/halls` | admin | 201 alta de salón |
| PATCH `/api/v1/operation/halls/{id}` | admin | 200 ocultar/desocultar |
| POST `/api/v1/operation/halls/{id}/employees` | admin | 204 asignar mesero |
| DELETE `/api/v1/operation/halls/{id}/employees/{userId}` | admin | 204 desasignar mesero |
| POST `/api/v1/operation/halls/{id}/tables` | admin | 201 alta de mesa |
| PATCH `/api/v1/operation/halls/{id}/tables/{tableId}` | admin, waiter asignado | 200 geometría parcial y `layoutVersion` |
| DELETE `/api/v1/operation/halls/{id}/tables/{tableId}` | admin | 204 borrar mesa sin enlaces |
| POST `/api/v1/operation/halls/{id}/walls` | admin | 201 alta de pared |
| PATCH `/api/v1/operation/halls/{id}/walls/{wallId}` | admin, waiter asignado | 200 geometría parcial y `layoutVersion` |
| DELETE `/api/v1/operation/halls/{id}/walls/{wallId}` | admin | 204 borrar pared |
| POST `/api/v1/operation/halls/{id}/groups` | admin | 201 alta de grupo |
| DELETE `/api/v1/operation/halls/{id}/groups/{groupId}` | admin | 204 borrar grupo y enlaces |
| POST `/api/v1/operation/halls/{id}/groups/{groupId}/tables` | admin | 204 enlazar mesa |
| DELETE `/api/v1/operation/halls/{id}/groups/{groupId}/tables/{tableId}` | admin | 204 desenlazar mesa |
| GET `/health` | sin auth | Probe de base |

Las escrituras exigen `Content-Type: application/json` y cuerpo estricto. Un
`waiter` válido recibe 403 `ADMIN_REQUIRED` en las escrituras de estructura y
salón, salvo los dos comandos parciales de geometría P4c y los comandos de
pedidos: ahí puede operar solo en un salón asignado en `employee_halls` y no
oculto. Si el salón no existe responde 404 `HALL_NOT_FOUND`; si existe pero no
está asignado u oculto, 403 `HALL_FORBIDDEN`. El administrador conserva el
acceso a cualquier salón. La visibilidad se consulta justo antes del comando y
la regla es pura; el `UPDATE` transaccional se ejecuta después. Una
desasignación u ocultación simultánea se aplica en la siguiente petición, no
revoca la ya autorizada. JWT/DPoP inválidos siguen dando 401. El replay DPoP se
consume antes de comprobar rol, permiso o cuerpo, igual que en catálogo.

Los pedidos v1 se documentan en detalle en
[`features/orders/README.md`](features/orders/README.md). La creación sobre una
mesa libre devuelve 201 y ocupa la mesa; sobre una mesa con pedido abierto
devuelve 200 con el mismo pedido sin incrementar `ordersVersion`. Cada comando
efectivo (alta externa, línea, cantidad, entrega, traslado o cierre) bloquea
primero la fila `hall`, recalcula `waiting|eating|closed` e incrementa
`hall.orders_version` una sola vez. No-op, conflicto o rechazo no publican ni
incrementan versión. La proyección de productos se alimenta por AMQP y añadir
una línea no disponible responde 422 `PRODUCT_UNAVAILABLE`.

Pagos v1.1: `POST /orders/{id}/payments` acepta `{"method":"cash","amount":...}`
y rechaza sobrepago con 422 `PAYMENT_EXCEEDS_TOTAL`; un pago parcial publica
`order.payment_added`, el que cubre el total cierra el pedido y publica
`order.closed`. `POST /orders/{id}/close` cobra el resto con `paymentMethod`
obligatorio solo si hay pendiente (422 `PAYMENT_METHOD_REQUIRED`); un pedido
abierto con `remaining=0` (incluido total 0) se cierra como pagado, libera la
mesa y publica `order.closed`. Cerrar un pedido ya cerrado es idempotente sin
evento. La migración `0004` rellena con un pago `legacy` los pedidos cerrados
anteriores a v1.1.
`GET /halls/{id}/orders/history?limit=50&status=closed` lista pedidos por
`closed_at DESC, id DESC` cuando `status=closed` (valor por defecto) y por
`COALESCE(closed_at, opened_at) DESC, id DESC` con `status=waiting`, `eating` o
`all`. `limit` es 1..200 y por defecto 50; `status` inválido responde 400
`VALIDATION_ERROR`. La autorización es la del snapshot y cada pedido conserva
`items`, `payments`, `total`, `totalPaid` y `remaining`. El resumen
`GET /halls/{id}/orders/history/summary` es exclusivo de administrador y
devuelve los conteos `waiting`, `eating` y `closed` de todos los pedidos del
salón; un salón inexistente responde 404 `HALL_NOT_FOUND`. Todos los pagos y el cierre se ejecutan en una transacción que bloquea
hall, pedido y pagos, con un único `ordersVersion++` y un único evento.

Cuentas divididas v1.2: un pedido abierto sin pagos directos puede dividirse en
cuentas por productos (línea y cantidad entera) o por importe exacto. La suma de
subtotales no supera el total y `unassigned` muestra el resto. Con cuentas,
añadir/cambiar/quitar líneas responde 409 `ACCOUNTS_EXIST`; entregar y trasladar
siguen permitidos. El cobro de una cuenta aplica su subtotal (`totalPaid`), la
propina se registra aparte (`totalTip`) y el efectivo puede devolver cambio
(`tendered`/`change`); tarjeta y transferencia exigen exactitud. La última
cuenta cierra el pedido solo si `totalPaid == total`; si falta cubrir, `close`
responde 409 `ACCOUNTS_OPEN` o 422 `ACCOUNTS_INCOMPLETE` y no crea pagos. Los
pagos directos aceptan `tip?`/`tendered?` y rechazan sobrepasar el aplicado con
422 `PAYMENT_EXCEEDS_TOTAL`; con cuentas existentes responden 409
`ACCOUNTS_REQUIRED`. `accounts_changed` y `account_paid` se añaden a la lista
cerrada de eventos con el snapshot completo.

La consulta P3-5 `GET /api/v1/operation/halls/{id}/employees` es exclusiva de
administrador y devuelve solo ids (`{"userIds":[...]}`) ordenados de forma
ascendente, sin nombres ni datos de identidad: identidad vive en otra base. Un
mesero válido recibe 403 `ADMIN_REQUIRED`; un salón inexistente o un id mal
formado responde 404 `HALL_NOT_FOUND`. La lectura usa una transacción
REPEATABLE READ de solo lectura y una consulta paramétrica con scoping por
`hall_id`; no crea ni modifica filas.

P8 añade `GET /api/v1/operation/employees`, también exclusiva de administrador:
devuelve `{"employees":[{"userId":int,"hallIds":[int,...]}]}` agrupado por
usuario, con `userId` y `hallIds` únicos y ascendentes. Solo aparecen usuarios
con al menos una asignación. Es una lectura `REPEATABLE READ READ ONLY` de
`employee_halls`; no consulta identidad, no añade nombres y no modifica filas.
Las altas y bajas siguen siendo `POST`/`DELETE /halls/{id}/employees*`, de modo
que el cliente compone identidad y asignaciones y aplica diferencias con esos
comandos.

Los comandos parciales P4a aceptan al menos un campo de `x`, `y`, `width`,
`height`, `rotation` y una `version` opcional e informativa; una versión antigua
no produce conflicto. Solo se actualizan los campos enviados. La transacción
bloquea la fila de `hall` con `FOR UPDATE` antes de leer o escribir la mesa o
pared; todas las mutaciones de un salón siguen ese mismo orden (primero `hall`,
después la entidad) para no formar ciclos 40P01 con las escrituras
estructurales. Así, dos `PATCH` del mismo salón se aplican en orden y los de
salones distintos no se bloquean entre sí. `layout_version` sube exactamente una
vez por cambio efectivo en esa misma transacción; un no-op devuelve 200 con el
estado actual sin tocar versión ni `updated_at`, y `permissions_version` no
cambia. La respuesta es `{table|wall, layoutVersion}` y el scoping estricto
responde 404 `HALL_NOT_FOUND` o `TABLE_NOT_FOUND`/`WALL_NOT_FOUND` sin revelar
entidades de otro salón.

## Actividades administrativas (P7)

`GET /api/v1/operation/activities?limit=100` es exclusiva de administrador y
devuelve `{"activities":[{id,authorId,author,type,modification,hallId,createdAt}]}`
en orden `created_at DESC, id DESC`; `limit` es 1..100 y por defecto 100, y un
valor inválido responde 400 `VALIDATION_ERROR`. `createdAt` es RFC3339 UTC.
`author` sale de los claims `fullName` (fallback `username`, fallback
`Usuario #<id>`); un token sin esos claims sigue siendo válido.

El controlador registra una actividad después de confirmar cada mutación
efectiva de salón, empleado, layout o pedido, con textos en español y los tipos
`Salones`, `Empleados`, `Layout` y `Pedidos`. Un no-op, conflicto o rechazo no
deja fila. El registro es **best-effort**: la mutación ya está confirmada, un
fallo al insertar la actividad se captura, se registra sin secretos y no
cambia la respuesta ni se reintenta. La migración `0005_activity_log.sql` crea
`public.activity_log` (sin FK a identidad, que vive en otra base) y su índice
descendente. Los `PATCH` de geometría no generan actividad en este incremento.

## Eventos de operación (P4-events)

Cada mutación efectiva y ya confirmada publica un envelope JSON en el exchange
topic durable `prometeo.operation.events` del vhost `prometeo-operation-lab`,
con routing key `prometeo.operation.hall.<hallId>`:

```json
{"hallId":7,"layoutVersion":4,"permissionsVersion":2,"ordersVersion":9,
 "kind":"table.updated","entityId":42,"fields":{"x":12.5},
 "occurredAt":"2026-11-25T18:00:00Z"}
```

`kind` pertenece a la lista cerrada documentada en
[`features/events/README.md`](features/events/README.md), que incluye los siete
`order.*`. En ellos `entityId` es el `orderId` y `fields` contiene
`{"order":<pedido completo>}` con la misma forma que el snapshot. `fields` contiene solo
la geometría/identificador creado o las propiedades cambiadas por un `PATCH`;
en bajas y eventos de empleado puede ser `null`. `entityId` identifica mesa,
pared o grupo y es el `userId` en `employee.*`; en `hall.created`,
`hall.shown` y `hall.hidden` es `null`. `occurredAt` es RFC3339 UTC.

En Compose el servicio recibe `OPERATION_RABBITMQ_*` y
`OPERATION_PERMISSIONS_RABBITMQ_*` desde
`<PROMETEO_LOCAL_DIR>/rabbitmq/services.env` (0600), monta la CA del broker en
`/run/tls-rabbitmq/ca.crt`, se une a la red `messaging` y espera a RabbitMQ
saludable. El archivo lo genera `scripts/local/prepare_dev.py` de forma aditiva:
`operation.env` contiene ocho claves con los usuarios publisher, events, service
y realtime; `services.env` reutiliza sus secretos y añade los grupos de
operación y realtime. La topología y las credenciales se aprovisionan con
`provision_operation_amqp.py` después de arrancar PostgreSQL y RabbitMQ. Sin
ese archivo, Compose sigue renderizando y ambos consumidores quedan
deshabilitados.

La publicación ocurre **después** del COMMIT y solo si el cambio fue efectivo:
no se publica en no-ops idempotentes, conflictos ni peticiones rechazadas. No
hay outbox. Si conectar o confirmar falla, se registra un mensaje genérico sin
secretos, no se revierte lo persistido, no se devuelve error al cliente y no se
reintenta ese evento; la reparación es la recarga HTTPS. El publicador usa TLS
con CA y hostname verificados y no declara recursos del broker. La topología y
las ACL se aprovisionan con
[`scripts/local/provision_operation_amqp.py`](../../scripts/local/provision_operation_amqp.py)
y [`infrastructure/rabbitmq/operation_definitions.json`](../../infrastructure/rabbitmq/operation_definitions.json).

## Permisos de operación por AMQP (P5b-contract)

El servicio consume consultas puntuales de permiso por `(userId, hallId)` y
responde por correlación; es una RPC por suscripción, no un snapshot global ni el flujo de
eventos. Contrato exacto y límites en
[`features/permissions/README.md`](features/permissions/README.md).

- Vhost `prometeo-operation-lab`; cola ya provisionada
  `prometeo.operation.permissions.request.q`; reply por
  `prometeo.operation.permissions.<correlation_id>`.
- `AUTHORIZED` refleja únicamente la asignación en `employee_halls`; operación
  no conoce roles. El admin lo resuelve realtime con el JWT.
- `hidden` se informa, no se niega; un salón inexistente es `DENIED` con
  versiones 0 y un fallo de base/request inválido es `UNAVAILABLE` con
  versiones 0.
- Cuatro variables `OPERATION_PERMISSIONS_RABBITMQ_*` independientes del
  publicador de eventos; si faltan, el consumidor queda deshabilitado y HTTPS
  sigue funcionando. En Compose llegan por `services.env` con el usuario
  `prometeo_operation_service`; realtime consulta con
  `prometeo_operation_realtime` y ambos se generan/provisionan junto al
  publicador.
- Un hilo, una conexión/canal, TLS verificado, prefetch 1, ack manual, sin
  declarar recursos, sin reconexión automática y parada limpia.

## Construcción y pruebas

```sh
docker build --target test -t prometeo-operation:test services/operation
docker build -t prometeo-operation:local services/operation
sh services/operation/tests/run_isolated_postgres.sh prometeo-operation:test prometeo-operation-test-UNIQUE
```

Contexto **services/operation**, mismo perfil fijado que identidad/catálogo:
Drogon commit `3aae769cc405cf5abb9d477675c6430924f02c7c`, jwt-cpp commit
`e71e0c2d584baff06925bbb3aad683f677e4d498`, Debian bookworm / OpenSSL 3 /
JsonCpp / libpq. El parche de cabeceras DPoP duplicadas es el mismo.

CTest incluye seguridad, dominio, configuración, HTTP y saturación de cola.
`operation_postgres` devuelve **77/omitido** si falta
`OPERATION_TEST_DATABASE_URL`; no se presenta ese resultado como integración
verde. Para ejecutarlo se exige una base TLS **nueva, vacía y aislada**, con las
migraciones `database/postgres/migrations/operation` ya aplicadas:

```sh
OPERATION_TEST_DATABASE_URL='host=... dbname=prometeo_operation user=... sslmode=verify-full sslrootcert=...' \
  ctest --test-dir build -R operation_postgres --output-on-failure
```

Las pruebas de pedidos cubren dominio/HTTP (autorización admin/mesero, estados,
ocupación, traslado, cierre idempotente, producto no disponible, eventos y
`ordersVersion`), pagos v1.1 (parciales, suma, sobrepago, método obligatorio en
`close`, idempotencia, pedido cerrado, historial y límites), consumidor de
catálogo con enlace fake (válido, mal formado y reconexión) y PostgreSQL opt-in
(dos creaciones concurrentes sobre la misma mesa, mesa ocupada, cierre que
libera, pagos concurrentes que no sobrepasan el total, cierre exacto, historial
ordenado, snapshots y versiones). P7 añade pruebas HTTP del resumen
`waiting/eating/closed`, los filtros y límites del historial, el registro de
actividad efectiva frente a un no-op y el parseo de autor `fullName`/`username`/
`Usuario #<id>`. Las pruebas PostgreSQL opt-in cubren además el resumen, los
filtros del historial y la persistencia ordenada de `activity_log`. Las pruebas
PostgreSQL existentes cubren persistencia de alta, unicidad concurrente,
ocultación lógica, idempotencia de asignaciones, incrementos de
`permissions_version` solo ante cambios y `updated_at`. Para P3-5 cubren la
lectura de asignaciones ordenadas por id, el scoping por salón y la distinción
entre salón inexistente y lista vacía. Para P3-3b cubren
unicidad de identificador de mesa por salón, scoping por salón, conflictos de
enlace (409 `RESOURCE_IN_USE`), idempotencia, borrado de grupo con enlaces,
`layout_version` solo ante cambios efectivos y concurrencia de alta/enlace.
Para P4a cubren actualización de un campo y de varios, conservación de campos no
enviados, versión una sola vez por cambio, no-op estable, rotación en el límite
válido, scoping de mesa y pared, dos `PATCH` concurrentes al mismo salón sin
pérdidas ni incrementos duplicados y un `PATCH` a otro salón que progresa
mientras el primero está bloqueado. Para P4c cubren la visibilidad por usuario
asignado y oculto reutilizando el resumen del salón, y que la asignación se
refleja o desaparece para el mesero después de `assign_employee` y
`remove_employee`.

Las escrituras P3-3b parametrizan todas las consultas y usan transacción cuando
hay más de una sentencia; el alta y el borrado ajustan `layout_version` y
`updated_at` del salón en la misma transacción, sin tocar `permissions_version`
ni devolver versiones en la respuesta.

## Límites operativos

Dos workers de persistencia, 32 trabajos en espera, rechazo por saturación 503;
máximo dos conexiones libpq simultáneas por proceso. Timeout de conexión 5 s,
sentencia 5 s y bloqueo 3 s. HTTP: dos threads, cuerpo 64 KiB, 256 conexiones e
inactividad 30 s. Las conexiones se abren por operación y se cierran al terminar.
Las lecturas usan REPEATABLE READ READ ONLY y ordenan por `id`; las escrituras
usan transacciones con bloqueo de fila cuando comparan el valor anterior. El
replay DPoP se consume de forma atómica en `public.dpop_replays` de esta misma
base. No hay pool persistente, reintentos automáticos, consulta a identidad ni
verificación de existencia de usuarios asignados.
