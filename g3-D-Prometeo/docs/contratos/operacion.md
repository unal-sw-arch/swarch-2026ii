# Contrato local de operación (lecturas P3-2a, escrituras de salón P3-3a y estructura P3-3b)

Incrementos aprobados: **lecturas** de salones y layout (P3-2a), **cuatro
escrituras acotadas de salón** (P3-3a) y **estructura del layout** (P3-3b).
Implementación en `services/operation`.
Las formas de lectura provienen de los modelos administrativo y operativo
existentes; no se copian estados de pedidos, Bearer antiguo, PUT completo ni
Idempotency-Key. Actualización de posición/tamaño, comandos parciales, versiones
atómicas, pedidos, eventos, historial de solo lectura y actividades están
implementados en el alcance descrito; borrado de historial, WSS, permisos
adicionales y revocación global quedan **pendientes** y no se deducen de este
documento.

## Transporte y autorización

- HTTPS vía gateway; upstream operación TLS `8080`. NGINX no contiene reglas de
  negocio.
- Las rutas de negocio requieren `Authorization: DPoP <JWT>` y una única
  cabecera `DPoP: <proof>`; Bearer y cabeceras duplicadas se rechazan.
- JWT RS256 con clave **pública** montada (`JWT_PUBLIC_KEY_FILE`), `JWT_KEY_ID`
  y `JWT_ISSUER` fijos; `typ=JWT`, subject entero positivo, iat no futuro, exp no
  vencido, duración 43200 s y `cnf.jkt` SHA-256. Se aceptan exclusivamente los
  pares aprobados `aud=admin`+`role=admin` y `aud=operational`+`role=waiter`.
- DPoP ES256/P-256 pública, `typ=dpop+jwt`, firma, thumbprint RFC 7638
  coincidente con `cnf.jkt`; `htm` método real (HEAD no se trata como GET), `htu`
  origen HTTPS externo configurado + path original sin query/fragment, y `ath`
  SHA-256 del JWT. No se confía en Host/Forwarded. iat no futuro y antigüedad
  <=60 s por defecto; `jti` no vacío <=256 bytes. Sin nonce adicional.
- Replay atómico persistente propio en `prometeo_operation`,
  `public.dpop_replays(jkt,jti,expires_at)` con PK `(jkt,jti)`. No se consulta
  identidad, sesiones ni RabbitMQ. El orden es: validar JWT/DPoP, consumir el
  replay y después comprobar ruta, rol y cuerpo. Por tanto, un rechazo posterior
  (por ejemplo 403 `ADMIN_REQUIRED` o 400 `INVALID_JSON`) **consume el `jti`**;
  un reintento exige proof/`jti` nuevos, como en las mutaciones de catálogo.
- Errores JSON `{ "error": "CODIGO" }`; 401 `INVALID_SESSION` /
  `INVALID_DPOP_PROOF` con `WWW-Authenticate: DPoP`; 400, 403, 404, 409 y
  503 `DATABASE_UNAVAILABLE` según semántica; 500 `INTERNAL_ERROR`, sin
  secretos, SQL ni excepciones. Respuestas `Cache-Control: no-store`.
- Las lecturas no aceptan cuerpo de solicitud. Las escrituras exigen
  `Content-Type: application/json` y un objeto JSON estricto: claves
  desconocidas, claves duplicadas, JSON inválido, clave ausente o tipo distinto
  al especificado producen `400 INVALID_JSON`.

## Rutas

