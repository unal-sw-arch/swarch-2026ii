# 1. Team 3-D-Prometeo

![Components and conectors view](diagrams/Prometeo_banner.png)

## Members

- Daniel Aguilar Castro
- Omar Chaparro Flechas
- Baruj Vladimir Ramirez Escalante
- David Alejandro Herrera Novoa
- Cristian Camilo Castillo Meneses

## Project
Prometeo es un sistema de operación y administración de restaurante que funciona
en la red local del establecimiento. Un servidor levanta el backend con Docker
Compose y los clientes Flutter (operativo para meseros y cajeros,
administrativo para configuración y métricas) lo descubren por la LAN. El
backend son **servicios locales independientes en C++/Drogon**, uno por dominio,
detrás de un **gateway NGINX** que hace de reverse proxy HTTPS sin reglas de
negocio. Cada servicio es dueño exclusivo de sus datos y la comunicación entre
servicios es **asíncrona por RabbitMQ**, no por llamadas directas.


- **Patrón arquitectónico seleccionado:** microservicios locales por dominio
  detrás de un *API gateway* (reverse proxy), con comunicación interservicio
  **orientada a eventos** sobre un broker de mensajería. El escenario de calidad
  de este entregable se concentra en la **táctica de seguridad "limitar el
  acceso"** mediante **segmentación de red** (redes Docker internas por zona) y
  propiedad exclusiva de datos por servicio.



> **Nota de evolución:** el backend anterior basado en **Cloudflare Workers, D1
> y Durable Objects fue retirado por completo**. No forma parte del backend en
> ejecución y no debe usarse como referencia. Cualquier resto en disco
> (`apps/cloud_api`, `database/d1`, `.wrangler`) es inactivo.

---

# 2. Architectural View

## Component-and-Connector (C&C) Structure

![Vista de componentes y conectores](diagrams/Components-and-connectors-view.png)

> El diagrama representa la arquitectura objetivo. El sincronizador y
> las copias a Cloudflare que aparecen en el margen del diagrama **no están
> implementados** y no forman parte del sistema en ejecución.

### Description of architectural elements and relations

#### 2.2 Elementos principales

| Componente | Tecnología | Responsabilidad | Persistencia |
|---|---|---|---|
| Cliente operativo | Flutter/Dart | Operación del salón: layout, pedidos, cobros, cuentas divididas, propinas, traslados, historial | — |
| Cliente administrativo | Flutter/Dart | Catálogo, configuración, métricas e historial; reutiliza la vista en vivo del operativo | — |
| `api_gateway` | NGINX | Reverse proxy HTTPS. Enruta a cada servicio dueño del comportamiento; sin lógica de negocio | — |
| `identity` | C++/Drogon | Identidad y acceso; emite JWT con prueba de posesión DPoP | PostgreSQL `prometeo_identity` |
| `catalog` | C++/Drogon | Catálogo de productos (solo admin); publica cambios como eventos | PostgreSQL `prometeo_catalog` |
| `operation` | C++/Drogon | Salones, layout, pedidos, pagos, historial; consume el catálogo por eventos | PostgreSQL `prometeo_operation` |
| `reports` | C++/Drogon | Proyecciones de reportes de ventas (`summary`, `sales`, `overview`) | MongoDB `prometeo_reports` |
| `realtime` | C++/Drogon | Tiempo real WSS: handshake autenticado y suscripciones por salón | — (valida sesión/permisos por RabbitMQ) |
| `discovery` | C++/Drogon | Descubrimiento LAN por UDP broadcast (puerto 5354) | — |
| PostgreSQL | postgres | Fuente de verdad transaccional, una base por dominio | — |
| MongoDB | mongo 8 | Proyecciones de lectura para reportes | — |
| RabbitMQ | rabbitmq 4 | Bus de eventos AMQP 0-9-1 sobre TLS entre servicios | — |

`discovery` no aparece en el diagrama C&C: es un servicio auxiliar de
despliegue para que los clientes encuentren el servidor en la LAN.

#### 2.3 Relaciones

- **Clientes ↔ gateway:** HTTPS/TLS (REST) hacia `api_gateway:443` (publicado
  en `8443` del host). Es la única entrada a las API REST.
- **Clientes ↔ realtime:** WSS directo (por defecto `wss://…:9443`), con
  handshake DPoP y suscripciones por salón.
