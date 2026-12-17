# Servicio de identidad

Primer recorrido de [identidad](../../docs/contratos/identidad.md):
Flutter → NGINX → **C++20/Drogon** → PostgreSQL, exclusivamente por TLS.
No ofrece registro, refresh, OAuth completo ni backend Cloudflare operativo.

## Entradas y configuración

El ejecutable `identity` escucha únicamente HTTPS en `0.0.0.0:8080`.
No publica puertos al host; Compose, certificados, migraciones y fixtures pertenecen
a sus componentes propietarios, no a este servicio.

| Variable requerida | Descripción |
|---|---|
| `IDENTITY_DATABASE_URL` | Conninfo/URI libpq, host TCP, `sslmode=verify-full` y `sslrootcert` explícitos |
| `IDENTITY_TLS_CERT_FILE` | Certificado PEM del servicio, SAN `identity` |
| `IDENTITY_TLS_KEY_FILE` | Clave TLS PEM |
| `JWT_PRIVATE_KEY_FILE` | Clave privada RSA PEM sin contraseña, mínimo 2048 bits |
| `JWT_KEY_ID` | `kid` único esperado, sin selección por datos del token |
| `JWT_ISSUER` | Emisor exacto esperado |
| `PUBLIC_API_ORIGIN` | Origen HTTPS externo sin path, query, fragmento ni barra final; por ejemplo `https://localhost:8443` |
| `DPOP_MAX_AGE_SECONDS` | Opcional, 60 por defecto de desarrollo; entero de 1 a 3600 |

La pública se deriva de la privada y se publica en `/.well-known/jwks.json`.
Los secretos se montan de solo lectura fuera de Git. No se aceptan excepciones a
verificación TLS ni se confía en `Forwarded`/`X-Forwarded-*` para construir `htu`.
La imagen usa UID/GID `10001:10001`; desarrollo puede sobreescribirlos con el UID/GID
no root del propietario de claves `0600`. El proceso no depende de home escribible
ni escribe logs o datos de aplicación en disco; logs por stderr/stdout, sin credenciales.
Drogon inicializa directorios vacíos de caché bajo `/tmp/prometeo-identity`;
requiere `/tmp` escribible, no el home. Los cuerpos admitidos permanecen en memoria.

## Rutas

- `POST /api/v1/auth/login`: JSON `username,password,client` y una prueba `DPoP`.
- `GET /api/v1/auth/session`: `Authorization: DPoP <JWT>`, prueba nueva con `ath`
  y `X-Prometeo-Client`; exige una sesión persistida activa para el `sid` del pase.
- `POST /api/v1/auth/logout`: misma autenticación, 204 sin cuerpo; revoca solo
  la sesión presentada y deja intactas las demás instalaciones.
- `GET /health`: consulta real `SELECT 1` sobre PostgreSQL TLS; 200/503.
- `GET /.well-known/jwks.json`: exclusivamente JWK RSA pública.
- `GET /api/v1/identity/admin/employees`: listado administrativo de empleados,
  activos e inactivos, ordenado por `id`.
- `POST /api/v1/identity/admin/employees`: alta de empleado.
- `PATCH /api/v1/identity/admin/employees/{id}`: actualización parcial; no cambia
  `username`.
- `DELETE /api/v1/identity/admin/employees/{id}`: baja lógica y revocación de
  sesiones del empleado.
- Registro ausente; ruta no registrada, 404.

Todas las respuestas de autenticación son `Cache-Control: no-store`.
Los errores no incluyen mensajes internos y llevan desafío `WWW-Authenticate: DPoP`.
Roles: `admin` solamente en cliente `admin`; `waiter` solamente en `operational`.
El JWT conserva `exp=iat+43200` y añade el claim `sid`; restaurar no prolonga su
duración. Los pases emitidos antes de las sesiones persistidas no contienen `sid`
y quedan inválidos para `/session` y `/logout`: en desarrollo hay que volver a
iniciar sesión. No existe periodo de gracia ni migración de pases.

## Construcción y pruebas, sin iniciar el stack

Desde la raíz del proyecto:

```sh
docker build --target test -t prometeo-identity-test services/identity
docker build -t prometeo-identity services/identity
```

La etapa `test` ejecuta CTest **durante build** y el runtime depende de esa etapa:
no se publica una imagen final cuando falla una prueba. Compilación como máximo
con dos procesos; las pruebas se ejecutan secuencialmente para limitar scrypt.
No se instalan herramientas en el host.

