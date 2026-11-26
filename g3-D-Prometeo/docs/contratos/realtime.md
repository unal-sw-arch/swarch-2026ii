# Tiempo real: contrato y handshake WSS (P5a)

**Estado: P5a implementado en `services/realtime/`; sin commits de este incremento.**
Cubre transporte WSS directo, posesión DPoP en el upgrade, anti-replay local,
consulta de estado de sesión a identidad por AMQP y los mensajes técnicos
`ping`/`pong`/`error`. **No** implementa suscripciones, eventos de negocio,
permisos por salón, cierre por logout ni integración en Compose/gateway.

Normativa relacionada: [decisión 0004](../arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md),
[contrato de identidad](identidad.md) y [arquitectura de tiempo real](../arquitectura/tiempo_real.md).
Este documento concreta solo el perfil P5a; no amplía por sí mismo el resto de
P5 ni promete entrega de eventos.

## Transporte

- El cliente Flutter Linux abre **WSS directo al servicio realtime**, no al
  gateway HTTPS. NGINX no participa en este handshake.
- Listener TLS del servicio. Certificado, clave y puerto son configuración
  explícita; la CA del broker es independiente del certificado del listener.
- Ruta fija del upgrade: `GET /api/v1/realtime`.
- El origen externo se configura con `REALTIME_PUBLIC_ORIGIN`, por ejemplo
  `wss://localhost:8443`. No se confía en `Host` ni en `Forwarded`.
- **No se admite token, prueba, `sid` ni credencial en la URL ni en query
  string.** Una petición con query string se rechaza.
- P5a no publica el puerto del servicio en `docker-compose.yml`. La integración
  de stack, certificados y publicación es otro incremento.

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
5. Solo `ACTIVE` con datos coincidentes permite usar la conexión. P5a no envía
   ningún mensaje de bienvenida ni datos de negocio.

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
- El E2E real realtime→identidad→RabbitMQ no se ha ejecutado en P5a. Las pruebas
  usan un cliente de estado inyectado; la integración de stack debe probarlo y
  no se declara verificado aquí.

## Mensajes permitidos

Solo texto JSON técnico, máximo 4096 bytes:

| Cliente | Servidor |
|---|---|
| `{"type":"ping"}` | `{"type":"pong"}` |
| mensaje inválido o tipo desconocido | `{"type":"error","error":"INVALID_MESSAGE"}` / `"UNKNOWN_TYPE"` / `"MESSAGE_TOO_LARGE"` |

No hay datos de negocio, suscripciones, acuses de eventos ni comandos. Un marco
binario recibe `INVALID_MESSAGE`. Los errores de mensaje no cierran la conexión
por sí solos; los fallos de handshake sí.

## Códigos de cierre WSS

| Código | Uso |
|---|---|
| `4401` | Autenticación fallida: JWT, DPoP, replay, sesión no `ACTIVE`, identidad/RabbitMQ no disponibles. **Único código emitido por P5a en el handshake.** |
| `4403` | Permisos insuficientes. Reservado para P5b (salones/asignaciones). |
| `4408` | Timeout de la conexión o de una operación protegida. Reservado. |
| `1012` | Reinicio del servicio. Reservado. |

El cierre 4401 no incluye razón ni detalle interno; los logs no registran
tokens, pruebas DPoP, `sid`, cuerpos AMQP ni credenciales.

## Permisos y extensión P5b

En P5a solo se comprueba que el par `aud`/`role` sea uno de los aprobados y que
la sesión esté `ACTIVE`. No hay autorización por salón. El punto de extensión
previsto es el `RealtimeSession` devuelto por el autenticador: antes de aceptar
suscripciones o envíos protegidos, P5b deberá consultar la copia versionada de
permisos de operación y decidir por salón. Esa lógica **no** está implementada.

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
| `REALTIME_RABBITMQ_URL` | condicional | URL `amqps://` con vhost, sin query/fragmento. |
| `REALTIME_RABBITMQ_USER`, `REALTIME_RABBITMQ_PASSWORD` | condicional | Credenciales explícitas, sin reutilizar `guest`. |
| `REALTIME_RABBITMQ_TLS_CA` | condicional | CA de RabbitMQ legible al arrancar. |

