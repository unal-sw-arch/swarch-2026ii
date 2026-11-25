# Registro de trabajo y evidencia

## Ampliación de precios — task_5656004d3037 (2026-11-25)

- Cargada nuevamente `ub-mode`; alcance exclusivo de `database/postgres`.
  Se agregaron primero expectativas de versión 0003 y prueba SQL real de
  límites, reejecución y checksum. Rojo: 27 unitarias con 2 fallos por
  migración ausente; integración focalizada con 3 fallos, incluyendo rechazo
  real de `2147483648` y `9007199254740991` por el antiguo INTEGER.
- La primera prueba roja de checksum llegó a registrar una versión sintética
  `0003/intentionally-different` porque todavía no existía esa migración.
  Se corrigió el arnés para exigir primero tipo BIGINT y se retiró **solo**
  ese registro creado por esta prueba mediante DELETE filtrado por versión,
  checksum sintético y tipo INTEGER todavía presente (DELETE 1). No se
  tocaron versiones aplicadas previamente ni datos de negocio existentes.
- Añadida exclusivamente la migración nueva
  `migrations/catalog/0003_product_value_bigint.sql`: ALTER a BIGINT,
  CHECK máximo `9007199254740991`; el CHECK original no negativo permanece.
  No se editaron `0001`, `0002`, identity ni D1. Actualizados README y tests
  de descubrimiento, comandos y versiones por dominio.
- Verde: `python -B -m unittest discover -s
  g3-D-Prometeo/database/postgres/tests -p 'test_*.py'`: **27 tests,
  6.231s, OK**.
- Verde SQL real: `docker exec -u postgres -e PGUSER=postgres
  -e PGHOST=/var/run/postgresql -e PROMETEO_POSTGRES_INTEGRATION=1
  prometeo-catalog-db-task8da511 python3 -B -m unittest discover
  -s /opt/prometeo/postgres/tests -p integration_postgres.py -v`:
  **10 tests, 15.401s, OK**. Verificados INSERT+RETURNING de
  `2147483648` y `9007199254740991`, rechazo de `-1` y `9007199254740992`,
  tipo BIGINT, reejecución sin alterar checksums/fechas y rechazo de checksum
  cambiado para 0003 sin modificar el registro.
- El contenedor aislado anterior permanece ejecutándose con su tmpfs intacto
  para pruebas posteriores del servicio. Sin instalaciones, commits ni push;
  sin cambios fuera del alcance. No se repitieron npm/Flutter (worker DB).

## Incremento catálogo — task_8da51179e084 (2026-11-25)

### Acciones y decisiones

1. Leídos `AGENTS.md`, `CONTRIBUTING.md`, D1 (solo lectura), módulos y pruebas
   PostgreSQL; cargadas `ub-mode` y `orchestration` antes del código.
   Se preservaron los cambios parciales del coordinador en `migrations.py`,
   template transaccional y tests. No se editaron migraciones identity ni D1.
2. **Rojo antes de implementar:** `python -B -m unittest discover -s
   g3-D-Prometeo/database/postgres/tests -v`: 26 tests, 2 failures
   (initialize aún no migra catálogo, seed aún usa solo identidad) y 1 error
   (faltaba el directorio de migraciones catálogo).
3. Añadidas `migrations/catalog/0001_catalog.sql` y `0002_dpop_replays.sql`;
   conexión por dominio, inicialización identity+catalog y rechazo de dominios
   no aprobados. Conservados nombres/columnas D1 y perfil replay confirmado
   por el coordinador; operación permanece vacía.
4. Invariantes: FK compuesta árbol mismo menú/is_special; trigger anticiclos
   con escritura real de fila de menú para serialización incluso bajo
   repeatable-read; FK producto/categoría mismo menú; posiciones únicas,
   raíces incluidas; precio entero no negativo, booleanos, hall positivo y
   un primario por salón. No hay FK hacia operación.
5. Seed catálogo con credencial propia, los dos gates existentes y defensa
   SQL; catálogo mínimo únicamente cuando faltan menús y categorías de
   ingredientes. No sobreescribe ni completa datos previos. IDs generados,
   sin IDs explícitos ni reajuste de secuencias; advisory/table locks
   serializan semillas. No se inventaron vínculos con salones.
6. Ampliadas integraciones reales para restricciones, secuencias (inserciones
   generadas posteriores al seed), reejecución, seeds concurrentes, replay
   catálogo y carrera de reparenting con conexiones distintas bajo
   READ COMMITTED y REPEATABLE READ. Se actualizó README del componente.
