# Cliente WSS realtime (operativo)

Alcance: transporte `wss://` del [contrato realtime](../../../../docs/contratos/realtime.md)
para el cliente operativo. No contiene UI ni estado de aplicación: la feature
que lo use decide qué hacer con los mensajes y cómo recuperar por HTTPS.
Reutiliza la instalación, la clave DPoP y la sesión de `clientIdentity`; no
crea otra sesión ni otro almacén.

## Puntos de entrada

- `realtimeOrigin`: lee `REALTIME_PUBLIC_ORIGIN` (por defecto
  `wss://localhost:9443`). Exige `wss`, sin path, query, fragmento ni
  credenciales en la URL.
- `RealtimeClient.connect(token)`: pide a `device_auth` cabeceras nuevas
  (`Authorization: DPoP <jwt>` y `DPoP: <prueba>`), abre
  `GET /api/v1/realtime` con `dart:io WebSocket.connect` y firma
  `htu = wss://<host>/api/v1/realtime`. El token nunca viaja en la URL.
- `subscribe(hallId)` / `unsubscribe(hallId)`: envían exactamente
  `{"type":"subscribe","hallId":N}` y
  `{"type":"unsubscribe","hallId":N}`. El servidor confirma con
  `subscribed`/`unsubscribed`; no se espera la confirmación dentro del método.
- `messages`: `SubscribedMessage`, `UnsubscribedMessage`,
  `RealtimeEventMessage` y `RealtimeServerErrorMessage` (`HALL_FORBIDDEN`,
  `UNAVAILABLE`, ...). El envelope de `event` queda como mapa para que lo
  interprete la feature; `events` ofrece solo esos envelopes. Esa feature
  (`operation_reads/parts/realtime_events.dart`) exige un `ordersVersion`
  entero positivo en todos los eventos de operación.
- `failures`: `RealtimeProtocolException` para marcos binarios, JSON inválido,
  claves o tipos desconocidos, mensajes de más de 4096 bytes y
  `RealtimeConnectionException` si el socket falla después de abrir.
- `closes`: `RealtimeClose` con código, razón y `RealtimeCloseKind`. `4401` se
  clasifica como `authentication`; `4403`, `4408`, `1012` y el cierre normal
  tienen valores propios y el resto es `transport`.
- `close()` / `dispose()`: cierre local ordenado; `dispose` es idempotente.

Los errores de uso (`NOT_CONNECTED`, `ALREADY_CONNECTED`, `INVALID_HALL_ID`),
de autenticación (`INVALID_SESSION`, `SECURE_ORIGIN_REQUIRED`) y de conexión
(`CONNECT_FAILED`) son excepciones tipadas, no `String`.

## TLS y configuración

`connect` usa la confianza del sistema salvo que se compile
`PROMETEO_CA_CERT_BASE64` con la CA pública de desarrollo; entonces crea un
`HttpClient` con esa CA explícita y no desactiva la verificación. No se aceptan
certificados inválidos ni se usan excepciones TLS. Para pruebas se puede
inyectar `connector` y `httpClient`, sin red en los unitarios.

```sh
flutter test --no-pub test/realtime_api_test.dart
flutter run \
  --dart-define=RESTAURANT_API_URL=https://localhost:8443 \
  --dart-define=REALTIME_PUBLIC_ORIGIN=wss://localhost:9443 \
  --dart-define=PROMETEO_CA_CERT_BASE64="$CA_BASE64"
```

## Límites

- Sin reconexión automática, heartbeat ni re-suscripción: el consumidor debe
  cerrar, volver a conectar y suscribirse; la recuperación de datos es HTTPS.
- Sin snapshot inicial, replay, exactly-once, orden global ni buffering de
  eventos. Un evento puede perderse; el servidor evalúa permisos al suscribir.
- Solo nativo (`dart:io`); no se compila para web con este transporte.
- La vista de operación lo consume mediante
  `features/operation_reads/parts/realtime_controller.dart`; este transporte
  sigue sin UI propia y admite inyectar una instancia para pruebas. Ese
  controlador sí reconecta y resuscribe con backoff; la reparación por HTTPS
  pertenece a `parts/hall_recovery.dart`, no al transporte.
- Se ignoran callbacks de sockets obsoletos; un conector que termina después
  del timeout/dispose cierra su socket sin instalarlo como conexión vigente.
