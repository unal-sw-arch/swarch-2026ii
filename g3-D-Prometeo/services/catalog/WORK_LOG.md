# Catálogo — bitácora

## Aceptación conjunta REAL — task_3918bd6326ed / ctx_9b3ab0f70bc3

### Alcance y permisos

- Recargada `ub-mode`; revisadas fuentes actuales de transporte admin/device_auth,
  configuración NGINX, inicialización/semillas DB y arnés de identidad existente.
- Coordinador autorizó expresamente Flutter `--no-pub` en copia temporal,
  Docker/openssl/Python y CA/secrets nuevos bajo `/tmp/opencode`, sin instalaciones,
  `prepare_dev`, Compose, modificaciones de clientes productivos ni volúmenes
  previos. Ediciones limitadas a dos archivos de tests y esta bitácora.
- Aclarado por Orca: token waiter/operational contra catálogo debe dar
  **401 INVALID_SESSION** por audiencia incompatible; login waiter solicitando
  cliente admin debe dar **403 CLIENT_NOT_ALLOWED** en identidad. No se cambió
  semántica ni código de servicios para forzar 403 en catálogo.

### Arnés reproducible

```sh
python -B services/catalog/tests/run_flutter_e2e.py
```

Archivos añadidos:

- `tests/run_flutter_e2e.py`: crea redes/nombres/volumen nuevos, CA propia,
  certificados SAN y clave JWT nueva; arranca PostgreSQL con bootstrap,
  migraciones y semillas actuales montadas read-only, identidad real, catálogo
  real y NGINX construido de la configuración actual. Roles técnicos y
  contraseñas de infraestructura diferentes por dominio; SQL no usa superuser
  desde los servicios. Solo NGINX publica un puerto dinámico en loopback.
  Se copian clientes/paquete Flutter completos (excluyendo builds/cachés) a
  temporal, se reutilizan dependencias resueltas y se redirigen los package roots
  locales a esa copia. No se ejecuta pub get ni instalación.
- `tests/flutter_catalog_e2e_test.dart`: llama las funciones **reales** de
  `restaurante_admin/services/admin_api.dart` y el paquete **real** device_auth.
  Los sockets HTTPS son reales y no hay MockClient ni JWT de fixture sintético;
  solo se simula el plugin de secure storage para ejecutar Flutter test headless.
  La instalación/clave se guarda en archivo privado para restaurar en un segundo
  proceso Flutter. El estado/secretos no se imprimen.

### Recorrido realmente comprobado — APROBADO

**Flutter admin API → device_auth firma ES256 por recurso → HTTPS validando CA
→ NGINX → TLS validando CA/SAN → identidad y catálogo Drogon → libpq
verify-full → PostgreSQL de cada dominio.**

La sesión admin proviene de `loginAdmin(admin,admin)` contra identidad real,
con JWT RS256 firmado por identidad y vinculado a la clave de instalación real;
el arnés no construye un access token. Se restauró también sesión mediante
`/api/v1/auth/session` real.

Comprobaciones iniciales:

- Salud pública `/api/v1/catalog/health` por gateway: 200.
- Cliente sin la CA de pruebas falla con **HandshakeException /
  CERTIFICATE_VERIFY_FAILED**; el cliente con CA explícita conecta.
- Creación de categoría de ingredientes, ingrediente, dos menús, dos categorías
  y dos productos por funciones admin reales.
- Actualización, renombrado, asignación de salón positivo 12345 sin lectura
  operativa de salones, snapshot tipado, lectura de menús/detalle.
- Reordenación inversa de categorías y productos reflejada en snapshot.
- Baja lógica y exclusión del producto inactivo en snapshot.
- **2147483648** y **9007199254740991** regresan exactos como `int` Dart;
  negativos y **9007199254740992** producen 422 `INVALID_PRODUCT`.
- Prueba DPoP firmada para catálogo usada primero en `/menus`: **401
  INVALID_DPOP_PROOF**; la misma prueba todavía no consumida sirve para el
  recurso correcto (**200**) y su repetición da **401**.
- Bearer con JWT admin real da **401**.
- Login real de waiter como operational: válido; ese token contra catálogo da
  **401 INVALID_SESSION**. Login del mismo waiter como cliente admin da
  **403 CLIENT_NOT_ALLOWED** de identidad.

Persistencia comprobada:

- Reinicio del contenedor **PostgreSQL sobre el mismo volumen nuevo** y
  reinicio del **proceso catálogo**; no se borraron ni reconstruyeron datos.
