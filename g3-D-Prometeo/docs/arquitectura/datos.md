# Datos, distribución por dominio y copias

**Estado: almacenes objetivo aprobados; reparto detallado y migración pendientes.**

El [primer recorrido de identidad](decisiones/0002_login_local_y_dispositivos.md)
concreta un servidor PostgreSQL con tres bases y una base nueva, sin importación
de datos anteriores. `database/postgres/` contiene su inicialización y pruebas.
El mapa siguiente sigue siendo propuesta para el resto de dominios.

## Decisiones aprobadas

- PostgreSQL local separado por los dominios identidad, catálogo y operación; operación incluye historial.
- MongoDB local para proyecciones de reportes.
- Conservar en lo posible la estructura y las tablas existentes, separándolas por servicio.
- Cloudflare solo para backup horario incremental, unidireccional, desde la última actualización confirmada.
- Copias lógicas PostgreSQL → D1 y documentos MongoDB → JSON en Workers KV, sin negocio en nube.

Conservar tablas no significa conservar el backend anterior ejecutable, compartir una base entre todos los servicios ni reproducir automáticamente sus mecanismos de coordinación.
Tampoco autoriza descartar información incompatible con un requisito nuevo.

## Mapa de origen: propuesta a aprobar

Los nombres de esta tabla identifican información encontrada en el repositorio, no un esquema objetivo aprobado.
La base de origen se reconstruye leyendo las migraciones acumulativamente, no tomando solo la primera.
El primer recorrido ya concreta `prometeo_identity`, `prometeo_catalog` y `prometeo_operation`; este mapa no aprueba esquemas de negocio adicionales ni una migración de datos anteriores.

| Información de origen | Dominio candidato | Revisión pendiente |
|---|---|---|
| `users`, `cloud_sessions` | Identidad | El primer recorrido usa `users` en una base nueva y JWT/DPoP; no importa `cloud_sessions`. La eventual importación de usuarios sigue pendiente |
| `ingredient_categories`, `ingredients`, `menu`, `menu_categories`, `products`, `category_product_positions`, `product_ingredients` | Catálogo | Conservar estructura donde sea compatible y acordar restricciones y representación objetivo |
| `menu_halls`, `product_halls` | Catálogo, por sus asignaciones de oferta | Referencias a salones de operación y datos que viajarán mediante eventos |
| `hall`, `hall_tables`, `hall_walls`, `table_groups`, `table_group_members` | Operación | Preservar salones, geometría y relaciones sin aprobar todavía un esquema físico |
| `employee_halls` | Responsabilidad entre identidad y operación por decidir | Propiedad de asignaciones y comprobación de acceso sin una FK compartida |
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

- Esquemas PostgreSQL, restricciones, transformaciones y reparto definitivo de tablas.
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
