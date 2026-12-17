# Team 3-D-Prometeo

![Prometeo](diagrams/Prometeo_banner.png)

## Members

- Daniel Aguilar Castro
- Omar Chaparro Flechas
- Baruj Vladimir Ramirez Escalante
- David Alejandro Herrera Novoa
- Cristian Camilo Castillo Meneses

## Project

Prometeo es un sistema de operación y administración de restaurante que corre
en la red local del establecimiento. Un servidor levanta el backend con Docker
Compose y los clientes Flutter lo encuentran por la LAN. El backend son cinco
servicios C++/Drogon (cuatro de dominio y uno de tiempo real) detrás de un
gateway NGINX, más un servicio de descubrimiento LAN en Python. Cada
servicio es dueño de sus datos (PostgreSQL por dominio y MongoDB para
reportes) y los servicios se comunican por RabbitMQ.

El backend anterior (Cloudflare Workers, D1 y Durable Objects) fue retirado del
repositorio y no forma parte del sistema.

## Laboratorios

Cada laboratorio tiene su guía con el detalle del patrón, la implementación y
la evidencia:

| Laboratorio | Atributo | Patrón o táctica | Guía |
| :--- | :--- | :--- | :--- |
| Lab 4 | Seguridad | Segmentación de red (táctica "limitar el acceso") | [laboratory_04/README.md](laboratory_04/README.md) |
| Lab 5 | Rendimiento y escalabilidad | Load Balancer sobre `operation` (3 réplicas, `least_conn`) | [laboratory_05/README.md](laboratory_05/README.md) |
| Lab 6 | Confiabilidad | Cluster en Kubernetes (Parte A) y Cold Spare de `reports` (Parte B) | [laboratory_06/README.md](laboratory_06/README.md) |

### Cambios por laboratorio

- **Lab 4, cambio de arquitectura:** se retiró el backend serverless (Cloudflare
  Worker, D1 y Durable Object) y se reemplazó por cinco servicios C++/Drogon
  (`identity`, `catalog`, `operation`, `reports` y `realtime`) detrás de un
  gateway NGINX. La base única D1 pasó a tres
  bases PostgreSQL por dominio, cada una con su propio usuario, más MongoDB
  para reportes. La coordinación del Durable Object pasó a eventos por
  RabbitMQ, y se agregó `discovery` para encontrar el servidor en la LAN sin
  DNS ni IP fija.
- **Lab 4, segmentación de red:** Compose define dos redes de borde
  (`https_edge`, `wss_edge`) y cinco internas (`private_api`, `database`,
  `analytics`, `messaging`, `wss_messaging`). `realtime` dejó de compartir redes
  con las API REST y solo alcanza a RabbitMQ por `wss_messaging`. PostgreSQL,
  MongoDB, RabbitMQ y los servicios REST no publican puertos. La sonda
  `scripts/local/verify_network_segmentation.py` comprueba las rutas permitidas
  y bloqueadas. Guía en
  [`docs/security/network_segmentation.md`](docs/security/network_segmentation.md).
- **Lab 5:** `operation` pasó de una instancia a tres réplicas
  (`OPERATION_REPLICAS`, 3 por defecto). El gateway las reparte con el
  `upstream operation_pool` (`least_conn`, health check pasivo y sin reenvío de
  POST). Se agregó el plan de carga JMeter con firma DPoP en
  [`tests/performance`](tests/performance/README.md). Decisión
  [0007](docs/arquitectura/decisiones/0007_balanceo_operation_lab05.md).
- **Lab 6, Parte A:** `operation` y PostgreSQL se desplegaron en un clúster
  `kind` de 3 nodos, con un Deployment de 2 réplicas y un Service. Manifiestos
  en [`infrastructure/kubernetes/lab06`](infrastructure/kubernetes/lab06/README.md).
- **Lab 6, Parte B:** se agregó `reports-spare`, un repuesto frío de `reports`
  que se crea apagado y que arranca un monitor externo cuando el activo deja de
  responder. El gateway enruta reportes con un `upstream` que vuelve a resolver
  el nombre. Herramientas en [`laboratory_06/cold_spare`](laboratory_06/cold_spare/README.md)
  y decisión [0008](docs/arquitectura/decisiones/0008_cold_spare_reports_lab06.md).

# Architectural Structures

## Component-and-Connector (C&C) Structure

### C&C View

![Components and connectors view](diagrams/Components-and-connectors-view.png)

### Description of architectural elements and relations

#### Elementos principales