- Segundo proceso Flutter restaura la misma instalación y sesión contra identidad,
  consulta catálogo con prueba nueva, conserva BIGINT máximo exacto y baja lógica.
- La prueba consumida antes de reiniciar sigue siendo rechazada **401
  INVALID_DPOP_PROOF**, mientras una prueba nueva de la misma instalación funciona.
  Se exige expresamente edad <300 s (la ventana configurada de esta prueba),
  evitando confundir persistencia con rechazo por prueba caducada.
- Versiones, checksums y `applied_at` de las migraciones de catálogo idénticos
  antes/después; no hubo reaplicación.

### Ejecución final y artefactos

Comando reproducible anterior: **exit 0**, dos fases Flutter, **1 test aprobado
en cada fase** (`initial` y `restored`). También hubo una ejecución completa
verde previa; no se repitieron suites unitarias C++ ni npm/analyze/test globales.

Fixture final: `/tmp/opencode/catalog-flutter-e2e-6ms5fffj`.
Gateway: `https://localhost:46013`.
`manifest.json` y `result.json` registran recursos y resultado sin secretos.
Seis logs privados (`flutter-initial`, `flutter-restored`, PostgreSQL,
identidad, catálogo y gateway) escaneados contra contraseñas de infraestructura,
JWT real, prueba DPoP y marcador PEM privado: **ninguna coincidencia**.
AST Python y whitespace de los dos archivos nuevos: **aprobados**.

Recursos finales **conservados**, sin borrar nada:

- Contenedores `prometeo-e2e-229c9089bf-{postgres,identity,catalog,gateway}`.
- Redes nuevas `prometeo-e2e-229c9089bf-api` y
  `prometeo-e2e-229c9089bf-dbnet` (DB interna).
- Volumen nuevo `prometeo-e2e-229c9089bf-data`.
- Identidad/catalog corren UID/GID **1000:1000**, override no-root deliberado
  para leer binds privados del host (igual mecanismo de Compose de desarrollo).
  Las imágenes mantienen sus usuarios por defecto sin modificación.
- Imágenes efectivas: identidad `644573485733...`, catálogo
  `4d4b4cec2bb5...`, gateway recién construido `0c044d4ee65f...`,
  DB `042cf8b5544f...`; código DB actual montado read-only.

### Fallos del arnés encontrados y corregidos

1. Primer stack `prometeo-e2e-de1bced3aa-*`, fixture
   `/tmp/opencode/catalog-flutter-e2e-02dyfs6h`: Docker no publica puertos cuando
   gateway solo tiene redes internas. Readiness falló de forma acotada; se
   corrigió usando puente API nuevo ordinario y DB interna, publicación solo
   127.0.0.1. No fue un fallo de servicio.
2. Segundo stack, fixture `/tmp/opencode/catalog-flutter-e2e-ut4npu6m`:
   copia selectiva inicialmente omitía package_graph y assets; tras dos señales
   de ese mismo supuesto se sustituyó por copiar estructura completa de apps.
   La prueba TLS negativa esperaba ClientException pero Dart emitió
   HandshakeException; se corrigió el matcher al tipo real, sin relajar rechazo.
   Esa fase inicial finalmente pasó.
3. Ejecución completa anterior verde:
   `/tmp/opencode/catalog-flutter-e2e-48wav8ep`, gateway localhost:52559.
   También se conservó. Todos esos recursos son nuevos de esta tarea, nunca
   stacks/volúmenes `.local` previos; no se limpian automáticamente.

### No comprobado / pendiente

- No renderizado UI, interacción de pantallas, navegador/Flutter web ni
  keystore nativo del sistema: Flutter test headless usa plugin storage simulado.
  Sí se ejecutaron transporte, modelos y APIs admin productivos sin modificarlos.
- No integración operativa de salones/pedidos, RabbitMQ, sincronización, carga,
  restauración desde backup ni fallos durante COMMIT: fuera de esta aceptación.
- No instalaciones host, commits, push, cambios DB/clientes/gateway productivos,
  ni eliminación de contenedores/redes/volúmenes.
- Sin bloqueos de aceptación conjunta pendientes; revisión global y decisión de
  conservar/limpiar recursos quedan al coordinador.

- Leídos AGENTS.md, CONTRIBUTING.md y fuentes D1; cargadas ub-mode y orchestration.
- Coordinador confirmó JWT admin en lecturas y mutaciones; base `prometeo_catalog`,
  tablas en `public`, replay `(jkt,jti,expires_at timestamptz)`.
- Alcance exclusivo services/catalog y docs/contratos/catalogo.md; sin commits,
  sin tocar identidad, sin RabbitMQ, idempotencia ni consulta operativa de salones.
