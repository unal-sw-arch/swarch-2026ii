# Identidad local: autenticación y sesiones persistidas

## Alcance aprobado

- Flutter → NGINX → identidad C++/Drogon → PostgreSQL.
- Un servidor PostgreSQL y tres bases separadas; identidad es propietaria de usuarios, replay DPoP y sesiones autorizadas.
- Base nueva, sin importar ni borrar datos anteriores.
- Roles técnicos conservados: `admin` y `waiter`; clientes `admin` y `operational`, respectivamente.
- Cada rol solo puede iniciar y restaurar sesión en su cliente correspondiente.
- JWT RS256, duración fija de 43200 segundos desde el login, sin refresh token.
- Varios dispositivos simultáneos por cuenta.
- Cada login registra una sesión independiente de 12 horas en PostgreSQL y liga su `sid` al JWT.
- Clave por instalación y prueba de posesión DPoP, no vinculación por IP ni por identificador declarativo.
- Se retira el flujo de registro inicial; no hay endpoint de registro.
- Gateway en `api_gateway/`, fuera de `services/`.
- HTTPS para la red local, dirección configurada explícitamente; descubrimiento automático fuera del incremento.

## Perfil de implementación DPoP

Se aplica el mecanismo de prueba de posesión de RFC 9449 a estas rutas JSON;
no se anuncia un servidor OAuth completo.

- JWT de acceso: firma `RS256`, `typ: JWT`, `kid` configurado.
- Prueba DPoP: JWS `ES256`, clave pública EC P-256 en `jwk`, `typ: dpop+jwt`.
- La clave privada de instalación nunca se envía al servidor.
- Cada prueba lleva `jti` aleatorio nuevo, `iat`, `htm` y `htu`.
- `htu` es la URL HTTPS externa de la solicitud, sin query ni fragmento.
- Para recursos autenticados, también lleva `ath`: SHA-256 del JWT de acceso, codificado base64url sin padding.
- La huella de clave sigue RFC 7638: JSON canónico de `crv,kty,x,y`, SHA-256 y base64url sin padding.
- El JWT de acceso contiene `cnf.jkt` con esa huella.
- No se admite rebajar un token ligado a DPoP al esquema Bearer.
- Se verifican algoritmo permitido, firma, tipo, clave pública válida, campos, método, URL, antigüedad, hash y correspondencia de clave.
- Se rechazan JWK con clave privada, firmas alteradas, pruebas repetidas y tokens expirados.
- La ventana técnica de frescura se configura con `DPOP_MAX_AGE_SECONDS` (valor de desarrollo: 60 segundos; no es un SLO).
- La repetición se detecta persistentemente por `(jkt, jti)` en identidad, incluso entre reinicios y procesos.
- No se requiere nonce del servidor en este primer perfil; no se afirma protección contra un dispositivo comprometido que pueda usar o copiar la clave privada.

La firma RS256 y la de prueba ES256 tienen funciones distintas: la primera acredita
al emisor del acceso; la segunda acredita posesión de la clave de la instalación.

## POST /api/v1/auth/login

Cabecera `Content-Type: application/json` y una única cabecera `DPoP` con una prueba
para este POST, sin `ath`.

```json
{"username":"admin","password":"admin","client":"admin"}
```

Respuesta 200, `Cache-Control: no-store`:

```json
{
  "token": "<JWT RS256>",
  "token_type": "DPoP",
  "expiresAt": "<fecha UTC ISO 8601>",
  "user": {
    "id": 1,
    "fullName": "admin",
    "username": "admin",
    "role": "admin"
  }
}
```

Claims mínimos: `iss`, `sub` como identificador textual, `aud` igual al cliente,
`iat`, `exp`, `sid`, `role`, `username`, `fullName` y `cnf.jkt`.
`exp - iat = 43200`. El emisor y la clave pública son configurados, no seleccionados
por URLs o rutas de archivo proporcionadas por el token.

`sid` contiene 32 bytes generados con CSPRNG (`RAND_bytes`), codificados
base64url canónico sin padding (43 caracteres). Es obligatorio para autenticar
`/session` y `/logout`; un pase sin `sid` o con formato inválido se rechaza.
Cada login persiste `sid`, `user_id=sub`, `client=aud`, `jkt=cnf.jkt`,
`issued_at=iat`, `expires_at=iat+43200` y `revoked_at` inicialmente nulo en
`public.sessions`. Dos logins de la misma cuenta generan filas independientes.
Los choques de `sid` se reintentan de forma acotada, nunca reutilizando otra
fila. Si falla PostgreSQL se devuelve 503 `DATABASE_UNAVAILABLE`, sin entregar
un pase. Restaurar no crea otra sesión ni extiende la existente.