Versiones fijadas, verificadas con `git ls-remote`:

- Drogon **v1.9.14**, `3aae769cc405cf5abb9d477675c6430924f02c7c`, submódulos del commit.
- jwt-cpp **v0.7.1**, `e71e0c2d584baff06925bbb3aad683f677e4d498`, adaptador JsonCpp.
- Debian bookworm: GCC 12/CMake, OpenSSL 3, JsonCpp, libpq e ICU 72
  (trim/minúsculas Unicode de username; jamás transforma passwords).

**Endurecimiento local de Drogon:** la revisión fijada descarta ocurrencias
repetidas de cabeceras. `cmake/harden_drogon_headers.cmake` conserva duplicados de
`DPoP`, `Authorization` y `X-Prometeo-Client` como valores unidos por coma, que los
validadores rechazan. La sustitución verifica el código esperado y falla si cambia.
La imagen compila y prueba este parche; no sustituir por un Drogon de sistema sin
aplicarlo. Las pruebas HTTP incluyen el parser real de esa revisión sin abrir sockets.
La etapa runtime comprueba enlace dinámico y rechazo de configuración ausente
antes de escuchar, tanto con UID 10001 como con UID arbitrario 65532.

Para un entorno CMake ya aprovisionado con esas dependencias y el parche:

```sh
cmake -S services/identity -B services/identity/build \
  -DJWT_CPP_INCLUDE_DIR=/opt/jwt-cpp/include \
  -DDROGON_SOURCE_DIR=/ruta/al/drogon-fijado
cmake --build services/identity/build --parallel 2
ctest --test-dir services/identity/build --output-on-failure
```

## Persistencia y concurrencia

Esquema externo requerido:

```text
users(id integer, name, role, username, password_hash, active boolean)
dpop_replays(jkt text, jti text, expires_at timestamptz, PRIMARY KEY(jkt,jti))
sessions(sid text PRIMARY KEY, user_id integer, client text, jkt text,
         issued_at timestamptz, expires_at timestamptz, revoked_at timestamptz)
```

Las credenciales se verifican con el formato de origen
`scrypt$131072$8$1$<salt base64>$<key base64>`, salt 16 bytes, key 64 bytes,
maxmem 256 MiB; nunca se almacenan contraseñas en claro. Fixtures de desarrollo
`admin/admin` y `daguilastro/1234567890@Bc` solo mediante el opt-in de PostgreSQL.
El servicio no crea usuarios, tablas ni migraciones al arrancar.

Hashing, criptografía, salud y libpq trabajan en un pool acotado de dos workers y
32 solicitudes en espera, fuera del event loop. Cada operación posee su conexión
libpq; no comparte `PGconn` entre hilos. SQL parametrizado y timeout de conexión/
consulta de 5 segundos, bloqueo de 3 segundos. Saturación devuelve 503, sin
acumular contraseñas en una cola ilimitada.

Tras todas las validaciones, la protección de replay purga entradas vencidas e
inserta con `ON CONFLICT DO NOTHING` en una transacción. El PK garantiza exclusión
atómica entre procesos y los registros sobreviven reinicios. La expiración de la
prueba es `iat + ventana + 1`, para proteger también el segundo límite admitido.
Si PostgreSQL falla, la operación autenticada falla cerrada con 503.

Cada login genera `sid` con 32 bytes de `RAND_bytes` en base64url sin padding
(43 caracteres), lo incluye en el JWT y crea una fila `sessions` con
`issued_at=iat`, `expires_at=iat+43200`, cliente y `cnf.jkt`. Un choque de clave
se reintenta como máximo tres veces y termina en error; nunca se devuelve un
pase sin su fila. `/session` y `/logout` exigen que exista, no esté revocada,
`now < expires_at` y coincidan `sub`, `aud` y `cnf.jkt`. Logout usa
`revoked_at = COALESCE(revoked_at, now)` para ese `sid`; es atómico e idempotente
a nivel de fila y no toca otras sesiones. Una segunda salida con el mismo pase
devuelve 401 `INVALID_SESSION`. Fallo de base en estas comprobaciones devuelve
503 `DATABASE_UNAVAILABLE`.