- **Clientes → discovery:** UDP broadcast en `5354` para encontrar el servidor
  sin DNS ni IP fija; la respuesta indica la IP y los puertos HTTPS y WSS.
- **Gateway → servicios:** HTTPS/TLS interno a `identity`, `catalog`,
  `operation` y `reports`, con verificación de CA y nombre del servicio.
- **identity, catalog y operation ↔ PostgreSQL:** cada uno abre solo su base,
  con su propio usuario y `sslmode=verify-full` contra la CA de desarrollo.
  Ninguno accede a la base de otro dominio.
- **reports → MongoDB:** conexión interna `mongodb://` con usuario de
  aplicación, sin TLS hoy (red Docker interna `analytics`).
- **Servicios ↔ RabbitMQ (AMQP 0-9-1 sobre TLS):**
  - *Eventos:* `catalog` publica `product.upserted` y `operation` lo consume
    para mantener su proyección local del catálogo. `operation` publica
    eventos de layout y de pedidos; `realtime` los reenvía a los clientes
    suscritos y `reports` consume `order.closed`. `identity` publica
    revocaciones de sesión que consume `realtime`.
  - *Petición/respuesta:* `realtime` consulta a `identity` el estado de la
    sesión y a `operation` los permisos por salón.

#### 2.4 Zonas de red (segmentación Docker)

El [Docker Compose](docker-compose.yml) define dos redes de borde y cinco
redes privadas con `internal: true`.

| Red | `internal` | Miembros | Propósito |
|---|---|---|---|
| `https_edge` | no | gateway | Entrada HTTPS de la API |
| `wss_edge` | no | realtime | Entrada WSS directa |
| `private_api` | sí | gateway, identity, catalog, operation, reports | HTTPS interno hacia las cuatro API |
| `database` | sí | postgres, identity, catalog, operation | Acceso a PostgreSQL |
| `analytics` | sí | mongo, reports | Proyecciones de reportes |
| `messaging` | sí | rabbitmq, identity, catalog, operation, reports | Mensajería de las API |
| `wss_messaging` | sí | rabbitmq, realtime | Mensajería de Realtime |

Realtime comparte `wss_messaging` únicamente con RabbitMQ. Las API usan
`messaging` para conectarse al mismo broker. Los siete servicios internos
carecen de puertos publicados. Identidad, Catálogo y Operación comparten
el servidor PostgreSQL en `database`. Cada rol tiene permisos para su base.

[Vista de despliegue](docs/security/network_segmentation.md) y
[evidencia del laboratorio](docs/security/evidence/network_segmentation.md).

#### 2.5 Cambios introducidos frente a la arquitectura anterior

- **Backend serverless → servicios locales.** Se retiró el Worker Cloudflare,
  D1 y el Durable Object. En su lugar hay seis servicios C++/Drogon por dominio.
- **Base única → una base por dominio.** D1 (SQLite único) se reemplazó por tres
  bases PostgreSQL separadas (`prometeo_identity`, `prometeo_catalog`,
  `prometeo_operation`) y MongoDB para proyecciones.
- **Coordinación en Durable Object → eventos por RabbitMQ.** La comunicación
  interservicio pasó a ser asíncrona por el broker; no hay llamadas directas.
- **URL estable en el edge → descubrimiento LAN.** Se añadió `discovery` (UDP
  `5354`); los clientes encuentran el servidor en la red local sin DNS ni IP
  fija.
- **Gateway NGINX** como único punto de entrada HTTPS en lugar del router del
  Worker.

#### 2.6 Controles de seguridad complementarios

**Network Segmentation** realiza la táctica de limitar el acceso en este
entregable. El despliegue también usa estos controles:

- **Canales cifrados.** HTTPS protege el tramo cliente–Gateway y el tramo
  Gateway–API. Realtime usa WSS, PostgreSQL usa TLS con `sslmode=verify-full`
  y RabbitMQ usa AMQP sobre TLS. Reports accede a MongoDB mediante
  `mongodb://` dentro de `analytics`. Discovery usa UDP broadcast.
- **Reverse proxy.** NGINX es la entrada HTTPS de las cuatro API REST y
  verifica los certificados de sus servicios internos. Realtime expone
  su propia entrada WSS.
