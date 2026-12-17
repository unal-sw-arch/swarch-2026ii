# Tiempo real: contrato WSS, suscripciones y eventos (P5a/P5d/P5e/P6d)

**Estado: P5a, P5d y P5e implementados y commiteados en `services/realtime/`;
P6d implementa el transporte WSS nativo y la recuperación integrada en ambos
clientes Flutter.** Cubre transporte WSS directo, posesión DPoP en el upgrade,
anti-replay local, consulta de estado de sesión a identidad por AMQP,
suscripciones por salón con permisos de operación, eventos de operación,
reconexión AMQP con backoff acotado, comprobación periódica de permisos,
expiración del JWT, cierre de sockets por revocación de sesión y clientes
Flutter con cabeceras DPoP, reconexión acotada y reparación de estado por
HTTPS. La recuperación usa **snapshot versionado** (`/layout` con
`layoutVersion` y `permissionsVersion`) y `/versions`; **no** implementa replay
de eventos, exactly-once ni historial. Outbox está descartado definitivamente y
la revocación global de JWT queda fuera de alcance.

Normativa relacionada: [decisión 0004](../arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md),
[contrato de identidad](identidad.md) y [arquitectura de tiempo real](../arquitectura/tiempo_real.md).
Los contratos de permisos y eventos pertenecen a [operación](operacion.md).

## Transporte

- El cliente Flutter Linux abre **WSS directo al servicio realtime**, no al
  gateway HTTPS. NGINX no participa en este handshake.
- Listener TLS del servicio. Certificado, clave y puerto son configuración
  explícita; la CA del broker es independiente del certificado del listener.
- Ruta fija del upgrade: `GET /api/v1/realtime`.
- El origen externo se configura con `REALTIME_PUBLIC_ORIGIN`, por ejemplo
  `wss://localhost:9443` o `wss://prometeo.home.arpa:9443`. No se confía en
  `Host` ni en `Forwarded`.
- **No se admite token, prueba, `sid` ni credencial en la URL ni en query
  string.** Una petición con query string se rechaza.
- En Compose el listener se publica en
  `${REALTIME_HTTPS_BIND:-127.0.0.1}:${REALTIME_HTTPS_PORT:-9443}:8443`.
  `prepare_dev.py` usa `127.0.0.1` si el primer host es loopback y `0.0.0.0`
  si es una IP/DNS LAN, de modo que otros dispositivos pueden abrir WSS directo.
  El gateway no participa en el handshake.

## Handshake

El upgrade HTTP incluye exactamente estas credenciales:

```text
GET /api/v1/realtime HTTP/1.1
Host: <host>
Upgrade: websocket
Connection: Upgrade
Authorization: DPoP <JWT RS256>
DPoP: <prueba ES256>
```

Una cabecera `Authorization` con otro esquema, ausente, repetida o no
interpretable se rechaza. El esquema aceptado se escribe `DPoP `.

### JWT de acceso

Se valida localmente, sin introspección de token:

- Firma RS256 con la clave pública configurada (`REALTIME_JWT_PUBLIC_KEY_FILE`).
- `typ` `JWT`, `kid` igual a `REALTIME_JWT_KEY_ID`, `iss` igual a
  `REALTIME_JWT_ISSUER`.
- `iat <= ahora < exp` y `exp - iat = 43200` segundos (12 h), sin refresh.
- `sub` entero positivo canónico, `username` y `fullName` no vacíos, `sid`
  base64url canónico de 32 bytes (43 caracteres) y `cnf.jkt` base64url de 32
  bytes.
- Solo los pares `aud`/`role` aprobados:
  `admin`/`admin` (cliente administrativo) y `operational`/`waiter`
  (cliente operativo). Cualquier otra combinación se rechaza.

El servicio no emite tokens ni claves. La clave privada RS256 nunca se monta en
realtime.

### Prueba DPoP

La prueba es un JWS `ES256` con curva P-256, `typ` `dpop+jwt` y `jwk` público
en la cabecera:

- Se rechazan JWK con miembros privados (`d`, `p`, `q`, etc.), firmas
  alteradas, algoritmos distintos, `crit`/`b64` y claves inválidas.
- `htm` es `GET`.
- `htu` es exactamente `REALTIME_PUBLIC_ORIGIN` + `/api/v1/realtime`, sin query
  ni fragmento. No se usa el `Host` recibido.
- `ath` es SHA-256 del JWT presentado, base64url sin padding.
- `iat` no futuro y con antigüedad máxima `REALTIME_DPOP_MAX_AGE_SECONDS`
  (desarrollo: 60 s; no es un SLO).