Las cuatro variables AMQP son todas o ninguna. Si se proporciona alguna, faltar
otra o ser inválida impide arrancar. Si no se proporciona ninguna, el servicio
arranca en modo sin identidad y rechaza todos los handshakes.

## Límites explícitos de P5a

- Sin suscripciones, eventos de negocio, replay de eventos ni exactly-once.
- Sin cierre de WSS por logout, sin revocación inmediata y sin promesa de
  latencia máxima, incluido cualquier “30 s”.
- Sin autorización por salón ni copia de permisos de operación (P5b).
- Sin token en URL, sin `Bearer`, sin reutilización literal del perfil HTTPS.
- Sin multi-instancia segura para replay ni persistencia de `(jkt, jti)`.
- Sin topología RabbitMQ de producción, cola reply privada, DLQ, outbox,
  reconexión automática ni reintentos.
- La cola reply P2b es **compartida**: realtime la consume con el usuario
  `prometeo_p2b_client` (su ACL permite escribir el exchange request y leer la
  cola reply; el usuario worker no puede leerla). Hay un único consumidor
  previsto; no se acredita multiplexación. Una respuesta tardía de una consulta
  agotada puede quedar en la cola y requerir drenaje antes de que la siguiente
  consulta encuentre su reply; no hay recuperación automática.
- El handshake se valida de forma síncrona en el hilo de Drogon; una consulta
  AMQP puede ocuparlo hasta 5 s. Es un límite de P5a, no un SLO, y no hay
  aislamiento por cola de trabajos todavía.
- Integrado como perfil `realtime` de Compose, con TLS generado por
  `prepare_dev.py` y WSS publicado solo en `127.0.0.1:${REALTIME_HTTPS_PORT:-9443}`.
  El gateway no participa en el handshake y el servicio no se publica fuera de
  loopback. Sin suscripciones ni clientes Flutter WSS todavía.
- La prueba de red de CTest usa certificado efímero y un cliente de identidad
  inyectado; la aceptación real del stack sí se ejecutó en el incremento de
  integración (ver abajo).

## Integración local

`docker compose --profile realtime up` añade el servicio con las variables
`REALTIME_*`, certificado `tls/realtime` (SAN `realtime` y `localhost`), clave
pública JWT y CA del broker. Las credenciales AMQP se generan en archivos
privados `0600` por `prepare_dev.py`; si faltan, el servicio arranca pero rechaza
todos los handshakes con 4401. La provisión P2b y la de eventos de operación se
ejecutan con sus scripts; el orden está en `scripts/local/README.md`.

## Verificación realizada

- Build CMake offline sin red dentro de una imagen existente, con la fuente de
  rabbitmq-c ya presente mediante `FETCHCONTENT_SOURCE_DIR_RABBITMQ_C` y
  `FETCHCONTENT_UPDATES_DISCONNECTED=ON`.
- CTest: `realtime_security`, `realtime_replay`,
  `realtime_identity_contract`, `realtime_config` y `realtime_network` en
  verde. La prueba de red abre WSS real con TLS efímero y comprueba handshake
  aceptado, 4401 sin credenciales, 4401 prueba inválida, 4401 replay y
  `ping`/`pong`.
- Mutaciones de prueba (rol/aud, `htu`, `ath`, replay y firma RS256) hacen
  fallar las pruebas correspondientes; la evidencia está fuera del repositorio.
- Consulta AMQP real, broker e integración con identidad verificados en el E2E
  aislado del incremento de integración: login real admin/mesero, handshake
  aceptado, `ping`/`pong`, 4401 sin cabeceras, proof inválido, replay, token en
  query y sesión tras logout; identidad o RabbitMQ detenidos también producen
  4401, y el servicio se recupera al restablecerlos. El WSS solo escucha en
  loopback en ese stack.