- **JWT con DPoP.** Los tokens duran 12 horas y están ligados a la clave de
  instalación. La prueba de posesión es necesaria para usarlos.
- **Gestión de secretos y permisos.** El material privado de desarrollo se
  genera en `.local/` con permisos restringidos. Los archivos de claves
  que requieren los servicios se montan en solo lectura. PostgreSQL usa
  credenciales por dominio y RabbitMQ aplica permisos por cuenta.

---

# 3. Pattern description and tactic

### 3.1 Rol del patrón

El sistema usa **microservicios por dominio detrás de un gateway**, con
**mensajería orientada a eventos** para la integración interservicio. Para el
atributo de calidad de este entregable (seguridad) el elemento central es la
**segmentación de red con propiedad exclusiva de datos**: cada servicio es dueño
de su base y solo las redes Docker estrictamente necesarias conectan un servicio
con su almacén. Es la realización de la táctica de seguridad **"limitar el
acceso"** (restringir rutas de comunicación y aislar recursos).

### 3.2 Beneficio esperado

- **Contención de un servicio comprometido.** Si un atacante toma el control de
  `catalog`, la segmentación limita a qué otros recursos puede siquiera intentar
  conectarse. No comparte la red `analytics`, por lo que no alcanza MongoDB.
- **Sin exposición externa de los almacenes.** Las redes de datos y mensajería
  son internas; PostgreSQL, MongoDB y RabbitMQ no publican puertos al host ni a
  la LAN.
- **Evolución independiente.** Cada dominio se despliega, prueba y versiona por
  separado; el gateway mantiene estable el punto de entrada.

### 3.3 Trade-offs arquitectónicos

- **Complejidad operativa.** Varios procesos, redes, certificados TLS y
  provisión de colas en vez de un único backend. Más piezas que orquestar.
- **Consistencia eventual.** La integración por eventos es *best-effort*: hoy no
  hay outbox ni reintento; si RabbitMQ falla tras confirmar en PostgreSQL, ese
  evento no se reintenta. La reparación es una recarga por HTTPS.
- **Aislamiento parcial hoy.** La red `database` es compartida por `identity`,
  `catalog` y `operation` (un solo clúster PostgreSQL con tres bases). El
  aislamiento **entre dominios** se apoya además en credenciales/usuario por base
  (`PROMETEO_*_DB_USER`), no solo en la red. Separar físicamente un clúster por
  dominio endurecería la frontera a costa de más recursos (ver §7, limitaciones).
- **Latencia extra** por el salto del gateway y por la indirección del broker,
  aceptable en una LAN.

---

# 4. Quality scenario:

| Elemento | Descripción |
|---|---|
| **Fuente (Source)** | Un atacante que tomó control del servicio `catalog` (servicio interno comprometido). |
| **Estímulo (Stimulus)** | Intenta abrir una conexión directa a la base de otro dominio (p. ej. `catalog` → `prometeo_operation`), o un cliente intenta conectarse directamente a PostgreSQL. |
| **Artefacto (Artifact)** | La base PostgreSQL de un dominio / la red `database`. |
| **Entorno (Environment)** | Operación normal en la LAN. |
| **Respuesta (Response)** | La red Docker deniega la conexión porque el origen no comparte esa red. |
| **Medida de respuesta (Response measure)** | **Prueba denegada:** en 5 de 5 intentos desde un origen que no comparte la red, la conexión falla en menos de 5 s (p. ej. "nombre no resuelto"). **Prueba legítima:** en 5 de 5 intentos `operation` ejecuta `SELECT 1` en su propia base y responde bien, y sigue recibiendo el catálogo por eventos de RabbitMQ. **Exposición externa:** el puerto `5432` no es accesible desde fuera de Docker (otra máquina de la LAN). |

### Justificación del patrón elegido

La segmentación por redes Docker internas realiza la medida de respuesta de
forma **observable y verificable**:

- Un **cliente de la LAN** no está en ninguna red Docker interna, así que no
  puede resolver ni alcanzar `postgres`; además ningún puerto `5432` está
  publicado al host. Esto satisface "exposición externa" de forma garantizada
  por la topología.
- `reports` (en `analytics`, no en `database`) no puede abrir PostgreSQL, y
  ningún servicio fuera de `analytics` puede abrir MongoDB. El aislamiento es
  estructural, no depende de una regla de aplicación.