- Plan aprobado: fijar pruebas antes de implementación, separar seguridad,
  validación/dominio, persistencia y HTTP; compilar en contenedor aislado con
  dependencias fijadas de identidad y parche de cabeceras duplicadas.

## Implementación y decisiones

1. Añadidos primero contrato de seguridad y test C++; rojo real de CMake por
   `security.cpp` ausente. Implementados RS256 público y DPoP ES256 con el perfil
   fijado de identidad, sin importar ni modificar el servicio identidad.
2. Añadidas pruebas de configuración/HTTP/SQL y contratos runtime; segundo rojo
   real de CMake por `config.cpp`/`main.cpp` ausentes. Separados transporte,
   validación, SQL, lectura consistente y mutaciones. Las ampliaciones de
   dominio y parte de las pruebas SQL se verificaron después de implementar;
   no se afirma que todo el incremento siguiera un ciclo rojo conductual.
3. Dos workers/cola 32; conexiones libpq por operación limitadas por esos workers,
   TLS verify-full, timeout conexión 5 s, sentencia 5 s, bloqueo 3 s.
   Errores estáticos sin tokens, conninfo, cuerpos, SQL ni texto de bibliotecas.
4. Todas las mutaciones adquieren `pg_advisory_xact_lock(17852026,1)` dentro de
   READ COMMITTED: validación, MAX y permutaciones tienen un escritor coherente
   entre instancias. Categorías reordenan en dos fases fuera del rango anterior;
   productos reemplazan sus posiciones dentro de la misma transacción.
5. Revisado SQL del worker DB. Consultado al coordinador por la diferencia
   `INTEGER` vs Number.isSafeInteger de precios: aprobó BIGINT/rango seguro y
   el worker DB añadió su propia migración acumulativa 0003. No se editó DB.
   Parser de importes JSON integrales usa `asInt64`, no `asInt` ni paso por double;
   salida también Int64. Tests de 2147483648 y 9007199254740991 pasan.
6. Mantenidas reglas de jerarquía, isSpecial heredado, categoría/producto mismo
   menú, ingredientes existentes, salones secundarios, permutación completa,
   PATCH completo con categoría fija y baja lógica. Referencias de salón
   positivas sin validar existencia ni consulta a operación. La regla D1 de
   categoría/producto mismo menú era aplicación, no FK compuesta D1.
7. Dockerfile mismo perfil/commits de identidad y parche independiente obligatorio
   del parser Drogon. Dos errores intermedios de compilación en tests (nombre
   `raw` repetido y dependencia de cabecera Timestamp) se corrigieron; builds
   posteriores verdes. No se ocultaron con omisiones.
8. Documentados contrato/README/features y arnés Docker reproducible que crea
   DB nueva sin puertos y conserva sus fixtures; ninguna instalación host.

## Evidencia real (2026-11-25)

### Compilación y suites C++

```sh
docker build --target test -t prometeo-catalog-worker-test:ctx3cfbe85f845c services/catalog
```

**Verde**: GCC 12.2/C++20, OpenSSL 3.0.22, ICU 72.1, libpq 15.20,
Drogon y jwt-cpp fijados. CTest final: **5 suites aprobadas, 2 omitidas**
por ausencia deliberada de variables de integración en build:

- `catalog_security`: RS256/issuer/kid/admin, expiración/futuro, no Bearer;
  DPoP firma/JWK/htu/htm/ath/iat/cnf.jkt, límite de frescura, clave ajena,
  JWK privada/curva ajena y JSON con miembros repetidos.
- `catalog_domain`: IDs/listas/nombres/descripción/importes seguros y rechazo
  de negativos/fracciones/desbordamiento.
- `catalog_config`: TLS obligatorio, origen HTTPS, clave pública requerida,
  edad DPoP.
- `catalog_http`: éxito autenticado, snapshot/menús/404, replay rechazado antes
  de leer/escribir, JSON inválido, error sin secretos, headers Host/Forwarded
  no confiables. Parser **real fijado** de Drogon: cabeceras Authorization y
  DPoP duplicadas rechazadas, path original codificado correctamente vinculado.
- `catalog_worker_pool`: rechazo de cola saturada.
- `catalog_postgres` y `catalog_network`: **omitidas solamente en build**;
  ejecutadas realmente por separado como sigue.

Imagen test final:
`sha256:d477abf1f90e7e1bc02cd851225ab7cf6aaef51ccf5d1ef75d89e8596d860ad0`.

### PostgreSQL real aislado — aprobado