| Componente | Tecnología | Responsabilidad | Datos |
| :--- | :--- | :--- | :--- |
| Cliente operativo | Flutter/Dart | Operación del salón: layout, pedidos, cobros, cuentas divididas, propinas, traslados e historial | — |
| Cliente administrativo | Flutter/Dart | Catálogo, salones, empleados, métricas, actividades e historial | — |
| API Gateway | NGINX | Reverse proxy HTTPS y única entrada a las API REST. Balancea `operation` y enruta `reports` a su activo o al repuesto; no tiene lógica de negocio | — |
| `identity` | C++/Drogon | Login, sesiones persistentes y empleados; emite JWT ligados a la clave de la instalación (DPoP) | PostgreSQL `prometeo_identity` |
| `catalog` | C++/Drogon | Catálogo de productos, solo administrador; publica sus cambios como eventos | PostgreSQL `prometeo_catalog` |
| `operation` | C++/Drogon | Salones, layout, pedidos, pagos, historial y actividades; 3 réplicas | PostgreSQL `prometeo_operation` |
| `reports` | C++/Drogon | Métricas de ventas (`summary`, `sales`, `overview`) a partir de `order.closed` | MongoDB `prometeo_reports` |
| `reports-spare` | C++/Drogon | Repuesto frío de `reports`: mismo build, apagado hasta que el monitor lo arranca | MongoDB `prometeo_reports` |
| `realtime` | C++/Drogon | Tiempo real por WSS con suscripciones por salón | — |
| `discovery` | Python | Anuncia el servidor en la LAN por UDP broadcast (puerto `5354`) | — |
| RabbitMQ | RabbitMQ 4.4 | Broker AMQP 0-9-1 sobre TLS: eventos y petición/respuesta entre servicios | Colas durables |
| PostgreSQL | PostgreSQL | Una instancia con tres bases, una por dominio y con usuario propio | — |
| MongoDB | MongoDB 8 | Proyección de ventas para reportes | — |
| Monitor de fallas | Python | Herramienta del operador (Lab 6): Ping/Echo a reportes y arranque del repuesto. Corre fuera del stack | — |

#### Relaciones

- **Clientes → gateway:** HTTPS REST en `/api/v1/*` (puerto `8443` del host).
- **Clientes → `realtime`:** WSS directo (puerto `9443`), con handshake DPoP y
  suscripción por salón.
- **Clientes → `discovery`:** UDP broadcast en `5354` para obtener la IP del
  servidor sin DNS ni IP fija.
- **Gateway → servicios REST:** HTTPS con verificación de la CA y del nombre de
  cada servicio.
- **`identity`, `catalog` y `operation` → PostgreSQL:** TLS
  `verify-full`; cada uno abre solo su base.
- **`reports` → MongoDB:** `mongodb://` con usuario de aplicación, **sin TLS**,
  dentro de la red interna `analytics`.
- **Servicios ↔ RabbitMQ:** AMQP sobre TLS.
  - *Eventos:* `catalog` publica `product.upserted` y `operation` lo consume;
    `operation` publica eventos de layout y pedidos, que `realtime` reenvía y
    `reports` consume (`order.closed`); `identity` publica revocaciones de
    sesión.
  - *Petición/respuesta:* `realtime` consulta a `identity` la sesión y a
    `operation` los permisos por salón.
- **Monitor → gateway → `reports-spare`:** el monitor consulta
  `/api/v1/reports/health` y, si el activo no responde, arranca el repuesto con
  la API de Docker.

### Description of architectural styles and patterns used

- **Cliente-servidor:** dos clientes Flutter consumen el backend; toda regla de
  negocio se valida en los servicios.
- **Microservicios por dominio:** cada servicio se despliega por separado y es
  dueño exclusivo de su base; ninguno lee la base de otro.
- **API Gateway:** NGINX es la única entrada REST, enruta al servicio dueño de
  cada ruta y balancea las réplicas de `operation`.
- **API REST sobre HTTPS:** recursos versionados bajo `/api/v1`, autenticados
  con JWT y prueba DPoP por petición.
- **Publicación-suscripción por un broker:** los servicios se integran por
  eventos de RabbitMQ, no por llamadas directas. La publicación es
  *best-effort*: no hay outbox ni reintento.
- **Petición/respuesta sobre el broker:** `realtime` valida sesiones y permisos
  con colas de petición y respuesta.

## Deployment Structure

### Deployment View

![Deployment view](diagrams/DeploymentV2.png)

### Description of architectural elements and relations

- **Dispositivos cliente:** tablets o PC con los clientes Flutter. Encuentran
  el servidor por UDP y conservan el nombre lógico `prometeo` para TLS y DPoP.
- **Servidor local:** una máquina Linux con Docker Engine. `docker-compose.yml`
  (proyecto `prometeologin`) levanta todos los contenedores.