- `jti` no vacío, de hasta 256 caracteres.
- La huella RFC 7638 del `jwk` debe coincidir con `cnf.jkt` del JWT.

### Orden y resultado

1. Validación criptográfica del JWT.
2. Validación criptográfica de la prueba DPoP.
3. Consumo anti-replay local de `(jkt, jti)`.
4. Consulta de estado de la sesión a identidad por AMQP.
5. Solo `ACTIVE` con datos coincidentes permite usar la conexión. La conexión
   aceptada no recibe un mensaje de bienvenida ni un snapshot de salones.

Cualquier fallo de los pasos 1–4 termina el upgrade ya aceptado con el código
WSS **4401** y sin razón ni cuerpo que exponga el motivo. Identidad o RabbitMQ
inaccesibles, con timeout o con respuesta no `ACTIVE` también se rechazan; nunca
se autoriza por ausencia de respuesta.

## Anti-replay

- Guarda en memoria por instancia con clave `(jkt, jti)`.
- La entrada caduca en `iat + antigüedad máxima + margen`, con margen por
  defecto `REALTIME_REPLAY_MARGIN_SECONDS=60`.
- Una prueba repetida dentro de la ventana se rechaza; una prueba caducada se
  purga. La capacidad es acotada y, al agotarse, falla cerrado.
- **Límite:** la guarda se pierde al reiniciar y no se comparte entre
  instancias. Multi-instancia, persistencia y coordinación quedan pendientes.
  Un despliegue con varias réplicas debe resolverlo antes de considerarse
  protegido frente a replay entre réplicas.

## Consulta de estado a identidad (AMQP P2b)