| Método y ruta | Rol | Respuesta |
|---|---|---|
| GET `/api/v1/operation/halls` | admin, waiter | 200 `{halls:[{id,name,hidden}]}` |
| GET `/api/v1/operation/halls/{id}/layout` | admin, waiter | 200 `{hall:{id,name,hidden},tables:[...],walls:[...],groups:[...],layoutVersion:int,permissionsVersion:int,ordersVersion:int}` |
| GET `/api/v1/operation/halls/{id}/versions` | admin, waiter | 200 `{hallId:int,layoutVersion:int,permissionsVersion:int,ordersVersion:int}` |
| GET `/api/v1/operation/halls/{id}/products` | admin, waiter | 200 `{hallId:int,products:[{id,name,value}]}` |
| GET `/api/v1/operation/halls/{id}/orders` | admin, waiter | 200 `{hallId:int,ordersVersion:int,orders:[...]}` |
| GET `/api/v1/operation/halls/{id}/orders/history/summary` | admin | 200 `{hallId,waiting,eating,closed}` |
| GET `/api/v1/operation/activities?limit=100` | admin | 200 `{activities:[...]}` por `createdAt` y `id` descendente |
| GET `/api/v1/operation/employees` | admin | 200 `{employees:[{userId,hallIds:[...]}]}` |
| POST `/api/v1/operation/halls` | admin | 201 `{id,name,hidden:false}` |
| PATCH `/api/v1/operation/halls/{id}` | admin | 200 `{id,name,hidden}` |
| POST `/api/v1/operation/halls/{id}/employees` | admin | 204 sin cuerpo |
| DELETE `/api/v1/operation/halls/{id}/employees/{userId}` | admin | 204 sin cuerpo |
| POST `/api/v1/operation/halls/{id}/tables` | admin | 201 `{id,identifier,x,y,width,height,rotation}` |
| DELETE `/api/v1/operation/halls/{id}/tables/{tableId}` | admin | 204 sin cuerpo |
| POST `/api/v1/operation/halls/{id}/walls` | admin | 201 `{id,x,y,width,height,rotation}` |
| DELETE `/api/v1/operation/halls/{id}/walls/{wallId}` | admin | 204 sin cuerpo |
| POST `/api/v1/operation/halls/{id}/groups` | admin | 201 `{id,visibleIdentifier,tableIds:[]}` |
| DELETE `/api/v1/operation/halls/{id}/groups/{groupId}` | admin | 204 sin cuerpo |
| POST `/api/v1/operation/halls/{id}/groups/{groupId}/tables` | admin | 204 sin cuerpo |
| DELETE `/api/v1/operation/halls/{id}/groups/{groupId}/tables/{tableId}` | admin | 204 sin cuerpo |
| GET `/health` | sin auth | 200 `{status:"ok",database:"ok"}` o 503 |

El gateway expone `/api/v1/operation/health` reescribiéndolo a `/health`; el
servicio no interpreta esa ruta pública como su probe interno.

`tables`: `{id,identifier,x,y,width,height,rotation}`. `walls`:
`{id,x,y,width,height,rotation}`. `groups`: `{id,visibleIdentifier,tableIds}`.
Los números son JSON numéricos; colecciones vacías son arrays. Lista y layout
se ordenan por `id` de forma determinista.

### Snapshot consistente y comprobación de versiones

`layoutVersion` y `permissionsVersion` son enteros positivos de 64 bits del
salón, no de una entidad. En `/layout`, datos, asignación, visibilidad y ambas
versiones se leen en **la misma transacción PostgreSQL `REPEATABLE READ READ
ONLY`**. Un comando concurrente puede dejar la respuesta anticuada, pero nunca
etiquetar datos viejos con una versión nueva ni mezclar colecciones de snapshots
distintos. No se añade un bloqueo de escritura a la lectura.

Pedidos, productos y sus comandos se especifican en [pedidos](pedidos.md).
`ordersVersion` es independiente de layout/permisos y avanza una vez por
comando efectivo de pedido.

`/versions` lee resumen, autorización y las tres versiones en una única transacción
`REPEATABLE READ READ ONLY`; no carga las colecciones. Tiene los mismos permisos
que `/layout`: admin accede a cualquier salón existente, incluso oculto; waiter
solo asignado y visible (403 `HALL_FORBIDDEN` en caso contrario); inexistente o
id mal formado, 404 `HALL_NOT_FOUND`. Comparte JWT, DPoP, anti-replay persistente,
consumo del `jti` antes de autorización y `Cache-Control: no-store`.

La reparación se hace exclusivamente mediante HTTPS y versiones: comprobar al
abrir/reconectar y cada 30 segundos mientras el salón esté visible; ante una
versión superior o un hueco recargar `/layout`. Para la secuencia de layout, el
evento siguiente tiene `layoutVersion=current+1`, viejo/duplicado `<=current` y
hueco `>current+1`; cambios de permisos se comparan por separado con
`permissionsVersion`. No se añade `previousVersion` ni replay de eventos.
El cliente debe impedir que una respuesta retrasada haga retroceder estado y
volver a reparar si hay una carrera con un evento/comprobación posterior.

## Escrituras de salón (P3-3a)

