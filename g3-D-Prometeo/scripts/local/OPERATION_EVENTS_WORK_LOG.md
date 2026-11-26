# P4-events — registro de trabajo

## Alcance

Implementados eventos de operación por RabbitMQ en `services/operation`, con
topología/provisión aisladas. Sin consumidores realtime, outbox, WSS, snapshot,
historial ni cambios en Compose, gateway, apps, documentación normativa,
migraciones o recursos P1/P2b.

Contrato aplicado: exchange topic durable `prometeo.operation.events` en vhost
`prometeo-operation-lab`, routing key `prometeo.operation.hall.<hallId>`,
envelope con `hallId`, `layoutVersion`, `permissionsVersion`, `kind`,
`entityId`, `fields` y `occurredAt` RFC3339 UTC. La lista cerrada de 15 `kind`
está en `services/operation/features/events/`.

## Diseño

- El puerto `Repository` devuelve versiones/entidad y `effective` tras el
  COMMIT; un no-op idempotente no publica.
- `HttpController` construye y publica el evento después de que el repositorio
  confirma, y solo en cambios efectivos.
- `AmqpEventPublisher` usa rabbitmq-c estático, TLS con CA y hostname
  verificados, confirmación positiva y un único escritor por canal. No declara
  exchange, colas ni bindings. Un fallo se registra sin secretos, no revierte ni
  se propaga al cliente; no reintenta ese evento.
- Con las cuatro variables `OPERATION_RABBITMQ_*` ausentes el publicador queda
  deshabilitado y HTTPS sigue funcionando. Si hay alguna, las cuatro son
  obligatorias y validadas como en identidad.
- `operation_definitions.json` solo declara vhost/exchange. La provisión crea
  `prometeo_operation_publisher` (write al exchange) y
  `prometeo_operation_events` (configure/read/write de colas realtime y read del
  exchange), sin tocar guest, P1, P2b ni recursos ajenos.

## Verificación

- Build offline con `docker run --network none` sobre una imagen local, usando
  fuente rabbitmq-c ya presente en la imagen y `FETCHCONTENT_SOURCE_DIR_...`.
- CTest: 8/8 (7 ejecutadas; `operation_postgres` omitido 77 sin variable).
- PostgreSQL real aislado: `run_isolated_postgres.sh`, exit 0, dos corridas.
- Provisión: 19 pruebas con transporte falso, dry-run offline y broker real
  aislado aplicado dos veces.
- E2E real: stack nuevo con puerto 19445, gateway→operación→PostgreSQL y
  RabbitMQ TLS; consumidor temporal fuera del repo en cola
  `prometeo.operation.realtime.test.*`. 35 escenarios HTTP y 24 eventos
  exactos, versiones y orden por salón verificados, sin eventos en no-ops,
  conflictos ni peticiones rechazadas.
- Broker detenido en el stack aislado: la escritura siguió devolviendo 201, el
  health siguió 200 y se registró un único mensaje genérico sin secretos.
- Recursos propios retirados; sin `prune`, `down -v`, instalaciones ni
  descargas. `git diff --check` sin errores. Sin commits ni staging.

Límites: no se implementan consumidores realtime ni WSS; la entrega no es
exactly-once y la reparación es la recarga HTTPS. La imagen Docker normal
obtiene rabbitmq-c por FetchContent; la verificación de este incremento se hizo
offline con una fuente local ya disponible. Los logs FATAL `shutdownWrite` de
Drogon al cerrar conexiones HTTPS son previos y ajenos a la publicación.

## P5b-contract — RPC AMQP de permisos

Añadido en `services/operation/features/permissions/` un consumidor de
consultas de permiso por `(userId, hallId)` con hilo propio, TLS, una conexión y
canal, prefetch 1, ack manual, publicación confirmada y sin reconexión. No
declara recursos. `AUTHORIZED` significa asignación en `employee_halls`;
operación no conoce roles y el admin lo resuelve realtime con su JWT. `hidden`
se informa y la decisión del waiter queda en realtime. Salón inexistente es
`DENIED` con versiones 0; request inválido o error de base es `UNAVAILABLE` con
versiones 0; una correlación no enrutable se ackea sin reply.

La topología añade request/reply y dos colas al mismo vhost, más los usuarios
`prometeo_operation_service` (read request.q, write reply) y
`prometeo_operation_realtime` (write request, read reply.q y eventos,
configure/read/write de colas realtime). El publicador y consumidor de eventos
existentes conservan sus ACL. El archivo de credenciales de provisión pasa a
ocho claves (cuatro usuarios) con las mismas garantías 0600, secretos distintos
y transporte por stdin.

Configuración independiente `OPERATION_PERMISSIONS_RABBITMQ_*`, todas o
ninguna; si faltan, solo se deshabilita el consumidor y HTTPS sigue igual.
Pruebas: parseo/serialización, decisión asignado/no asignado/oculto/inexistente/
`UNAVAILABLE`, request inválido, correlación no enrutable, fallo de publicación,
configuración y provisión aditiva. E2E real con stack aislado y cliente AMQP
temporal fuera del repo.