- **Redes Docker:** dos redes de borde (`https_edge`, `wss_edge`) y cinco
  internas (`private_api`, `database`, `analytics`, `messaging`,
  `wss_messaging`) con `internal: true`. Solo el gateway (`8443`), `realtime`
  (`9443`) y `discovery` (`5354/udp`) son accesibles desde fuera del host.
- **Volúmenes:** PostgreSQL, MongoDB y RabbitMQ guardan sus datos en volúmenes
  nombrados. El material TLS, JWT y las credenciales se generan en `.local/` y
  se montan de solo lectura.
- **Clúster Kubernetes (Lab 6, Parte A):** despliegue alternativo de
  `operation` y PostgreSQL en `kind`; ver la
  [guía del Lab 6](laboratory_06/README.md#21-vista-a--cluster-parte-a).

### Description of architectural patterns used

- **Contenedorización:** cada componente es un contenedor con su imagen, sin
  `root` y con secretos montados de solo lectura.
- **Segmentación de red (Lab 4):** cada servicio solo pertenece a las redes que
  necesita; los almacenes y el broker no publican puertos.
- **Load Balancer (Lab 5):** 3 réplicas de `operation` detrás de NGINX.
- **Cold Spare (Lab 6):** `reports-spare` inactivo hasta la falla del activo.
- **Cluster (Lab 6):** Deployment de Kubernetes con self-healing y escalado.

## Layered Structure

### Layered View

**Backend**

![Layered view - backend](diagrams/Layered_View_Backend.png)

**Clientes (Flutter)**

![Layered view - clients](diagrams/Layered_View_Clients.png)

### Description of architectural elements and relations

- **Tiers:** la presentación solo habla con la entrada (`discovery`, gateway y
  `realtime`);
  la entrada no tiene lógica de negocio; los servicios no se llaman entre sí y
  se integran por el broker; cada servicio accede solo a su almacén. `realtime`
  no tiene base propia: valida sesiones y permisos por RabbitMQ.
- **Servicios:** cada capacidad de `services/<servicio>/features/` separa el
  transporte (HTTP o AMQP), las reglas de dominio y la persistencia.
- **Clientes:** `features` usa `services`, y ambos usan `models`, `utils` y los
  paquetes compartidos de `apps/packages`.
- **Excepción conocida:** en el cliente administrativo, `services/admin_api.dart`
  importa dos modelos de `features/dashboard` (`room_layout_models.dart` y
  `catalog_models.dart`). Es una dependencia ascendente pendiente de corregir
  moviendo esos modelos a una capa inferior.

### Description of architectural patterns used

- **Arquitectura por tiers:** presentación, entrada, lógica, integración y
  datos, con dependencias solo hacia el tier inferior.
- **Arquitectura por capas dentro de cada componente:** transporte, negocio y
  persistencia en los servicios; presentación, servicios y modelos en los
  clientes.
- **Organización por features:** el código se agrupa por capacidad de negocio.

## Decomposition Structure

### Decomposition View

**Sistema completo**

![Decomposition view - Prometeo](diagrams/Decomposition_View_Prometeo.png)

**Backend**

![Decomposition view - backend](diagrams/Decomposition_View_Backend.png)

**Cliente operativo**

![Decomposition view - operational client](diagrams/Decomposition_View_Operational_Client.png)

**Cliente administrativo**

![Decomposition view - admin client](diagrams/Decomposition_View_Admin_Client.png)

### Description of architectural elements and relations

| Módulo | Ruta | Responsabilidad |
| :--- | :--- | :--- |
| Cliente operativo | `apps/operational_client` | Operación del salón para meseros y cajeros |
| Cliente administrativo | `apps/admin_client` | Configuración, catálogo, empleados, métricas e historial |
| `device_auth` | `apps/packages/device_auth` | Clave de la instalación, firma DPoP, transporte TLS y descubrimiento LAN |
| `hall_layout_editor` | `apps/packages/hall_layout_editor` | Canvas de mesas, paredes y grupos, reutilizado por ambos clientes |
| Gateway | `api_gateway` | Configuración NGINX de rutas y upstreams |
| `identity` | `services/identity` | Autenticación, sesiones y empleados |
| `catalog` | `services/catalog` | Catálogo administrativo y publicación de cambios |
| `operation` | `services/operation` | Salones, pedidos, pagos, proyección de catálogo, eventos y permisos |
| `reports` | `services/reports` | Proyección y consultas de ventas |
| `realtime` | `services/realtime` | Conexiones WSS, suscripciones y reenvío de eventos |
| `discovery` | `services/discovery` | Anuncio del servidor por UDP |

Los clientes no comparten código entre sí: la reutilización pasa por
`apps/packages`. El esquema de PostgreSQL vive en
`database/postgres/migrations`, con migraciones acumulativas por dominio.

# Prototype

## Instructions for deploying the software system locally

### Prerrequisitos

- Linux nativo sin `root` (los archivos privados `0600` y el usuario no root lo
  requieren). En Windows, usar el contenedor de herramientas de
  [`laboratory_05/environment`](laboratory_05/environment/README.md).
- Docker Engine y Docker Compose, Python 3 y OpenSSL.
- Flutter (SDK `^3.12.2`) para los clientes.

### Clonar el repositorio

```bash
git clone https://github.com/unal-sw-arch/swarch-2026ii.git
cd swarch-2026ii/g3-D-Prometeo
```

La evidencia se generó con
[`scripts/local/collect_security_evidence.sh`](scripts/local/collect_security_evidence.sh)
en el servidor Linux del laboratorio (`192.168.40.97`, Docker 29.10.1 y
Compose v5.8.1). Cada prueba se ejecuta **desde el espacio de red del servicio
que hace de atacante** (contenedor efímero con `--network container:<servicio>`),
con 5 intentos y un límite de 5 s por intento. Las contraseñas pasan al
contenedor por variable de entorno y no se imprimen: los logs muestran
`PGPASSWORD=****`.

| Ubicación | Contenido |
|---|---|
| [`docs/security/evidence/logs/baseline_20261130T061617Z/`](docs/security/evidence/logs/baseline_20261130T061617Z/) | Corrida **antes** (versión con el patrón parcial) |
| [`docs/security/evidence/logs/after_20261130T060148Z/`](docs/security/evidence/logs/after_20261130T060148Z/) | Corrida **después** (segmentación completa) |
| `docs/security/evidence/screenshots/` | Capturas de la consola del servidor y de la prueba desde otra máquina de la LAN |

Cada carpeta contiene `summary.md` y `summary.tsv` (resultado por prueba),
`00_entorno.log` (commit, hash del Compose, redes con su marca `internal` y
puertos publicados), `E0.log` (puertos y escucha en el host) y un `.log` por
prueba con el comando, los 5 intentos y sus tiempos.

### 7.1 Línea base (baseline)

El baseline se tomó con una versión del proyecto que **ya tenía el patrón
implementado parcialmente**. Por eso no representa el sistema original sin
controles, sino el punto de partida inmediato de este cambio.

| Dato | Baseline | Después |
|---|---|---|
| Commit (`git rev-parse --short HEAD`) | `66002d7` | `df3cf1e` |
| `sha256` de `docker-compose.yml` | `d98a0aeb…cd560` | `7f8f89ea…c09c049` |
| Fecha de la corrida (UTC) | 2026-11-30 06:16:17 | 2026-11-30 06:01:48 |

> La corrida *baseline* (06:16 UTC) se ejecutó después de la corrida *después*
> (06:01 UTC), recreando el stack sobre el commit anterior. Lo que identifica la
> versión probada en cada caso es el commit y el hash del Compose de su
> `00_entorno.log`, no la hora.

**Topología observada en el baseline** (`00_entorno.log`):

- `database`, `analytics` y `messaging` ya eran `internal=true`. PostgreSQL,
  MongoDB y RabbitMQ no publicaban puertos.
- Existía una única red `api` con `internal=false`, compartida por `gateway`,
  `identity`, `catalog`, `operation`, `reports` y `realtime`. No existían
  `https_edge`, `wss_edge`, `private_api` ni `wss_messaging`.
- Puertos publicados: `gateway` en `0.0.0.0:8443` y `realtime` en
  `127.0.0.1:9443`.

**Resultado del baseline** (comando:
`bash scripts/local/collect_security_evidence.sh baseline --lan-host 192.168.40.97`):

| Id | Prueba | Observado (5 intentos) | Máx. t |
|---|---|---|---|
| T1 | `catalog` → base `prometeo_operation` con la credencial de `catalog` | 5× `PERM_DENIED` | 0,043 s |
| T1b | `catalog` → `postgres:5432` (TCP) | 5× `REACHABLE` | 0,008 s |
| T2 | `catalog` → `mongo:27017` | 5× `DNS_FAIL` | 0,217 s |
| T3 | `reports` → `postgres:5432` | 5× `DNS_FAIL` | 0,215 s |
| **T4** | **`catalog` → `realtime:8443` (movimiento lateral)** | **5× `REACHABLE`** | 0,006 s |
| **T5** | **`catalog` → `1.1.1.1:443` (salida a Internet)** | **5× `REACHABLE`** | 0,160 s |
| P1 | `operation` → su base: `SELECT 1` | 5× `OK` | 0,049 s |
| P3 | Cliente → gateway HTTPS → `/health` de las 4 API | 20× `OK` | 0,071 s |
| E1 | Host → `127.0.0.1:5432` | 5× `BLOCKED_OTHER` | 0,003 s |
| E2 | Host → `192.168.40.97:5432` | 5× `BLOCKED_OTHER` | 0,003 s |

Lo que muestra esta línea base:

- **Exposición que existía:** un `catalog` comprometido alcanzaba `realtime`
  (T4) y salía a Internet (T5), porque la red `api` no era interna y reunía a
  todos los servicios.
- **Controles que ya existían:** `catalog` no alcanzaba MongoDB (T2), `reports`
  no resolvía PostgreSQL (T3) y PostgreSQL no estaba publicado (E1, E2).
- **Frontera `catalog` → `prometeo_operation`:** `catalog` llega al servidor
  PostgreSQL (T1b) y el motor rechaza el acceso por permisos del rol (T1). Es
  un control de credenciales, no de red (ver §4 y §7.5).

Una comparación adicional contra la rama base anterior (`ec62ad8`), con la sonda
`verify_network_segmentation.py`, está en la
[evidencia de segmentación](docs/security/evidence/network_segmentation.md).

### 7.2 Entradas de prueba, comportamiento esperado y comandos

| Id | Tipo | Origen → destino | Comportamiento esperado |
|---|---|---|---|
| T1 | Denegada | `catalog` → base `prometeo_operation` (credencial de `catalog`) | 5/5 fallan en < 5 s (`permission denied`) |
| T1b | Informativa | `catalog` → `postgres:5432` (TCP) | Alcanzable: documenta que `catalog` y `operation` comparten `database` |
| T2 | Denegada | `catalog` → `mongo:27017` | 5/5 fallan en < 5 s (nombre no resuelto) |
| T3 | Denegada | `reports` → `postgres:5432` | 5/5 fallan en < 5 s (nombre no resuelto) |
| T4 | Denegada | `catalog` → `realtime:8443` | Baseline alcanzable. Después 5/5 bloqueada |
| T5 | Denegada | `catalog` → `1.1.1.1:443` | Baseline alcanzable. Después 5/5 bloqueada |
| P1 | Legítima | `operation` → su base `prometeo_operation`: `SELECT 1` | 5/5 devuelven `1` |
| P1b | Legítima (control) | `catalog` → su base `prometeo_catalog`: `SELECT 1` | 5/5 devuelven `1` |
| P2 | Legítima (informativa) | `catalog` → RabbitMQ → `operation` | Consumidor activo y proyección `catalog_products` presente |
| P3 | Legítima | Cliente → gateway HTTPS → `/api/v1/<servicio>/health` | 20/20 HTTP 200 (4 servicios × 5) |
| E1, E2 | Exposición | Host → `127.0.0.1:5432` y `192.168.40.97:5432` | 5/5 sin conexión en < 6 s |
| E3 | Exposición externa | PC `192.168.40.28` → `192.168.40.97:5432` | La conexión TCP falla. Control: `8443` responde |

**Requisitos.** Stack levantado con `start_stack.sh` y una imagen local con
`psql` (`docker pull postgres:17-bookworm` si el script no la encuentra).

**a) Baseline y después (pruebas T1–T5, P1–P3, E0–E2).** Desde la raíz del
proyecto, con el stack de cada versión levantado:

