# Bitácora del worker de identidad

## Alcance y decisiones

Solo `services/identity/**`; sin stage/commit/push, sin migrar bases, iniciar
stack ni publicar puertos. Leídos `AGENTS.md`, `CONTRIBUTING.md`, decisión 0001,
contrato completo y formato de passwords del origen; cargadas `ub-mode` y
`orchestration`. Las verificaciones de otras aplicaciones quedan a coordinación.

## Acciones y motivos

1. Comprobar Docker disponible y resolver tags con `git ls-remote`, sin fetch
   ni cambios al repositorio: dependencias reproducibles.
2. Escribir interfaces y pruebas de comportamiento antes del núcleo: reloj y
   repositorios inyectables, firmas reales RSA/EC generadas en pruebas.
3. Compilar en Docker y observar rojo por comportamiento ausente, no error de
   compilador: ocho grupos de seguridad fallaron con stubs.
4. Implementar dominio, JWT/DPoP con jwt-cpp, scrypt OpenSSL y orquestación
   de negocio; separar SQL, frontera HTTP y pool del núcleo.
5. Añadir CTest para configuración/TLS, pool acotado y contrato HTTP.
6. Detectar por lectura de Drogon que descartaba cabeceras repetidas; incorporar
   parche mínimo comprobado al build y prueba con el parser real, sin sockets.
7. Añadir prueba NumericDate posterior a 2038: pasó sin cambios correctivos;
   el nombre local `identity-numericdate-red.log` no implica que fallara.
8. Añadir integración PostgreSQL opt-in separada: compilada pero no ejecutada
   contra DB; CTest la declara omitida explícitamente.
9. Revisar manejo de errores, ausencia de logs sensibles, TLS requerido,
   consultas parametrizadas y límites del pool/contraseñas.

## Evidencia ejecutada

Todos los builds se lanzaron desde `services/identity`.

| Comando | Resultado observado |
|---|---|
| `docker version` | Cliente/servidor 29.10.0 disponibles |
| `git ls-remote https://github.com/drogonframework/drogon.git refs/tags/v1.9.14 'refs/tags/v1.9.14^{}'` | `3aae769cc405cf5abb9d477675c6430924f02c7c` |
| `git ls-remote https://github.com/Thalhammer/jwt-cpp.git refs/tags/v0.7.1 'refs/tags/v0.7.1^{}'` | `e71e0c2d584baff06925bbb3aad683f677e4d498` |
| Primer `docker build --target test -t prometeo-identity-worker-test .` | **ROJO**, exit 8 CTest; compilación correcta; ocho grupos fallaron por núcleo ausente o scrypt falso |
| Siguiente build mismo comando | **VERDE**, 3/3 CTest; seguridad 4.18 s, configuración 0.01 s, HTTP 0.86 s |
| Build extendido NumericDate/DB | **VERDE**, 3 aprobadas y 1 integración DB **Skipped**, 3.94 s |

Logs locales íntegros: `/tmp/opencode/identity-red.log`,
`/tmp/opencode/identity-green.log`, `/tmp/opencode/identity-numericdate-red.log`.
El primer intento adicional con `--progress=plain` falló antes de build (125)
porque este host no tiene buildx y usa builder clásico; se retiró esa opción.
Esto no cuenta como rojo TDD.

El build observado usa GCC 12.2.0, OpenSSL 3.0.22, libpq/PostgreSQL cliente 15.20,
Debian bookworm, Drogon v1.9.14 y jwt-cpp v0.7.1 fijados.

## Pendientes explícitos

Pruebas PostgreSQL real, replay entre reinicios, TLS por red en tres tramos,
Flutter/gateway, validación de secretos montados por Compose y revisión de
integración del coordinador. No se instalaron herramientas globales, no se
tocaron contenedores o volúmenes ajenos y no se declara aceptación end-to-end.
No se ejecutaron herramientas opcionales crapper/dryer/mutator: no disponibles
ni aprobadas como dependencias del proyecto.

## Cierre de integración por el coordinador

El worker se interrumpió por límite de uso sin emitir `worker_done`; Orca cerró
su dispatch como fallido tras perder la terminal. El coordinador no lo marcó como
exitoso y terminó directamente la revisión.

Se reprodujo SIGSEGV mediante solicitud HTTPS real y GDB: el binder de Drogon
guardaba por referencia la lambda local de `register_routes`. Se registran
handlers temporales propietarios. Las pruebas unitarias anteriores no recorrían
ese registro real; el E2E detectó la regresión.