### POST `/api/v1/operation/halls`

Cuerpo estricto: `{"name": string}`.

- Crea el salón con `layout_version=1`, `permissions_version=1` y
  `hidden_at=NULL` (valores internos; no se devuelven).
- 201 `{"id":int,"name":string,"hidden":false}`.
- Nombre vacío o con carácter NUL: **400 `VALIDATION_ERROR`**.
- Campos extra, claves duplicadas, JSON inválido, `name` ausente o de otro tipo:
  **400 `INVALID_JSON`**.
- Nombre ya existente: **409 `HALL_EXISTS`**, detectado por la restricción
  única de la base al insertar (sin preconsulta que abra una carrera TOCTOU).

### PATCH `/api/v1/operation/halls/{id}`

Cuerpo estricto: `{"hidden": true|false}`.

- Aplica `hidden_at=now()` o `hidden_at=NULL`.
- 200 `{"id":int,"name":string,"hidden":bool}`.
- `permissions_version` se incrementa **solo** cuando el valor cambia; si el
  valor solicitado ya era el actual, no se incrementa ni se toca `updated_at`.
- Cualquier cambio de la fila actualiza `updated_at`.
- `id` inexistente o mal formado: **404 `HALL_NOT_FOUND`**.
- Cuerpo no estricto: **400 `INVALID_JSON`**.

### POST `/api/v1/operation/halls/{id}/employees`

Cuerpo estricto: `{"userId": entero positivo}`.

- 204 sin cuerpo.
- Idempotente: si la asignación ya existe responde 204 sin cambiar
  `permissions_version`; si inserta, incrementa `permissions_version` y
  actualiza `updated_at`.
- Salón inexistente: **404 `HALL_NOT_FOUND`**.
- Cuerpo no estricto: **400 `INVALID_JSON`**.
- No se verifica que el usuario exista en identidad: son bases separadas y no
  hay FK. Un `userId` positivo desconocido puede quedar asignado; es un límite
  explícito de este incremento.

### DELETE `/api/v1/operation/halls/{id}/employees/{userId}`

- 204 sin cuerpo.
- Idempotente: si borra, incrementa `permissions_version` y actualiza
  `updated_at`; si no existía, no incrementa.
- Salón inexistente: **404 `HALL_NOT_FOUND`**.
- `userId` mal formado: **404 `HALL_NOT_FOUND`**.

Las escrituras son exclusivas de `admin`. Un JWT válido de `waiter` recibe
**403 `ADMIN_REQUIRED`** en las cuatro rutas. JWT o DPoP inválidos siguen
produciendo 401 `INVALID_SESSION` / `INVALID_DPOP_PROOF`. Las respuestas no
incluyen `layout_version` ni `permissions_version`.

## Estructura del layout (P3-3b)

Ocho rutas exclusivas de `admin`; un `waiter` válido recibe **403
`ADMIN_REQUIRED`** después de consumir el replay. Un `id` de salón mal formado
responde **404 `HALL_NOT_FOUND`** en las rutas de alta. En los borrados, un
identificador de la entidad objetivo mal formado responde con el código
`*_NOT_FOUND` de esa entidad. Cuerpos no estrictos, claves duplicadas, JSON
inválido, campos ausentes o tipos distintos producen **400 `INVALID_JSON`**;
las violaciones semánticas de nombre o geometría producen **400
`VALIDATION_ERROR`**. Todas las entidades se buscan con el `hall_id` de la ruta,
así que una entidad de otro salón es inexistente para esa ruta.

### POST `/api/v1/operation/halls/{id}/tables`

Cuerpo estricto:
`{"identifier":string,"x":number,"y":number,"width":number,"height":number,"rotation":number opcional}`.

- `rotation` omitido vale `0`.
- 201 `{"id",identifier,x,y,width,height,rotation}`; no devuelve versiones.
- `identifier` vacío o con NUL: **400 `VALIDATION_ERROR`**.
- `width` o `height` <= 0, `rotation` fuera de `[0,360)`, o cualquier número no
  finito: **400 `VALIDATION_ERROR`**.
- Identificador ya usado en ese salón: **409 `TABLE_EXISTS`** por la restricción
  única de la base.
- Salón inexistente: **404 `HALL_NOT_FOUND`**.

### DELETE `/api/v1/operation/halls/{id}/tables/{tableId}`

