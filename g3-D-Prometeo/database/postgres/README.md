# PostgreSQL: identidad, catálogo y operación

Un servidor **`postgres:17-bookworm`**, tres bases nuevas, sin importar ni modificar
D1 ni los datos anteriores. Contrato funcional:
[`docs/contratos/identidad.md`](../../docs/contratos/identidad.md).

| Base | Esquema de negocio | Credencial |
|---|---|---|
| `prometeo_identity` | `public.users`, `public.dpop_replays` | identidad |
| `prometeo_catalog` | nueve tablas catálogo + `public.dpop_replays` | catálogo |
| `prometeo_operation` | layout: `public.hall`, `hall_tables`, `hall_walls`, `table_groups`, `table_group_members`, `employee_halls` + `public.dpop_replays` | operación |

Los tres usuarios son distintos y sus contraseñas deben ser distintas entre sí
y de la contraseña administrativa. No son propietarios de las bases, no tienen
superusuario, creación de roles/bases ni membresías. Solo reciben `CONNECT`,
`USAGE` de su esquema y CRUD/uso de secuencias de su propio dominio; no DDL.
Se revocan los permisos de `PUBLIC` y los permisos cruzados sobre estas tres
bases y sus esquemas públicos. Las bases nuevas permanecen cerradas hasta
restringir sus ACL. No se modifican ACL de bases ajenas, `postgres` o plantillas.

**Validado en un clúster Docker nuevo, aislado y sin puertos publicados:**
siete integraciones PostgreSQL/TLS/ACL/migraciones/replays verdes antes y después
de reiniciar el mismo contenedor, conservando marcador, versiones y hashes.
Esto no acredita todavía el stack compartido ni el recorrido Flutter/identidad.

## Interfaz exacta para infraestructura

Build context: raíz de **g3-D-Prometeo**; Dockerfile:
`database/postgres/Dockerfile`. No se modifica Compose desde este componente.
La imagen añade Python 3 y OpenSSL a la imagen oficial y conserva su entrypoint
de inicialización, envuelto por `container_entrypoint.py`.

Variables obligatorias, sin contraseñas predeterminadas:

| Variable | Uso |
|---|---|
| `POSTGRES_PASSWORD` **o** `POSTGRES_PASSWORD_FILE` | contraseña del administrador del clúster |
| `PROMETEO_IDENTITY_DB_USER` | login PostgreSQL exclusivo de identidad |
| `PROMETEO_IDENTITY_DB_PASSWORD` **o** `PROMETEO_IDENTITY_DB_PASSWORD_FILE` | secreto identidad |
| `PROMETEO_CATALOG_DB_USER` | login exclusivo catálogo |
| `PROMETEO_CATALOG_DB_PASSWORD` **o** `PROMETEO_CATALOG_DB_PASSWORD_FILE` | secreto catálogo |
| `PROMETEO_OPERATION_DB_USER` | login exclusivo operación |
| `PROMETEO_OPERATION_DB_PASSWORD` **o** `PROMETEO_OPERATION_DB_PASSWORD_FILE` | secreto operación |

Cada par `PASSWORD`/`PASSWORD_FILE` es excluyente. Los archivos deben estar
montados y ser legibles durante el hook; se elimina únicamente un LF final, no
espacios de la contraseña. Nombres de rol: `[a-z_][a-z0-9_]{0,62}`, distintos de
`postgres` y de `pg_*`. No se impone una política de registro de usuarios.

Variables adicionales:

- `POSTGRES_USER=postgres` y `POSTGRES_DB=postgres`: únicos valores admitidos;
  también se pueden omitir, usando los valores de la imagen oficial.
- `POSTGRES_HOST_AUTH_METHOD`: omitir o `scram-sha-256`; nunca `trust`.
- `PROMETEO_ENV=development`: **no habilita semillas por sí sola**.
- `PROMETEO_ENABLE_DEVELOPMENT_FIXTURES=1`: opt-in; requiere además el entorno
  exacto `development`. Omitir o `0` deshabilita semillas. Fuera de desarrollo,
  `1` bloquea el arranque antes de inicializar o abrir la base.