Tras corregirlo, `docker build -t prometeologin-identity:dev services/identity`
aprobó tres grupos CTest y omitió explícitamente DB aislada; aprobó también
arranque sin root con UID 10001 y 65532. Después pasaron 12 pruebas HTTPS externas
con cliente OpenSSL y 4 pruebas de `IdentityClient` Flutter contra NGINX y
PostgreSQL reales. No se probó dispositivo físico ni carga.

## P2a — sesiones persistidas en identidad

### Alcance y decisiones

Trabajo limitado a `services/identity/**` y a las rutas de base autorizadas; sin
stage, commit, push, contenedores de larga duración, AMQP (P2b), WSS, `.local`
ni recursos de `/tmp/opencode`. El coordinador autorizó además actualizar solo
la secuencia esperada de identity en `database/postgres/tests/test_commands.py`.
Se conservaron RS256, 43200 s, `cnf.jkt`, roles, DPoP y replay existentes.

- `sid`: 32 bytes de `RAND_bytes`, base64url sin padding (43 caracteres). El
  claim es obligatorio; un pase sin `sid` o con formato distinto es
  `INVALID_SESSION`.
- Login: valida credenciales/rol/prueba, consume replay y crea la fila
  `sessions` antes de devolver el pase. Un choque de PK reintenta como máximo
  tres identificadores y falla; nunca reutiliza otra fila.
- `/session` y `/logout`: tras verificar el pase exigen fila existente, no
  revocada, `now < expires_at`, y coincidencia de `user_id`, `client` y `jkt`.
  Error de base → 503; ausencia/revocación/expiración/desajuste → 401.
- Logout: `revoked_at = COALESCE(revoked_at, now)` para el `sid` presentado.
  Es idempotente a nivel de fila y no toca otras sesiones.
- Compatibilidad: los pases anteriores sin `sid` quedan inválidos para
  `/session` y `/logout`; en desarrollo hay que volver a iniciar sesión. No se
  añadió gracia ni migración de pases.

### Acciones

1. Leídos `AGENTS.md`, `CONTRIBUTING.md`, decisiones 0002/0004, contrato de
   identidad, `features/auth/**`, `main.cpp`, CMake, pruebas del servicio,
   migraciones/runner/pruebas PostgreSQL. Cargada `ub-mode`.
2. Añadida la migración acumulativa `0003_sessions.sql` y el módulo
   `features/sessions` (puerto, servicio puro y repositorio libpq).
3. Añadido `sid` a `AccessTokens::issue`/`verify` y a `Session`; actualizados
   `AuthService`, controlador HTTP, `main` y CMake.
4. Añadidas pruebas de servicio, HTTP, sesión pura e integración PostgreSQL
   opt-in; actualizadas las listas exactas de migraciones y versiones.
5. Ejecutado el build de la etapa `test` con imágenes propias de esta tarea.

### TDD y evidencia ejecutada

Las pruebas se escribieron junto al diseño y antes de la ejecución final. La
primera compilación fue roja por un error de compilación real (colisión de un
parámetro `column` con una función auxiliar), no por conducta. Para comprobar
que las pruebas discriminan la conducta nueva, se desactivó temporalmente
`sessions_.require_active(...)` y se ejecutó el mismo build: CTest falló con
`identity_security` y `identity_http` en rojo (exit 8). Restaurado el código,
el build final volvió a verde.

| Comando real | Resultado |
|---|---|
| `python3 -B -m unittest discover -s database/postgres/tests -p 'test_*.py' -v` | **27 pruebas OK**, exit 0; sin base |
| `python3 -B -m unittest discover -s database/postgres/tests -p 'integration_postgres.py' -v` | **11 skipped**, exit 0; requiere `PROMETEO_POSTGRES_INTEGRATION=1` y servidor autorizado |
| `docker build --target test -t prometeo-identity-p2a-d9c227e5 services/identity` (primer intento) | **ROJO**, exit 2: error de compilación en `postgres_session_repository.cpp` |
| `docker build --target test -t prometeo-identity-p2a-red services/identity` (mutación temporal) | **ROJO**, exit 8: fallan `identity_security` e `identity_http` |
| `docker build --target test -t prometeo-identity-p2a-d9c227e5 services/identity` (final) | **VERDE**, exit 0; CTest 4 aprobadas y `identity_postgres` **Skipped** |
| `docker run --rm prometeo-identity-p2a-final ctest --test-dir /build --output-on-failure` | **VERDE**, exit 0; 4/5 aprobadas, 1 omitida (8.52 s) |

Detalle del CTest verde: `identity_security`, `identity_config`,
`identity_http`, `identity_session` aprobadas; `identity_postgres` omitida por
falta de base TLS aislada y opt-in. No se arrancaron servicios de larga duración
ni se publicaron puertos; la comprobación final de CTest usó un contenedor
efímero `docker run --rm` sobre la imagen de pruebas.