7. Docker nuevo `prometeo-catalog-db-task8da511`,
   ID `f0368ac2f6bc3d96f366dd67445c9e93a15704f207095019e0967773e3624607`,
   imagen local `prometeologin-postgres:latest`, código actual montado read-only,
   PGDATA tmpfs nuevo, TLS efímero generado dentro del contenedor y sin puertos
   publicados. No se usaron datos/volúmenes anteriores ni instalaciones host.
   El primer comando tuvo un typo de imagen (`prometologin-postgres`) y
   Docker rechazó el pull; se corrigió usando la imagen local con `--pull never`.
   El contenedor propio queda **ejecutándose**, sin borrar recursos.

### Evidencia final exacta

```sh
python -B -m unittest discover -s g3-D-Prometeo/database/postgres/tests -p 'test_*.py' -v
# Ran 27 tests in 6.269s — OK

docker exec -u postgres -e PGUSER=postgres -e PGHOST=/var/run/postgresql \
  -e PROMETEO_POSTGRES_INTEGRATION=1 prometeo-catalog-db-task8da511 \
  python3 -B -m unittest discover -s /opt/prometeo/postgres/tests \
  -p integration_postgres.py -v
# Ran 9 tests in 13.326s — OK (última ejecución; también 8 y 9 verdes antes)

bash -n g3-D-Prometeo/database/postgres/container/10_prometeo.sh
git diff --check -- g3-D-Prometeo/database/postgres
# Ambos exit 0.
```

Las 9 integraciones ejecutan PostgreSQL real: TLS/CA/hostname, ACL y aislamiento,
esquema, migraciones/checksums, replays, seed/invariantes y concurrencia.
Los mocks unitarios solo prueban coordinación de comandos, no SQL.
No se verificó aquí el servicio C++, clientes, migración/importación de datos
previos, restauración, carga ni reinicio del tmpfs nuevo. No se ejecutaron
npm/Flutter ni herramientas crapper/dryer/mutator: fuera del alcance de este
worker y sin incorporación autorizada de herramientas. Sin commits ni push.
Quedan revisión del coordinador, integración servicio/clientes y decisión
explícita sobre la vida del contenedor de prueba; ningún bloqueo DB pendiente.

## Acciones y motivo

1. Se cargaron `ub-mode` y `orchestration`, y la guía de la versión de Orca del
   terminal; se leyeron `AGENTS.md`, `CONTRIBUTING.md`, requisitos, decisión
   arquitectónica, mapa de datos y formato scrypt del backend. Motivo: respetar
   fuentes de aprobación, límites y credenciales existentes.
2. Se comprobó el estado Git: había un cambio ajeno en `AGENTS.md`, que no se
   tocó. Se comprobó disponibilidad de Python, Node, npm, Flutter, Docker,
   OpenSSL y psql; **psql no está instalado en el host**.
3. Primero se escribieron tests de configuración, gates de desarrollo, hashes
   y coordinación de comandos. Primera ejecución **roja**: tres módulos de
   pruebas fallaron porque aún no existían los módulos de implementación.
4. Se implementaron validación, bootstrap/ACL, migración inicial, runner psql y
   semillas separadas. No se conectó a PostgreSQL ni se modificó D1.
5. La primera comprobación cruzada con Node mostró un problema del arnés
   TypeScript/CommonJS, no del hash; se corrigió cargando el archivo original
   mediante `stripTypeScriptTypes` e importación de módulo, sin tocarlo.
   Ambos fixtures generados verificaron con el backend original, incluyendo
   rechazo de contraseñas incorrectas.
6. Se reforzó el gate también en SQL. Su test de propagación fue **rojo** por
   ausencia del marcador de opt-in y luego **verde**. Las primeras 16 pruebas
   quedaron verdes; cuatro integraciones entonces disponibles se omitieron
   explícitamente por falta de servidor autorizado.
7. Se ejecutaron `npm run cloud:typecheck` y `npm test`: **bloqueados**, exit 127
   por `tsc` y `tsx` ausentes. No se instalaron dependencias. No se ejecutaron
   Flutter analyze/test desde este worker para no generar cambios en clientes
   fuera de su scope; quedan a cargo de la verificación del incremento global.
8. Se recibió aprobación adicional del coordinador: DPoP, PostgreSQL
   17-bookworm, Dockerfile propio y wrapper TLS. Se leyó el contrato de
   identidad y el entrypoint oficial PostgreSQL 17/bookworm para no duplicar ni
   adivinar el proceso de bootstrap.
9. Antes del código nuevo se añadieron tests de TLS, permisos de copia,
   configuración de arranque, selección/checksum de migraciones y ayuda CLI.
   Ejecución **roja**: faltaban dos módulos nuevos y la ayuda intentaba validar
   credenciales. Se implementaron wrapper, hook, HBA, Dockerfile, registro
   transaccional de versiones y `0002_dpop_replays.sql`; `0001` aún no
   desplegada se adaptó al runner transaccional.
