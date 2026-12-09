# Identidad de instalación

Paquete mínimo compartido por dependencias `path` explícitas de ambos clientes.
No importa ninguno de ellos ni contiene UI, catálogos, salones o reglas de negocio.
La excepción de reutilización permite compartir seguridad sin importar servicios
del operativo desde el administrativo; cada aplicación declara su cliente y rol.

## Puntos de entrada

- `DeviceKey`: clave EC P-256 generada con PointyCastle 4.0.0 y entropía de
  `Random.secure`; ES256/SHA-256 mediante la biblioteca (RFC 6979), firma JOSE
  de 64 bytes `r || s`, JWK exclusivamente pública y huella RFC 7638. Firma
  destinos `https` y `wss` sin alterar `htu`.
- `IdentityClient`: login, verificación/restauración y logout del
  [contrato vinculante](../../../docs/contratos/identidad.md). Construye una
  prueba nueva con `jti` aleatorio de 144 bits por solicitud y `ath` solo en
  recursos autenticados. No sigue redirecciones ni decodifica JWT para autorizar.
- `IdentityClient.authenticatedRequest`: recibe token, método, ruta absoluta local
  (con query opcional) y JSON opcional. Lee clave/token persistidos, exige coincidencia
  del token y añade Authorization **DPoP**, prueba nueva con `ath` y
  X-Prometeo-Client. Rechaza destinos externos y fragmentos antes del envío.
  Devuelve `http.Response` sin reinterpretar estados/cuerpo de cada recurso;
  el propietario conserva modelos y errores. Usa el mismo transporte TLS verificado.
  La operación completa comparte la cola de login/session/logout: no se entregan
  cabeceras reutilizables fuera de esa exclusión.
- `IdentityClient.authenticationHeaders`: devuelve únicamente
  `Authorization: DPoP <token>` y una prueba nueva para un `method`/`uri`
  arbitrarios, sin enviar HTTP y sin exponer la clave. Lo usa el transporte WSS
  (`htu = wss://host/api/v1/realtime`); exige que el token coincida con la
  instalación persistida y comparte la misma exclusión y reloj.
- `SecureSessionStorage`: un único registro versionado de clave privada y token
  en `flutter_secure_storage`, separado por namespace y ligado a origen/cliente.
  El token anterior Bearer se elimina; no existe migración sin clave.
- `createIdentityTransport`: transporte condicional; nativo añade exclusivamente
  la CA PEM codificada base64 de `PROMETEO_CA_CERT_BASE64` a `SecurityContext`.
  Web usa confianza del navegador/SO. No se aceptan certificados inválidos.
- `identityOrigin`: `RESTAURANT_API_URL`, HTTPS obligatorio, por defecto
  `https://localhost:8443`; sin descubrimiento de servidores.

La clave se persiste antes del login. El token solo se escribe después de validar
`token_type: DPoP`, estructura, expiración UTC futura y rol esperado del servidor.
Un fallo de escritura impide declarar exitoso el login. Las operaciones del mismo
cliente se serializan para no resucitar una sesión durante logout.
Restauración siempre consulta al servidor que verifica RS256, audiencia y posesión:
401/403 o rol/expiración inválidos eliminan el registro; red/5xx/mala respuesta
no lo eliminan y propagan un error a la pantalla de reintento.
Logout intenta notificar y elimina localmente token y clave aun sin red; un error
del almacén seguro no se oculta como borrado exitoso. No hay refresh ni revocación
global anticipada; otra instalación conserva su propia sesión.
Un logout con token obsoleto no elimina una instalación con una sesión distinta.

## Verificación y dependencias

Flutter 3.44.7 / Dart 3.12.2; PointyCastle 4.0.0 requiere Dart ^3.2.0 y su API
P-256/ECDSA/SHA256 se comprobó en el código resuelto y con verificador público.
Se mantiene `flutter_secure_storage` ^10.3.1 compatible con los clientes, sin
actualizar a una versión que requiera otro compileSdk Android.

```sh
flutter pub get
flutter analyze
flutter test --reporter expanded
```

Tests verifican criptografía pública interoperable, formato raw, huella, `ath`,
`htu`, `htm`, `iat`, `jti` nuevo, instalaciones independientes, copia de token,
restauración tras recrear el cliente, rechazo de rol/expiración/Bearer/sin clave,
almacenamiento atómico, namespaces, errores HTTP/red y logout sin red.
`authentication_headers_test.dart` cubre las cabeceras WSS DPoP reutilizando la
misma JWK y el reloj inyectado, sin enviar HTTP, y rechaza tokens ajenos u
orígenes inseguros.
Los tests HTTP usan `MockClient` inyectable; no sustituyen aceptación integrada
contra Drogon/PostgreSQL/NGINX ni una prueba en dispositivos físicos.
`resource_tls_test.dart` usa OpenSSL y un servidor HTTPS efímero de prueba para
verificar confianza explícita, rechazo de CA/SAN incorrectos y no seguir 307 con
credenciales. No implementa un backend alternativo ni arranca el stack.

### Integración HTTPS opt-in

`test/identity_integration_test.dart` usa `IdentityClient`, PointyCastle y el
transporte IO reales contra el stack, con CA explícita y fixtures de desarrollo.
El almacenamiento es en memoria: no acredita un almacén seguro físico.

```sh
flutter test test/identity_integration_test.dart \
  --dart-define=IDENTITY_INTEGRATION=true \
  --dart-define=RESTAURANT_API_URL=https://localhost:18443 \
  --dart-define=PROMETEO_CA_CERT_BASE64=BASE64_DE_LA_CA_PUBLICA
```

Sin opt-in se informa como omitida. No ejecutarla contra producción.
