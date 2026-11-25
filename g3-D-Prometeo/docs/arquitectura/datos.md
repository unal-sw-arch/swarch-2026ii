# Datos, distribución por dominio y copias

**Estado: esquemas identidad, catálogo y layout de operación aprobados e implementados; pedidos, historial, demás reparto detallado, importación y copias pendientes.**

El [primer recorrido de identidad](decisiones/0002_login_local_y_dispositivos.md)
concreta un servidor PostgreSQL con tres bases y una base nueva, sin importación
de datos anteriores. `database/postgres/` contiene su inicialización y pruebas.
El incremento de [catálogo](decisiones/0003_catalogo_administrativo_local.md)
añade su esquema funcional y el incremento P3-1 añade el layout de operación; el
mapa sigue siendo propuesta fuera de esos tres esquemas.

## Decisiones aprobadas

- PostgreSQL local separado por los dominios identidad, catálogo y operación; operación incluye historial.
- MongoDB local para proyecciones de reportes.
- Conservar en lo posible la estructura y las tablas existentes, separándolas por servicio.
- Cloudflare solo para backup horario incremental, unidireccional, desde la última actualización confirmada.
- Copias lógicas PostgreSQL → D1 y documentos MongoDB → JSON en Workers KV, sin negocio en nube.

Conservar tablas no significa conservar el backend anterior ejecutable, compartir una base entre todos los servicios ni reproducir automáticamente sus mecanismos de coordinación.
Tampoco autoriza descartar información incompatible con un requisito nuevo.

## Esquema aprobado de catálogo

`prometeo_catalog.public` contiene `ingredient_categories`, `ingredients`,
`menu`, `menu_categories`, `products`, `category_product_positions`,
`product_ingredients`, `menu_halls`, `product_halls` y `dpop_replays`.
Las migraciones acumulativas están en `database/postgres/migrations/catalog/`:
0001 crea catálogo/restricciones, 0002 crea replay propio y
0003 amplía `products.value` a BIGINT con máximo 9007199254740991 y conserva
el CHECK no negativo. Son pesos enteros, no centavos ni cambio de moneda.
No se modifica ninguna migración D1 ni se importa el catálogo anterior.

Las categorías y productos pertenecen al mismo menú mediante FK compuesta
(en D1 era validación de aplicación); árbol, posiciones, referencias y primario
único tienen restricciones propias. Las escrituras del servicio se serializan
por bloqueo asesor transaccional entre instancias. La baja de producto es lógica.
`menu_halls.hall_id` y `product_halls.hall_id` son referencias externas positivas:
sin FK compartida, consulta a operación ni comprobación de existencia.
Operación tiene esquema de layout, sin pedidos ni proyección por eventos.

La semilla mínima `database/postgres/seeds/catalog_development.sql` exige
opt-in de desarrollo y catálogo vacío; no llena datos parciales, sobreescribe
datos existentes ni asigna salones. IDs generados sin reajustar secuencias.
La evidencia aislada de migraciones, límites y concurrencia consta en
`database/postgres/WORK_LOG.md`; no certifica importación ni restauración.

## Esquema aprobado de operación (layout)

`prometeo_operation.public` contiene `hall`, `hall_tables`, `hall_walls`,
`table_groups`, `table_group_members` y `employee_halls`, creadas por
`database/postgres/migrations/operation/0001_operation_layout.sql`. Un salón
tiene nombre único, baja lógica mediante `hidden_at` y versiones separadas
`layout_version`/`permissions_version` (enteros positivos con valor inicial 1).
Mesas y paredes guardan posición, dimensiones positivas y rotación en `[0, 360)`;
el identificador de mesa es único por salón y la mesa pertenece como máximo a un
grupo. `employee_halls` vincula un `user_id` positivo con sus salones, admite
varios meseros por salón y no tiene FK a identidad porque son bases separadas.
Todas las FK usan `ON DELETE RESTRICT`; no se copian estados de mesa, cascadas ni
tablas de historial/eventos. Este esquema no implementa HTTP, CRUD, permisos,
eventos ni historial: P3-1 solo habilita persistencia y sigue pendiente el resto
de operación.

## Mapa de origen: aprobado parcialmente, resto propuesto

