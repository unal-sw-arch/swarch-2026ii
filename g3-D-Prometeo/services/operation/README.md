# Servicio operación C++20 / Drogon

Lecturas HTTPS/TLS de layout en `8080`, PostgreSQL propio `prometeo_operation`,
tablas `public`. Este incremento (P3-2a) solo expone listas y layout de salón;
no hay escrituras, pedidos, eventos, historial ni migración automática al
arrancar. Contrato: [`../../docs/contratos/operacion.md`](../../docs/contratos/operacion.md).

## Configuración requerida

| Variable | Uso |
|---|---|
| `OPERATION_DATABASE_URL` | libpq conninfo/URI, dbname=prometeo_operation, host TCP, sslmode=verify-full, sslrootcert explícita |
| `OPERATION_TLS_CERT_FILE` / `OPERATION_TLS_KEY_FILE` | Certificado/clave TLS montados y legibles por UID 10001 |
| `JWT_PUBLIC_KEY_FILE` | PEM RSA pública >=2048 bits montada; nunca clave privada JWT |
| `JWT_KEY_ID` / `JWT_ISSUER` | Deben coincidir con identidad |
| `PUBLIC_API_ORIGIN` | Origen HTTPS externo sin path, query ni barra final; incluye puerto externo si aplica |
| `DPOP_MAX_AGE_SECONDS` | Opcional, 60 por defecto, rango 1..3600, sin tolerancia de futuro |

Sin secretos por defecto. No se imprime conninfo, tokens, cuerpos ni excepciones
de bibliotecas. Configuración inválida impide abrir el listener. Rol técnico de
operación sin privilegios DDL; migraciones las aplica el componente DB aparte.

## Construcción y pruebas

```sh
docker build --target test -t prometeo-operation:test services/operation
docker build -t prometeo-operation:local services/operation
sh services/operation/tests/run_isolated_postgres.sh prometeo-operation:test prometeo-operation-test-UNIQUE
```

Contexto **services/operation**, mismo perfil fijado que identidad/catálogo:
Drogon commit `3aae769cc405cf5abb9d477675c6430924f02c7c`, jwt-cpp commit
`e71e0c2d584baff06925bbb3aad683f677e4d498`, Debian bookworm / OpenSSL 3 /
JsonCpp / libpq. El parche de cabeceras DPoP duplicadas es el mismo.

CTest incluye seguridad, dominio, configuración, HTTP y saturación de cola.
`operation_postgres` devuelve **77/omitido** si falta
`OPERATION_TEST_DATABASE_URL`; no se presenta ese resultado como integración
verde. Para ejecutarlo se exige una base TLS **nueva, vacía y aislada**, con las
migraciones `database/postgres/migrations/operation` ya aplicadas:

```sh
OPERATION_TEST_DATABASE_URL='host=... dbname=prometeo_operation user=... sslmode=verify-full sslrootcert=...' \
  ctest --test-dir build -R operation_postgres --output-on-failure
```

## Límites operativos

Dos workers de persistencia, 32 trabajos en espera, rechazo por saturación 503;
máximo dos conexiones libpq simultáneas por proceso. Timeout de conexión 5 s,
sentencia 5 s y bloqueo 3 s. HTTP: dos threads, cuerpo 64 KiB, 256 conexiones e
inactividad 30 s. Las conexiones se abren por operación y se cierran al terminar.
Las lecturas usan REPEATABLE READ READ ONLY y ordenan por `id`; el replay DPoP se
consume de forma atómica en `public.dpop_replays` de esta misma base. No hay
pool persistente, reintentos automáticos ni consulta a identidad.
