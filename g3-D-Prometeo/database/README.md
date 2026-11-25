# Base de datos

- [PostgreSQL](postgres/README.md): un servidor y tres bases nuevas del objetivo; esquema y fixtures de identidad, migraciones y TLS.
- `d1/`: migraciones acumulativas del origen y futura evolución de las copias cloud; no se reescriben las ya desplegadas.

No se guardan bases binarias, WAL, claves privadas ni copias de producción en Git.
El nuevo recorrido no importa ni borra datos anteriores.