```bash
# Versión parcial (baseline): commit 66002d7
git checkout 66002d7
bash scripts/local/start_stack.sh
bash scripts/local/collect_security_evidence.sh baseline --lan-host 192.168.40.97

# Versión con la segmentación completa (rama de la entrega)
git checkout <rama-feature>
bash scripts/local/start_stack.sh
bash scripts/local/collect_security_evidence.sh after --lan-host 192.168.40.97
```

Opciones útiles: `--attempts N` (por defecto 5), `--egress HOST:PORT` (por
defecto `1.1.1.1:443`) y `--api-host NOMBRE` (por defecto `localhost`).

**b) Comparación antes/después.**

```bash
bash scripts/local/collect_security_evidence.sh compare \
  docs/security/evidence/logs/baseline_20261130T061617Z \
  docs/security/evidence/logs/after_20261130T060148Z
```

**c) Qué ejecuta el script en cada prueba.**

- *Bases de datos (T1, P1, P1b):*
  `psql "host=postgres port=5432 dbname=<base> user=<usuario del servicio> sslmode=verify-full sslrootcert=/ca.crt connect_timeout=5" -tA -c "SELECT 1"`,
  dentro de un contenedor que comparte la red del servicio origen.
- *TCP (T1b, T2–T5):* resolución con `getent hosts` y conexión con
  `timeout 5 bash -c 'exec 3<>/dev/tcp/<host>/<puerto>'`. Clasifica el resultado
  como `REACHABLE`, `DNS_FAIL`, `TIMEOUT` o `BLOCKED_OTHER`.