10. Se ejecutaron **25 pruebas unitarias/comportamiento: todas verdes**; los
    certificados y claves de los tests TLS fueron efímeros y eliminados por
    sus propios fixtures temporales, sin secretos en Git.
11. Se ejecutó `bash -n database/postgres/container/10_prometeo.sh`: **verde**.
    Se ejecutó descubrimiento de integraciones sin opt-in: **7 omitidas**,
    no aprobadas, incluyendo aceptación TLS por TCP.
12. Se documentaron contratos de variables, mounts, usuario inicial, marcador
    de volumen nuevo, ejecución manual, registro/checksum, límites y comandos
    propuestos. Se revisó el diff y el estado sin añadir archivos a Git;
    se analizaron los 14 archivos Python con AST sin escribir bytecode y se
    comprobó whitespace en todos los archivos nuevos: **verde**.

## Límites de la primera entrega, antes de autorización Docker

- No se ejecutó Docker build/run, no se arrancaron contenedores/bases, no se
  publicaron puertos, no se modificaron volúmenes y no se aplicó SQL real.
- Los tests de llamadas a psql usan mocks; no prueban sintaxis SQL, ACL
  efectivas, transacciones reales ni integración con el entrypoint oficial.
- La validación/copia de TLS sí se probó con OpenSSL y material efímero real;
  el handshake PostgreSQL y el HBA siguen pendientes hasta integrar la imagen.
- No se usaron crapper/dryer/mutator ni se afirman sus umbrales; no hay
  herramientas dedicadas disponibles en esta sesión y no se autorizaron
  instalaciones.
- No se tocaron cambios concurrentes de `AGENTS.md`, gateway, clientes,
  servicios, contratos, infraestructura o Compose; no hay commits ni staging.
- Comandos de integración propuestos y sus precondiciones están en `README.md`.
  La suite real requiere opt-in explícito y un clúster nuevo autorizado.

## Segunda tarea: integración Docker autorizada

Task `task_7b67a88bf347`, dispatch `ctx_1b9ffdd20f27`.

1. Se recargaron skills y reglas, se revisó el estado concurrente y Docker
   Engine **29.10.0**. Solo se trabajó en `database/postgres/**`; no se
   repitieron npm/Flutter ni se tocaron cambios ajenos.
2. **Build rojo real**: el builder clásico disponible rechazó `COPY --chmod`
   porque requiere BuildKit. Se sustituyó exclusivamente por `COPY` + `RUN
   chmod` y se repitió el build: **verde**, sin instalar buildx ni nada global.
   Comando desde raíz de proyecto:

   ```sh
   docker build -f database/postgres/Dockerfile -t prometeologin-postgres:test-ctx1b9ffdd20f27 .
   ```

   Imagen probada: `sha256:b96d3ca247a90757a0f17d2ada27be3c7f27cad07a45ca7ff9b8c8e3b77ef6ab`.
   Base: `postgres:17-bookworm`,
   digest `sha256:1eff563f6c868b9b433566e9f3cf6e5c79fbd3b95bf70ec7277d376cdbfc50d7`.
   Versión observada del servidor: **17.12**.
3. Se generaron CA, certificado SAN `postgres`, clave y cuatro contraseñas
   diferentes bajo `/tmp/opencode/prometeo-pg-ctx1b9ffdd20f27`, directorios
   `0700` y archivos secretos `0600`. No se imprimieron valores. El bind
   `tls_source:ro` contiene solo certificado/clave servidor/CA pública, nunca
   la CA privada. Las contraseñas de servicio incluyeron comilla, backslash y
   dólar para ejercitar el escapado real sin interpolación de shell.
4. Se crearon una red **interna**, volumen y contenedores con nombres únicos
   de esta tarea, sin `-p` ni datos anteriores. El primer intento fue rechazado
   correctamente por el wrapper porque el arnés eligió roles `pg_test_*`
   (prefijo reservado). Se corrigieron únicamente los roles de la fixture a
   `test_*`; el rechazo ocurrió antes de inicializar PGDATA.
5. Se arrancó el segundo contenedor con alias DNS `postgres`, volumen nuevo,
   bind TLS read-only y bind read-only de los tests actuales sobre la imagen.
   Una invocación de `docker exec` con deadline de 45 segundos comprobó marcador
   y conexión TCP `verify-full`; no hubo sondeo de agentes.
6. Las siete integraciones iniciales quedaron verdes. Se reforzó el arnés
   para exigir TLS en **los tres usuarios**, no solo en la prueba TLS de
   identidad: primero hubo **rojo real** (`pg_stat_ssl.ssl = f`, conexión
   heredada por socket), luego se separó administración por socket de usuarios
   por TCP `verify-full`; **7/7 verdes**. También se dieron fixtures válidos
   al guard SQL de producción para que no pudiera pasar por parámetros
   ausentes en vez de por su guard.
