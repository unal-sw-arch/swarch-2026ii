# Cliente administrativo

Aplicación Flutter para administrar catálogo, ingredientes, salones, empleados, historial y métricas. Reutiliza la vista operativa del salón mediante una dependencia local explícita a `operational_client`.

## Código

- `lib/features`: pantallas agrupadas por capacidad administrativa.
- `lib/services`: identidad local, sesión y APIs de dominios anteriores pendientes.
- `lib/utils`: formato y utilidades de presentación.
- `test`: pruebas unitarias y de widgets.

Los directorios nativos son integración de Flutter y no deben recibir lógica de negocio. El identificador nativo anterior se conserva para no romper actualizaciones instaladas; el paquete Dart se llama `restaurante_admin`.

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

```sh
flutter pub get
flutter run --dart-define=RESTAURANT_API_URL=https://servidor.lan:8443
flutter analyze
flutter test
```

Origen seguro por defecto: `https://localhost:8443`. Nativo admite CA PEM con
`--dart-define=PROMETEO_CA_CERT_BASE64=<base64-del-PEM>`; web usa confianza manual
del navegador/SO. Solo HTTPS, sin callbacks que acepten cualquier certificado.
Tokens Bearer anteriores o sin clave no se restauran. Red/5xx conservan sesión y
permiten reintento; 401/403 o rol/expiración rechazados la eliminan.
Logout elimina clave y token aun sin conexión.

**Límite:** no se migran ni simulan catálogo, salones, métricas, empleados,
historial o tiempo real del dashboard; sus pantallas no prueban backend nuevo.
Dockerfile requiere contexto `apps/`, incluidos ambos clientes y `packages/device_auth`:
`docker build -f apps/admin_client/Dockerfile apps`.