- 204 sin cuerpo; la mesa y el salón actualizan `layout_version` y `updated_at`
  una sola vez.
- Mesa inexistente o de otro salón: **404 `TABLE_NOT_FOUND`**.
- Mesa enlazada a un grupo: **409 `RESOURCE_IN_USE`**; no se borran enlaces
  implícitamente.

### POST `/api/v1/operation/halls/{id}/walls`

Cuerpo estricto:
`{"x":number,"y":number,"width":number,"height":number,"rotation":number opcional}`.

- 201 `{"id",x,y,width,height,rotation}`.
- Mismas validaciones geométricas que la mesa; salón inexistente:
  **404 `HALL_NOT_FOUND`**.

### DELETE `/api/v1/operation/halls/{id}/walls/{wallId}`

- 204 sin cuerpo; actualiza `layout_version` y `updated_at`.
- Pared inexistente o de otro salón: **404 `WALL_NOT_FOUND`**.

### POST `/api/v1/operation/halls/{id}/groups`

Cuerpo estricto: `{"visibleIdentifier":string}`.

- 201 `{"id",visibleIdentifier,tableIds:[]}`.
- Vacío o con NUL: **400 `VALIDATION_ERROR`**.
- Identificador visible duplicado en el salón: **409 `GROUP_EXISTS`**.
- Salón inexistente: **404 `HALL_NOT_FOUND`**.

### DELETE `/api/v1/operation/halls/{id}/groups/{groupId}`

- 204 sin cuerpo. Borra primero todos los enlaces del grupo y después el grupo
  en la misma transacción; es un único cambio efectivo de `layout_version` y
  `updated_at`.
- Grupo inexistente o de otro salón: **404 `GROUP_NOT_FOUND`**.

### POST `/api/v1/operation/halls/{id}/groups/{groupId}/tables`

Cuerpo estricto: `{"tableId":entero positivo}`.

- 204 sin cuerpo; idempotente si la mesa ya está en ese grupo (sin cambio de
  versión ni `updated_at`).
- Si la mesa pertenece a otro grupo: **409 `RESOURCE_IN_USE`**.
- Mesa o grupo inexistente o de otro salón:
  **404 `TABLE_NOT_FOUND`** / **404 `GROUP_NOT_FOUND`**.
- Enlace efectivo: `layout_version` y `updated_at` suben una sola vez.

### DELETE `/api/v1/operation/halls/{id}/groups/{groupId}/tables/{tableId}`

- 204 sin cuerpo; idempotente si el enlace no existe (sin cambio de versión ni
  `updated_at`). Un `tableId` mal formado se trata como ausente.
- Grupo inexistente o de otro salón: **404 `GROUP_NOT_FOUND`**.

### Versiones y metadatos

`layout_version` sube exactamente una vez por alta/baja de entidad o por enlace
efectivo; no sube en un enlace repetido, desenlace ausente ni conflicto.
`permissions_version` no cambia en P3-3b. `updated_at` del salón cambia con cada
cambio efectivo. Estas escrituras estructurales no devuelven versiones; las
lecturas de recuperación sí. Las sentencias son
paramétricas y las operaciones con más de una sentencia usan transacción.

### Comandos parciales de geometría (P4a)

`PATCH /api/v1/operation/halls/{hallId}/tables/{tableId}` y
`PATCH /api/v1/operation/halls/{hallId}/walls/{wallId}` actualizan **solo** los
campos enviados. Cuerpo admisible: al menos uno de `x`, `y`, `width`, `height`,
`rotation`, más `version` opcional entero positivo. Campos desconocidos o tipos
no numéricos: **400 `INVALID_JSON`**; `width`/`height` <= 0, rotación fuera de
`[0,360)` o cuerpo sin geometría: **400 `VALIDATION_ERROR`**.

```json
{"x": 12.5, "width": 80, "version": 4}
```

Respuesta 200:

```json
{"table":{"id":1,"identifier":"T1","x":12.5,"y":20,"width":80,"height":60,"rotation":0},"layoutVersion":5}
```

La respuesta de pared es `{"wall":{...},"layoutVersion":N}`.

- `version` es informativa: una versión antigua **no** rechaza el comando; no

  existe 409 por versión obsoleta. La versión autoritativa es la del salón y se
  devuelve como `layoutVersion`.