- La ruta legítima (`operation` → su propia base por `sslmode=verify-full`, y
  catálogo por eventos) sigue funcionando sin cambios.

Alcance honesto de la frontera actual: `catalog` y `operation` **comparten** la
red `database` (un clúster PostgreSQL con tres bases), por lo que a nivel de red
`catalog` sí puede resolver el host `postgres`. La frontera `catalog →
prometeo_operation` se refuerza hoy con **credenciales por base** (el usuario de
`catalog` no tiene permisos sobre `prometeo_operation`). La verificación por
red "pura" aplica de lleno a `reports`→Postgres, a cualquier servicio→MongoDB y
a cliente externo→Postgres. En §7 se indica cómo endurecer `catalog→operation`
a aislamiento de red completo.

---

# 5. Implementation steps (local)

### 5.1 Prerrequisitos

- **Linux nativo sin root** (los binds `0600` y el `USER` no root lo requieren).
- **Docker Engine** y **Docker Compose**.
- **Python 3** y **OpenSSL** (para generar TLS/JWT/credenciales).
- **Flutter / Dart** (SDK `^3.12.2`) para ejecutar los clientes.

### 5.2 Clonar el repositorio

```bash
git clone https://github.com/unal-sw-arch/swarch-2026ii.git
cd swarch-2026ii/g3-D-Prometeo
```

Todos los comandos siguientes se ejecutan desde `g3-D-Prometeo/`.

### 5.3 Preparar secretos y arrancar el stack

`start_stack.sh --prepare` ejecuta `prepare_dev.py` para generar certificados,
claves JWT y credenciales en `.local/`. Luego espera a PostgreSQL y RabbitMQ,
aplica las migraciones pendientes, provisiona AMQP y arranca el despliegue
completo con el perfil `realtime`.

Para un laboratorio en el mismo equipo:

```bash
bash scripts/local/start_stack.sh --prepare --host localhost
```

Para clientes en la LAN, sustituye `DIRECCION_LAN` por la IP o el nombre de
red del servidor. El primer `--host` establece el origen de HTTPS y WSS.

```bash
bash scripts/local/start_stack.sh --prepare --host prometeo --host DIRECCION_LAN
```

Agrega `--enable-development-fixtures` al preparar un laboratorio nuevo si
necesitas los usuarios de prueba de la sección 5.6. Tras cambiar a la rama
con la implementación, vuelve a arrancar con los secretos y volúmenes
existentes. Compose crea `private_api` y vuelve a conectar los contenedores
a la nueva topología.

```bash
bash scripts/local/start_stack.sh
docker compose --env-file .local/dev.env --profile realtime ps
```

`--no-build` permite reutilizar imágenes ya construidas. La
[guía de segmentación](docs/security/network_segmentation.md) reúne el
procedimiento de verificación en un laboratorio.

### 5.4 Puertos publicados

| Puerto del host | Servicio de Compose | Implementación |
|---|---|---|
| `8443/tcp` | `gateway` (NGINX) | HTTPS de la API, publicado hacia el puerto `443` del contenedor |
| `9443/tcp` | `realtime` | WSS directo con el perfil `realtime`, publicado hacia el puerto `8443` del contenedor |
| `5354/udp` | `discovery` | Difusión UDP mediante `network_mode: host` |

Gateway publica en las interfaces del host con la configuración predeterminada.
El bind de Realtime se configura en `REALTIME_HTTPS_BIND`: la preparación
usa `127.0.0.1` si el primer `--host` es loopback y `0.0.0.0` para una
dirección o nombre de LAN. Discovery escucha directamente en la red del
host. Los cuatro servicios REST, PostgreSQL, MongoDB y RabbitMQ carecen de
mapeos de puertos.

Para verificar desde un solo equipo, restringe el acceso desde la LAN mediante
el firewall del laboratorio. El tráfico requerido para el despliegue en la LAN
usa HTTPS y WSS desde los clientes y difusión UDP para el descubrimiento.

### 5.5 Lanzar un cliente Flutter

```bash
scripts/local/run_flutter.sh admin        # o: operational
```

El lanzador toma la dirección y el certificado de `.local/`, comprueba que el
servidor responde y ejecuta `flutter run -d linux`. Usa `--device` para otro
dispositivo (`-d chrome`) y `--dry-run` para ver la orden sin ejecutarla. En web
hay que declarar los orígenes permitidos con `--cors-origin`; no hay CORS
abierto por defecto y no se debe desactivar la validación de certificados.