```sh
sh services/catalog/tests/run_isolated_postgres.sh \
  prometeo-catalog-worker-test:ctx3cfbe85f845c \
  prometeo-catalog-test-final-ctx3cfbe85f845c
```

Exit **0**. PostgreSQL 17-bookworm nuevo, PGDATA tmpfs, sin red externa ni
puertos publicados; tres migraciones catálogo leídas sin modificar y aplicadas
solo a esta DB sintética. Cliente libpq TLS **verify-full real**.

Comprobado: snapshots; todas las familias de comandos; duplicado/409; rollback
de creación por primario ocupado; padre inválido/herencia; producto de otro menú
rechazado; ordenación inversa sin colisiones; dos creaciones concurrentes;
reordenación compitiendo con creación (200 o 422 completo, sin orden parcial,
cinco posiciones únicas/densas); pesos grandes exactos; asignación de salón 999
sin existencia; asignación inválida no altera la previa; baja lógica/segundo
DELETE 404; replay simultáneo acepta exactamente una prueba, sigue rechazado
al recrear repositorio y admite nueva ventana tras purga. Hostname ajeno y
CA ausente fallan cerrados.

El fixture usa rol postgres/trust **solo en namespace aislado sin puertos**;
no certifica ACL de despliegue productivo. ACL/migraciones del rol técnico
pertenecen a la evidencia independiente del worker DB.

### Runtime e HTTPS real — aprobados

```sh
docker build -t prometeo-catalog-worker-runtime:ctx3cfbe85f845c services/catalog
```

Runtime construido:
`sha256:4d4b4cec2bb54b6098d2cc00c211bee1d08cac22639fbd97a1f4fbb6ac20abaa`.
Código runtime idéntico al final; cambios posteriores fueron pruebas/README.
Contenedor `prometeo-catalog-runtime-ctx3cfbe85f845c`, UID/GID **10001:10001**,
sin puertos publicados, claves sintéticas montadas read-only, TLS a DB v2.

`catalog_network_tests` compilado desde fuentes actuales se ejecutó en
namespace compartido con DB v2 y fixture `CATALOG_NETWORK_FIXTURES=/fixtures`:
exit **0**, OpenSSL verifica CA/hostname TLS en sockets reales; `/health` 200,
sin token 401, snapshot 200, repetición proof 401, menús 200, POST admin 201,
cabecera DPoP duplicada 401 y Bearer 401. Esta prueba sí pasó por listener/router
Drogon y libpq, no por un mock del controlador.

Arranque sin configuración:
`docker run --rm --network none prometeo-catalog-worker-runtime:ctx3cfbe85f845c`
devuelve **1 esperado**, con mensaje estático sin secretos.
`sh -n services/catalog/tests/run_isolated_postgres.sh` y revisión whitespace:
exit **0**.

## Recursos sintéticos conservados / omisiones

- DBs propias conservadas, sin tocar las del worker DB ni stacks previos:
  `prometeo-catalog-service-db-ctx3cfbe85f845c`,
  `prometeo-catalog-service-db-v2-ctx3cfbe85f845c`,
  `prometeo-catalog-test-final-ctx3cfbe85f845c`.
  Las dos primeras corresponden a iteraciones reales anteriores de SQL/HTTPS;
  la tercera a suite SQL final ampliada.
- Runtime propio anterior, imagen test/runtime con tags arriba; sin volúmenes
  operativos. CA final `/tmp/opencode/catalog-pg-jHnw7J`; build incremental
  `/tmp/opencode/catalog-build-ctx3cfbe85f845c`; claves **solo sintéticas**
  `/tmp/opencode/catalog-network-ctx3cfbe85f845c`.
  No se borran datos/recursos automáticamente; queda al coordinador decidir
  conservación/limpieza explícita.
- No ejecutados npm/Flutter desde este worker: verificación transversal queda
  al coordinador, que tiene workers exclusivos de clientes/infraestructura;
  no se atribuyen esos resultados a este servicio.
- No ejecutados crapper/dryer/mutator ni se declaran umbrales: herramientas
  no incorporadas/autorizadas. No probado rendimiento/carga prolongada,
  fallo de proceso durante COMMIT, reinicio del servidor PostgreSQL ni flujo
  real de gateway/Flutter en esta tarea. Persistencia de replay se comprobó
  en PostgreSQL y recreando repositorio, no mediante reinicio de proceso.
- Sin eventos, idempotencia, consulta de salones operativos, commits ni push.
  No hay bloqueos pendientes dentro del alcance; falta revisión e integración
  global del coordinador.