### Pendiente y omitido

- No se ejecutó la integración PostgreSQL real ni la migración `0003` contra un
  servidor: el encargo prohíbe arrancar contenedores y no había base aislada
  autorizada. La tabla/constraints se prueban en SQL pero quedan **omitidas**,
  no aprobadas, hasta ejecutar `PROMETEO_POSTGRES_INTEGRATION=1` y la integración
  C++ con su URL TLS.
- No se repitió el recorrido HTTPS/E2E ni Flutter tras el cambio de pase; queda
  para el coordinador.
- No se implementó AMQP, validación por RabbitMQ, WSS ni propagación de logout.
- Sin commit/staging/push ni cambios en Compose, infraestructura, gateway,
  clientes, catálogo, diagramas o documentos normativos.

## P2a — aceptación real autorizada (task_33df6cf759d7)

### Alcance y correcciones de revisión

El coordinador autorizó crear recursos **nuevos y aislados**, certificados y
secretos privados bajo `/tmp/opencode/identity-sessions-*`, sin `.local`, sin
reutilizar contenedores previos y sin limpieza automática. Se cargó `ub-mode`
y se reutilizaron los patrones (no recursos) de
`services/catalog/tests/run_flutter_e2e.py`, `scripts/tests/dpop_client.py`,
`scripts/local/dev_tls.py` y del test Flutter existente de `device_auth`.

- Nuevo `tests/run_sessions_e2e.py`: construye imágenes propias PostgreSQL,
  identidad test/runtime y gateway; crea una red API y otra interna para DB,
  un volumen, tres servicios y un contenedor CTest conservado. Solo el gateway
  publica un puerto loopback dinámico. No inicia catálogo, RabbitMQ ni otros
  servicios. El servidor PostgreSQL mantiene las tres bases del patrón
  aprobado y la suite DB pedida también prueba su esquema catálogo.
- El gateway usa la plantilla real con **solo las dos ubicaciones catálogo
  retiradas de la copia privada**, para no necesitar un servicio catálogo.
  No se modifica `api_gateway/`, Compose principal ni contratos normativos.
- `scripts/tests/test_identity_e2e.py`: ahora prueba `sid`, revocación individual,
  segundo logout 401 y pase RS256 firmado sin `sid` rechazado tanto por
  `/session` como por `/logout`; el test logout usa un pase propio para no
  invalidar el fixture compartido de las otras pruebas.
- Corregida la prueba C++ FK: el intento con `user_id` inexistente ahora usa un
  **sid nuevo**, evitando que `ON CONFLICT(sid)` oculte la FK. La limpieza de
  filas temporales comprueba errores y denuncia explícitamente una limpieza
  incompleta; no elimina recursos Docker.
- Como pidió el coordinador, la regla de actividad coteja también los tiempos
  firmados con los de la fila y rechaza `issued_at > now`; hay pruebas puras
  nuevas para estos tres casos. No cambia el esquema, duración ni recorrido
  válido; no se añade política de bloqueo o de concurrencia.
- La integración Python comprueba explícitamente SHA-256 registrado de `0003`
  y rechazo al intentar reaplicarla con otro checksum.

### Ejecución real y manifiestos conservados

Dos ejecuciones completas del arnés terminaron con **exit 0**; ambas quedan
conservadas, incluidas claves y evidencias privadas (directorio 0700, ficheros
0600). No se ejecutó `compose down`, `docker rm`, borrado de volúmenes ni
limpieza automática.

| Ejecución | Manifiesto saneado | Proyecto y HTTPS |
|---|---|---|
| Primera | `/tmp/opencode/identity-sessions-m4u9irfe/manifest.json` | `identity-sessions-3771941d0fa8`, `https://localhost:34651` |
| Final | `/tmp/opencode/identity-sessions-jb01st76/manifest.json` | `identity-sessions-f2533e96b1ea`, `https://localhost:44469` |

Cada manifiesto enumera contenedores, imágenes, redes, volumen y origen, **sin
contraseñas, JWT ni claves**. `commands.json` registra todos los argv exactos,
cwd, códigos de salida y rutas de logs; `results.json` contiene las aserciones
de aceptación. Los envfiles y material TLS/JWT permanecen privados, nunca en Git.
En la ejecución final hubo cinco sondeos de readiness no exitosos esperados:
cuatro exit 1 durante inicialización y uno exit 2 durante recuperación de DB;
después se obtuvo exit 0. No son fallos de las suites.

