# Realtime (P5a)

Servicio C++/Drogon de tiempo real. Este incremento implementa **solo** el
contrato de transporte WSS, handshake con DPoP, anti-replay local y los mensajes
técnicos `ping`/`pong`/`error`. No implementa suscripciones, eventos de negocio
ni autorización por salón.

Contrato normativo: [`docs/contratos/realtime.md`](../../docs/contratos/realtime.md).
Decisiones: [0004](../../docs/arquitectura/decisiones/0004_eventos_sesiones_y_operacion_minima.md).
Consulta de sesión: [identidad](../../docs/contratos/identidad.md#consulta-de-estado-amqp-p2b-laboratorio-verificado).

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
- Sin identidad/RabbitMQ accesibles no se autoriza nada; se cierra 4401.
- Sin datos de negocio, suscripciones, replay de eventos, exactly-once,
  revocación inmediata ni cierre por logout.
- En Compose se activa con el perfil `realtime` y publica solo loopback
  `127.0.0.1:${REALTIME_HTTPS_PORT:-9443}:8443`; el listener del contenedor es
  `8443` y no se publica por la interfaz LAN.

## Estructura

| Ruta | Responsabilidad |
|---|---|
| `main.cpp` | Composición, configuración, listener TLS y arranque Drogon. |
| `config.*` | Validación de variables `REALTIME_*`. |
| `features/auth/` | JWT, DPoP, replay y orquestación del handshake. |
| `features/identity/` | Contrato P2b y cliente AMQP de estado de sesión. |
| `features/ws/` | Controlador WebSocket, cierre y mensajes técnicos. |
| `tests/` | Seguridad, replay, contrato, configuración y WSS real. |

## Configuración

Obligatorias: `REALTIME_TLS_CERT_FILE`, `REALTIME_TLS_KEY_FILE`,
`REALTIME_JWT_PUBLIC_KEY_FILE`, `REALTIME_JWT_KEY_ID`,
`REALTIME_JWT_ISSUER`, `REALTIME_PUBLIC_ORIGIN`.

Opcionales: `REALTIME_LISTEN_ADDRESS` (`0.0.0.0`),
`REALTIME_LISTEN_PORT` (`8080`), `REALTIME_DPOP_MAX_AGE_SECONDS` (`60`),
`REALTIME_REPLAY_MARGIN_SECONDS` (`60`).

AMQP es todo o nada: `REALTIME_RABBITMQ_URL`, `REALTIME_RABBITMQ_USER`,
`REALTIME_RABBITMQ_PASSWORD`, `REALTIME_RABBITMQ_TLS_CA`. Sin ellas el servicio
arranca en modo deshabilitado y rechaza todos los handshakes, sin autorizar.

En Compose las cuatro variables se toman de
`<PROMETEO_LOCAL_DIR>/rabbitmq/services.env`, la CA se monta en
`/run/tls-rabbitmq/ca.crt` y el certificado del listener en
`/run/tls/realtime.crt`/`.key` (SAN `realtime` y `localhost`). Se usa el usuario
P2b **client**: su ACL permite escribir el exchange request y leer la cola
reply, que es exactamente el patrón de esta consulta; el usuario worker no
tiene lectura sobre la cola reply. `REALTIME_PUBLIC_ORIGIN` debe coincidir con
`wss://localhost:<REALTIME_HTTPS_PORT>`.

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
levanta un listener TLS con certificado efímero y un cliente de identidad
inyectado.

El E2E real aislado sí se ejecutó en este incremento con el stack Compose,
login HTTPS/DPoP real de admin y mesero, P2b real contra identidad y RabbitMQ,
handshake/ping-pong, rechazos 4401 (credenciales ausentes, prueba inválida,
replay, token en query, logout e identidad/RabbitMQ detenidos) y restauración.
Evidencia fuera del repositorio: `/tmp/opencode/p5-integration/run-c702114b3107/`.
Límite observado: las respuestas P2b que llegan después de un timeout quedan en
la cola reply compartida; una consulta posterior puede consumir primero esa
respuesta obsoleta y fallar hasta que la cola se vacíe. El servicio no la
purga; el arnés de restauración la drena explícitamente. La multiplexación y la
recuperación automática de la cola compartida siguen pendientes.