- `PGDATA`: valor de la imagen oficial, `/var/lib/postgresql/data`; montar
  exclusivamente un **volumen nuevo y diferente del anterior**.

Mounts:

| Destino | Contrato |
|---|---|
| `/var/lib/postgresql/data` | volumen nuevo de datos de este clúster |
| `/run/tls_source:ro` | bind de solo lectura con `postgres.crt`, `postgres.key`, `ca.crt` |
| rutas `*_PASSWORD_FILE`, si se usan | archivos secretos de solo lectura |

El certificado debe estar vigente, firmado por `ca.crt`, habilitado para servidor
y válido para el hostname **`postgres`** (SAN DNS de desarrollo). La clave debe
corresponder al certificado y no estar cifrada con una passphrase interactiva.
La CA privada **no** se monta aquí. No se incluyen certificados ni secretos
reales en Git.

Iniciar el contenedor con su usuario inicial root y el CMD `postgres` sin
reemplazar entrypoint. El wrapper valida configuración, certificado, CA y
correspondencia de clave; copia los tres archivos a `/run/postgres_tls`
(directorio `0700`, archivos `0600`, propietario `postgres`) sin cambiar el bind
original. Luego el entrypoint oficial baja privilegios a `postgres`.
No montar `/run/postgres_tls` sobre el material original.

Las opciones `ssl=on`, certificados y `hba_file=/etc/prometeo/pg_hba.conf` se
añaden al final del comando: no se rebajan por opciones anteriores. El HBA
rechaza explícitamente `hostnossl`, acepta TCP únicamente con `hostssl` y
`scram-sha-256`; la inicialización usa un servidor temporal **solo por socket**.
El socket permite `peer` únicamente al administrador OS/DB `postgres`; otros
usuarios locales requieren SCRAM. No se publica ningún puerto desde estos
archivos. El puerto interno es **5432**.

El consumidor de identidad usa libpq con:

```text
host=postgres port=5432 dbname=prometeo_identity user=<PROMETEO_IDENTITY_DB_USER> sslmode=verify-full sslrootcert=<CA montada en identidad>
```

La contraseña se entrega mediante el mecanismo de secretos del consumidor; no
imprimir conninfo con secretos ni usar `sslmode=prefer`, `allow` o `disable`.
El servidor obliga cifrado, pero comprobar CA/hostname es responsabilidad del
cliente. No se exige certificado cliente ni se reintroduce pairing/mTLS.

## Inicialización y reejecución

En un volumen nuevo, `/docker-entrypoint-initdb.d/10_prometeo.sh`:

1. Fuerza `PGHOST=/var/run/postgresql`, `PGUSER=postgres`,
   `PGDATABASE=postgres`, sin `PGHOSTADDR`/servicios libpq externos.
2. Ejecuta `initialize.py`: valida todas las credenciales antes de conectar,
   prepara roles/bases, aplica permisos y migraciones de identidad, catálogo y operación ordenadas.
3. Solo con ambos gates, invoca `seed_development.py`.
4. Escribe `PGDATA/.prometeo_initialized` **después** del éxito completo.

La imagen oficial no repite hooks al reiniciar un volumen. El wrapper rechaza
un `PG_VERSION` existente sin ese marcador: un fallo parcial no se convierte
en arranque silencioso de una base incompleta. No se borra ni repara
automáticamente ese volumen; requiere revisión y recuperación autorizadas.
No reutilizar el volumen anterior ni falsear el marcador.

Entradas manuales, **solo cuando el coordinador autorice ejecutarlas**, dentro
del contenedor y como usuario OS `postgres`, con las credenciales configuradas:

```sh
PGHOST=/var/run/postgresql PGUSER=postgres python3 -B /opt/prometeo/postgres/initialize.py
PROMETEO_ENV=development python3 -B /opt/prometeo/postgres/seed_development.py --enable-development-fixtures
```

Para uso fuera de la imagen se requieren Python estándar con scrypt/OpenSSL y
`psql >= 15` (`\getenv`); no paquetes Python externos. `PGUSER` administrativo
es obligatorio para `initialize.py`; autenticación por socket o mecanismos
libpq configurados (`PGPASSWORD`/`PGPASSFILE`) sin default de contraseña.