`username` se normaliza con trim y minúsculas; no se altera la contraseña.
Se conserva el formato scrypt del origen para los hashes, no contraseñas en claro.

## GET /api/v1/auth/session

Cabeceras:

```text
Authorization: DPoP <JWT>
DPoP: <prueba nueva para este GET, con ath>
X-Prometeo-Client: admin
```

`X-Prometeo-Client` debe ser `admin` u `operational` y concordar con `aud` y el rol
firmados. Es una selección de cliente, no una fuente de permisos.

Respuesta 200: `{"expiresAt":"<fecha UTC>","user":{...}}`, mismo usuario que login.
La verificación criptográfica es local; no llama a otro servicio de identidad.
La base local se usa para replay DPoP y para exigir una sesión persistida
activa: existe el `sid`, no está revocada, `now < expires_at`, `issued_at <= now`
y coinciden usuario, cliente, `jkt` y tiempos emitidos/firmados. Una fila
ausente, revocada, expirada o que no coincide devuelve 401 `INVALID_SESSION`;
un fallo de PostgreSQL devuelve 503 `DATABASE_UNAVAILABLE`.

## POST /api/v1/auth/logout

Mismas cabeceras que session y prueba nueva para este POST, incluida la
exigencia de sesión persistida activa.
Una solicitud autenticada correctamente revoca únicamente ese `sid` y devuelve
204 sin cuerpo. La escritura de `revoked_at` es atómica e idempotente por fila
(conserva la primera revocación); no revoca otros dispositivos de la cuenta.
Una nueva solicitud secuencial con ese pase, sea `/session` o `/logout`,
devuelve 401 `INVALID_SESSION`.
El cliente elimina su token y su clave DPoP al cerrar sesión, incluso ante fallo de red.

### Solicitudes solapadas

Para identidad, el punto de autorización respecto a la revocación es la
**lectura exitosa de la sesión activa**. Una solicitud que leyó y validó esa
fila antes de la revocación puede terminar aunque logout complete antes.
La lectura no omite ni sustituye la verificación JWT, DPoP o replay:
esas comprobaciones también deben aprobarse antes de completar la solicitud.
No se cancelan peticiones ya autorizadas ni se mantiene un lock global durante
su procesamiento. Dos logout solapados que leyeron la fila activa pueden
devolver ambos 204; un logout nuevo después de completada la revocación devuelve
401. No se promete que logout espere a que terminen las solicitudes solapadas.

### Compatibilidad y límite interservicio

Los pases emitidos antes de este cambio no tienen `sid` y quedan inválidos para
`/session` y `/logout`. En desarrollo hay que volver a iniciar sesión; no hay
periodo de gracia ni migración de pases.

La revocación de P2a se comprueba **en identidad**, no es revocación global.
Catálogo conserva su validación criptográfica local y **no consulta `sessions`**:
allí un JWT revocado en identidad o un pase anterior sin `sid` puede seguir
aceptándose hasta `exp` si supera el perfil de autenticación de catálogo.
P2b añade la consulta de estado AMQP descrita abajo, no propagación de logout
ni cierre WSS.
DPoP impide usar solamente una copia del token, no una copia de token y clave
privada. La gestión global de credenciales, permisos y revocación queda fuera
de este alcance.

## Consulta de estado AMQP P2b (laboratorio verificado)

Implementación y aceptación real revisadas por el coordinador; sin commits de
P2b todavía. Es una **consulta de estado por SID**, no validación de JWT, DPoP
ni posesión WSS. `ACTIVE` no autoriza por sí solo una conexión. No implementa
realtime, aviso de logout, cierre de sockets, P2 global ni P3–P6.

### Topología y provisión explícita

Fuente portable: [service_definitions.json](../../infrastructure/rabbitmq/service_definitions.json).
Vhost `prometeo-p2b-lab`, separado de P1:

| Elemento | Nombre / binding |
|---|---|
| Exchange request, `direct` | `prometeo.p2b.session.request` |
| Cola request | `prometeo.p2b.session.request.q`, clave `prometeo.p2b.session.query` |
| Exchange reply, `topic` | `prometeo.p2b.session.reply` |
| Cola reply | `prometeo.p2b.session.reply.q`, binding `prometeo.p2b.session.#` |
| Routing de cada reply | `prometeo.p2b.session.<correlation_id>` |

