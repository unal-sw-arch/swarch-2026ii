# Cliente administrativo

Aplicación Flutter para administrar catálogo, ingredientes, salones, empleados, historial y métricas. Reutiliza la vista operativa del salón mediante una dependencia local explícita a `operational_client` y el editor visual compartido `hall_layout_editor` en la vista de Operación.

## Código

- `lib/features`: pantallas agrupadas por capacidad administrativa.
- `lib/services`: identidad local, sesión y APIs de dominios anteriores pendientes.
- `lib/utils`: formato y utilidades de presentación.
- `test`: pruebas unitarias y de widgets.

Los directorios nativos son integración de Flutter y no deben recibir lógica de negocio. El identificador nativo anterior se conserva para no romper actualizaciones instaladas; el paquete Dart se llama `restaurante_admin`.

## Prueba de integración Linux renderizada

`integration_test/orders_ui_test.dart` siembra un salón, una mesa, un producto,
un pedido abierto y un pedido cerrado con `OperationApi` y una sesión en memoria;
después arranca `main()`, inicia sesión real y recorre Operación, el panel
“Pedidos”, el diálogo de cobro y el historial en una ventana Linux real.

```sh
flutter test integration_test -d linux --no-pub \
  --dart-define=UI_E2E=true \
  --dart-define=RESTAURANT_API_URL=https://localhost:8443 \
  --dart-define=REALTIME_PUBLIC_ORIGIN=wss://localhost:9443 \
  --dart-define=PROMETEO_CA_CERT_BASE64=<base64-del-PEM-CA>
```

Sin `UI_E2E=true` la prueba se omite. Requiere un stack real aislado
(identidad, catálogo, operación y realtime) y un display Linux; no sustituye la
aceptación formal ni cubre Android.

## Incremento de identidad local

Login/restauración/logout implementan `docs/contratos/identidad.md` con cliente
`admin` y rol exclusivo `admin`. Ya no existen pantalla ni endpoint cliente de
registro del primer administrador, refresh o credenciales prellenadas.
El servidor verifica RS256 y vigencia de 12 horas; el cliente no autoriza mediante
JWT sin verificar. Cada instalación tiene su propia clave DPoP P-256.

`services/admin_identity.dart` declara la política y namespace propios;
`services/admin_api/authentication.dart` adapta modelos existentes sin modificar
las APIs de catálogo/salones. La criptografía y persistencia coherente de clave
y token vienen de la dependencia explícita `../packages/device_auth`, no del
operativo. La dependencia al operativo se conserva solo para la vista en vivo.

## Editor visual de salón

La vista de Operación integra `../packages/hall_layout_editor` sobre el mismo
`OperationApi` administrativo. El lienzo permite mover, redimensionar, rotar,
agrupar, desagrupar, borrar, copiar/pegar y editar la geometría con los diálogos
existentes. Crear mesas, paredes y grupos se hace desde la sidebar/panel de
estructura (`StructureActions`), no desde el canvas; la lista de mesas, paredes y
grupos se conserva debajo para detalle, accesibilidad y pruebas. Los colores de mesa salen de los pedidos
abiertos de `GET /halls/{id}/orders` (`waiting`/`eating`; sin pedido, libre).

No hay botón de guardado global ni lote: cada arrastre, resize o rotación se
persiste al soltar con `PATCH` de geometría (`updateTableGeometry` /
`updateWallGeometry`) y se reconcilia recargando layout y versiones. Ante un
error el lienzo revierte al último documento confirmado y muestra el mensaje;
las altas, bajas y enlaces siguen recargando layout/versiones. El paquete es
solo presentación: no contiene HTTP, DPoP ni modelos del backend.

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

Origen seguro por defecto: `https://localhost:8443`. Nativo admite CA PEM con
`--dart-define=PROMETEO_CA_CERT_BASE64=<base64-del-PEM>`; web usa confianza manual
del navegador/SO. Solo HTTPS, sin callbacks que acepten cualquier certificado.
Tokens Bearer anteriores o sin clave no se restauran. Red/5xx conservan sesión y
permiten reintento; 401/403 o rol/expiración rechazados la eliminan.
Logout elimina clave y token aun sin conexión.

**Límite:** el tiempo real del dashboard ya usa el WSS de operación con DPoP y
suscripciones por salón; el realtime no reenvía eventos de catálogo, por lo que
esos cambios se reparan por HTTPS. Catálogo, salones, métricas, empleados e
historial conservan sus pantallas y no acreditan aquí integración real.
Dockerfile requiere contexto `apps/`, incluidos ambos clientes y `packages/device_auth`:
`docker build -f apps/admin_client/Dockerfile apps`.