Comandos principales ejecutados desde la raíz del proyecto:

```sh
python3 -B services/identity/tests/run_sessions_e2e.py
python3 -B -m unittest discover -s database/postgres/tests -p 'test_*.py' -v
```

El primer comando se ejecutó **dos veces, exit 0 ambas**; el segundo terminó
con **27/27 OK, exit 0**. Ejecución final de los comandos de integración
(también reproducidos íntegros en el `commands.json` final):

```sh
docker exec -u postgres -e PGUSER=postgres -e PGHOST=/var/run/postgresql \
  -e PROMETEO_POSTGRES_INTEGRATION=1 identity-sessions-f2533e96b1ea-postgres \
  python3 -B -m unittest discover -s /opt/prometeo/postgres/tests \
  -p integration_postgres.py -v

docker run --name identity-sessions-f2533e96b1ea-ctest \
  --network identity-sessions-f2533e96b1ea-dbnet \
  --env-file /tmp/opencode/identity-sessions-jb01st76/ctest.env \
  -v /tmp/opencode/identity-sessions-jb01st76/tls/identity:/run/tls:ro \
  identity-sessions-f2533e96b1ea-test:acceptance \
  ctest --test-dir /build --output-on-failure

/usr/bin/python3 -B -m unittest discover \
  -s /home/sisos/Projects/swarch-2026ii/g3-D-Prometeo/scripts/tests \
  -p test_identity_e2e.py -v

flutter test --no-pub --reporter expanded \
  --dart-define-from-file=/tmp/opencode/identity-sessions-jb01st76/flutter-defines.json \
  test/identity_integration_test.dart
```

El comando HTTPS Python recibe en su entorno el opt-in, origen y rutas de CA,
clave emisora y evidencia del manifiesto final. Flutter se ejecutó desde
`/tmp/opencode/identity-sessions-jb01st76/device_auth`, una copia privada con
resoluciones del SDK/cache ya existentes; no `pub get` ni instalaciones host.

| Puerta final | Resultado real |
|---|---|
| Build PostgreSQL, identidad `--target test`, identidad runtime y gateway `--target runtime` | **4 exit 0**; argv exactos en `commands.json` |
| Python PostgreSQL real TLS/ACL/esquemas/checksums/constraints sesiones | **11/11 OK**, exit 0; sin skips |
| CTest con `IDENTITY_ALLOW_DATABASE_TESTS=1` y URL `verify-full` privada | **5/5 OK**, exit 0, 8.42 s; `identity_postgres` real 0.24 s, sin skips |
| Python por HTTPS → NGINX → identidad → PostgreSQL | **14/14 OK**, exit 0, 5.557 s |
| Flutter `device_auth` headless contra el stack TLS nuevo | **4/4 OK**, exit 0 |
| Reinicio de identidad y stop/start del mismo PostgreSQL nuevo | Revocada 401, otra 200; filas y versiones/checksums/`applied_at` idénticos |
| PostgreSQL detenido temporalmente | Login, session y logout responden 503 `DATABASE_UNAVAILABLE` |
| TLS cliente→gateway | CA correcta aceptada; CA no confiable y hostname incorrecto rechazados criptográficamente |
| TLS gateway→identidad | `proxy_ssl_name` incorrecto en configuración del gateway nuevo → 502; restaurado → 200 |
| Logs de los tres servicios | Conservados; sin passwords conocidos, JWT de persistencia ni cabeceras PEM privadas en el escaneo |

La comprobación negativa gateway→identidad se añadió al arnés tras la segunda
ejecución y se ejecutó suplementariamente **sobre el stack final recién creado**,
con exit 0. Sus cuatro comandos `docker exec ... sed` / `nginx -s reload` están
registrados en `commands.json`; la copia fue restaurada y salud HTTPS volvió a
200. No se tocó un gateway previo.

### Qué acredita y qué no

- Dos instalaciones con claves distintas reciben `sid` distintos; ambas
  restauran. Logout revoca solo una; el mismo pase y segundo logout reciben
  401 y la otra instalación sigue en 200, incluso tras reiniciar los procesos.
- Replay DPoP, token copiado sin clave, JWK privada, firma cambiada, rol/cliente
  incorrecto, Bearer, expiración y token sin `sid` se rechazan por HTTPS real.
  La expiración se probó **firmando claims vencidos con la clave del fixture**;
  no se esperaron 12 horas ni se cambió el reloj del host.
- El replay, sesiones, FK, checks temporales y checksums se comprobaron contra
  PostgreSQL real. Los mocks de las suites unitarias siguen siendo mocks; no
  se presentan como prueba de persistencia.
