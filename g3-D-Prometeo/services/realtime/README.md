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
- Sin puerto publicado en Compose; la integración de stack es otro incremento.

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

El E2E real contra identidad/RabbitMQ **no** forma parte de este incremento y no
se declara verificado.