Después de validar JWT y DPoP, realtime consulta el estado de la sesión; no
valida el JWT en identidad. Se reutiliza el contrato P2b de
[identidad](identidad.md#consulta-de-estado-amqp-p2b-laboratorio-verificado):

| Elemento | Valor |
|---|---|
| Exchange request (`direct`) | `prometeo.p2b.session.request` |
| Routing key | `prometeo.p2b.session.query` |
| Cola request | `prometeo.p2b.session.request.q` |
| Exchange reply (`topic`) | `prometeo.p2b.session.reply` |
| Cola reply | `prometeo.p2b.session.reply.q` |
| Routing de reply | `prometeo.p2b.session.<correlation_id>` |

Request (propiedad AMQP `correlation_id` y cuerpo con la misma correlación):

```json
{"sid":"<SID>","correlation_id":"<id>"}
```

La correlación se genera con 16 bytes CSPRNG en base64url (22 caracteres). Se
exige contenido `application/json`, correlación enrutable y coincidencia entre
propiedad y cuerpo. La respuesta se acepta solo si la correlación coincide y el
estado es `ACTIVE` con:

```json
{"correlation_id":"<id>","status":"ACTIVE","user_id":7,"username":"waiter","client":"operational","expires_at":200}
```

Además de `ACTIVE`, realtime exige que `user_id`, `username` y `client`
coincidan con el JWT, y que `expires_at` sea el mismo `exp` firmado y futuro.
`INVALID_SESSION`, `INVALID_REQUEST`, `UNAVAILABLE`, timeout, error de
transporte, TLS o configuración => rechazo 4401.

- TLS AMQP con verificación de certificado y hostname, sin mTLS. URL `amqps://`,
  usuario y contraseña explícitos, CA legible al arrancar.
- Cada consulta usa límites técnicos de 5 s para apertura/handshake/RPC/confirm
  y un máximo de espera de reply de 5 s. No es un deadline global ni un SLO.
- La cola reply es compartida tal como define P2b. P5a asume una sola instancia
  y no acredita multiplexación entre consumidores; si otra instancia consume la
  respuesta, esta se pierde y el handshake se rechaza. La topología de
  producción y el reply privado quedan pendientes.
- Si faltan las cuatro variables `REALTIME_RABBITMQ_*`, AMQP queda deshabilitado:
  el listener arranca pero **todos** los handshakes se cierran con 4401. No hay
  modo de autorización sin identidad.
- El E2E real realtime→identidad→RabbitMQ de P5a se ejecutó en el incremento de
  integración. El consumo AMQP real de eventos/revocaciones de P5d no se ha
  ejecutado aquí y no se declara verificado.

## Mensajes WSS

Solo texto JSON, máximo 4096 bytes. El protocolo de cliente es estricto: claves
desconocidas, claves duplicadas, tipos distintos, JSON inválido o contenido
sobrante producen `INVALID_MESSAGE`.

| Cliente | Servidor |
|---|---|
| `{"type":"ping"}` | `{"type":"pong"}` |
| `{"type":"subscribe","hallId":N}` | `{"type":"subscribed","hallId":N,"layoutVersion":L,"permissionsVersion":P}` |
| `{"type":"unsubscribe","hallId":N}` | `{"type":"unsubscribed","hallId":N}` |
| — | `{"type":"event","event":{...}}` para eventos de un salón suscrito |
| — | `{"type":"error","error":"PERMISSIONS_UNAVAILABLE"}` una sola vez al suspender una suscripción existente por no poder confirmar permisos |
| mensaje inválido o tipo desconocido | `{"type":"error","error":"INVALID_MESSAGE"}` / `"UNKNOWN_TYPE"` / `"MESSAGE_TOO_LARGE"` |

`hallId` es entero positivo. Un marco binario recibe `INVALID_MESSAGE`. Los
errores de mensaje o suscripción no cierran la conexión por sí solos; los fallos
de handshake y la revocación de sesión sí. `PERMISSIONS_UNAVAILABLE` tampoco
cierra el WSS: la suscripción queda suspendida hasta la siguiente revisión.

## Suscripciones y permisos (P5d/P5e)

`subscribe` consulta **por cada suscripción** el contrato P5b de
[operación](operacion.md#consulta-amqp-de-permisos-p5b), no un snapshot global:

- Vhost `prometeo-operation-lab`; request
  `{"correlation_id":"...","userId":7,"hallId":1}` con la misma correlación en
  la propiedad AMQP; reply
  `{"correlation_id","status","hallId","assigned","hidden","layoutVersion","permissionsVersion"}`.
- La consulta tiene un límite técnico de 5 s y no declara recursos.
- **Admin:** siempre autorizado una vez recibida una respuesta válida; no
  depende de `status`, `assigned` ni `hidden`, pero necesita la respuesta para
  conocer `layoutVersion` y `permissionsVersion`.
- **Mesero:** autorizado solo con `status=AUTHORIZED`, `assigned=true` y
  `hidden=false`. `DENIED` u `hidden=true` producen `HALL_FORBIDDEN`.
- `UNAVAILABLE`, timeout, error de transporte o ausencia de respuesta producen
  `UNAVAILABLE` y **no** autorizan, tampoco para admin.
- Volver a suscribirse al mismo salón es idempotente: se vuelve a consultar y
  se devuelven las versiones actuales.
- `unsubscribe` es idempotente y no consulta permisos.
- Máximo **100 salones distintos por conexión**. Superarlo devuelve
  `TOO_MANY_SUBSCRIPTIONS`; el límite se comprueba antes de consultar.

Los permisos se evalúan al suscribir y se **revisan cada 30 s** por cada salón
suscrito con el mismo cliente de permisos P5b (P5e):

- La revisión corre en un hilo de mantenimiento propio; nunca en el hilo WSS.
  Primero toma una copia de las suscripciones bajo el mutex del registro y
  después consulta operación fuera de él.
- Si la respuesta es una denegación definitiva para el mesero (no asignado,
  `hidden=true` o `DENIED`) se retira esa suscripción y se envía
  `{"type":"error","error":"HALL_FORBIDDEN"}` sin cerrar el WSS.
- **Suspensión ante incoherencia (decisión 0004):** si la consulta falla (sin
  respuesta, timeout, `UNAVAILABLE`, error de transporte) **no** se retira la
  suscripción ni se cierra el WSS, pero esa suscripción queda **suspendida**:
  deja de recibir eventos hasta que una revisión posterior confirme permisos.
  Se envía una sola vez
  `{"type":"error","error":"PERMISSIONS_UNAVAILABLE"}`; las siguientes
  auditorías fallidas no repiten el aviso.
- **Recuperación:** en la siguiente revisión (cada 30 s), una respuesta válida
  `AUTHORIZED` con `assigned=true` y `hidden=false`, **con el consumidor de
  eventos conectado**, reanuda el envío de forma silenciosa. No se envía un
  mensaje de restauración para no ampliar el protocolo de servidor que consumen
  los clientes actuales.
- **Denegación definitiva:** si la revisión confirma `DENIED`, no asignado u
  oculto, se retira la suscripción y se envía `HALL_FORBIDDEN` como antes,
  incluso si estaba suspendida.
- El admin sigue la misma regla P5d: una respuesta válida siempre lo autoriza y
  no depende de `status`, `assigned` ni `hidden`. Una consulta fallida también
  suspende su suscripción hasta confirmar; nunca se retira por el fallo.
- Una resincronización explícita (`subscribe` al mismo salón) que obtenga una
  respuesta válida reanuda la suscripción suspendida **solo si el consumidor de
  eventos está conectado**. `unsubscribe` la elimina.
- Una suscripción nueva no recibe eventos anteriores. La revisión periódica no
  crea suscripciones ni recupera eventos perdidos.

### Caída del consumidor de eventos AMQP

La pérdida de la conexión o del consumo de eventos no debe dejar suscripciones
aparentemente coherentes mientras ya no llegan eventos.

- Al perderse el consumidor, **todas** las suscripciones existentes quedan
  suspendidas con el aviso ya definido `PERMISSIONS_UNAVAILABLE`, una sola vez
  por transición; no se añade un mensaje nuevo ni se cierra el WSS.
- Mientras el consumidor está caído, ni una nueva `subscribe` ni una auditoría
  periódica que responda `AUTHORIZED` levantan la suspensión: no hay
  reanudación silenciosa solo por transporte.
- Al restablecerse el consumo, el servicio **audita por RPC cada suscripción
  antes de la primera entrega nueva**. Solo una confirmación fresca reanuda; un
  resultado no confirmado conserva la suspensión hasta la siguiente revisión.
- Cada transición incrementa una generación; una auditoría iniciada antes de la
  caída no puede reanudar al volver el consumidor. Los eventos publicados
  durante la caída no se recuperan (sin replay ni backlog).
- Los clientes reparan el estado por HTTPS+versiones y vuelven a suscribirse;
  el servidor no envía un mensaje de restauración.

### Eventos de operación

Realtime consume el exchange existente
`prometeo.operation.events` del vhost `prometeo-operation-lab`:

- Exchange `topic` durable; routing key `prometeo.operation.hall.<hallId>`.
- Cola propia **exclusiva y efímera** `prometeo.operation.realtime.<instancia>`
  con binding `prometeo.operation.hall.*`. El servicio declara solo esa cola y
  su binding; no declara exchanges ni otras colas.
- Un hilo con TLS, prefetch 1, ack manual y timeout de poll de 1 s. Un evento
  mal formado se descarta con ack.
- **Reconexión automática (P5e):** si la conexión o el consumo fallan, el mismo
  hilo reintenta con backoff exponencial acotado de 1, 2, 4, 8, 16, 30, 30… s.
  No hay reintento inmediato en bucle. Antes de consumir de nuevo vuelve a
  declarar su cola exclusiva y su binding en la conexión nueva.
- La reconexión del consumidor no altera las suscripciones del cliente: viven
  en memoria. La pérdida suspende todas y la restauración exige la auditoría
  fresca descrita arriba antes de reanudar entregas. Los eventos publicados
  mientras el consumidor estaba caído no se recuperan; no hay replay ni
  exactly-once.
- El envelope se reenvía como `{"type":"event","event":{...}}` a las conexiones
  suscritas a ese `hallId`; los eventos sin suscriptores se ignoran.
- `hall.hidden`: **solo retira la suscripción de los meseros** y les envía
  `{"type":"error","error":"HALL_FORBIDDEN"}` sin cerrar el WSS. El admin
  conserva la suscripción al salón oculto, sigue indexado y recibe sus eventos
  posteriores.
- `employee.removed` con `entityId` igual al `userId` de la conexión: retira
  solo la suscripción a ese salón de ese mesero y envía `HALL_FORBIDDEN`. No
  retira al admin por coincidencia de usuario.
- `employee.assigned` y `hall.shown` se reenvían si ya había suscripción, pero
  **no** crean una suscripción nueva ni autorizan por sí solos. En el admin
  provocan recarga/reparación por HTTPS, no una retirada inferida.
- Un `403`/`404` de lectura autorizada (layout o versions) sí limpia la
  selección del cliente y refresca su lista; la retirada por evento solo aplica
  reglas de mesero.

## Cliente Flutter/WSS (P6d)

Ambos clientes incluyen un transporte nativo en
`lib/services/realtime_api/` (cliente, modelos, errores y README). No contiene
UI ni estado de aplicación y no añade dependencias.

- `RealtimeClient.connect(token)` obtiene cabeceras nuevas con
  `IdentityClient.authenticationHeaders`, que reutiliza la clave y el reloj de
  la instalación y devuelve solo `Authorization: DPoP <JWT>` y `DPoP: <prueba>`.
  Después abre `GET /api/v1/realtime` con `dart:io WebSocket.connect`. La prueba
  firma `htm=GET` y `htu = wss://<host>/api/v1/realtime`; el token no se envía
  en la URL ni en query.
- El origen se lee de `REALTIME_PUBLIC_ORIGIN` (por defecto
  `wss://localhost:9443`) y se valida como `wss`, sin path, query, fragmento ni
  credenciales. El cliente administrativo usa `adminIdentity` y el operativo
  `clientIdentity`, sin duplicar almacén ni sesión.
- TLS conserva la verificación: si se compila `PROMETEO_CA_CERT_BASE64`, el
  socket usa un `HttpClient` con esa CA explícita; nunca se desactiva la
  validación.
- `subscribe(hallId)` y `unsubscribe(hallId)` envían exactamente
  `{"type":"subscribe","hallId":N}` y `{"type":"unsubscribe","hallId":N}`. Las
  confirmaciones llegan como `subscribed`/`unsubscribed`; no hay espera
  bloqueante dentro del método.
- El parser es estricto: solo acepta `subscribed`, `unsubscribed`, `event`,
  `error` y el `pong` del contrato, con claves y tipos exactos, texto máximo de
  4096 bytes y sin marcos binarios. Una violación produce un
  `RealtimeProtocolException` tipado y no cierra el socket; el cliente no envía
  `ping` propio.
- Los cierres se propagan como `RealtimeClose` con `code`, `reason` y
  `RealtimeCloseKind`: `4401` es `authentication`, `4403` `forbidden`, `4408`
  `timeout`, `1012` `restart`, `1000`/`1001` normal y el resto `transport`.
- **Reconexión y recuperación (P6d recuperación):** el transporte en sí no
  reconecta ni guarda estado. El controlador de `operation_reads` de cada
  cliente reconecta con backoff **1, 2, 4, 8, 16, 30, 30… s**, obtiene un DPoP
  nuevo por handshake, re-suscribe el salón vigente y solo declara «en vivo»
  tras `subscribed` y convergencia del snapshot. `4401` o el `exp` local del JWT
  detienen reintentos y polling y piden iniciar sesión, sin refresh silencioso.
- **Reparación:** el snapshot versionado se lee por HTTPS al abrir, tras
  `subscribed` y cada 30 s mientras el salón esté visible; un hueco o un evento
  perdido se repara con `/layout`, nunca con replay. `PERMISSIONS_UNAVAILABLE`
  oculta los datos protegidos (y cualquier editor abierto) hasta validar
  `/versions`, snapshot y nueva suscripción. Un `403`/`404` de lectura limpia la
  selección y refresca la lista. Los callbacks de sockets obsoletos se
  descartan y un conector que termina tras `dispose` se cierra sin instalarse.
- **Límites del cliente:** no hay heartbeat propio, buffering duradero ni
  historial; es solo nativo (`dart:io`), no web. La UI Linux renderizada y
  Android no forman parte de esta aceptación.

## Revocación de sesión (P5d/P5e)

Realtime consume la cola preprovisionada del vhost P2b con las mismas cuatro
variables `REALTIME_RABBITMQ_*`:

- Cola `prometeo.identity.session.revoked.q`, binding
  `prometeo.identity.session.revoked`, envelope
  `{"sid","userId","client","revokedAt"}` de [identidad](identidad.md#evento-de-revocación-de-sesión-p5c).
- Hilo propio con TLS, prefetch 1, ack manual y sin declarar recursos.
- **Reconexión automática (P5e):** ante un fallo vuelve a consumir la cola
  preprovisionada con el mismo backoff acotado de 1…30 s; no declara recursos.
- Al recibir un `sid`, se comparan **exactamente** las sesiones de las
  conexiones registradas y se cierran con **4401**. No se cierran otras
  sesiones ni se afectan handshakes nuevos.
- Un fallo del consumidor, del broker o un evento perdido no cierra el socket:
  la revocación por evento es de mejor esfuerzo. Las revocaciones perdidas
  durante una caída no se recuperan. La fuente de verdad sigue siendo identidad;
  un handshake nuevo con el `sid` revocado se rechaza al consultar `ACTIVE`.
- **Revocación global de JWT: fuera de alcance.** Se conserva la revocación
  individual persistida en identidad y el cierre de los WSS de esa sesión. DPoP
  prueba posesión, pero no impide usar un par token+clave robado hasta `exp`;
  ese límite se acepta en el catálogo y no se convierte en trabajo pendiente.

## Expiración del JWT (P5e)

La conexión vive como máximo hasta el `exp` firmado del JWT que autorizó su
handshake. No hay refresh ni renovación dentro del WSS.

- El registro guarda `expires_at` por conexión. El hilo de mantenimiento revisa
  la expiración cada segundo y cierra con **4401** toda conexión cuyo
  `expires_at <= ahora`.
- Un evento de operación que llegue después de `exp` no se reenvía a esa
  conexión: la comprobación de expiración se aplica también antes del enrutado.
- El cierre por expiración no incluye razón ni detalle interno. La sesión debe
  volver a autenticarse con un JWT nuevo por el handshake, con su propia prueba
  DPoP y consulta de estado; eso queda fuera de este incremento.

## Códigos de cierre WSS

| Código | Uso |
|---|---|
| `4401` | Autenticación fallida: JWT, DPoP, replay, sesión no `ACTIVE`, identidad/RabbitMQ no disponibles. También cierre por evento de revocación de sesión y por alcanzar el `exp` del JWT. |
| `4403` | Permisos insuficientes. Reservado; las denegaciones de suscripción se informan con `error`, no cerrando el socket. |
| `4408` | Timeout de la conexión o de una operación protegida. Reservado. |
| `1012` | Reinicio del servicio. Reservado. |

El cierre 4401 no incluye razón ni detalle interno; los logs no registran
tokens, pruebas DPoP, `sid`, cuerpos AMQP ni credenciales.

## Configuración (`REALTIME_*`)

| Variable | Obligatoria | Función |
|---|---|---|
| `REALTIME_TLS_CERT_FILE`, `REALTIME_TLS_KEY_FILE` | sí | Certificado y clave del listener WSS. |
| `REALTIME_JWT_PUBLIC_KEY_FILE` | sí | Clave pública RSA del emisor de identidad. |
| `REALTIME_JWT_KEY_ID` | sí | `kid` esperado. |
| `REALTIME_JWT_ISSUER` | sí | `iss` esperado. |
| `REALTIME_PUBLIC_ORIGIN` | sí | Origen `wss://host[:puerto]` externo, sin path ni barra final. |
| `REALTIME_LISTEN_ADDRESS` | no | Dirección del listener; por defecto `0.0.0.0`. |
| `REALTIME_LISTEN_PORT` | no | Puerto TLS; por defecto `8080`. |
| `REALTIME_DPOP_MAX_AGE_SECONDS` | no | Antigüedad máxima de la prueba; por defecto `60`, rango 1–3600. |
| `REALTIME_REPLAY_MARGIN_SECONDS` | no | Margen del anti-replay; por defecto `60`, rango 0–3600. |
| `REALTIME_RABBITMQ_URL` | condicional | URL `amqps://` con vhost P2b, sin query/fragmento. |
| `REALTIME_RABBITMQ_USER`, `REALTIME_RABBITMQ_PASSWORD` | condicional | Credenciales explícitas, sin reutilizar `guest`. |
| `REALTIME_RABBITMQ_TLS_CA` | condicional | CA de RabbitMQ legible al arrancar. |
| `REALTIME_OPERATION_RABBITMQ_URL` | condicional | URL `amqps://` con vhost de operación. |
| `REALTIME_OPERATION_RABBITMQ_USER`, `REALTIME_OPERATION_RABBITMQ_PASSWORD` | condicional | Credenciales del usuario `prometeo_operation_realtime`. |
| `REALTIME_OPERATION_RABBITMQ_TLS_CA` | condicional | CA de RabbitMQ legible al arrancar. |

Cada grupo de cuatro variables AMQP es todo o nada. Si se proporciona alguna,
faltar otra o ser inválida impide arrancar. La matriz de disponibilidad es:

| P2b | Operación | Handshakes | Suscripciones | Eventos | Revocaciones |
|---|---|---|---|---|---|
| ausente | ausente | rechazados 4401 | `UNAVAILABLE` | no | no |
| presente | ausente | permitidos | `UNAVAILABLE` | no | no |
| ausente | presente | rechazados 4401 | sin conexión aceptada | no | no |
| presente | presente | permitidos | según permisos | sí | sí |

P5d se habilita como un todo con el grupo de operación: sin él, el servicio se
comporta como P5a aunque P2b esté presente.

**Límites de configuración:** Compose y `scripts/local` ya generan las cuatro
variables `REALTIME_OPERATION_RABBITMQ_*` y `services.env` las inyecta; el
perfil `realtime` habilita suscripciones, eventos y revocaciones cuando ese
archivo está presente. Sin él, arranca degradado y rechaza handshakes.

## Límites explícitos

- Hay snapshot versionado por HTTPS (`/layout` + `/versions`), no replay de
  eventos, exactly-once ni orden global. Los eventos pueden perderse si el
  broker, la conexión del consumidor o el cliente fallan; la reparación es
  recargar por HTTPS. **Outbox está descartado definitivamente**, no es una
  mejora futura ni un pendiente.
- Los permisos se evalúan al suscribir y se revisan cada 30 s por salón. Una
  desasignación u ocultación **de un mesero** se retira en la siguiente revisión
  o al recibir `employee.removed`/`hall.hidden`; no hay promesa de latencia menor
  de 30 s. El admin conserva ocultos y no se retira por esas reglas. Una consulta
  fallida o una caída del consumidor mantiene la suscripción pero la suspende: no
  se reenvían eventos ni se cierra el WSS, y se avisa una sola vez con
  `PERMISSIONS_UNAVAILABLE` hasta una auditoría fresca con consumidor conectado.
- La revocación de sesión por evento es de mejor esfuerzo y no inmediata. Si el
  broker falla o el evento se pierde, el WSS permanece abierto hasta que el
  cliente cierre o expire el JWT. La reconexión reanuda el consumo, pero no
  recupera revocaciones perdidas.
- El registro de suscripciones es en memoria y por instancia. No se comparte
  entre réplicas. La cola de revocaciones es compartida: con varias réplicas,
  cada evento cierra solo los sockets de la instancia que lo consume. La
  coordinación multi-instancia queda pendiente.
- La cola de eventos es exclusiva y efímera: no acumula backlog para una
  instancia caída ni permite replay tras reinicio. La reconexión solo reanuda el
  consumo desde el momento en que el broker vuelve a aceptar la conexión.
- Sin topología RabbitMQ de producción ni DLQ. **Sin outbox (descartado
  definitivamente).** La reconexión y el backoff son locales al consumidor; no
  garantizan entrega, orden ni exactly-once. Sin multiplexación acreditada de la
  cola reply compartida de identidad. Una respuesta tardía puede quedar en la
  cola y ser drenada por una consulta posterior.
- La consulta de permisos de una suscripción puede ocupar el hilo de Drogon
  hasta 5 s; la revisión periódica usa el mismo cliente en su propio hilo y no
  hay cola de trabajos ni deadline global.
- El cierre por expiración depende del hilo de mantenimiento (revisión de 1 s),
  de modo que el socket puede tardar hasta ~1 s en cerrarse tras `exp`; aun así
  no se le reenvían eventos con `exp` alcanzado.
- Las features de operación de ambos clientes integran suscripción, reconexión y
  reparación; el transporte en sí sigue sin heartbeat propio ni buffering
  duradero y es solo nativo (`dart:io`), no web. No hay aceptación de UI Linux
  renderizada ni Android. La verificación de convergencia con dos clientes
  reales se registra en el plan, no se deduce del contrato.

## Verificación realizada

- Build CMake offline sin red dentro de una imagen existente, con la fuente de
  rabbitmq-c ya presente mediante `FETCHCONTENT_SOURCE_DIR_RABBITMQ_C` y
  `FETCHCONTENT_UPDATES_DISCONNECTED=ON`.
- CTest **7/7** en verde: `realtime_security`, `realtime_replay`,
  `realtime_identity_contract`, `realtime_subscriptions`, `realtime_config`,
  `realtime_network` y `realtime_resilience`.
- `realtime_subscriptions` cubre la decisión admin/mesero (asignado, oculto,
  `DENIED`, `UNAVAILABLE`), el contrato de permisos, el límite de 100, el
  enrutado por `hallId`, la retirada de meseros por
  `employee.removed`/`hall.hidden`, la conservación e indexación del admin, la
  comparación exacta de `sid`, el parseo estricto de mensajes y de los
  envelopes de evento/revocación.
- `realtime_network` abre WSS real con TLS efímero y clientes de identidad y
  permisos inyectados; comprueba handshake aceptado, 4401 sin credenciales,
  prueba inválida, replay, `ping`/`pong`, suscripción admin/mesero
  autorizada/denegada/oculta/`UNAVAILABLE`, evento recibido, `unsubscribe`
  idempotente, retirada de meseros por `hall.hidden`/`employee.removed`,
  conservación del admin y cierre 4401 por revocación. P5e añade WSS real para
  retirada por revisión periódica, suspensión con `PERMISSIONS_UNAVAILABLE` sin
  eventos, reanudación tras confirmar permisos, handshake y `ping` con una
  auditoría bloqueada y cierre 4401 al alcanzar `exp`. La recuperación añade un
  WSS real que pierde el consumidor: aviso único, suspensión aunque una
  auditoría responda bien, imposibilidad de reanudar solo por reconectar y
  reanudación tras la auditoría fresca.
- `realtime_resilience` cubre, con relojes y esperas inyectables y sin sleeps
  reales: backoff 1, 2, 4, 8, 16 y 30 s acotado; reconexión que vuelve a
  declarar cola exclusiva y binding y reanuda el consumo; reconexión de
  revocaciones sin declarar recursos; revisión de permisos a los 30 s
  avanzando el reloj; retirada solo ante denegación definitiva; suspensión por
  `nullopt`/`UNAVAILABLE` con aviso único y sin eventos; reanudación al
  confirmar; admin suspendido igual y conservado; expiración sin reenvío y
  cierre 4401.
- Mutaciones de prueba sobre la decisión, el límite, el enrutado, la
  comparación de `sid`, el backoff, la reconexión, la revisión periódica, la
  suspensión y la expiración hacen fallar las pruebas correspondientes; la
  evidencia está fuera del repositorio (`/tmp/opencode/p5e/`).
- El consumo AMQP real de eventos y revocaciones se ejecutó en la integración
  P5d con broker y servicios reales. La reconexión automática no se ha
  ejecutado contra un broker real: las pruebas simulan el enlace caído y la
  reconexión, y no sustituyen esa aceptación.
- Operación ejecutó **10/10** CTest con PostgreSQL nuevo, incluidas las pruebas
  HTTP de `/versions` y la transacción `REPEATABLE READ` con un PATCH
  concurrente y barreras. Evidencia en `/tmp/opencode/recovery-backend/`.
- La recuperación de clientes ejecutó `flutter analyze --no-pub` sin incidencias
  y `flutter test --no-pub` con **143** pruebas en admin y **112** en operativo,
  más un E2E opt-in omitido en admin. Los unitarios cubren huecos, duplicados,
  carreras, respuestas atrasadas, backoff, DPoP nuevo, 4401, expiración y
  suspensión de permisos. Evidencia en `/tmp/opencode/recovery-admin/` y
  `/tmp/opencode/recovery-operational/`.
- El E2E real opt-in de P6d levantó un stack Compose aislado (solo loopback) con
  login real admin y mesero, WSS, `subscribed`, una edición de geometría por
  HTTPS con `OperationApi` que produjo `table.updated`, `HALL_FORBIDDEN` para un
  salón no asignado sin cerrar el socket y logout real con cierre `4401`. No
  usó UI, keystore físico ni red externa; la evidencia está en
  `/tmp/opencode/p6d/`.
- El E2E conjunto de recuperación ejecutó dos clientes reales contra un stack
  nuevo aislado: ambos editaron, uno perdió eventos durante una caída, reconectó
  y convergió por HTTPS+versiones; el admin conservó el salón oculto y siguió
  recibiendo eventos; el mesero se retiró por ocultación y desasignación; logout
  cerró ambos WSS con 4401. Resultado 1/1 y stack retirado sin residuos;
  evidencia en `/tmp/opencode/recovery-e2e/run-828a19682025/`.

## Integración local

`docker compose --profile realtime up` añade el servicio con las variables
`REALTIME_*`, certificado `tls/realtime` (SAN `realtime` y `localhost`), clave
pública JWT y CA del broker. Las credenciales AMQP P2b se generan en archivos
privados `0600` por `prepare_dev.py`; si faltan, el servicio arranca pero
rechaza todos los handshakes con 4401. La provisión P2b y la de eventos de
operación se ejecutan con sus scripts; el orden está en
`scripts/local/README.md`.

P5d añade dos grupos AMQP independientes y el stack local ya genera
`REALTIME_OPERATION_RABBITMQ_*` con el usuario `prometeo_operation_realtime`
mediante `scripts/local/prepare_dev.py` y los provisionadores. Con
`services.env` presente se habilitan permisos, eventos y revocaciones; sin ese
archivo, realtime arranca degradado y rechaza handshakes con `4401`. El E2E de
P6d usó ese stack real y aislado; no se modificaron Compose ni los scripts en
ese incremento.