La autorización respecto a la revocación se decide al leer y validar la fila
activa. Una solicitud que superó esa lectura puede terminar aunque logout
complete antes, pero todavía debe superar todas las comprobaciones JWT, DPoP
y replay aplicables. No se cancelan solicitudes solapadas ni se añaden locks
globales. Dos logout solapados pueden devolver 204; uno nuevo tras la revocación
devuelve 401. La escritura sigue siendo idempotente por fila.

Este alcance se comprueba en identidad: catálogo **no consulta `sessions`** y
mantiene su validación local, por lo que un pase revocado aquí o anterior sin
`sid` puede seguir siendo aceptado allí hasta `exp`. No hay revocación global
ni propagación AMQP/WSS en P2a.

## P8: gestión administrativa de empleados

`features/employees/` expone rutas administrativas bajo
`/api/v1/identity/admin/employees` con la misma autenticación JWT/DPoP y
`AuthService::authenticate`; después exige rol `admin`. Detalle en
[features/employees/README.md](features/employees/README.md).

- La migración `database/postgres/migrations/identity/0004_user_active.sql`
  añade `public.users.active BOOLEAN NOT NULL DEFAULT TRUE`.
- El login filtra `active=TRUE`; el listado administrativo incluye activos e
  inactivos ordenados por `id`.
- La baja es lógica: `active=false` conserva filas, sesiones históricas y las
  asignaciones de operación. En la misma transacción se ejecuta
  `sessions.revoked_at = COALESCE(revoked_at, now)` para todas las sesiones del
  usuario.
- Un administrador no puede desactivarse a sí mismo (`409 SELF_DEACTIVATION`).
  La baja y la degradación del último administrador activo se rechazan con
  `409 LAST_ADMIN`; la comprobación se serializa con un advisory lock.
- Un cambio efectivo de `role` revoca las sesiones del usuario en la misma
  transacción; un pase con el rol anterior deja de validar en `/auth/session`.
- `hash_password` genera el formato scrypt del origen
  (`scrypt$131072$8$1$saltB64$keyB64`, salt 16, key 64) y se prueba con ida y
  vuelta.
- No se publica evento realtime en esta fase: un WSS ya abierto puede sobrevivir
  hasta su siguiente control. Los JWT ya emitidos conservan su firma hasta
  `exp`; otros servicios no consultan `active` en línea.

## Límites y verificaciones pendientes

- Perfil RFC 9449: ES256/P-256, `typ`, JWK solo pública, RFC 7638 `jkt`,
  `htm/htu/iat/jti` y `ath` en session/logout; no nonce del servidor.
- No protege contra un dispositivo comprometido que pueda copiar/usar la clave.
  No hay revocación global de la cuenta, cambios de permisos efectivos antes de
  expirar, rotación de claves en caliente ni limitación de intentos por cuenta.
  La revocación de logout es por sesión/dispositivo, no global.
- Relojes del cliente/servidor deben estar sincronizados; no se admiten pruebas
  futuras. `htu` excluye query/fragmento, conserva path externo codificado y usa
  el origen configurado; no implementa descubrimiento ni redirecciones.
- Las pruebas HTTP son de frontera en proceso, no una prueba de TLS sobre red.
- P2a pasó 14/14 E2E HTTPS, 11/11 integraciones PostgreSQL y 4/4 pruebas Flutter
  headless con `MemoryStorage` simulada, en un stack TLS nuevo y aislado.
  Se comprobó persistencia de revocación tras reinicios y el fallo 503 con DB
  detenida. Manifiesto: `/tmp/opencode/identity-sessions-jb01st76/manifest.json`.
  No son pruebas de UI/dispositivo ni de secure storage del sistema.
- `identity_session_interleaving` fija el orden autorizado de peticiones mediante
  un fake determinista: lectura activa → otro logout completa → petición
  anterior termina; una nueva devuelve 401. También cubre dos logout solapados
  y que la lectura activa no omite el rechazo de replay.
- CTest marca la integración DB como **Skipped**, no aprobada, sin opt-in.
  Para ejecutarla solo contra una base **aislada**, previamente migrada y TLS:
  `IDENTITY_ALLOW_DATABASE_TESTS=1 IDENTITY_TEST_DATABASE_URL='<conninfo TLS>' ctest --test-dir build -R identity_postgres --output-on-failure`.
  Escribe replays con prefijo aleatorio y una sesión con usuario temporal que
  elimina al terminar; no borra usuarios ni datos ajenos.