- Solo admin, salvo que se indique lo contrario; un mesero válido recibe 403
  `ADMIN_REQUIRED` en el resto de escrituras. Para estos dos `PATCH`, un mesero
  **asignado** al salón y con el salón visible también puede editar; no asignado
  u oculto: 403 `HALL_FORBIDDEN`. Salón inexistente: 404 `HALL_NOT_FOUND`;
  entidad inexistente o de otro salón: 404 `TABLE_NOT_FOUND`/`WALL_NOT_FOUND`.
- La autorización de mesero se evalúa justo antes del comando; una
  desasignación u ocultación simultánea se aplica en la siguiente petición
  (sin prometer revocación inmediata).
- Todas las mutaciones de un salón adquieren primero el bloqueo de su fila
  `hall` y después la entidad, en una sola transacción. Esto serializa comandos
  del mismo salón y evita ciclos de bloqueo con las escrituras estructurales;
  salones distintos no se bloquean entre sí.
- `layout_version` sube exactamente una vez por comando con cambio efectivo. Un
  cuerpo cuyos valores ya coinciden devuelve 200 con el estado actual, sin
  cambiar versión ni `updated_at`. `permissions_version` no cambia.
- Campos distintos enviados por comandos concurrentes se conservan; en el mismo
  campo gana el último comando procesado.

### Editor visual de layout

El canvas y su persistencia son responsabilidad del cliente. El backend no
ofrece guardado atómico ni por lotes de todo el layout: no existe `PUT` ni
`PATCH` sobre `/halls/{id}/layout`, ni altas/bajas múltiples. Cada mesa, pared,
grupo o enlace se persiste con su ruta de P3-3b/P4a; cada comando es una
transacción independiente con su propio COMMIT, versión y evento.

- Lectura: `GET /layout` devuelve `hall`, `tables`, `walls`, `groups`,
  `layoutVersion`, `permissionsVersion` y `ordersVersion`;
  `GET /versions` devuelve solo las tres versiones. Ambos leen en una
  transacción `REPEATABLE READ READ ONLY` y tienen los permisos ya descritos.
- Geometría: los dos `PATCH` de P4a actualizan solo los campos enviados. `version`
  sigue siendo informativa; la respuesta es `{table|wall,layoutVersion}`. Un
  mesero solo puede usarlos en un salón asignado y visible; el resto de
  escrituras responde 403 `ADMIN_REQUIRED`.
- Estructura: altas y bajas de mesa, pared y grupo, más enlace/desenlace de
  mesas, son exclusivas de admin. `layoutVersion` sube exactamente una vez por
  objeto o enlace efectivo; un no-op no sube ni publica. Las altas no son
  idempotentes: un identificador repetido responde 409
  `TABLE_EXISTS`/`GROUP_EXISTS`.
- Estado para colorear: el layout no incluye pedidos ni ocupación. Hay que leer
  `GET /halls/{id}/orders`, que devuelve solo pedidos abiertos con `tableId` y
  `status` `waiting`/`eating`; una mesa sin pedido abierto está libre y los
  pedidos `closed` no se listan en `/orders` (se consultan en historial, resumen
  o por id). `ordersVersion` es independiente: los comandos de pedido no cambian
  `layoutVersion`.
- Realtime: `table.updated` y `wall.updated` traen solo los campos modificados y
  pueden aplicarse en memoria si `layoutVersion` es consecutiva; altas, bajas,
  enlaces y cambios de permisos exigen recargar `/layout` por HTTPS. La
  publicación es best-effort tras el COMMIT, sin outbox ni replay; la
  reparación es `/versions` + `/layout` y el sondeo cada 30 s ya descrito.
- Consecuencias: mover N objetos son N peticiones y un fallo intermedio deja
  aplicados los comandos anteriores, sin rollback conjunto. No hay detección de
  versión obsoleta ni versión por entidad: comandos concurrentes se serializan
  por salón y en el mismo campo gana el último procesado. Tampoco existen en el
  backend undo, copy/paste, validación de colisiones o límites de sala,
  z-order, renombrado de mesa/grupo ni historial de geometría; los `PATCH` de
  geometría no generan actividad. El `DELETE` de una mesa responde 409
  `RESOURCE_IN_USE` si está enlazada a un grupo o si cualquier pedido, abierto o
  cerrado, la referencia por la FK `orders.table_id ON DELETE RESTRICT`.