Los nombres identifican información de origen; solo las filas de identidad y
catálogo y el layout de operación tienen concreción aprobada para la base nueva indicada.
La base de origen se reconstruye leyendo las migraciones acumulativamente, no tomando solo la primera.
El primer recorrido concreta las tres bases; identidad, catálogo y layout de
operación ya tienen esquema. De operación, la
[decisión 0004](decisiones/0004_eventos_sesiones_y_operacion_minima.md)
aprueba la propiedad de salones, mesas, paredes, posiciones, enlaces lógicos y
asignaciones de meseros; el esquema físico de layout está en P3-1, pero pedidos,
historial y migración de datos anteriores siguen sin aprobación.

| Información de origen | Dominio candidato | Revisión pendiente |
|---|---|---|
| `users`, `cloud_sessions` | Identidad | El primer recorrido usa `users` en una base nueva y JWT/DPoP; no importa `cloud_sessions`. La eventual importación de usuarios sigue pendiente |
| Sesiones autorizadas de 12 horas | Identidad, implementado en P2a/P2b | `public.sessions` registra `sid`, cliente, `jkt`, emisión, expiración y revocación individual; la consulta AMQP responde estado por SID. Sin cierre WSS ni revocación global; no copiar `cloud_sessions` |
| `ingredient_categories`, `ingredients`, `menu`, `menu_categories`, `products`, `category_product_positions`, `product_ingredients` | Catálogo aprobado | Esquema PostgreSQL nuevo y pesos BIGINT aprobados arriba; importación previa pendiente |
| `menu_halls`, `product_halls` | Catálogo aprobado, por sus asignaciones de oferta | Referencia externa hall sin FK; transporte futuro por eventos pendiente, no implementado |
| `hall`, `hall_tables`, `hall_walls`, `table_groups`, `table_group_members` | Operación, layout aprobado | Esquema físico en `0001_operation_layout.sql`; CRUD, permisos, eventos e importación pendientes |
| `employee_halls` | Operación, asignaciones de meseros aprobadas en [0004](decisiones/0004_eventos_sesiones_y_operacion_minima.md) | Esquema físico en `0001_operation_layout.sql`, sin FK a identidad; comprobación de acceso pendiente |
| `orders`, `order_items`, `order_item_deliveries`, `order_item_removed_ingredients`, `removed_order_items`, `order_modifications` | Operación, incluido historial | Referencias a catálogo e identidad, snapshots y conservación de hechos históricos |
| `order_split_accounts`, `order_split_allocations` | Operación | Adaptación a pagos mixtos, división por productos y propina porcentual, sin asumir que el esquema actual los cubre |
| `activity_log` | Operación como candidato inicial | Alcance de la actividad de otros dominios, autoría y preservación histórica |
| Proyecciones `hall_sales_totals`, `hall_order_status_totals`, `sales_metric_buckets`, `daily_product_sales`, `daily_category_sales` | Reportes en MongoDB | Estructura de proyecciones, información de origen y contratos de eventos |
| `resource_versions`, `mutation_receipts`, `async_jobs` | Responsabilidad técnica por decidir | No trasladar automáticamente mecanismos del backend anterior ni dar por aprobadas idempotencia, colas o versiones |

### Evidencia de origen

- [`0001_initial_schema.sql`](../../database/d1/migrations/0001_initial_schema.sql) define las tablas iniciales y sus relaciones.
- [`0002_cloud_sessions.sql`](../../database/d1/migrations/0002_cloud_sessions.sql) elimina las tablas anteriores de pairing y sesiones por dispositivo; no deben reactivarse copiando solo el esquema inicial.
- [`0003_order_item_price_snapshot.sql`](../../database/d1/migrations/0003_order_item_price_snapshot.sql) y [`0008_cached_order_history.sql`](../../database/d1/migrations/0008_cached_order_history.sql) contienen snapshots de precio y totales históricos.
- [`0010_split_order_payments.sql`](../../database/d1/migrations/0010_split_order_payments.sql) contiene cuentas y asignaciones de productos del código existente.
- [`0012_drop_sales_metrics.sql`](../../database/d1/migrations/0012_drop_sales_metrics.sql) retira de D1 las tablas de métricas; las colecciones de origen se identifican en [`services/metrics_gateway/server.js`](../../services/metrics_gateway/server.js).
- [`0004_realtime_coordination.sql`](../../database/d1/migrations/0004_realtime_coordination.sql) y [`0013_async_job_queue.sql`](../../database/d1/migrations/0013_async_job_queue.sql) describen mecanismos técnicos existentes, no decisiones para el nuevo backend.