Exchanges y colas tienen `durable: true`, `auto_delete: false`, argumentos
vacíos; exchanges no internos. Esto describe recursos del laboratorio, no
garantiza durabilidad de mensajes: el adaptador no fija `delivery_mode`
persistente. No hay DLQ/DLX, TTL, políticas, quorum, outbox ni topología de
producción aprobada. La cola reply es compartida, no una cola privada por
conexión; no se acredita multiplexación de consumidores futuros.

El [provisionador](../../scripts/local/provision_identity_amqp.py) importa
aditivamente las definiciones y sincroniza usuarios sin tags y ACL del vhost,
sin iniciar servicios ni declarar recursos desde el adaptador. Es idempotente;
ante incompatibilidad se detiene, no borra colas. No modifica P1, `guest`,
otros vhosts, Compose ni volúmenes. ACL exactas (`configure`, `write`, `read`):

| Usuario | configure | write | read |
|---|---|---|---|
| `prometeo_p2b_client` | `^$` | `^prometeo\.p2b\.session\.request$` | `^prometeo\.p2b\.session\.reply\.q$` |
| `prometeo_p2b_worker` | `^$` | `^prometeo\.p2b\.session\.(request\|reply)$` | `^prometeo\.p2b\.session\.request\.q$` |

El `\|` de la tabla representa la alternancia `|` de la regex del código.
El worker puede escribir ambos exchanges; no se afirma una restricción menor.
Credenciales explícitas en archivo regular no symlink, modo `0600`, exactamente
`PROMETEO_P2B_CLIENT_USER`, `PROMETEO_P2B_CLIENT_PASSWORD`,
`PROMETEO_P2B_WORKER_USER`, `PROMETEO_P2B_WORKER_PASSWORD`; usuarios fijos de la
tabla y dos secretos distintos de 32 caracteres hexadecimales minúsculos.
Se transmiten por stdin, sin reutilizar ni emitir secretos P1.
`--dry-run` valida y muestra el plan offline, sin Docker; no hay `--check`
propio de este script. Exits: 0 correcto, 2 configuración/credenciales/argumentos,
4 broker u operación fallida. [Tests de provisión](../../scripts/local/test_provision_identity_amqp.py).

### Request, correlación y reply

Publicar el cuerpo JSON siguiente al exchange request con la clave indicada:

```json
{"sid":"<SID base64url canónico de 43 caracteres>","correlation_id":"rpc-1"}
```

La propiedad AMQP `correlation_id` es obligatoria y debe coincidir con el campo
del cuerpo. Su longitud permitida es 1–234 caracteres ASCII de `[A-Za-z0-9_-]`
(255 menos los 21 del prefijo reply). Si la propiedad no es enrutable, se
descarta con ack **sin reply** ni consulta a DB; no se usa `reply_to`.
Con propiedad enrutable, un cuerpo inválido devuelve `INVALID_REQUEST`.
El objeto exige exactamente dos campos string: sin campos extra, claves
duplicadas, comentarios, coma final ni contenido JSON sobrante. Se usa el parser
estricto compartido (límite de pila 32); el SID debe decodificar canónicamente
a 32 bytes. El adaptador no valida el `content_type` recibido ni define un
límite explícito de bytes por mensaje.

Reply `application/json`, propiedad y cuerpo con la misma correlación:

```json
{"correlation_id":"rpc-1","status":"ACTIVE","user_id":7,"username":"waiter","client":"operational","expires_at":200}
```

`user_id` es entero positivo, `username` no vacío, `client` es `admin` u
`operational` según la sesión persistida y `expires_at` entero Unix en segundos
(el ejemplo no es una sesión real). No se devuelven SID, JWT, `jkt` ni clave.

| status | Condición / campos |
|---|---|
| `ACTIVE` | SID encontrado e igual al solicitado, sin revocación, `issued_at <= now < expires_at`; añade solo los cuatro campos de identidad/expiración del ejemplo |
| `INVALID_SESSION` | Fila ausente, SID no coincidente, revocación, emisión futura o expiración; solo `correlation_id` y `status` |
| `INVALID_REQUEST` | Request inválido con correlación enrutable; solo `correlation_id` y `status`; no consulta DB |
| `UNAVAILABLE` | Excepción al consultar/validar el snapshot, incluido fallo DB o usuario de respaldo inválido; solo `correlation_id` y `status` |

