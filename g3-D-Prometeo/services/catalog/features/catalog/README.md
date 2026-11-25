# Feature catálogo

- `http_controller`: transporte, JSON estricto, autorización y consumo de DPoP.
- `domain`: nombres, listas sin duplicados, importes enteros y validación pura.
- `repository`: puerto de persistencia.
- `postgres`: conexión libpq TLS verify-full, SQL parametrizado y replay propio.
- `read_model`: snapshot transaccional compatible con `readCatalog` D1.
- `mutations`: comandos administrativos transaccionales y reglas fuente.

Los IDs de salón son referencias positivas sin consulta ni FK a operación.
Crear producto valida en aplicación que categoría y producto pertenezcan al mismo
menú (como hacía la fuente); PostgreSQL añade también la FK compuesta.
Las mutaciones comparten un bloqueo asesor transaccional en la base de catálogo.
Así validación, creación, posición máxima y permutación usan un único escritor
entre instancias; no hay estado mutable de negocio compartido en memoria.
