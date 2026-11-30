# Feature: autenticación

Fuente normativa: [contrato de identidad](../../../../docs/contratos/identidad.md).

- `domain.*`: usuario, rol/cliente, errores y puertos de repositorio/reloj.
- `username.cpp`: trim y minúsculas Unicode compatibles con el origen mediante ICU.
- `auth_service.*`: login, restauración/logout autenticados y consumo de replay
  exclusivamente después de validar credenciales, rol y pruebas.
- `dpop.*`: verificación ES256/P-256 y vínculo de instalación.
- `access_tokens.*`: emisión/verificación RS256, claims tipados, duración fija y JWKS.
- `jose.h`, `crypto.*`: parser estricto; adaptadores jwt-cpp/OpenSSL para JWK,
  PEM, RFC 7638 y codificación. Las firmas JWS las verifica jwt-cpp.
- `password.*`: compatibilidad scrypt con el origen Node, parámetros acotados.
- `postgres_repository.*`: libpq parametrizado, TLS y replay persistente atómico.
- `http_controller.*`: contrato HTTP y despacho al pool; sin lógica SQL o KDF.

Reloj, repositorios y comprobación de salud se inyectan para pruebas reales sin
red. Los fixtures no son responsabilidad de esta feature y nunca se crean en
producción. No se implementan refresh, registro ni revocación anticipada.
