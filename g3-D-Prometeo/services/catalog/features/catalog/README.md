# Feature catálogo

- `http_controller`: transporte, JSON estricto, autorización y consumo de DPoP.
- `domain`: nombres, listas sin duplicados, importes enteros y validación pura.
- `repository`: puerto de persistencia.
- `postgres`: conexión libpq TLS verify-full, SQL parametrizado y replay propio.
- `read_model`: snapshot transaccional compatible con `readCatalog` D1.
- `mutations`: comandos administrativos transaccionales y reglas fuente.
- `product_events`: cuerpo `product.upserted` con `hallIds` efectivos,
  `description`, `categoryName` (ruta con ` › ` desde la raíz),
  `categorySpecial` e `ingredients:[{id,name}]` ordenados por id; publicador
  best-effort sobre una frontera de transporte inyectable.
- `amqp_product_transport`: transporte AMQP/TLS con confirmación positiva.

Los IDs de salón son referencias positivas sin consulta ni FK a operación.
Crear producto valida en aplicación que categoría y producto pertenezcan al mismo
menú (como hacía la fuente); PostgreSQL añade también la FK compuesta.
Las mutaciones comparten un bloqueo asesor transaccional en la base de catálogo.
Así validación, creación, posición máxima y permutación usan un único escritor
entre instancias; no hay estado mutable de negocio compartido en memoria.
Las mutaciones de producto devuelven la proyección del evento y el controlador
la publica solo después del COMMIT; la baja lógica publica `active=false`.
`PUT /halls/{hallId}/menus` devuelve la proyección de los productos afectados
(primario anterior y nuevo, asignados antes y después) para publicar sus nuevos
`hallIds` efectivos. El bootstrap lee todos los productos en una transacción de
solo lectura.
