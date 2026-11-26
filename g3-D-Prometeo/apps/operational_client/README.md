# Cliente operativo

Aplicación Flutter para seleccionar salones, operar mesas, tomar y entregar pedidos, facturar, dividir cuentas y consultar el historial de cierres.

## Código

- `lib/features`: pantallas y flujos agrupados por capacidad.
- `lib/models`: identidad y usuario del cliente operativo.
- `lib/services`: HTTP, WebSocket, sesión segura y adaptación de respuestas.
- `lib/utils`: utilidades transversales de presentación.
- `test`: pruebas unitarias y de widgets.

Los directorios de plataforma son administrados por Flutter. El identificador nativo de la aplicación se conserva para mantener compatibilidad con instalaciones existentes, aunque el paquete Dart se llama `restaurante_operational`.

## Incremento de identidad local

Login/restauración/logout siguen `docs/contratos/identidad.md`: cliente
`operational`, exclusivamente rol `waiter`, JWT RS256 de 12 h verificado por el
servidor y pruebas DPoP ES256 de una clave privada por instalación.
No hay refresh, registro ni credenciales de fixture embebidas.
La seguridad se reutiliza mediante `../packages/device_auth`, no desde el otro
cliente; `services/client_auth_api.dart` adapta las respuestas a `ClientSession`.

```sh
flutter pub get
flutter run \
  --dart-define=RESTAURANT_API_URL=https://servidor.lan:8443 \
  --dart-define=REALTIME_PUBLIC_ORIGIN=wss://servidor.lan:9443
flutter analyze
flutter test
```


En nativo, si `RESTAURANT_API_URL` usa un nombre DNS como `prometeo`, el
cliente lo descubre por UDP `5354` en la LAN y conecta a la IP anunciada sin
cambiar el host TLS/DPoP. `localhost` e IP literales no hacen descubrimiento.
El valor por defecto es `https://localhost:8443`. En nativo puede añadirse la CA
PEM de desarrollo con `--dart-define=PROMETEO_CA_CERT_BASE64=<base64-del-PEM>`;
en web debe confiarse manualmente la raíz en navegador/SO. Solo HTTPS y nunca
aceptación indiscriminada de certificados.
Token y clave se guardan juntos en almacenamiento seguro; sin clave no se restaura.
Una indisponibilidad conserva el registro y presenta reintento, no una falsa sesión
autorizada. Logout borra ambos incluso sin conexión.

**Límite:** la operación vigente vive en `features/operation_reads` y consume
`services/operation_api` y `services/realtime_api`. La UI y el transporte legacy
de `features/rooms` se retiraron. El incremento P14 añade notas, ingredientes y
productos especiales, editor por lote, deshacer entrega, factura agrupada e
historial filtrable por hora y medio de pago. La nota general usa
`PATCH /orders/{id}`, ruta que el contrato P13 no detalla y queda pendiente de
confirmación en backend. Las pruebas no acreditan E2E real.
El incremento P18 integra el paquete compartido `../packages/hall_layout_editor`
como lienzo visual en vivo del salón: colores por pedido abierto, barra fija
inferior Pedido/Mover mesas/Cobrar, toque para abrir o cobrar, y modo «Mover
mesas» que solo persiste geometría de mesas y paredes con los `PATCH` del
mesero (`canManageStructure = false`). Las listas textuales de mesas, paredes y
grupos se retiraron; el canvas superpone Historial, Filtrar historial y Pedido
sin mesa, y el panel de Pedidos se conserva. No hay guardado por lotes, undo ni
creación/borrado/agrupación en el operativo.
El Dockerfile web ahora requiere contexto `apps/`:
`docker build -f apps/operational_client/Dockerfile apps`.