La consulta carga la sesión y después el username desde PostgreSQL en conexiones
separadas; no es snapshot transaccional conjunto ni bloqueo contra logout.
No coteja JWT/`cnf.jkt`/DPoP porque no los recibe. Una consulta que leyó la sesión
antes de logout puede devolver estado anterior; no se promete revocación global
ni cancelación de solicitudes ya leídas.

### Transporte, tiempos y límites

Fuentes: [adaptador .h](../../services/identity/features/sessions/amqp_transport.h),
[.cpp](../../services/identity/features/sessions/amqp_transport.cpp),
[config.h](../../services/identity/config.h),
[config.cpp](../../services/identity/config.cpp) y
[main.cpp](../../services/identity/main.cpp).
Sin las cuatro variables `IDENTITY_RABBITMQ_URL`, `IDENTITY_RABBITMQ_USER`,
`IDENTITY_RABBITMQ_PASSWORD`, `IDENTITY_RABBITMQ_TLS_CA`, AMQP queda deshabilitado.
Si se proporciona alguna, todas son obligatorias: no vacías, sin NUL/CR/LF.
URL `amqps://`, host y puerto válidos, sin query ni fragmento; credenciales
embebidas, si existen, deben coincidir con las explícitas. Ejemplo de URL de
laboratorio: `amqps://rabbitmq:5671/prometeo-p2b-lab`.
El validador no fija ese vhost; las colas/exchange usados sí están fijados en código.
La CA debe poder leerse al arrancar. Se verifican certificado de servidor y
hostname, sin mTLS; no se aceptan certificados arbitrarios. Se conserva el TLS
y aislamiento de laboratorio de P1, no una política de producción.

Un hilo posee una conexión/canal, sin declaración de recursos, heartbeat 0,
prefetch 1 y ack manual. Publica reply `mandatory`, espera publisher confirm
positivo de secuencia esperada y **después** hace ack del request. Return,
nack, cierre, frame inesperado o timeout fallan el transporte; si falla publicar
no hace ack del request ni reintenta en ese canal. Un error terminal detiene
el consumidor con log genérico, sin secretos, y sin reconexión/reintento
automático; HTTPS no se detiene por ese error del hilo. Confirm no significa
consumo por el destinatario ni exactly-once: no se promete entrega garantizada
ni política de redelivery/recuperación de aplicación.

El código fija 5 s para apertura/handshake/RPC/confirm y watchdog de socket por
operación; poll de consumo 1 s. Las consultas DB usan conexión 5 s,
`statement_timeout=5000` y `lock_timeout=3000` ms. Son límites técnicos de
operaciones distintas, **no un deadline global de respuesta ni SLO**.
El arnés usa espera reply 5 s, guarda transporte ≤8 s y proceso ≤12 s:
no son contrato del servidor ni de futuro realtime.

### Aceptación registrada y comprobaciones portables

[Tests C++ brokerless](../../services/identity/tests/session_amqp_tests.cpp):
estados, límites temporales simulados, formato/correlaciones, campos secretos
ausentes, confirm antes de ack y fallo sin retry; no prueban broker real.
[Arnés E2E](../../scripts/tests/run_session_amqp_e2e.py) y
[sus 9 tests brokerless](../../scripts/tests/test_run_session_amqp_e2e.py)
permiten revisar el recorrido y sus guardas; ejecutar el E2E crea servicios
y requiere autorización aparte, no forma parte de este cierre documental.

La aceptación real ya revisada obtuvo login HTTPS/DPoP 200 → `ACTIVE`,
logout 204 → `INVALID_SESSION` para **el mismo SID**, sin SID →
`INVALID_REQUEST`, DB inaccesible → `UNAVAILABLE`. Identidad o RabbitMQ
inaccesibles dieron error temporal cerrado (`authorized=false`) **en el cliente
del arnés**, no un reply del servidor ni realtime/WSS implementado.
La compilación/CTest histórica fue 7/7 sin skips; no se reejecuta aquí.
La evidencia local de esa corrida está en
`/tmp/opencode/session-amqp-e2e-n8cj8v0m/results.json` y el informe en
`/tmp/opencode/p2b-session-e2e-worker/report.md`; no son enlaces portables de
aceptación para terceros ni sustituyen las referencias al código/tests.