### Asignaciones de meseros (solo admin)

`GET /api/v1/operation/halls/{hallId}/employees` devuelve
`{"userIds":[int,...]}` ordenado ascendente. Solo ids: no incluye nombres ni
datos de identidad, porque las bases siguen separadas. Un mesero válido recibe
403 `ADMIN_REQUIRED`; salón inexistente o id mal formado: 404
`HALL_NOT_FOUND`. Las altas y bajas usan los `POST`/`DELETE` de asignación ya
documentados y son idempotentes.

`GET /api/v1/operation/employees` (solo admin) devuelve
`{employees:[{userId,hallIds:[...]}]}` con ids ordenados y únicos; agrupa
`employee_halls` sin consultar identidad. Es de solo lectura y no añade nombres.
El cliente compone esta lectura con el listado de identidad para mostrar
empleados y salones.

## Permisos y semántica de lectura

- `admin` lista todos los salones existentes, incluidos los ocultos con
  `hidden=true`, y obtiene el layout de cualquiera.
- `waiter` lista solo salones de `employee_halls` para su `sub` que no estén
  ocultos; nunca recibe un salón no asignado ni oculto.
- Layout de salón inexistente: **404 `HALL_NOT_FOUND`** para ambos roles,
  también para un mesero asignado a otro salón.
- Layout de salón existente oculto o no asignado para `waiter`:
  **403 `HALL_FORBIDDEN`**. Un `id` mal formado se trata como inexistente.
- La ocultación es lógica (`hidden_at`); no se borra contenido ni historial.

## Eventos AMQP de operación (P4)

Tras cada mutación efectiva y **después del COMMIT**, operación publica un
evento de mejor esfuerzo en RabbitMQ. **Outbox descartado definitivamente: no
se implementará ni queda como mejora futura.** Si el broker falla, el
cambio permanece, el cliente recibe su respuesta normal y no hay reintento
automático; la reparación prevista es la recarga HTTPS.

- Vhost `prometeo-operation-lab`; exchange `topic` durable
  `prometeo.operation.events`, sin `auto_delete`. El servicio no declara
  recursos.
- Routing key `prometeo.operation.hall.<hallId>`.
- Envelope:

```json
{"hallId":1,"layoutVersion":5,"permissionsVersion":2,"kind":"table.updated","entityId":3,"fields":{"x":12.5},"occurredAt":"2026-11-25T20:00:00Z"}
```

- `kind` es una lista cerrada: `hall.created`, `hall.hidden`, `hall.shown`,
  `employee.assigned`, `employee.removed`, `table.created`, `table.updated`,
  `table.deleted`, `wall.created`, `wall.updated`, `wall.deleted`,
  `group.created`, `group.deleted`, `group.member_added`,
  `group.member_removed`.
- `fields` contiene lo creado (identificador/nombre y geometría) o solo las
  propiedades realmente modificadas; es `null` en bajas y eventos de empleado.
  `entityId` identifica mesa, pared, grupo o `userId` según el `kind`.
- No se publica nada en no-op, conflicto o rechazo. `occurredAt` es RFC3339 UTC
  con precisión de segundos.
- Sin garantía de entrega, orden global, exactly-once ni replay. Las versiones
  reflejan los COMMIT serializados por salón; la publicación posterior puede
  reordenarse entre peticiones y los eventos pueden perderse.
- Provisión separada: [operation_definitions.json](../../infrastructure/rabbitmq/operation_definitions.json)
  y [provision_operation_amqp.py](../../scripts/local/provision_operation_amqp.py).
  El publicador solo puede escribir el exchange; el consumidor de realtime solo
  puede declarar colas `prometeo.operation.realtime.*` y leer el exchange.

## Consulta AMQP de permisos (P5b)

Realtime consulta a operación la asignación/visibilidad de un usuario para un
salón antes de aceptar una suscripción. Operación **no conoce roles**: el rol se
resuelve en realtime con el JWT.

- Vhost `prometeo-operation-lab`. Exchange request `direct` durable
  `prometeo.operation.permissions.request`; cola
  `prometeo.operation.permissions.request.q` con routing
  `prometeo.operation.permissions.query`.
- Exchange reply `topic` durable `prometeo.operation.permissions.reply`; cola
  `prometeo.operation.permissions.reply.q` con binding
  `prometeo.operation.permissions.#`; routing
  `prometeo.operation.permissions.<correlation_id>`.
