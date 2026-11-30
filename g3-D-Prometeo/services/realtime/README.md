# Realtime (P5a/P5d/P5e)

Servicio C++/Drogon de tiempo real. Implementa el transporte WSS, el handshake
con DPoP, anti-replay local, la consulta de sesión a identidad, las
suscripciones por salón con permisos de operación, el consumo de eventos de
operación y revocaciones de sesión, la reconexión AMQP con backoff acotado, la
revisión periódica de permisos y el cierre por expiración del JWT.

Contrato normativo: [`docs/contratos/realtime.md`](../../docs/contratos/realtime.md).
Decisiones: [0004](../../docs/arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md).
Consulta de sesión: [identidad](../../docs/contratos/identidad.md#consulta-de-estado-amqp-p2b-laboratorio-verificado).
Permisos y eventos: [operación](../../docs/contratos/operacion.md).

## Alcance y límites

- Listener TLS directo para WSS; no pasa por el gateway HTTPS.
- Ruta fija `GET /api/v1/realtime`; sin token ni credenciales en la URL.
- JWT RS256 de identidad (`kid`, `iss`, 12 h, pares `admin/admin` y
  `operational/waiter`).
- Prueba DPoP ES256/P-256 ligada al JWT (`htm`, `htu`, `ath`, `jkt`, `jti`).
- Anti-replay local `(jkt, jti)` con TTL de antigüedad máxima más margen; se
  pierde al reiniciar y es por instancia.
- Consulta de estado de sesión a identidad por AMQP P2b; solo `ACTIVE` permite
  el uso de la conexión.
- `subscribe`/`unsubscribe` por salón (máximo 100 por conexión) y envío de
  eventos de un salón suscrito. El admin siempre se autoriza; el mesero exige
  `AUTHORIZED`, `assigned=true` y `hidden=false`. Sin respuesta de operación no
  se autoriza.
- Revisión de permisos cada 30 s por salón en un hilo de mantenimiento, con el
  mismo cliente P5b. Una denegación definitiva retira la suscripción y envía
  `HALL_FORBIDDEN`. Si la consulta falla (sin respuesta, timeout,
  `UNAVAILABLE` o error), la suscripción no se retira ni se cierra el WSS, pero
  queda suspendida: no recibe eventos y se avisa una sola vez con
  `PERMISSIONS_UNAVAILABLE`. Una revisión posterior que confirme permisos
  reanuda el envío; el admin sigue la misma regla.
- Consumo de eventos de operación y de revocaciones de sesión en hilos
  independientes con TLS, prefetch 1 y ack manual. Reintentan con backoff
  acotado de 1, 2, 4, 8, 16 y 30 s; al reconectar el consumidor de eventos
  vuelve a declarar su cola exclusiva y su binding. Las suscripciones WSS no
  se conservan, pero la caída del consumidor de operación suspende sus envíos
  protegidos con `PERMISSIONS_UNAVAILABLE`. Al restablecer consumo se audita por
  RPC cada suscripción antes de nuevas entregas; solo una confirmación fresca
  reanuda. Una auditoría iniciada antes de la caída no levanta la suspensión.
- El envelope de operación tiene ocho campos y exige `ordersVersion` entero
  positivo en todos los eventos, incluidos los de layout. La lista cerrada
  incluye los ocho `kind` de pedido v1.1 (`order.created`, `order.item_added`,
  `order.item_updated`, `order.item_removed`, `order.delivered`,
  `order.transferred`, `order.payment_added`, `order.closed`). Los `order.*` se
  enrutan por `hallId` como los de layout, con `entityId` igual al id del pedido
  y `fields.order` con el pedido completo; no añaden mensajes de protocolo ni
  cambian las reglas de retirada por `hall.hidden`/`employee.removed`. Realtime
  conserva y reenvía `ordersVersion` sin interpretarlo: la detección de huecos y
  la recarga por HTTPS son del cliente.
- Al alcanzar el `exp` del JWT se cierra la conexión con 4401 y se deja de
  reenviar eventos a esa conexión. No hay refresh.
- Sin identidad/RabbitMQ accesibles no se autoriza nada; se cierra 4401. Sin la
  configuración de operación, el servicio arranca pero toda suscripción falla
  con `UNAVAILABLE` y no consume eventos ni revocaciones.
- Sin snapshot inicial, replay de eventos, exactly-once, revocación inmediata
  ni registro multi-instancia. Los eventos y revocaciones perdidos durante una
  caída del consumidor no se recuperan. `employee.assigned`/`hall.shown` no
  autorizan por sí solos.
- En Compose se activa con el perfil `realtime` y publica solo loopback
  `127.0.0.1:${REALTIME_HTTPS_PORT:-9443}:8443`; el listener del contenedor es
  `8443` y no se publica por la interfaz LAN. Compose inyecta los dos grupos
  AMQP desde `<PROMETEO_LOCAL_DIR>/rabbitmq/services.env`.

## Estructura

| Ruta | Responsabilidad |
|---|---|
| `main.cpp` | Composición, configuración, listener TLS y arranque Drogon. |
| `config.*` | Validación de variables `REALTIME_*`. |
| `features/auth/` | JWT, DPoP, replay y orquestación del handshake. |
| `features/amqp/` | Transporte AMQP 0-9-1/TLS, enlace de consumidor y backoff acotado. |
| `features/identity/` | Contrato P2b, consulta de sesión y revocaciones reconectables. |
| `features/operation/` | Envelope y consumidor reconectable de eventos de operación. |
| `features/subscriptions/` | Permisos por salón, contrato RPC, registro WSS, auditoría a 30 s y mantenimiento. |
| `features/ws/` | Controlador WebSocket, mensajes, cierre y enrutado. |
| `tests/` | Seguridad, replay, contratos, suscripciones, configuración y WSS real. |

## Configuración

Obligatorias: `REALTIME_TLS_CERT_FILE`, `REALTIME_TLS_KEY_FILE`,
`REALTIME_JWT_PUBLIC_KEY_FILE`, `REALTIME_JWT_KEY_ID`,
`REALTIME_JWT_ISSUER`, `REALTIME_PUBLIC_ORIGIN`.

Opcionales: `REALTIME_LISTEN_ADDRESS` (`0.0.0.0`),
`REALTIME_LISTEN_PORT` (`8080`), `REALTIME_DPOP_MAX_AGE_SECONDS` (`60`),
`REALTIME_REPLAY_MARGIN_SECONDS` (`60`).

AMQP es todo o nada por grupo:

- `REALTIME_RABBITMQ_URL`, `REALTIME_RABBITMQ_USER`,
  `REALTIME_RABBITMQ_PASSWORD`, `REALTIME_RABBITMQ_TLS_CA`: estado de sesión y
  revocaciones en el vhost P2b.
- `REALTIME_OPERATION_RABBITMQ_URL`, `REALTIME_OPERATION_RABBITMQ_USER`,
  `REALTIME_OPERATION_RABBITMQ_PASSWORD`, `REALTIME_OPERATION_RABBITMQ_TLS_CA`:
  consulta de permisos y eventos en el vhost de operación.

Sin el grupo P2b el servicio arranca en modo sin identidad y rechaza todos los
handshakes. Sin el grupo de operación, los handshakes P2b siguen funcionando
pero las suscripciones responden `UNAVAILABLE` y no se consumen eventos ni
revocaciones: P5d se habilita como un todo. No hay modo de autorización por
ausencia.

En Compose los dos grupos se toman de
`<PROMETEO_LOCAL_DIR>/rabbitmq/services.env` (0600), la CA se monta en
`/run/tls-rabbitmq/ca.crt` y el certificado del listener en
`/run/tls/realtime.crt`/`.key` (SAN `realtime` y `localhost`). El grupo P2b usa
el usuario **client**: su ACL permite escribir el exchange request, leer la cola
reply y consumir la cola de revocaciones. El grupo de operación usa
`prometeo_operation_realtime`: su ACL permite escribir el exchange request de
permisos, leer su reply, leer eventos y declarar/leer/escribir su cola exclusiva
`prometeo.operation.realtime.*`. Si falta el archivo, el perfil `realtime` sigue
arrancando en modo degradado: sin P2b los handshakes cierran `4401`; sin el
grupo de operación las suscripciones no se autorizan y no hay eventos ni
revocaciones.

La tabla completa y los límites están en el [contrato](../../docs/contratos/realtime.md#configuración-realtime_).

## Compilación y pruebas

Build offline (sin descargas) usando una fuente local ya existente de
rabbitmq-c:

```sh
cmake -S . -B build -DBUILD_TESTING=ON \
  -DFETCHCONTENT_SOURCE_DIR_RABBITMQ_C=/ruta/a/rabbitmq-c \
  -DFETCHCONTENT_UPDATES_DISCONNECTED=ON
cmake --build build --parallel 2
ctest --test-dir build --output-on-failure
```

En un entorno con red, el `Dockerfile` fija Drogon, jwt-cpp y rabbitmq-c por
commit, igual que identidad/catálogo. CTest incluye `realtime_network`, que
levanta un listener TLS con certificado efímero, un cliente de identidad y un
cliente de permisos inyectados, y comprueba suscripción autorizada/denegada,
evento recibido, `unsubscribe`, cierre `4401` por revocación, retirada por
revisión periódica, suspensión con `PERMISSIONS_UNAVAILABLE` sin eventos y
reanudación al confirmar permisos, handshake con auditoría bloqueada y cierre
`4401` al alcanzar `exp`. `realtime_resilience` cubre con relojes y esperas
inyectables, sin sleeps reales, el backoff acotado, la redeclaración de
cola/binding al reconectar, la reanudación del consumo, la revisión a 30 s, la
suspensión sin retirada ante error de consulta, el aviso único, la reanudación
tras confirmar, la suspensión de admin y la expiración del JWT.

El E2E real aislado de P5d se ejecutó sobre un stack nuevo con imágenes locales:
login admin/mesero, `subscribed` con versiones, eventos `table.updated` reales,
denegación de mesero no asignado y de salón oculto, retirada por `hall.hidden` y
`employee.removed`, cierre `4401` solo de la sesión revocada por logout,
`UNAVAILABLE` con RabbitMQ detenido, restauración controlada y arranque
degradado sin grupos AMQP. Evidencia en `/tmp/opencode/p5d-integration/`, fuera
del repositorio. Las pruebas brokerless no sustituyen esa aceptación.

El consumidor acepta `entityId:null` en `hall.created`, `hall.shown` y
`hall.hidden`, como publica operación; el resto de `kind` exige entero positivo.
Todos los envelopes, también los de layout, exigen `ordersVersion` entero
positivo; el servicio lo conserva y lo reenvía en el mismo campo del mensaje
WSS. `hall.hidden` retira suscripciones **de meseros**, no de admin; lo mismo
aplica a `employee.removed` coincidente con el usuario. `hall.shown` se reenvía
conservando `entityId:null`.

P5e ejecutó CTest **7/7** en verde sobre el build CMake offline. La reconexión
real contra un broker caído y restaurado no se ejecutó en este incremento; las
pruebas inyectan el enlace y la espera. Evidencia en `/tmp/opencode/p5e/`, fuera
del repositorio.

Pedidos v1 amplió el envelope a ocho campos y ejecutó CTest **7/7** en verde con
el mismo build CMake offline y rabbitmq-c local. `realtime_subscriptions` cubre
el parseo de los siete `kind` de pedido, el rechazo de `ordersVersion`
ausente/0/negativo/no entero, el reenvío de `fields.order` y las reglas de
retirada sin cambios. `realtime_network` abre WSS real y comprueba que un
`order.created` llega a un admin y un mesero suscritos al mismo salón
conservando `ordersVersion`, y que los eventos de layout siguen reenviándose con
ese campo. Evidencia en `/tmp/opencode/orders-realtime/`, fuera del repositorio.

Pagos parciales v1.1 añadieron `order.payment_added` a la lista cerrada (23
`kind`). `realtime_subscriptions` cubre su parseo y reenvío conservando
`payments`, `totalPaid` y `remaining`, además de la regresión de los siete
`kind` anteriores; `realtime_network` comprueba que llega a admin y mesero
suscritos al mismo salón. CTest **7/7** en verde con el mismo build CMake
offline; evidencia en `/tmp/opencode/payments-realtime/`, fuera del
repositorio.
