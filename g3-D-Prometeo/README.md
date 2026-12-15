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
Compose y los clientes Flutter lo encuentran por la LAN. El backend son seis
servicios C++/Drogon, uno por dominio, detrás de un gateway NGINX. Cada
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
  Worker, D1 y Durable Object) y se reemplazó por seis servicios C++/Drogon,
  uno por dominio, detrás de un gateway NGINX. La base única D1 pasó a tres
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

> El sincronizador de respaldo y las copias en Cloudflare que aparecen en la
> parte inferior del diagrama **no están implementados**: no hay servicio,
> código ni conexión que los realice.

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
| `discovery` | C++/Drogon | Anuncia el servidor en la LAN por UDP broadcast (puerto `5354`); no aparece en el diagrama | — |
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

![Deployment view](diagrams/DeploymentV1.png)

> **TODO:** diagrama en actualización para reflejar la arquitectura actual.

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

> **TODO:** diagrama en actualización para reflejar la arquitectura actual.

### Description of architectural elements and relations

- **Tiers:** la presentación solo habla con la entrada (gateway y `realtime`);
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

> **TODO:** diagrama en actualización para reflejar la arquitectura actual.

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

Todos los comandos siguientes se ejecutan desde `g3-D-Prometeo/`.

### Preparar y arrancar el stack

`start_stack.sh --prepare` genera certificados, claves JWT y credenciales en
`.local/`, aplica las migraciones, provisiona RabbitMQ y arranca todos los
servicios.

```bash
# Primera vez, mismo equipo
bash scripts/local/start_stack.sh --prepare --host localhost --enable-development-fixtures

# Primera vez, clientes en la LAN (DIRECCION_LAN = IP o nombre del servidor)
bash scripts/local/start_stack.sh --prepare --host prometeo --host DIRECCION_LAN \
    --enable-development-fixtures

# Siguientes veces (--no-build reutiliza las imágenes)
bash scripts/local/start_stack.sh
```

| Puerto del host | Servicio |
| :--- | :--- |
| `8443/tcp` | Gateway HTTPS |
| `9443/tcp` | `realtime` WSS |
| `5354/udp` | `discovery` |

Para el repuesto frío de reportes, ver la
[guía del Lab 6](laboratory_06/README.md#75-cómo-reproducir).

### Lanzar un cliente Flutter

```bash
scripts/local/run_flutter.sh admin        # o: operational
```

El lanzador toma la dirección y la CA de `.local/` y ejecuta `flutter run`.
`--device` elige otro dispositivo y `--dry-run` muestra la orden sin
ejecutarla.

### Usuarios de prueba

Se crean solo con `--enable-development-fixtures` al inicializar un volumen
nuevo. Son credenciales de desarrollo, **nunca de producción**.

| Usuario | Contraseña | Cliente |
| :--- | :--- | :--- |
| `admin` | `admin` | Administrativo |
| `daguilastro` | `1234567890@Bc` | Operativo |

### Verificación

```bash
# En apps/operational_client y apps/admin_client
flutter pub get && flutter analyze && flutter test

# Scripts, Compose y PostgreSQL
python3 -B -m unittest discover -s scripts/local -p 'test_*.py' -v
python3 -B -m unittest discover -s database/postgres/tests -p 'test_*.py' -v
```

## Documentación y contribución

- [Índice documental](docs/README.md)
- [Requisitos y pendientes](docs/requisitos/README.md)
- [Arquitectura objetivo](docs/arquitectura/README.md)
- [Decisiones arquitectónicas](docs/arquitectura/decisiones/README.md)
- [Segmentación de red](docs/security/network_segmentation.md)
- [Reglas de contribución](CONTRIBUTING.md)
- [Verificación](docs/development/testing.md)
- [Preparación, certificados y comandos Flutter](scripts/local/README.md)