Bootstrap requiere **un solo escritor**; no ejecutar inicializadores paralelos
ni levantar consumidores antes del éxito. Puede reejecutarse tras una
interrupción sobre este clúster nuevo: no elimina tablas, usuarios o bases;
actualiza las contraseñas de infraestructura a las configuradas, rehace las
ACL y salta migraciones ya aplicadas con el mismo checksum. Rechaza roles
preexistentes privilegiados/con membresías y bases de otro propietario.
No sirve para importar o adoptar un esquema anterior.

## Migraciones y DPoP

- `migrations/identity/0001_users.sql`: columnas `id`, `name`, `role`, `username`,
  `password_hash`; id entero identity, username único; roles `admin`/`waiter`.
  `0003_sessions.sql` añade sesiones persistentes y `0004_user_active.sql`
  añade `active` para la baja lógica de empleados; el login solo busca activos.
- `0002_dpop_replays.sql`: `jkt TEXT`, `jti TEXT`, `expires_at TIMESTAMPTZ`,
  todos `NOT NULL`, PK `(jkt,jti)` e índice por `expires_at`.
- `migrations.py` descubre versiones consecutivas y ordenadas. Cada migración
  y su registro se confirman en **una transacción** protegida por advisory lock.
  `prometeo_migrations.versions` guarda versión, SHA-256 y fecha; es propiedad
  administrativa, fuera del esquema público y sin acceso al servicio.
- Reejecutar con el mismo checksum no reaplica SQL. Cambiar una migración
  aplicada falla y revierte esa transacción: añadir nuevas versiones, no editar
  las desplegadas. Las actuales se aplicaron únicamente al clúster de pruebas
  nuevo y aislado descrito en `WORK_LOG.md`, no a datos previos.

Identidad puede insertar la tupla de replay con `INSERT ... ON CONFLICT DO
NOTHING RETURNING ...` y purgar vencidos con `DELETE`; la unicidad está en
PostgreSQL, no en memoria. La validación, frescura y purga corresponden al
backend. No hay sesiones, tokens, dispositivos emparejados, QR ni tablas mTLS.
Cada dominio aprobado registra sus versiones en `prometeo_migrations.versions`
dentro de su propia base.

### Catálogo

`migrations/catalog/0001_catalog.sql` conserva `ingredient_categories`,
`ingredients`, `menu`, `menu_categories`, `products`,
`category_product_positions`, `product_ingredients`, `menu_halls` y
`product_halls`. IDs `INTEGER IDENTITY`, precios `value` en pesos enteros
no negativos, flags booleanos, productos dados de baja mediante `is_active`.
No hay FK externa para salones: `hall_id` entero positivo.

El padre de una categoría debe pertenecer al mismo menú y al mismo grupo
`is_special`; FK compuesta y trigger rechazan ciclos. Las modificaciones del
árbol escriben la fila del menú para serializar escritores concurrentes;
el consumidor debe poder reintentar deadlocks/fallos de serialización.
Las posiciones de categorías son únicas entre hermanos (también raíces),
por menú y `is_special`; las posiciones de productos son únicas por categoría.
Una FK compuesta impide que el producto y su categoría pertenezcan a menús
distintos. Un índice parcial permite como máximo un menú primario por salón.
`0002_dpop_replays.sql` tiene exactamente el perfil de replay de identidad.
`0003_product_value_bigint.sql` amplía `products.value` a `BIGINT` sin
reescribir `0001`: conserva el CHECK no negativo y limita el máximo a
`9007199254740991`, compatible con `Number.isSafeInteger` de la fuente D1.
Los IDs siguen siendo `INTEGER IDENTITY`; solo cambia el tipo del precio.

El servicio usa exclusivamente el usuario catálogo y la base
`prometeo_catalog`, esquema `public` (su adaptador configura
`CATALOG_DATABASE_URL`). Inicialización sigue usando administrador separado;
ningún servicio recibe DDL ni acceso al registro de migraciones.