- Verificaciones de cloud y Flutter corresponden al coordinador/otros workers;
  no se sustituyen por estas pruebas C++.

Evidencia y secuencia TDD: [WORK_LOG.md](WORK_LOG.md).
Resultados finales y límites de dispositivos físicos: [verificación del incremento](../../docs/development/testing.md#resultado-del-incremento-funcional-de-login).

## P2b-2: consulta de sesión AMQP (sin integración real)

Entradas: `features/sessions/amqp_transport.{h,cpp}`; `main.cpp` monta el
adaptador opcional sin retirar HTTP, JWT, DPoP, persistencia ni logout existentes.
Las siguientes variables **no tienen valor de desarrollo por defecto**:

| Variable | Uso |
|---|---|
| `IDENTITY_RABBITMQ_URL` | URL `amqps://host:puerto/vhost`, con vhost de P2b-1 provisionado externamente |
| `IDENTITY_RABBITMQ_USER` | Usuario explícito del servicio |
| `IDENTITY_RABBITMQ_PASSWORD` | Contraseña explícita, nunca registrada |
| `IDENTITY_RABBITMQ_TLS_CA` | Archivo PEM de la CA del broker |

Las cuatro ausentes desactivan AMQP y conservan el arranque HTTPS anterior;
configuración parcial, URL no TLS o credenciales contradictorias fallan al
arrancar. Si la URL incluye userinfo, debe coincidir con usuario/contraseña
explícitos (escapado de URL habitual). El adaptador verifica CA y hostname, sin
mTLS, excepciones TLS ni credenciales `guest` implícitas.

La topología pertenece a `infrastructure/rabbitmq/service_definitions.json`,
no se crea ni modifica desde identidad. Se registra un consumidor **exclusive**
en `prometeo.p2b.session.request.q`, con prefetch 1 y ack manual.
Cada request lleva propiedad AMQP `correlation_id` y JSON exacto:

```json
{"sid":"<43 caracteres base64url canónicos de 32 bytes>","correlation_id":"rpc-1"}
```

Ambas correlaciones deben coincidir. Se rechazan claves duplicadas, campos
extra, tipos incorrectos, JSON malformado y `sid` inválido antes de consultar
persistencia. La respuesta usa exchange `prometeo.p2b.session.reply`, routing
`prometeo.p2b.session.<correlation_id>` (binding de la cola provisionada
`prometeo.p2b.session.reply.q`) y la misma propiedad AMQP de correlación:

```json
{"status":"ACTIVE","correlation_id":"rpc-1","user_id":7,"username":"waiter","client":"operational","expires_at":200}
```

`expires_at` son segundos Unix UTC, no una renovación. Los otros estados son
`INVALID_SESSION` (ausente, revocada, vencida o emitida en el futuro),
`UNAVAILABLE` (fallo de persistencia) e `INVALID_REQUEST` (petición inválida);
solo llevan `status` y `correlation_id`. `username` se consulta localmente
con SQL parametrizado por `user_id`; nunca se llama por HTTP a otro servicio.
La sesión leída activa conserva la semántica de autorización solapada de P2a.
**ACTIVE solo consulta estado: no demuestra posesión JWT/DPoP/WSS.**

Para no convertir correlaciones en patrones topic o rutas arbitrarias se admiten
únicamente ASCII alfanumérico, `_` y `-`, con longitud compatible con el límite
AMQP de 255 bytes de routing key, incluido el prefijo. Con propiedad AMQP
utilizable y cuerpo inválido se responde `INVALID_REQUEST` correlacionado con
esa propiedad. Sin correlación AMQP utilizable no hay una respuesta enrutable:
se descarta mediante ack, sin consultar la base ni registrar el cuerpo.
No se usa un `reply_to` elegido por el emisor.

La publicación es mandatory y exige publisher confirm antes del ack del request.
Return, nack, cierre, confirm inesperado y timeout detienen el consumidor y dejan
el request sin ack; no hay reconnect ni retries automáticos. El broker puede
reentregar un request al reconectar otro consumidor: no se promete exactamente
una vez ni ausencia de respuestas duplicadas. HTTPS permanece independiente.
Conexión TLS/login/RPC/confirm tienen timeout técnico de 5 s; consume sondea
cada 1 s para permitir cierre. Un watchdog de socket de 5 s también interrumpe
publish, ack y lecturas parciales que rabbitmq-c no acota por sí solo.
La resolución DNS de sistema y los timeouts libpq existentes no constituyen un
deadline extremo a extremo ni un SLO. El consumidor no autoriza nada ante fallo.
El único diagnóstico AMQP es fijo, sin URL, contraseña, token, `sid`, `jkt`,
correlación, cuerpo ni texto de excepción.

### Construcción, pruebas y bitácora acotada

CMake enlaza estáticamente **rabbitmq-c v0.15.0**,
`84b81cd97a1b5515d3d4b304796680da24c666d8` (commit del release verificado con
`git ls-remote`), con OpenSSL. No requiere cambiar Compose, Dockerfile ni
instalar una biblioteca nueva en runtime; el primer configure necesita acceso
al repositorio de esa dependencia (o `FETCHCONTENT_SOURCE_DIR_RABBITMQ_C` con
el checkout fijado). No se modifica el laboratorio P1.

`identity_session_amqp` / `tests/session_amqp_tests.cpp` prueba el contrato con
lookup, reloj y canal fake: ACTIVE para ambos clientes, revocación, expiración,
emisión futura, ausencia, fallo DB, entradas inválidas, correlación, ausencia
de secretos en respuesta, confirm antes de ack y timeout sin retry.
Incluye configuración opcional/parcial, TLS obligatorio y credenciales URL.
No abre conexiones al broker ni PostgreSQL. Ejecución:

```sh
ctest --test-dir services/identity/build -R identity_session_amqp --output-on-failure
```

Bitácora P2b-2 (2026-11-25): lectura de reglas, contratos y ADR 0004/0006;
consulta por Orca y aprobación explícita de contrato, opcionalidad, routing,
timeouts y SQL local; test rojo por ausencia del adaptador; implementación de
la frontera, driver TLS/AMQP y configuración; ampliación de negativos y
verificación sin broker. No se incorporan herramientas de complejidad,
duplicación o mutación no acordadas. Evidencia de comandos y logs de este worker:
`/tmp/opencode/p2b2/`. No se ejecuta integración real, aceptación TLS/ACL de
RabbitMQ ni propagación de logout/WSS; P2b no se declara completo por estas
pruebas unitarias.

Resultado de este worker: build `prometeo-identity-p2b2-final:local` y CTest
exit 0 (**6 aprobadas y 1 omitida**, PostgreSQL sin opt-in), unitario AMQP
ejecutado además con `--network none` exit 0. Los históricos
`npm run cloud:typecheck` y `npm test` (**13/13**) se retiraron con el backend
Cloudflare/D1 y no son comandos vigentes; Flutter analyze sin issues y Flutter
test exit 0 en admin (**47/47**) y operativo (**39/39**). Logs individuales y resumen:
`/tmp/opencode/p2b2/results.json`. Solo se crearon imágenes de compilación
y contenedores efímeros de pruebas, sin brokers, servicios, puertos, redes
dedicadas, bases ni volúmenes nuevos; no se tocaron recursos anteriores.

## P2b: aceptación real de consulta AMQP

Arnés independiente: `scripts/tests/run_session_amqp_e2e.py`. Ejecutar desde
la raíz, con Docker, Compose, OpenSSL, `ip` y las imágenes **ya disponibles**:

```sh
python3 -B -m unittest discover -s scripts/tests -p test_run_session_amqp_e2e.py -v
python3 -B scripts/tests/run_session_amqp_e2e.py
```

No instala dependencias, descarga imágenes ni modifica código de producción.
Usa por ID inmutable las imágenes locales indicadas en `IMAGES`: identidad
`prometeo-identity-p2b2-final:local` (ejecutable y build **`/build-p2b`**, no
el antiguo `/build`), PostgreSQL de aceptación P2a, RabbitMQ fijado y el cliente
Python/pika de P1. Reutiliza **imágenes, nunca servicios, volúmenes, redes ni
secretos anteriores**. Comprueba 41 archivos C++/CMake contra `/src`, recompila
offline y ejecuta CTest con PostgreSQL real, más el grupo AMQP explícito.
El proceso de identidad funciona con el UID/GID del operador; solo compilación
y CTest usan root dentro de su contenedor nuevo.

Cada ejecución crea nombres aleatorios `session-amqp-e2e-<12 hex>`, tres redes
propias (API, DB y mensajería), dos volúmenes y certificados/credenciales nuevos.
Rechaza adoptar nombres existentes y mutar contenedores sin su etiqueta de
propiedad. Asigna subredes /28 sin solapamiento con redes Docker/rutas del host;
si no hay aislamiento comprobable, falla. PostgreSQL y broker no publican puertos;
solo HTTPS de identidad se publica en un puerto efímero de loopback. Una colisión
de puerto aborta, sin detener otro listener. No usa gateway ni HTTP interservicio:
HTTPS directo a identidad es exclusivamente la entrada del cliente de pruebas.
La provisión usa `provision_identity_amqp.py` y las definiciones/ACL existentes,
sin crear topología desde el cliente AMQP.

La corrida final `/tmp/opencode/session-amqp-e2e-n8cj8v0m/manifest.json`
terminó **exit 0**: login HTTPS/DPoP real 200 → SID del JWT consultado por AMQP
`ACTIVE`, contrastando usuario/cliente/expiración; logout HTTPS de esa misma sesión
204 → nueva consulta `INVALID_SESSION`; petición sin SID `INVALID_REQUEST`;
PostgreSQL propio detenido → `UNAVAILABLE`. Tras detener identidad, el cliente
vence sin respuesta; tras detener RabbitMQ, falla la conexión: ambos producen
`authorized=false`, `TEMPORARY_CONNECTION_ERROR`, nunca contraseña incorrecta.
Esta clasificación es del **cliente de aceptación**, no un realtime implementado.
El presupuesto técnico es 5 s de espera de reply, comprobación de transporte
≤8 s y límite exterior de proceso ≤12 s; no es un SLO de producción.

Brokerless: **9/9**; CTest: **7/7 sin omisiones**, incluido PostgreSQL real;
grupo AMQP explícito aprobado. Resultados por caso, tiempos, comandos, códigos y
logs privados están en el directorio del manifiesto. Regresiones npm/Flutter y
las corridas fallidas de desarrollo están registradas en
`/tmp/opencode/p2b-session-e2e-worker/` y en la bitácora del plan.
**ACTIVE no demuestra posesión WSS**: no hay sockets WSS, propagación de logout,
UI ni aceptación P3–P6. Los casos usan cliente `admin`; no se atribuye aquí un
segundo recorrido real de `operational`.

No se realiza limpieza, ni siquiera de contenedores de sonda terminados:
los manifiestos enumeran todos los recursos retenidos, también de intentos
fallidos. En la corrida final PostgreSQL queda arrancado e identidad/RabbitMQ
detenidos por los negativos; su retirada queda pendiente de autorización.

## P5c: evento de revocación de sesión

Un logout efectivo (`204`) publica un evento aditivo para que realtime pueda
cerrar los WSS de ese `sid`. Reutiliza `IDENTITY_RABBITMQ_*`; si están ausentes,
el logout sigue funcionando sin evento.

| Elemento | Valor |
|---|---|
| Vhost | `prometeo-p2b-lab` |
| Exchange topic durable | `prometeo.identity.session.events` |
| Routing key | `prometeo.identity.session.revoked` |
| Cola preprovisionada | `prometeo.identity.session.revoked.q` |
| Envelope | `{"sid":string,"userId":int,"client":"admin"\|"operational","revokedAt":RFC3339-UTC}` |

El evento se construye después de revocar la fila y antes de responder; solo
incluye el `sid` revocado, usuario, cliente y hora UTC. Nunca lleva JWT, prueba
DPoP, `jkt` ni token. Un logout inválido o repetido (`401`) no publica. El
publicador posee conexión/canal propios, verifica CA y hostname, exige publisher
confirm positivo, usa un mutex para una publicación en vuelo y acota handshake,
publicación y confirmación a 2 s técnicos (watchdog de socket de 3 s). Un fallo
se registra de forma genérica, descarta el canal, no reintenta y no cambia el
`204`; no se garantiza el cierre puntual en realtime.

`infrastructure/rabbitmq/service_definitions.json` declara el exchange, la cola
y un único binding exacto; identidad no declara recursos. La provisión añade a
`prometeo_p2b_worker` el `write` del exchange y al usuario realtime P2b
(`prometeo_p2b_client`) el `read` de la cola, conservando las ACL P2b previas.
No hay consumidor realtime ni cierre WSS implementados en este incremento.