La limpieza posterior autorizada retiró 37 contenedores, 22 redes y 16 volúmenes
nuevos, conservando intactos los 55 contenedores originales en los campos
inspeccionados y las evidencias/fixtures privadas fuera del repo. Informes
locales `cleanup-report.md` y `cleanup-verification.json` en el directorio del
informe: los manifiestos previos son históricos, no recursos aún existentes.
Siguen pendientes posesión WSS, propagación/logout socket, cliente operativo
AMQP real, expiración real de 12 h, reconexión y aceptación de P2 global/P3–P6.

## Evento de revocación de sesión (P5c)

Tras un logout **efectivo** (204) identidad publica un evento de mejor esfuerzo
para que realtime cierre los WSS de esa sesión. Un logout repetido o inválido
(401) no publica. Si el broker falla, el logout sigue devolviendo 204, se
registra un mensaje genérico y no hay reintento: el cierre puntual en realtime
no se garantiza.

- Vhost `prometeo-p2b-lab`; exchange topic durable
  `prometeo.identity.session.events`.
- Routing key `prometeo.identity.session.revoked`; cola preprovisionada
  `prometeo.identity.session.revoked.q` con ese binding.
- Envelope:

```json
{"sid":"<SID>","userId":1,"client":"admin","revokedAt":"2026-11-26T01:13:33Z"}
```

Sin JWT, prueba DPoP, `jkt` ni tokens. `revokedAt` es RFC3339 UTC con precisión
de segundos. El usuario AMQP de identidad solo puede escribir el exchange; el
consumidor de realtime solo puede leer la cola. Sin exactly-once ni orden
global; la revocación en base es la fuente de verdad.

## Empleados administrativos (P8)

Rutas nuevas solo para JWT/DPoP con rol `admin`; el gateway expone
`/api/v1/identity` y reescribe `/api/v1/identity/health` a `/health`.

| Método y ruta | Resultado |
|---|---|
| GET `/api/v1/identity/admin/employees` | 200 `{employees:[{id,fullName,username,role,active}]}` ordenado por `id` |
| POST `/api/v1/identity/admin/employees` | 201 `{employee:{...}}`; 409 `USERNAME_EXISTS` |
| PATCH `/api/v1/identity/admin/employees/{id}` | 200 `{employee:{...}}`; 404 `EMPLOYEE_NOT_FOUND` |
| DELETE `/api/v1/identity/admin/employees/{id}` | 204; baja lógica; 404/409 |

- Solo roles `waiter` y `admin`; otro valor es 422 `VALIDATION_ERROR`.
- Alta: `fullName` 2..80, `username` normalizado 3..80, `password` 12..4096 y
  `role`. `PATCH` admite `fullName`, `role` y/o `password`; `username` no cambia.
- `users.active` es la baja lógica: no se borran filas, sesiones históricas ni
  `employee_halls` de operación. El login solo busca usuarios activos.
- La baja y cualquier cambio efectivo de `role` revocan todas las sesiones del
  usuario en la misma transacción; un JWT anterior deja de validar en
  identidad. La baja no publica evento realtime: un WSS ya abierto puede
  sobrevivir hasta su siguiente control.
- Auto-baja: 409 `SELF_DEACTIVATION`. Baja o degradación del último admin
  activo: 409 `LAST_ADMIN`. La comprobación se serializa con advisory lock.
- 403 `ADMIN_REQUIRED` para un usuario válido no admin.
- La contraseña se guarda con scrypt compatible
  `scrypt$131072$8$1$<salt>$<key>`; nunca se devuelve.
- Sin registro público ni cambio de login/session/logout.

## Errores

Para HTTPS: cuerpo `{"error":"CODIGO"}`, sin detalles internos ni credenciales.

