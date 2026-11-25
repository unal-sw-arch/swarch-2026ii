# Servicio catálogo C++20 / Drogon

HTTPS/TLS en `8080`, PostgreSQL propio `prometeo_catalog`, tablas `public`.
No hay llamadas a identidad/operación, RabbitMQ, lectura operativa de salones,
cache D1, eventos, idempotencia ni migración automática al arrancar.
Contrato: [`../../docs/contratos/catalogo.md`](../../docs/contratos/catalogo.md).

## Configuración requerida

| Variable | Uso |
|---|---|
| `CATALOG_DATABASE_URL` | libpq conninfo/URI, dbname=prometeo_catalog, host TCP, sslmode=verify-full, sslrootcert explícita |
| `CATALOG_TLS_CERT_FILE` / `CATALOG_TLS_KEY_FILE` | Certificado/clave TLS montados y legibles por UID 10001 |
| `JWT_PUBLIC_KEY_FILE` | PEM RSA pública >=2048 bits montada; nunca clave privada JWT |
| `JWT_KEY_ID` / `JWT_ISSUER` | Deben coincidir con identidad |
| `PUBLIC_API_ORIGIN` | Origen HTTPS externo sin path, query ni barra final; incluye puerto externo si aplica |
| `DPOP_MAX_AGE_SECONDS` | Opcional, 60 por defecto, rango 1..3600, sin tolerancia de futuro |

Sin secretos por defecto. No se imprime conninfo, tokens, cuerpos ni excepciones
de bibliotecas. Configuración inválida impide abrir el listener. Rol técnico de
catálogo sin privilegios DDL; migraciones las aplica el componente DB aparte.

## Construcción y pruebas

```sh
docker build --target test -t prometeo-catalog:test services/catalog
docker build -t prometeo-catalog:local services/catalog
sh services/catalog/tests/run_isolated_postgres.sh prometeo-catalog:test prometeo-catalog-test-UNIQUE
```

Contexto **services/catalog**, igual patrón de identidad; Drogon commit
`3aae769cc405cf5abb9d477675c6430924f02c7c`, jwt-cpp commit
`e71e0c2d584baff06925bbb3aad683f677e4d498`, Debian bookworm / OpenSSL 3 /
JsonCpp / ICU 72 / libpq. Parche local obligatorio contra cabeceras DPoP y
Authorization duplicadas; CMake permite probar el parser real con
`-DDROGON_SOURCE_DIR=/tmp/drogon`.

CTest incluye seguridad, dominio, configuración, HTTP/parser y saturación de
cola. `catalog_postgres` devuelve **77/omitido** si falta
`CATALOG_TEST_DATABASE_URL`; no se presenta ese resultado como integración verde.
Para ejecutarlo se exige una base TLS **nueva, vacía y aislada**, con las tres
migraciones `database/postgres/migrations/catalog` ya aplicadas:

```sh
CATALOG_TEST_DATABASE_URL='host=... dbname=prometeo_catalog user=... sslmode=verify-full sslrootcert=...' \
  ctest --test-dir build -R catalog_postgres --output-on-failure
```

El arnés Docker crea un contenedor/PGDATA tmpfs nuevo sin puertos publicados,
sin credenciales reales; conserva el contenedor para inspección. El test agrega
fixtures; no borra ni reinicia bases. Nunca apuntarlo a datos reales.
Ver evidencia efectiva y omisiones en `WORK_LOG.md`.

`catalog_network_tests` comprueba sockets HTTPS reales con OpenSSL verificando
CA/hostname: requiere runtime ya iniciado y `CATALOG_NETWORK_FIXTURES` con
`tls.crt`, `jwt.private`, `ec.private` sintéticas; `--prepare DIR` crea las claves
JWT/DPoP efímeras y `jwt.public` para montar en ese runtime. Nunca montar estas
claves de prueba en producción. La prueba de red inserta una categoría sintética.

## Límites operativos

Dos workers de persistencia, 32 trabajos en espera, rechazo por saturación 503;
máximo dos conexiones libpq simultáneas por proceso (no conexiones o colas
ilimitadas). Timeout de conexión 5 s, sentencia 5 s y bloqueo 3 s. HTTP: dos
threads, cuerpo 64 KiB, 256 conexiones e inactividad 30 s.
Las conexiones se abren por operación y se cierran al terminar; no existe pool
persistente de conexiones que crezca sin límite.

Los snapshots usan REPEATABLE READ READ ONLY. Las mutaciones serializan sus
invariantes cruzadas mediante `pg_advisory_xact_lock(17852026,1)` bajo transacción
READ COMMITTED; reordenación de categorías usa posiciones temporales fuera del
rango previo para no colisionar con índices únicos inmediatos.
Los escritores externos deben coordinar el mismo bloqueo; las restricciones DB
son la última defensa, no una promesa de ordenación entre escritores ajenos.
No hay reintentos automáticos de comandos ni garantía de Idempotency-Key.