Esta evidencia permite preparar el mapa de datos; no convierte el código de origen en fuente normativa del objetivo.

## Preservación y migración por diseñar

La adaptación al nuevo backend debe inventariar usuarios, catálogo, pedidos, pagos e historial antes de cambiar su representación.
Los snapshots de precio y los productos inactivos contienen información relevante para preservar el historial de facturación.
No deben sustituirse precios históricos por precios actuales de catálogo.

El origen documenta importes en pesos enteros, no centavos; su compatibilidad, los identificadores, fechas, zonas horarias, valores nulos y restricciones deben revisarse explícitamente.
Separar PostgreSQL por dominios requiere resolver las referencias que hoy usan claves foráneas entre usuarios, productos y pedidos.
La aprobación de roles mesero/admin no decide cómo tratar los valores de rol anteriores ni autoriza borrar sus usuarios o su autoría histórica.

Pagos mixtos y propina porcentual requieren revisar la representación existente, las asignaciones por productos y la conservación de pagos históricos.
No se fija aquí el algoritmo de redondeo, la estructura de transacciones, los nombres públicos ni las reglas de devolución.
Las transformaciones, validaciones y aceptación de datos requieren aprobación antes de ejecutar una migración.

La preparación inicial de datos para el reemplazo no debe confundirse con el backup periódico del objetivo.
No se establece una sincronización de retorno ni doble escritura entre backends.
No se mantienen copias de bases binarias en el repositorio.

## Backup horario incremental

El sincronizador se ejecuta localmente y no contiene reglas de negocio.
En cada ejecución horaria copia los cambios desde la última actualización confirmada:

| Fuente local | Destino Cloudflare | Representación |
|---|---|---|
| PostgreSQL de identidad | Copia D1 del dominio | Copia lógica SQL con semántica SQLite |
| PostgreSQL de catálogo | Copia D1 del dominio | Copia lógica SQL con semántica SQLite |
| PostgreSQL de operación e historial | Copia D1 del dominio | Copia lógica SQL con semántica SQLite |
| MongoDB de proyecciones de reportes | Workers KV | Documentos serializados como JSON |

Las conexiones a los orígenes usan PostgreSQL/TLS y MongoDB Wire/TLS; los destinos se escriben por las API REST D1 y Workers KV mediante HTTPS/TLS.
El avance del punto confirmado depende de confirmar la copia, no solo de iniciar el envío.
La unidad de confirmación, su almacenamiento y su representación quedan pendientes: no se prescribe un checkpoint conjunto de todos los dominios.
Tampoco se fija el mecanismo para identificar cambios o representar eliminaciones.

D1 no es una réplica nativa PostgreSQL y KV no es una réplica nativa MongoDB.
La conversión de tipos SQL, documentos y valores BSON a JSON requiere un diseño explícito.
Cloudflare no ejecuta reglas de negocio, no es fuente de datos operativos y no ofrece failover por esta decisión.

Una frecuencia horaria no garantiza RPO de una hora si una copia falla o no se confirma.
No se han aprobado garantías de completitud ni consistencia entre dominios durante fallos.

## Pendientes explícitos

- Pedidos e historial de operación, proyecciones de reportes, transformaciones e
  importación; identidad, catálogo y layout de operación ya tienen esquema
  aprobado en bases nuevas.
- Migración y validación sin pérdida de datos; conservación de historial y credenciales.
- Captura incremental, primera copia, cambios de esquema, borrados y confirmación de avance.
- Serialización PostgreSQL → D1 y MongoDB → JSON KV.
- Consistencia y fallos, reintentos, idempotencia y recuperación de ejecuciones incompletas.
- Autenticación y permisos del sincronizador, secretos y configuración TLS.
- Datos sensibles, sesiones incluidas en copias y política de validez de sesiones al restaurar.
- RPO, RTO, retención, integridad y procedimiento de restauración.

No se decide una estrategia outbox, checkpoints conjuntos, failover ni un procedimiento de restore.
Las pruebas de migración y recuperación son [propuestas pendientes de ejecución](../development/testing.md).

## Invariante de migraciones D1

Mientras exista D1, cualquier cambio de esquema se expresa mediante migraciones nuevas.
No se edita una migración ya desplegada.
Las migraciones existentes son evidencia acumulativa del origen; esta documentación no las modifica ni las ejecuta.