| Estado | Código | Condición |
|---|---|---|
| 400 | `INVALID_JSON` | JSON inválido |
| 422 | `VALIDATION_ERROR` | Estructura, cliente de login o empleado inválidos |
| 401 | `INVALID_CREDENTIALS` | Usuario o contraseña incorrectos |
| 403 | `CLIENT_NOT_ALLOWED` | Rol y cliente no coinciden en login |
| 403 | `ADMIN_REQUIRED` | Empleado válido sin rol admin en rutas administrativas |
| 404 | `EMPLOYEE_NOT_FOUND` | Empleado inexistente o ya inactivo |
| 409 | `USERNAME_EXISTS` | Alta con `username` duplicado |
| 409 | `SELF_DEACTIVATION` | Un admin intenta desactivarse a sí mismo |
| 409 | `LAST_ADMIN` | Baja/degradación del último admin activo |
| 401 | `INVALID_SESSION` | Token inválido, expirado, destinatario incorrecto o `sid` ausente/inválido; sesión persistida ausente, revocada, expirada o no coincidente |
| 401 | `INVALID_DPOP_PROOF` | Prueba ausente o inválida |
| 401 | `DPOP_REPLAY` | Prueba ya utilizada |
| 503 | `DATABASE_UNAVAILABLE` | No se puede completar la operación dependiente de PostgreSQL |

Los errores autenticados incluyen desafío `WWW-Authenticate: DPoP` apropiado.
Ni el gateway ni el servicio registran contraseñas, tokens o pruebas DPoP completas.
Las respuestas de autenticación son `no-store`.

## Rutas auxiliares

- `GET /health`: 200 con estado y comprobación de PostgreSQL; 503 si falla.
- `GET /.well-known/jwks.json`: solo clave pública RSA del emisor, nunca claves privadas.
- `/api/v1/auth/register` no está disponible.

## Interfaz de ejecución entre componentes

Identidad escucha TLS en `0.0.0.0:8080`, sin publicar ese puerto al host.
NGINX verifica su certificado y encamina las rutas sin reescribirlas.
El gateway se publica por defecto en HTTPS 8443, configurable.

| Variable de identidad | Función |
|---|---|
| `IDENTITY_DATABASE_URL` | Conninfo libpq para `prometeo_identity`, usuario de identidad y TLS `verify-full` |
| `IDENTITY_TLS_CERT_FILE`, `IDENTITY_TLS_KEY_FILE` | Certificado y clave TLS del servicio |
| `JWT_PRIVATE_KEY_FILE` | Clave privada RSA; pública derivada de ella |
| `JWT_KEY_ID` | Identificador de clave esperado |
| `JWT_ISSUER` | Emisor esperado |
| `PUBLIC_API_ORIGIN` | Origen HTTPS externo, sin path ni barra final; no se confía en forwarded headers del cliente |
| `DPOP_MAX_AGE_SECONDS` | Ventana técnica de prueba; valor de desarrollo 60 |

La infraestructura usa una CA de desarrollo, certificados distintos con SAN para
gateway, identidad (`identity`) y PostgreSQL (`postgres`), y secretos generados fuera
de Git. La confianza de la CA en dispositivos es manual, no se cambia automáticamente.
En Flutter nativo puede proporcionarse explícitamente la CA de desarrollo mediante
`--dart-define=PROMETEO_CA_CERT_BASE64=...`; en web se confía mediante el navegador/SO.
No se permiten callbacks que acepten cualquier certificado.

El origen cliente sigue configurándose con `RESTAURANT_API_URL`; debe coincidir con
`PUBLIC_API_ORIGIN`. El valor local seguro por defecto es `https://localhost:8443`.

## Pruebas de aceptación

- Login de cada fixture únicamente en su cliente; contraseñas incorrectas rechazadas.
- Firma RS256, emisor, destinatario y expiración fija de 12 horas verificados.
- Token copiado sin clave o con clave de otra instalación rechazado.
- Prueba repetida, antigua, alterada o de otra ruta/método rechazada.
- Dos instalaciones con la misma cuenta conservan accesos independientes.
- Cada login persiste una sesión con `sid` válido y `expires_at=issued_at+43200`.
- Logout invalida solo esa sesión en identidad; la otra permanece activa, también tras reiniciar identidad y PostgreSQL.
- Una solicitud autorizada antes de la revocación puede acabar después; solicitudes nuevas se rechazan, sin omitir JWT/DPoP/replay.
- Dos logout solapados pueden devolver 204; el posterior secuencial devuelve 401.
- Pases anteriores sin `sid` se rechazan por `/session` y `/logout`; no se exige introspección a catálogo.
- Restauración en la instalación original y borrado local de token/clave al salir.
- PostgreSQL tiene tres bases con permisos separados; fixtures solo con opt-in de desarrollo.
- HTTPS validado en los tres tramos y ausencia de endpoint de registro.
- Un fallo de red no borra una sesión persistida que podría seguir siendo válida.

Esta lista define aceptación; los resultados ejecutados se informarán con evidencia.