Con los mismos dos gates de desarrollo, `seeds/catalog_development.sql`
agrega un menú, categoría, producto de 10000 pesos, categoría de ingredientes,
ingrediente y sus relaciones. Solo actúa si no existen menús ni categorías
de ingredientes; no completa ni altera catálogos existentes. No presupone
salones. Usa IDs generados, jamás IDs fijos ni `setval`, y serializa seeds
concurrentes con advisory lock y locks de tablas. Un seed repetido conserva
todos los datos (las secuencias pueden avanzar tras transacciones abortadas,
como es normal en PostgreSQL).

### Operación

`migrations/operation/0001_operation_layout.sql` crea en `prometeo_operation`
el esquema mínimo de layout: `hall` (nombre único, `hidden_at` para baja lógica,
`layout_version` y `permissions_version` separadas, marcas de tiempo),
`hall_tables` (identificador único por salón, posición y dimensiones positivas,
rotación en `[0, 360)`), `hall_walls` con la misma geometría, `table_groups`
(identificador visible único por salón), `table_group_members` (una mesa
pertenece como máximo a un grupo) y `employee_halls` (varios meseros por salón).
Las FK usan `ON DELETE RESTRICT`; no hay cascadas, columna `status`, tablas de
historial/eventos ni FK a usuarios de identidad, porque son bases separadas.
`user_id` solo exige entero positivo.

`migrations/operation/0002_dpop_replays.sql` añade el replay DPoP propio de
operación con la misma forma que identidad/catálogo: `jkt`, `jti`, `expires_at`,
PK `(jkt,jti)` e índice por `expires_at`.

`migrations/operation/0003_orders.sql` añade `orders_version`, la proyección
local `catalog_products` y las tablas de pedidos (`orders`, `order_items`) con
los estados `waiting/eating/closed`; `0004_order_payments.sql` añade
`order_payments`, el backfill `legacy` de pedidos cerrados y los invariantes de
pago parcial. `0005_activity_log.sql` añade `activity_log` para el registro
administrativo best-effort, con `author_id`/`author_name` denormalizados y sin
FK a identidad. El servicio `services/operation` usa exclusivamente este
usuario/base y aplica las reglas de rol, pedidos, historial de solo lectura y
actividades descritas en su contrato. No hay borrado de historial.

Los datos entran a SQL mediante variables `psql` escapadas como `:'literal'`,
`:"identificador"` o `format('%I'/'%L', ...)`. No se interpolan credenciales en
argv. El runner deshabilita psqlrc/echo/prompts y omite toda salida SQL en
errores para no registrar secretos. No ejecutar con trazas de shell ni
habilitar logging SQL que revele credenciales durante bootstrap.

## Fixtures explícitos, inseguros y exclusivos de desarrollo

| Usuario / nombre inicial | Contraseña de prueba | Rol | Cliente |
|---|---|---|---|
| `admin` | `admin` | `admin` | administrativo (`admin`) |
| `daguilastro` | `1234567890@Bc` | `waiter` | operativo (`operational`) |

**`admin/admin` es deliberadamente inseguro. No usar en producción ni en una
red no confiable.** No son credenciales de infraestructura ni defaults
productivos. No hay endpoint de registro ni política nueva de contraseñas.

El seed genera sal aleatoria de 16 bytes y verifica cada hash antes de insertar:
`scrypt$131072$8$1$saltBase64$keyBase64`, clave de 64 bytes y maxmem 256 MiB,
compatible con `apps/cloud_api/domain/security/password.ts`. Las contraseñas
no se imprimen; solo los hashes llegan al INSERT. `ON CONFLICT(username) DO
NOTHING` conserva id, nombre, rol y hash existentes al reejecutar. El SQL del
seed también falla cerrado sin entorno/opt-in; no ejecutarlo directamente.
La elección de entorno es una configuración confiable del operador, no una
detección automática de producción.

## Verificación

Sin infraestructura:

```sh
python3 -B -m unittest discover -s database/postgres/tests -p 'test_*.py' -v
bash -n database/postgres/container/10_prometeo.sh
```

