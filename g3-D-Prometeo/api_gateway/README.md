# Gateway del primer recorrido

NGINX termina HTTPS de LAN y conecta **HTTPS verificado** con `identity:8080`,
`catalog:8080`, `operation:8080` y `reports:8080`, sin puertos internos
publicados.
No autentica JWT, no valida firmas DPoP, no ejecuta SQL ni implementa negocio.
Contrato vinculante: [`docs/contratos/identidad.md`](../docs/contratos/identidad.md).

## Entradas y límites

- `POST /api/v1/auth/login`, `GET /api/v1/auth/session`,
  `POST /api/v1/auth/logout`: se conservan ruta, método y cuerpo; identidad
  decide los métodos y resultados funcionales.
- `/api/v1/identity` y sus descendientes (empleados admin) conservan ruta,
  método y cuerpo hacia identidad; la excepción exacta
  `/api/v1/identity/health` se reescribe a `/health`.
- `/health`, `/.well-known/jwks.json`: se encaminan sin reescribir.
- `/api/v1/catalog` y sus descendientes conservan ruta, método y cuerpo hacia
  catálogo, con CA/SNI/SAN `catalog`. La excepción exacta
  `/api/v1/catalog/health` se reescribe a `/health` del catálogo.
- `/api/v1/operation` y `/api/v1/reports` conservan ruta, método y cuerpo hacia
  operación y reportes. Sus excepciones exactas `.../health` se reescriben a
  `/health` del servicio correspondiente.
- Operación se atiende con el `upstream operation_pool` (Lab 5, patrón Load
  Balancer, [decisión 0007](../docs/arquitectura/decisiones/0007_balanceo_operation_lab05.md)):
  `least_conn` entre las réplicas que devuelve el DNS de Docker
  (`resolver 127.0.0.11`, `server operation:8080 resolve`), health check
  pasivo `max_fails=2 fail_timeout=10s` y sin reenvío de POST a otra réplica.
  El número de réplicas lo fija `OPERATION_REPLICAS` en Compose (3 por
  defecto). No hay `keepalive` hacia las réplicas: cada petición abre su
  conexión TLS, igual que antes del balanceo.
- Reportes se atiende con el `upstream reports_pool` (Lab 6, patrón Cold Spare,
  [decisión 0008](../docs/arquitectura/decisiones/0008_cold_spare_reports_lab06.md)):
  `server reports:8080 resolve`. El servicio activo `reports` y su repuesto
  inactivo `reports-spare` comparten el alias de red `reports`; cuando el
  repuesto arranca, el gateway lo encuentra al volver a resolver el nombre
  (cada 10 s) sin reiniciarse.
- Cualquier otra ruta devuelve 404, incluido `/api/v1/auth/register`.
- Una DPoP con coma, incluidas cabeceras duplicadas concatenadas por NGINX,
  se rechaza antes del upstream con 401 `INVALID_DPOP_PROOF`.
  La validación de la prueba única pertenece exclusivamente a identidad.
- Authorization o X-Prometeo-Client con coma se rechazan con 401
  `INVALID_SESSION` y desafío DPoP; NGINX rechaza dos líneas Authorization
  durante parsing con 400, antes de cualquier upstream.
- Preflight `OPTIONS` de auth, identidad admin, catálogo, operación y reportes
  responde antes de exigir pruebas.
  Los orígenes web deben estar explícitamente preparados; ninguno se permite
  por defecto. No se usa `*` ni cookies/CORS con credenciales.
  Se permiten `Content-Type`, `Authorization`, `DPoP`, `X-Prometeo-Client`;
  se expone `WWW-Authenticate`.
  Los servicios REST tienen el mismo preflight; métodos permitidos:
  GET, POST, PUT, PATCH, DELETE, OPTIONS.
- `Cache-Control: no-store` en todas las respuestas del borde, incluidos errores.
- Se sustituyen `Host`, `X-Forwarded-Host`, `X-Forwarded-Proto`, IP reenviada;
  se eliminan `Forwarded` y `X-Forwarded-Port` del cliente. La autoridad externa
  procede de configuración, no de una cabecera no confiable. Identidad usa
  `PUBLIC_API_ORIGIN` para verificar DPoP.
- Se verifica CA y SAN **`identity`**, con SNI y `proxy_ssl_verify on`.
  No hay mTLS ni mecanismos que acepten cualquier certificado.

## Preparación y Compose

Desde la raíz, preparar la IP/DNS **elegida por el operador**, certificados,
secretos y orígenes web con [scripts/local](../scripts/local/README.md).
No hay descubrimiento de IP, cambios de truststore ni despliegue automático.

