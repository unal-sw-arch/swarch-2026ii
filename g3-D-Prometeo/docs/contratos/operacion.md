# Contrato local de operación (lecturas P3-2a y escrituras de salón P3-3a)

Incrementos aprobados: **lecturas** de salones y layout (P3-2a) y **cuatro
escrituras acotadas de salón** (P3-3a). Implementación en `services/operation`.
Las formas de lectura provienen de los modelos administrativo y operativo
existentes; no se copian estados de pedidos, Bearer antiguo, PUT completo ni
Idempotency-Key. Geometría, edición de layout, pedidos, eventos, historial, WSS,
permisos adicionales y revocación global quedan **pendientes** y no se deducen
de este documento.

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
| GET `/api/v1/operation/halls/{id}/layout` | admin, waiter | 200 `{hall:{id,name,hidden},tables:[...],walls:[...],groups:[...]}` |
| POST `/api/v1/operation/halls` | admin | 201 `{id,name,hidden:false}` |
| PATCH `/api/v1/operation/halls/{id}` | admin | 200 `{id,name,hidden}` |
| POST `/api/v1/operation/halls/{id}/employees` | admin | 204 sin cuerpo |
| DELETE `/api/v1/operation/halls/{id}/employees/{userId}` | admin | 204 sin cuerpo |
| GET `/health` | sin auth | 200 `{status:"ok",database:"ok"}` o 503 |

El gateway expone `/api/v1/operation/health` reescribiéndolo a `/health`; el
servicio no interpreta esa ruta pública como su probe interno.

`tables`: `{id,identifier,x,y,width,height,rotation}`. `walls`:
`{id,x,y,width,height,rotation}`. `groups`: `{id,visibleIdentifier,tableIds}`.
Los números son JSON numéricos; colecciones vacías son arrays. Lista y layout
se ordenan por `id` de forma determinista.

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

## Límites

Sin geometría ni CRUD de mesas/paredes/grupos, sin edición de layout, sin
pedidos, sin eventos RabbitMQ, sin historial, sin versiones de layout/permisos
en la respuesta, sin clientes Flutter adaptados, sin WSS y sin revocación
global. Sin verificación de existencia de usuarios de identidad. Un JWT local
sigue siendo válido hasta `exp`; logout/revocación no se propagan a operación en
este incremento. La consulta no sustituye la aceptación funcional completa de
RF-015/RF-016.
