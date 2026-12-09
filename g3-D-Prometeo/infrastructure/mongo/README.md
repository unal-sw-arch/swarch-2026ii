# MongoDB de reportes (laboratorio)

Servicio Compose `mongo` con imagen `mongo:8.0`, sin publicación de puertos,
volumen nombrado `reports_data` y red interna dedicada `analytics`.

- `entrypoint.sh` traduce `REPORTS_MONGO_ROOT_USER`/`REPORTS_MONGO_ROOT_PASSWORD`
  a las variables que espera la imagen oficial. Los secretos llegan en tiempo
  de ejecución desde `rabbitmq/services.env` (0600); no se hornean.
- `init.js` crea el usuario de aplicación `prometeo_reports_service` con
  `readWrite` solo en `prometeo_reports`, y los índices:
  - `sales`: `{hallId: 1, closedAt: -1}` (`hall_closed`)
  - `daily`: `{hallId: 1, date: 1}`, único (`hall_date`)
- El healthcheck usa el usuario de aplicación, no el root.

El wire de MongoDB no usa TLS en esta red interna de laboratorio; el acceso se
limita a la red `analytics` y a la autenticación de la base. `reports` es el
único servicio de aplicación conectado a esa red.

Prueba aislada del servicio:

```sh
sh services/reports/tests/run_isolated_mongo.sh prometeo-reports:test \
  prometeo-reports-test-UNIQUE
```

Crea un contenedor nuevo con `/data/db` en tmpfs, sin puertos publicados, y lo
elimina al terminar; no toca el stack del operador ni volúmenes existentes.