- Flutter usa **MemoryStorage simulada**, tal como el test existente. Transporte
  HTTPS, CA, JWT/DPoP y PostgreSQL son reales; no se prueba secure storage del
  sistema, UI, escritorio visible, dispositivo físico ni Android.
- La consulta activa y la revocación se hacen en operaciones separadas: una
  petición solapada puede completar tras otra revocación y dos logout
  concurrentes podrían devolver 204. **No se introdujeron locks ni una política
  nueva**; en esa entrega la decisión quedaba pendiente con el usuario
  (aprobada posteriormente, como se registra en la sección siguiente).
- **Catálogo mantiene validación criptográfica local y no consulta `sessions`:**
  un JWT revocado en identidad y pases antiguos sin `sid` pueden seguir
  aceptándose allí hasta `exp`. P2a no promete revocación global/interservicio.
  AMQP/P2b, cierre de WSS y propagación siguen fuera del alcance.
- No se ejecutaron las suites globales cloud/Flutter UI de ambas aplicaciones:
  este encargo prueba únicamente aceptación de identidad y el paquete Flutter
  reutilizable, sin reemplazar aquellas verificaciones del coordinador.

### Recursos que quedan

En ambos proyectos se conservan `-postgres`, `-identity` y `-gateway` **en
ejecución**, `-ctest` detenido con exit 0, redes `-api` / `-dbnet`, volumen
`-data`, cuatro imágenes `:acceptance`, certificados, envfiles y copias Flutter.
La inspección final mostró solo los dos puertos publicados:
`127.0.0.1:34651` y `127.0.0.1:44469`. Cualquier futura parada/limpieza requiere
autorización; no se borró nada ni se hicieron commit/staging/push.

## P2a — política aprobada de solicitudes solapadas (task_f322d1c6e810)

El usuario aprobó expresamente que una solicitud que ya leyó y validó la
sesión activa puede completar aunque otro logout termine antes. La lectura
no sustituye JWT/DPoP/replay: la solicitud debe superar también esas
comprobaciones. Dos logout solapados pueden completar con 204; una solicitud
nueva tras la revocación se rechaza con 401. No se cancelan solicitudes
solapadas ni se añaden locks globales.

### Cambios

- `docs/contratos/identidad.md`: actualizado el contrato aprobado con `sid`
  obligatorio y formato, fila persistida de 12 horas, validación, revocación
  individual, errores y compatibilidad sin gracia ni migración de pases.
  Se fija el punto de autorización por lectura activa y el límite de catálogo:
  no consulta `sessions`, por lo que no se promete revocación global.
- `services/identity/tests/session_interleaving_tests.cpp`: tres regresiones
  deterministas que llaman al `AuthService` real con JWT RSA y DPoP EC reales,
  reloj y repositorios fake. El fake de replay suspende la finalización de la
  solicitud exterior mediante un callback y ejecuta completamente el logout
  interior; el orden no depende de hilos ni sleeps. Casos:
  1. GET leyó activa → logout completa → GET completa; nuevo GET falla 401.
  2. Primer logout leyó activa → segundo logout completa → primero completa;
     el posterior secuencial falla 401.
  3. La misma lectura activa y logout intercalado no permiten saltar un replay:
     la petición exterior falla `DPOP_REPLAY`, y una nueva falla `INVALID_SESSION`.
- `CMakeLists.txt`: registro de `identity_session_interleaving` en CTest.
- README: política y aceptación real actualizadas; retirada la frase obsoleta
  que decía que el E2E con sesiones estaba pendiente.

Las pruebas caracterizan comportamiento ya implementado y ahora aprobado;
no se modificó código de producción ni se presenta este trabajo como una
nueva fase roja TDD. No se tocaron requisitos, plan, catálogo ni los recursos
conservados de aceptación.

### Evidencia ejecutada

```sh
docker build --target test \
  -t prometeo-identity-interleaving-93e7e0ff22a7 services/identity
```

**Exit 0**. CTest ejecutó seis grupos: cinco aprobados, incluida la nueva
`identity_session_interleaving` (0.63 s), e `identity_postgres` **Skipped**
por falta de opt-in en build; duración total 9.02 s. La integración PostgreSQL
real 5/5 de la entrega anterior conserva su evidencia; no se repitió contra
base en este encargo porque solo cambiaron documentación, CMake y pruebas
de interleaving con fakes. Tampoco se repitieron HTTPS/Flutter.

Log completo y argv/exit:
`/tmp/opencode/identity-interleaving-iu9exnif/{build.log,result.json}`.
No se limpiaron recursos ni se hicieron commit/staging/push.