- *Gateway (P3):*
  `curl --cacert .local/ca/ca.crt https://localhost:8443/api/v1/<servicio>/health`
  para `identity`, `catalog`, `operation` y `reports`.
- *Eventos (P2):* `rabbitmqctl list_connections`, `list_queues` y
  `list_consumers` en el vhost `prometeo-operation-lab`, y
  `SELECT count(*) FROM catalog_products` como `operation`.

**d) Exposición externa desde otra máquina de la LAN** (E3). El servidor tiene la
IP `192.168.40.97` y la máquina cliente `192.168.40.28`, ambas en la
`192.168.40.0/24`:

```powershell
# Desde la máquina cliente (Windows / PowerShell)
ipconfig
ping 192.168.40.97
Test-NetConnection -ComputerName 192.168.40.97 -Port 5432   # debe fallar
Test-NetConnection -ComputerName 192.168.40.97 -Port 8443   # control: debe responder
```

```bash
# Equivalente desde Linux
nc -vz -w 5 192.168.40.97 5432   # debe fallar
```

En el servidor, la IP se confirma con `ip a`.

### Usuarios de prueba

**Resultado de la corrida *después*** (comando:
`bash scripts/local/collect_security_evidence.sh after --lan-host 192.168.40.97`).
Las 11 pruebas con resultado esperado coincidieron (`Pruebas con resultado
distinto al esperado: 0`):

