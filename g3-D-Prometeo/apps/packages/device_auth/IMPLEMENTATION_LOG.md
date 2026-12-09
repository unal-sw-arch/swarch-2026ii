# Registro del incremento de clientes

## Alcance y decisiones ya aprobadas

Solo `apps/admin_client`, `apps/operational_client` y el paquete autorizado
`apps/packages/device_auth`. Se leyeron AGENTS, CONTRIBUTING, README y las 164
líneas del contrato `docs/contratos/identidad.md`; se cargaron `ub-mode` y la guía
Orca de orchestration antes de cambiar código. Se inspeccionó el estado Git y
no se revirtieron cambios de otros workers. No hubo subworkers, stage, commit,
fetch, push, instalaciones globales, despliegue o herramientas auxiliares ub-mode.

## Acciones y motivo

1. Inspección de adaptadores, almacenamiento, splash/login, pruebas y Dockerfiles:
   el origen era Cloudflare, autenticación Bearer y tokens sin clave.
2. Consulta del metadato público de PointyCastle: 4.0.0, SDK ^3.2.0; revisión de
   `ECKeyGenerator` y `ECDSASigner` de la dependencia resuelta para comprobar API
   P-256/SHA-256/RFC 6979 real, sin depender de ECDSA nativo no verificado.
3. Tests escritos antes de la implementación compartida. El primer comando
   detectó además un paréntesis incorrecto en el test; se corrigió antes de volver
   a ejecutar el rojo: biblioteca `device_auth.dart`/DeviceKey ausentes.
   Este rojo de paquete fue de compilación, no una verificación criptográfica ya
   ejecutada. Luego se implementaron generación, serialización segura, firma raw,
   prueba, transporte, registro único y cliente de identidad.
4. TDD observable de ambos adaptadores **antes de modificarlos**:
   `flutter test --reporter expanded test/client_identity_test.dart` y
   `flutter test --reporter expanded test/admin_identity_test.dart` fallaron con
   `Expected operational/admin, Actual null`: el login no enviaba `client`.
   Después de integrar el paquete pasaron, incluida la prueba DPoP y origen local.
5. Integración sin rediseño de login/splash/logout. Retirada exclusiva del registro
   inicial y enlaces. Las pruebas de registro se sustituyeron justificadamente por
   ausencia de acceso al registro; se preservaron pruebas de dashboard/salas.
6. Migración de restauración operativa: los callbacks antiguos permitían omitir
   la clave; ahora se usa cliente HTTP inyectable y almacén seguro simulado,
   manteniendo escenarios válidos/rechazados/red. La red se propaga a reintento,
   sin borrar credenciales. Admin dejó de borrar ante cualquier excepción.
7. Cobertura adicional de namespaces, Bearer/sin clave/corrupción, expiración,
   rol incorrecto, dos instalaciones, copia de token, firma pública independiente,
   alteración de firma, `ath`, huella y `jti`, red/5xx, logout offline y concurrencia.
8. Test nativo de CA inválida escrito primero; rojo por falta del parámetro
   inyectable en la implementación IO, luego verde al añadirlo. Producción sigue
   tomando solo `PROMETEO_CA_CERT_BASE64`; base64/PEM inválidos fallan cerrados.
9. Dockerfiles con contexto explícito `apps/`, paquete compartido, origen HTTPS y
   versión Flutter 3.44.7 comprobada en el entorno. README de cada responsabilidad
   aclara el alcance; no se editó Compose ni documentación raíz.
10. Dependencias resueltas con `flutter pub get` en paquete y ambos clientes.
    Se conservaron lockfiles; el SDK local ajustó versiones fijadas de utilidades
    de test compatibles con Flutter 3.44.7 / Dart 3.12.2.

## Evidencia ejecutada

- `flutter analyze` en los tres directorios: se corrigió un import sin uso de
  `foundation.dart` que dejó la retirada del registro; no se suprimieron lints.
- `flutter test --reporter expanded` en los tres directorios: suite completa,
  incluidos tests anteriores no relacionados con autenticación.
- `flutter build web --release --no-pub` en ambos clientes: compilación exitosa y
  Wasm dry run exitoso; no se publicaron sus artefactos.
- Comprobaciones adicionales exigidas por AGENTS, sin modificar código ajeno:
  `npm run cloud:typecheck` aprobado y `npm test` aprobado, **13/13**.

Resultados finales: analyze sin incidencias en los tres; tests operativo **39/39**,
administrativo **39/39** y paquete **22/22** aprobados. Logs de última suite:
`/tmp/opencode/prometeo-operational-final-test.log`,
`/tmp/opencode/prometeo-admin-final-test.log`,
`/tmp/opencode/prometeo-device-auth-final-test.log`.
`git diff --check -- apps/admin_client apps/operational_client apps/packages`
terminó sin errores. Ambas compilaciones web terminaron con `Built build/web`;
no hubo timeout interpretado como éxito.

## Límites de la evidencia

Tests HTTP usan MockClient; el verificador ES256 es PointyCastle con clave pública
extraída del JWS y firma JOSE separada, no un mock de firma. No se ejecutó una
aceptación Flutter real contra NGINX/Drogon/PostgreSQL ni dispositivos físicos,
ni un handshake con CA real de desarrollo. Tampoco se construyeron imágenes
Docker o binarios Android/iOS/Linux; las compilaciones ejecutadas fueron web.
Las pruebas de dominios conservados no acreditan backend nuevo: catálogos,
salones, pagos, empleados, historial, reportes y tiempo real siguen pendientes.
No se simularon esos dominios. La verificación de RS256 y expiración fija de
12 horas pertenece al endpoint del servidor, no a un decode local sin verificar.

## Integración final del coordinador

El encargo posterior de integración se interrumpió por límite de uso antes de
crear su prueba. El coordinador añadió `test/identity_integration_test.dart`:
4/4 pruebas aprobadas contra NGINX → Drogon → PostgreSQL reales por HTTPS con
CA explícita, firma PointyCastle y transporte IO, sin `MockClient`.
El almacenamiento es en memoria; no acredita Android/iOS ni un dispositivo físico.
La suite normal conserva 22 pruebas aprobadas y omite explícitamente las cuatro
integraciones sin opt-in. El análisis final de paquete y ambos clientes no tuvo
incidencias; las suites de clientes aprobaron 39 pruebas cada una.