```sh
python3 -B scripts/local/prepare_dev.py --host DIRECCION_LAN
docker compose --env-file .local/dev.env config --quiet
docker build --target config-test \
  --add-host identity=127.0.0.1 --add-host catalog=127.0.0.1 \
  --tag prometeologin-gateway:config-test api_gateway
```

BuildKit monta `/etc/hosts` en solo lectura durante el build; `--add-host`
permite que `nginx -t` resuelva los upstream estáticos. `operation` y `reports`
no lo necesitan porque sus `upstream` se resuelven en tiempo de ejecución.

`DIRECCION_LAN` es un marcador, no un nombre sugerido: sustituirlo por la IP/DNS
real. Para web, añadir cada `--cors-origin https://HOST_WEB:PUERTO`.
Los clientes Flutter se ejecutan aparte; Compose no sirve sus builds web.

El Compose de desarrollo reemplaza el stack cloud anterior: PostgreSQL,
identidad, catálogo, operación, reportes, RabbitMQ, MongoDB y gateway bajo el
proyecto `prometeologin`; no contiene el backend previo. **Únicos puertos al
host: HTTPS 8443 y realtime loopback 9443** (`--port` configura el primero).
Los servicios REST, PostgreSQL, RabbitMQ y MongoDB no publican puertos.
Volúmenes nuevos `prometeologin_identity_cluster_data`,
`prometeologin_rabbitmq_data` y `prometeologin_reports_data`; no se usan ni
eliminan recursos previos conservados. No ejecutar `down --volumes`, `prune` ni
`--remove-orphans` como parte de este recorrido.

**El arranque del stack queda pendiente de autorización e integración por el
coordinador**; construir una imagen o renderizar Compose no acredita login real.
Cuando se autorice, el comando de arranque es
`docker compose --env-file .local/dev.env up --build -d`.
No se ha ejecutado aquí.

## Archivos y mounts

| Origen privado preparado | Destino de solo lectura | Consumidor |
|---|---|---|
| `.local/tls/gateway/` | `/run/tls` | gateway: `gateway.crt`, `gateway.key`, `ca.crt` |
| `.local/nginx/cors_origins.conf` | `/etc/nginx/cors/origins.conf` | mapa exacto CORS |
| `.local/tls/identity/` | `/run/tls` | identidad: `identity.crt`, `identity.key`, `ca.crt` |
| `.local/jwt/private.pem` | `/run/secrets/jwt_private.pem` | RSA JWT de identidad |
| `.local/tls/catalog/` | `/run/tls` | catálogo: SAN `catalog` |
| `.local/jwt/public.pem` | `/run/secrets/jwt_public.pem` | solo pública RSA para catálogo |
| `.local/tls/postgres/` | `/run/tls_source` | PostgreSQL: `postgres.crt`, `postgres.key`, `ca.crt` |
| `.local/tls/operation/` | `/run/tls` | operación: SAN `operation` |
| `.local/tls/reports/` | `/run/tls` | reportes: SAN `reports` |
| `.local/ca/ca.crt` | `/run/tls-rabbitmq/ca.crt` | CA AMQP para operación/reportes |

La CA **privada nunca se monta**. Cada servicio tiene una clave distinta.
PostgreSQL copia TLS a su almacenamiento interno con permisos propios;
ver [interfaz DB](../database/postgres/README.md). Su healthcheck ejecuta `SELECT 1`
con el rol de identidad, CA y `sslmode=verify-full`, antes de iniciar identidad.
NGINX espera a que el contenedor de identidad haya iniciado, no afirma que ya
esté saludable; `/health` es la comprobación de servicio disponible al operador.
Si se recrea identidad cambiando su IP Docker, reiniciar también gateway para
resolver nuevamente su nombre.

## Logs y comprobación

Access log JSON: IP, método, **path sin query**, estado, estado del upstream y
dirección de la réplica que atendió (`upstream`); en runtime sale por stdout. No registra cuerpos, Authorization ni DPoP.
Se descarta el error log interno de NGINX porque puede incluir la línea completa
de la solicitud, con queries sensibles. Esto limita el diagnóstico: usar estados
y `/health`, nunca activar trazas con credenciales reales.

La etapa Docker `config-test` ejecuta `nginx -t` y diecisiete pruebas sobre NGINX real
con un certificado efímero, HTTPS validado, sin upstream simulado y sin publicar
puertos. Comprueba preflight/CORS, DPoP duplicada, rutas retiradas, logs seguros,
configuración de verificación upstream, el pool balanceado de operación, el
upstream resoluble de reportes y el borde `/api/v1/identity`.
**No prueba la conexión real con Drogon ni PostgreSQL**: esa aceptación queda
para integración.