La suite verifica validaciones y gates reales de CLI, configuración de llamadas
psql con mocks (no SQL real), scrypt con verificación en el backend TypeScript
original vía Node, TLS con certificados **efímeros de prueba** y OpenSSL, copia
sin alterar el origen, permisos y selección/checksum/secuencia de migraciones,
incluido el dominio operación.
Los tests TLS usan `/tmp/opencode` y requieren OpenSSL; Node >= 22.13 para el
comprobador TypeScript. No se instalan herramientas desde las pruebas.

Integración **opt-in, ya ejecutada en el clúster aislado autorizado**:
requiere servidor/volumen nuevo de pruebas, `psql` y credenciales, desde un
entorno capaz de alcanzar `postgres` y verificar su CA:

```sh
PROMETEO_POSTGRES_INTEGRATION=1 python3 -B -m unittest discover -s database/postgres/tests -p 'integration_postgres.py' -v
```

Estos tests inicializan y escriben fixtures/replays en ese clúster de prueba:
no apuntarlos a datos reales. Comprueban conexiones propias/cruzadas,
ausencia de PUBLIC CONNECT, esquema/roles, reejecución sin sobrescribir hashes,
registro/checksum, unicidad y purga de replays, restricciones y baja lógica del
layout de operación y guard SQL de producción.
También prueban TCP con `verify-full`, rechazo sin TLS, CA no confiable y
hostname incorrecto. `PROMETEO_POSTGRES_TEST_HOST` selecciona el nombre TCP
(por defecto `postgres`); `PGSSLROOTCERT` indica su CA (por defecto
`/run/postgres_tls/ca.crt`, dentro de la imagen). Usar OpenSSL disponible.
No crean ni borran contenedores, volúmenes o bases ajenas. Para ejecutarlos
dentro del contenedor como OS postgres usar socket para administración; todas
las consultas de roles de servicio usan TCP `verify-full`, también al verificar
las seis conexiones cruzadas denegadas.

## Resultado Docker real

- Imagen construida desde `postgres:17-bookworm`; servidor probado **17.12**,
  Python 3.11, Docker Engine 29.10.0. El Dockerfile admite el builder clásico:
  aplica permisos con `RUN chmod`, sin depender de BuildKit/`COPY --chmod`.
- **7/7 integraciones verdes**, repetidas tras un `docker restart` del mismo
  contenedor: TLS activo, hostname/CA correctos, rechazo de TCP sin TLS, CA o
  hostname incorrectos; ACL propias/cruzadas, roles, semillas, checksums y
  unicidad/purga de replays.
- Se compararon snapshots privados antes/después del reinicio: contenido,
  modo y mtime del marcador; versiones, checksums y fechas `applied_at`;
  usuarios y hashes; replay no expirado. Todo idéntico, con mismo ID de
  contenedor y nuevo PID, sin volver a ejecutar hooks/migraciones.
- Dos contenedores negativos separados `--rm` rechazaron, **antes de initdb**,
  TLS ausente y fixtures habilitados en producción.
- Certificados fuente intactos; copias runtime propiedad postgres `0700/0600`;
  HBA `0444`; sin contraseñas de infraestructura en los logs inspeccionados.
- Red de pruebas interna, ninguna publicación de puertos ni uso de datos
  anteriores. Contenedores propios detenidos; volumen/red conservados para
  revisión, sin borrados automáticos.

Comando real de la suite dentro del contenedor de pruebas:

```sh
docker exec -u postgres -e PGUSER=postgres -e PGHOST=/var/run/postgresql \
  -e PROMETEO_POSTGRES_INTEGRATION=1 prometeo-pg-test-ctx1b9ffdd20f27-v2 \
  python3 -B -m unittest discover -s /opt/prometeo/postgres/tests \
  -p integration_postgres.py -v
```

El contenedor está detenido tras las pruebas; ejecutarlo de nuevo requiere
arrancarlo expresamente y renovar los certificados efímeros si vencieron.
No se valida aquí el stack compartido, el cliente backend C++/Drogon, NGINX,
Flutter, restauración de backups, rotación de claves ni comportamiento bajo
carga. No se instalaron herramientas globales ni se hicieron commits.

Evidencia, limitaciones y registro de acciones: [WORK_LOG.md](WORK_LOG.md).