### 5.6 Usuarios de prueba

Credenciales de desarrollo, creadas solo con opt-in
(`--enable-development-fixtures`) al inicializar el volumen nuevo. **Inseguras,
nunca de producción.**

| Usuario | Contraseña | Cliente |
|---|---|---|
| `admin` | `admin` | Administrativo |
| `daguilastro` | `1234567890@Bc` | Operativo |

El token JWT dura 12 horas y exige prueba DPoP con la clave de esa instalación;
copiar solo el token no permite reutilizarlo en otro dispositivo.

### 5.7 Decisiones reproducibles por otro equipo

- El aislamiento de datos se consigue marcando las redes de datos/mensajería
  como `internal: true` y **no publicando** sus puertos al host.
- Cada servicio recibe su base por `*_DATABASE_URL` con un **usuario distinto
  por dominio**; no se comparte una superusuario entre servicios.
- El material TLS/JWT no se versiona: se genera en `.local/` con
  `prepare_dev.py` y se monta de solo lectura.
- La provisión de exchanges/colas de RabbitMQ es **idempotente**
  (`scripts/local/provision_*`), así que re-arrancar no duplica topología.

---

# 6. Relevant code/configuration:

Los extractos corresponden al [Docker Compose de Prometeo](docker-compose.yml).

### 6.1 Declaración de segmentos

```yaml
networks:
  # Cada entrada publicada tiene su propia red de borde.
  https_edge:
  wss_edge:
  private_api:
    internal: true
  database:
    internal: true
  messaging:
    internal: true
  # RabbitMQ es el único punto común entre WSS y la mensajería de las API.
  wss_messaging:
    internal: true
  analytics:
    internal: true
```

### 6.2 Pertenencia de red por servicio

```yaml
services:
  gateway:
    networks:
      - https_edge
      - private_api

  realtime:
    networks:
      - wss_edge
      - wss_messaging

  rabbitmq:
    networks:
      - messaging
      - wss_messaging

  reports:
    networks:
      - private_api
      - analytics
      - messaging

  operation:
    networks:
      - private_api
      - database
      - messaging
```

### 6.3 Conexión por dominio con TLS verificado

```yaml
services:
  operation:
    environment:
      OPERATION_DATABASE_URL: >-
        host=postgres port=5432 dbname=prometeo_operation
        user=${PROMETEO_OPERATION_DB_USER:?Falta usuario operación}
        password=${PROMETEO_OPERATION_DB_PASSWORD:?Falta secreto operación}
        sslmode=verify-full sslrootcert=/run/tls/ca.crt connect_timeout=5
```

`operation` autentica la conexión con su usuario y verifica la identidad de
PostgreSQL mediante la CA. `catalog` también alcanza el listener `postgres:5432`
por la red compartida `database`. Una denegación de acceso de ese usuario a
`prometeo_operation` corresponde a la política de PostgreSQL.
La sonda comprueba la frontera de red desde Reports hacia PostgreSQL.
[Ver evidencia](docs/security/evidence/network_segmentation.md).

### 6.4 Entradas HTTPS, WSS y descubrimiento

```yaml
services:
  gateway:
    ports:
      - "${PUBLIC_HTTPS_PORT:-8443}:443"

  realtime:
    profiles:
      - realtime
    ports:
      - "${REALTIME_HTTPS_BIND:-127.0.0.1}:${REALTIME_HTTPS_PORT:-9443}:8443"

  discovery:
    network_mode: host
```

---

# 7. Verificación y resultados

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

### 7.3 Comportamiento observado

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

### 7.4 Verificaciones del código presente

En `apps/operational_client/` y `apps/admin_client/`:

```bash
flutter pub get
flutter analyze
flutter test
```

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
- [Datos y copias](docs/arquitectura/datos.md)
- [Decisiones arquitectónicas](docs/arquitectura/decisiones/README.md)
- [Reglas de contribución](CONTRIBUTING.md)
- [Organización por funcionalidades](docs/development/adding-a-feature.md)
- [Verificación](docs/development/testing.md)
- [Preparación, certificados y comandos Flutter](scripts/local/README.md)
