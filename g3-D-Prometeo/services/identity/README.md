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
  y `X-Prometeo-Client`.
- `POST /api/v1/auth/logout`: misma autenticación, 204 sin cuerpo; **no** revoca
  anticipadamente el JWT ni otras instalaciones.
- `GET /health`: consulta real `SELECT 1` sobre PostgreSQL TLS; 200/503.
- `GET /.well-known/jwks.json`: exclusivamente JWK RSA pública.
- Registro ausente; ruta no registrada, 404.

Todas las respuestas de autenticación son `Cache-Control: no-store`.
Los errores no incluyen mensajes internos y llevan desafío `WWW-Authenticate: DPoP`.
Roles: `admin` solamente en cliente `admin`; `waiter` solamente en `operational`.
El JWT conserva `exp=iat+43200`; restaurar no prolonga su duración.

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
users(id integer, name, role, username, password_hash)
dpop_replays(jkt text, jti text, expires_at timestamptz, PRIMARY KEY(jkt,jti))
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

## Límites y verificaciones pendientes

- Perfil RFC 9449: ES256/P-256, `typ`, JWK solo pública, RFC 7638 `jkt`,
  `htm/htu/iat/jti` y `ath` en session/logout; no nonce del servidor.
- No protege contra un dispositivo comprometido que pueda copiar/usar la clave.
  No hay revocación global, cambios de permisos efectivos antes de expirar,
  rotación de claves en caliente ni limitación de intentos por cuenta.
- Relojes del cliente/servidor deben estar sincronizados; no se admiten pruebas
  futuras. `htu` excluye query/fragmento, conserva path externo codificado y usa
  el origen configurado; no implementa descubrimiento ni redirecciones.
- Las pruebas HTTP son de frontera en proceso, no una prueba de TLS sobre red.
- El coordinador ejecutó el recorrido conjunto: 12/12 E2E independientes y
  4/4 integraciones Flutter contra TLS real y PostgreSQL. La prueba aislada DB
  de CTest sigue omitiéndose sin opt-in; no se confunde con el E2E.
- CTest marca la integración DB como **Skipped**, no aprobada, sin opt-in.
  Para ejecutarla solo contra una base **aislada**, previamente migrada y TLS:
  `IDENTITY_ALLOW_DATABASE_TESTS=1 IDENTITY_TEST_DATABASE_URL='<conninfo TLS>' ctest --test-dir build -R identity_postgres --output-on-failure`.
  Escribe filas replay con prefijo aleatorio que caducan; no borra usuarios/datos.
- Verificaciones de cloud y Flutter corresponden al coordinador/otros workers;
  no se sustituyen por estas pruebas C++.

Evidencia y secuencia TDD: [WORK_LOG.md](WORK_LOG.md).
Resultados finales y límites de dispositivos físicos: [verificación del incremento](../../docs/development/testing.md#resultado-del-incremento-funcional-de-login).