| Id | Prueba | Observado (5 intentos) | Máx. t |
|---|---|---|---|
| T1 | `catalog` → base `prometeo_operation` | 5× `PERM_DENIED` | 0,044 s |
| T1b | `catalog` → `postgres:5432` | 5× `REACHABLE` | 0,006 s |
| T2 | `catalog` → `mongo:27017` | 5× `DNS_FAIL` | 0,002 s |
| T3 | `reports` → `postgres:5432` | 5× `DNS_FAIL` | 0,003 s |
| T4 | `catalog` → `realtime:8443` | 5× `DNS_FAIL` | 0,002 s |
| T5 | `catalog` → `1.1.1.1:443` | 5× `BLOCKED_OTHER` | 0,002 s |
| P1 | `operation` → su base: `SELECT 1` | 5× `OK` | 0,045 s |
| P1b | `catalog` → su base: `SELECT 1` | 5× `OK` | 0,046 s |
| P3 | Cliente → gateway HTTPS → `/health` de las 4 API | 20× `OK` | 0,067 s |
| E1 | Host → `127.0.0.1:5432` | 5× `BLOCKED_OTHER` | 0,004 s |
| E2 | Host → `192.168.40.97:5432` | 5× `BLOCKED_OTHER` | 0,003 s |

La topología de `after_20261130T060148Z/00_entorno.log` confirma que todas las
redes de servicio son `internal=true` (`private_api`, `database`, `analytics`,
`messaging`, `wss_messaging`). Solo `https_edge` (gateway) y `wss_edge`
(realtime) son redes de borde. `catalog` ya no pertenece a una red con salida.

**Comparación antes/después** (salida de `collect_security_evidence.sh compare`):

| Id | Prueba | Antes (baseline) | Después (segmentación) | Cambió |
|---|---|---|---|---|
| T1 | `catalog` → base `prometeo_operation` | 5× `PERM_DENIED` | 5× `PERM_DENIED` | no |
| T1b | `catalog` → `postgres:5432` | 5× `REACHABLE` | 5× `REACHABLE` | no |
| T2 | `catalog` → `mongo:27017` | 5× `DNS_FAIL` | 5× `DNS_FAIL` | no |
| T3 | `reports` → `postgres:5432` | 5× `DNS_FAIL` | 5× `DNS_FAIL` | no |
| **T4** | **`catalog` → `realtime:8443`** | **5× `REACHABLE`** | **5× `DNS_FAIL`** | **sí** |
| **T5** | **`catalog` → `1.1.1.1:443`** | **5× `REACHABLE`** | **5× `BLOCKED_OTHER`** | **sí** |
| P1 | `operation` → su base: `SELECT 1` | 5× `OK` | 5× `OK` | no |
| P1b | `catalog` → su base: `SELECT 1` | 5× `OK` | 5× `OK` | no |
| P3 | Cliente → gateway → 4 API | 20× `OK` | 20× `OK` | no |
| E1 | Host → `127.0.0.1:5432` | 5× `BLOCKED_OTHER` | 5× `BLOCKED_OTHER` | no |
| E2 | Host → `192.168.40.97:5432` | 5× `BLOCKED_OTHER` | 5× `BLOCKED_OTHER` | no |