7. Se repitieron las **25 pruebas unitarias/comportamiento: verdes**. La suite
   real comprobó esquemas, seis accesos cruzados denegados, ausencia de PUBLIC
   CONNECT, prohibición DDL/registro administrativo, roles técnicos, seeds
   idempotentes y hashes válidos, versiones/checksum y replay único/purgable.
   TLS real validó CA/hostname y rechazó plaintext, CA ajena y hostname ajeno.
8. Se insertó un replay no vencido y se capturaron snapshots privados de DB y
   marcador, sin imprimir hashes. `docker restart --time 10` del mismo
   contenedor produjo PID distinto; otra invocación bounded de readiness
   confirmó TCP TLS. Los snapshots fueron idénticos en datos, hashes,
   versiones/checksums/`applied_at`, replay y marcador/contenido/modo/mtime:
   **persistencia verde y ninguna reaplicación**. El log corroboró
   `Skipping initialization`.
9. Se repitieron las **7/7 integraciones tras el reinicio: verdes**. Dos
   contenedores adicionales `--rm`, `--network none` y PGDATA tmpfs fallaron
   con exit 1 esperado **antes de initdb** al faltar TLS o habilitar fixtures
   en producción; no dejaron recursos propios persistentes.
10. Se verificaron permisos TLS runtime (`postgres`, directorio `0700`,
    archivos `0600`), HBA `0444`, `ssl=on` y el HBA efectivo, certificados
    fuente intactos y ausencia de las cuatro contraseñas de infraestructura
    en los logs. `docker inspect` comprobó `port_bindings={}` en ambos
    contenedores y red `internal=true`. Se detuvo solo el contenedor propio
    activo mediante `docker stop --time 10`, sin eliminar datos o recursos.

### Comandos reales principales

Los nombres siguientes son exclusivos de esta tarea; el env-file no contiene
defaults de infraestructura y nunca se imprime:

```sh
docker network create --internal --label prometeo.test.dispatch=ctx_1b9ffdd20f27 prometeo-pg-test-ctx1b9ffdd20f27-net
docker volume create --label prometeo.test.dispatch=ctx_1b9ffdd20f27 prometeo-pg-test-ctx1b9ffdd20f27-data
docker run -d --name prometeo-pg-test-ctx1b9ffdd20f27-v2 \
  --label prometeo.test.dispatch=ctx_1b9ffdd20f27 \
  --network prometeo-pg-test-ctx1b9ffdd20f27-net --network-alias postgres \
  --env-file /tmp/opencode/prometeo-pg-ctx1b9ffdd20f27/database.env \
  --mount type=volume,source=prometeo-pg-test-ctx1b9ffdd20f27-data,target=/var/lib/postgresql/data \
  --mount type=bind,source=/tmp/opencode/prometeo-pg-ctx1b9ffdd20f27/tls_source,target=/run/tls_source,readonly \
  --mount type=bind,source=/home/sisos/Projects/swarch-2026ii/g3-D-Prometeo/database/postgres/tests,target=/opt/prometeo/postgres/tests,readonly \
  prometeologin-postgres:test-ctx1b9ffdd20f27
docker exec -u postgres -e PGUSER=postgres -e PGHOST=/var/run/postgresql \
  -e PROMETEO_POSTGRES_INTEGRATION=1 prometeo-pg-test-ctx1b9ffdd20f27-v2 \
  python3 -B -m unittest discover -s /opt/prometeo/postgres/tests -p integration_postgres.py -v
docker restart --time 10 prometeo-pg-test-ctx1b9ffdd20f27-v2
docker stop --time 10 prometeo-pg-test-ctx1b9ffdd20f27-v2
```

### Recursos propios conservados y límites actuales

- Imagen: `prometeologin-postgres:test-ctx1b9ffdd20f27`.
- Contenedores **detenidos**: `prometeo-pg-test-ctx1b9ffdd20f27` (rechazo de
  configuración) y `prometeo-pg-test-ctx1b9ffdd20f27-v2` (pruebas verdes).
- Volumen: `prometeo-pg-test-ctx1b9ffdd20f27-data`.
- Red interna: `prometeo-pg-test-ctx1b9ffdd20f27-net`.
- Secretos/certificados y snapshots privados:
  `/tmp/opencode/prometeo-pg-ctx1b9ffdd20f27`; certificados de un día.
- No se hizo limpieza destructiva automática, prune, `down -v`, staging,
  commits ni operaciones sobre recursos ajenos. El build oficial eliminó
  sus propios contenedores intermedios; negativos `--rm` eran efímeros.
- La imagen contiene el código productivo probado; los tests actuales se
  montaron read-only para incluir su refuerzo posterior al build.
- Ya hay evidencia real de este componente aislado, no del stack compartido,
  backend Drogon, gateway o Flutter; tampoco de restauración, rotación o carga.