- Request estricto:

```json
{"correlation_id":"perm-1","userId":7,"hallId":1}
```

La propiedad AMQP `correlation_id` debe coincidir; correlación de 1–200
caracteres ASCII `[A-Za-z0-9_-]`. Sin correlación enrutable se descarta con ack
sin reply.

- Reply exacto:

```json
{"correlation_id":"perm-1","status":"AUTHORIZED","hallId":1,"assigned":true,"hidden":false,"layoutVersion":5,"permissionsVersion":2}
```

`status` es `AUTHORIZED` si el usuario está en `employee_halls` y `DENIED` si no;
**no significa rol admin**. `hidden` se informa sin negar. Salón inexistente:
`DENIED`, `hidden=false`, versiones 0. Request inválido o fallo de base:
`UNAVAILABLE`, versiones 0. Realtime aplica: admin siempre autorizado; mesero
solo con `AUTHORIZED`, `assigned=true` y `hidden=false`.

## Lecturas administrativas P7: historial y actividades

`GET /api/v1/operation/halls/{hallId}/orders/history/summary` es exclusiva de
administrador. Responde 200 `{hallId,waiting,eating,closed}` con los conteos de
todos los pedidos del salón; un salón inexistente o un id mal formado responde
404 `HALL_NOT_FOUND`. No se añade borrado.

`GET /api/v1/operation/halls/{hallId}/orders/history?status=&limit=` mantiene
la autorización del snapshot (admin o waiter asignado y salón visible). `limit`
es 1..200 y por defecto 50. `status` es opcional:
`waiting|eating|closed|all`, por defecto `closed`; un valor inválido responde
400 `VALIDATION_ERROR`. `closed` ordena por `closed_at DESC, id DESC`; `all` y
los estados abiertos ordenan por `COALESCE(closed_at, opened_at) DESC, id DESC`.
Cada pedido conserva el snapshot completo, con `payments`, `totalPaid` y
`remaining`.

`GET /api/v1/operation/activities?limit=100` es exclusiva de administrador;
`limit` es 1..100, por defecto 100. Devuelve
`{activities:[{id,authorId,author,type,modification,hallId,createdAt}]}` en
orden `created_at DESC, id DESC`; `hallId` puede ser `null` y `createdAt` es
RFC3339 UTC. `author` se copia de `fullName`/`username` del JWT en el momento de
la mutación (fallback `Usuario #<id>`).

El controlador registra actividades después de confirmar mutaciones efectivas de
salón, empleado, layout y pedido, con tipos `Salones`, `Empleados`, `Layout` y
`Pedidos`. No se registra un no-op, conflicto o rechazo. El registro es
**best-effort**: la mutación ya está confirmada; un fallo al insertar la
actividad se captura, se registra sin secretos y no cambia la respuesta ni se
reintenta. La migración acumulativa `0005_activity_log.sql` crea
`public.activity_log` con índice descendente y sin FK a identidad, que vive en
otra base. Los `PATCH` de geometría no generan actividad en este incremento.

## Límites

P3-3b implementa alta y borrado de mesas, paredes y grupos, más enlaces
mesa-grupo; P4a añade comandos parciales de geometría con versión atómica por
salón, y P4c permite al mesero asignado editar esa geometría. Operación publica
eventos tras commit. Las lecturas de recuperación devuelven snapshots
consistentes y versiones; el consumidor, permisos por suscripción y cierres de
WSS se describen en [realtime](realtime.md). Este contrato no acredita por sí
solo convergencia E2E de dos clientes.

Pedidos, historial de solo lectura y actividades están implementados; el borrado
de historial queda fuera de este contrato. No se verifica la existencia de
usuarios de identidad.
**Revocación global de JWT fuera del alcance**, sin alterar la revocación
individual de identidad ni el cierre de sus WSS. Operación valida localmente:
un JWT con su clave DPoP sigue utilizable hasta `exp`; DPoP prueba posesión,
pero no revoca un par token+clave comprometido. No se cambia el contrato ni
la política de catálogo. Sin outbox (descartado) ni replay: HTTPS+versiones
reparan estado, no una historia completa. La consulta no sustituye la aceptación
funcional completa de RF-015/RF-016/RF-017.