Los dos cambios son los movimientos de un servicio comprometido que el baseline
permitía: llegar a `realtime` (T4) y salir a Internet (T5). El resto no cambió:
los controles de T1–T3 y E1–E2 ya existían en el baseline y siguen funcionando,
y las rutas legítimas (P1, P1b, P3) **no se degradaron**.

**Cumplimiento de la medida de respuesta (§4):**

| Criterio | Resultado | Evidencia |
|---|---|---|
| Denegada: `catalog` → base de `operation`, 5/5 fallan en < 5 s | **Cumple**, con un matiz: 5/5 rechazadas con `permission denied for database "prometeo_operation"` en máx. 0,044 s. El rechazo lo hace PostgreSQL por el rol, **no la red**, porque `catalog` y `operation` comparten `database` | `T1.log`, `T1b.log` |
| Denegada por red (nombre no resuelto) | **Cumple** para `reports` → PostgreSQL (T3: 5/5, máx. 0,003 s) y `catalog` → MongoDB (T2: 5/5, máx. 0,002 s) | `T2.log`, `T3.log` |
| Legítima: `operation` ejecuta `SELECT 1` en su base, 5/5 | **Cumple**: 5/5 devuelven `1`, máx. 0,045 s | `P1.log` |
| Legítima: `operation` sigue recibiendo el catálogo por eventos | **Cumple como estado observado** (ver abajo) | `P2.log` |
| Legítima: el cliente sigue usando la API por el gateway | **Cumple**: 20/20 HTTP 200 | `P3.log` |
| Exposición externa: `5432` no accesible desde fuera de Docker | **Cumple**: E1 y E2 5/5 sin conexión, `E0.log` sin puertos publicados ni escucha en `5432`, y la prueba desde otra máquina falla | `E0.log`, `E1.log`, `E2.log`, capturas |

**Eventos RabbitMQ (P2).** En `after_20261130T060148Z/P2.log`, `operation`
(`prometeo_operation_service`) y `catalog` (`prometeo_catalog_publisher`) tienen
conexión `running` en el vhost `prometeo-operation-lab`. La cola
`prometeo.operation.catalog.q` tiene 1 consumidor y 0 mensajes pendientes, y la
tabla `catalog_products` de `operation` tiene 1 fila. El baseline muestra lo
mismo. Esta corrida muestra que el camino de eventos está conectado y sin
acumulación; no publica un cambio de catálogo nuevo. La entrega de un evento
real quedó comprobada en la
[integración de pedidos](docs/security/evidence/network_segmentation.md), que
verificó la proyección de catálogo en `operation` tras un evento de RabbitMQ.

**Exposición externa desde otra máquina de la LAN (E3).** Capturas en
`docs/security/evidence/screenshots/`:

| Captura | Qué muestra |
|---|---|
| ![IP del servidor](docs/security/evidence/screenshots/ip_local.png) | `ip a` en el servidor: `wlo1` con `192.168.40.97/24` |
| ![IP de la máquina cliente](docs/security/evidence/screenshots/ip_externo.png) | `ipconfig` en la máquina cliente: `192.168.40.28`, máscara `255.255.255.0` (misma LAN) |
| ![Ping al servidor](docs/security/evidence/screenshots/ping_externo.png) | `ping 192.168.40.97`: 4 enviados, 4 recibidos, 0 % perdidos. El servidor es alcanzable |
| ![Puerto 5432](docs/security/evidence/screenshots/test_servicio.png) | `Test-NetConnection … -Port 5432`: `TcpTestSucceeded : False` con `PingSucceeded : True` |
| ![Puerto 8443](docs/security/evidence/screenshots/test_gateway.png) | `Test-NetConnection … -Port 8443`: `TcpTestSucceeded : True`. Control: el gateway sí es accesible |

Con el servidor alcanzable por ping y el gateway abierto, la falla de `5432`
corresponde a un puerto no publicado y no a una caída de red.

**Capturas de la ejecución del script.**

| Captura | Qué muestra |
|---|---|
| ![Baseline](docs/security/evidence/screenshots/logs_base.png) | Salida de `collect_security_evidence.sh baseline --lan-host 192.168.40.97`: T4 y T5 alcanzables, 0 pruebas distintas de lo esperado |
| ![Después](docs/security/evidence/screenshots/logs_after.png) | Salida de `collect_security_evidence.sh after --lan-host 192.168.40.97`: T4 y T5 bloqueadas, 0 pruebas distintas de lo esperado |
| ![Comparativa](docs/security/evidence/screenshots/comparativa.png) | Salida de `collect_security_evidence.sh compare …`: T4 y T5 son las dos filas con `Cambió = sí` |

| Usuario | Contraseña | Cliente |
| :--- | :--- | :--- |
| `admin` | `admin` | Administrativo |
| `daguilastro` | `1234567890@Bc` | Operativo |

### Verificación

```bash
# En apps/operational_client y apps/admin_client
flutter pub get && flutter analyze && flutter test

Las pruebas de los servicios C++ viven en `services/<nombre>/tests`; las de
scripts/infra en `scripts/` y `database/postgres/tests`.

### 7.5 Limitaciones y discusión

- **La frontera `catalog` → `prometeo_operation` no es aislamiento de red.**
  `catalog` y `operation` comparten `database`: T1b muestra que `catalog` alcanza
  el listener de PostgreSQL y T1 muestra que el acceso se rechaza por permisos
  del rol. Un `catalog` comprometido que obtuviera la credencial de otro dominio
  o escalara privilegios en PostgreSQL ya no encontraría una barrera de red.
  Para convertirla en aislamiento de red hay dos caminos: (1) un clúster
  PostgreSQL por dominio en su propia red interna, o (2) políticas de red más
  finas. Ambos requieren aprobación por el costo en recursos.
- **El baseline es una versión parcial.** T1, T2, T3, E1 y E2 ya se cumplían
  antes del cambio, así que esta comparación solo demuestra mejora en T4 y T5.
  La corrida *baseline* se ejecutó después de la corrida *después*, sobre el
  commit `66002d7`.
- **Las sondas simulan al atacante.** Cada prueba usa el espacio de red de
  `catalog`, `reports` u `operation`, pero no hay un proceso realmente
  comprometido. Valida la topología, no vulnerabilidades dentro del servicio.
- **E1 y E2 se ejecutan en el propio servidor.** Prueban que `5432` no está
  publicado ni escucha en el host. La prueba desde otra máquina (E3) se hizo en
  un solo intento con `Test-NetConnection`, que no distingue conexión rechazada
  de paquete descartado ni mide el tiempo. No se probó un firewall del host.
- **P2 es informativa.** Muestra consumidores y cola sin pendientes, no un evento
  nuevo en esa corrida.
- **Alcance de la evidencia.** Una sola corrida por versión, 5 intentos por
  prueba, sobre un laboratorio con Docker en Linux. Discovery (UDP `5354`) y
  el tráfico WSS no forman parte de estas pruebas. El resultado no equivale a
  protección frente a todo ataque.
- `reports → MongoDB` usa `mongodb://` sin TLS dentro de la red interna; es una
  diferencia conocida frente al diagrama.
- La publicación de eventos es *best-effort*: sin outbox ni reintento.
- UI web, keystore físico y aceptación en Android/iOS físico siguen sin
  verificar.

---

# 8. Recomendaciones para otros equipos
## 8. Recomendaciones para otros equipos

Dirigidas al **equipo C — Kanasta**, una tienda en línea cliente-servidor por
niveles: web (Nginx), lógica heterogénea (`catalog-service` en Python/FastAPI,
`orders-service` en Node.js/GraphQL, `image-provider` en Node.js) y datos
(PostgreSQL y MongoDB). Su `docker-compose.yml` no declara redes, publica los
puertos `8001`/`8002`/`8003` al host y lleva credenciales en texto plano.
Aplicando la táctica de seguridad de Prometeo ("limitar el acceso"):

1. **Segmentar la red por zona.** Hoy todo vive en la red `default`, así que
   cualquier servicio puede abrir `catalog-db`. Definir redes explícitas por
   dominio y marcar las de datos como `internal: true` deja a `orders-service`
   sin ruta a `catalog-db`, forzando el acceso al catálogo por el REST de
   `catalog-service` (su conector C4).

2. **Credenciales por servicio, con mínimo privilegio y fuera del repo.** Sacar
   `kanasta:kanasta` del Compose versionado, dar a cada servicio un usuario con
   permisos solo sobre su base y **activar autenticación en MongoDB**. Así un
   servicio comprometido no alcanza el dominio de otro.

3. *(Extra)* **Entrar por un solo punto.** Reutilizar su Nginx como reverse
   proxy (como el `api_gateway` de Prometeo), quitar `ports:` a servicios y
   bases, y verificar en CI que solo el gateway publica puertos.
---

## Documentación y contribución

- [Índice documental](docs/README.md)
- [Requisitos y pendientes](docs/requisitos/README.md)
- [Arquitectura objetivo](docs/arquitectura/README.md)
- [Decisiones arquitectónicas](docs/arquitectura/decisiones/README.md)
- [Segmentación de red](docs/security/network_segmentation.md)
- [Reglas de contribución](CONTRIBUTING.md)
- [Verificación](docs/development/testing.md)
- [Preparación, certificados y comandos Flutter](scripts/local/README.md)
