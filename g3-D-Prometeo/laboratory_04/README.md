# 1. Team 3-D-Prometeo

![Components and conectors view](../diagrams/Prometeo_banner.png)

> **Guía del Laboratorio 4 (Seguridad: segmentación de red).** Antes era el
> README principal del proyecto. El diagrama C&C enlazado es la versión
> vigente, que ya incluye los cambios de los Labs 5 y 6; la vista general del
> sistema está en el [README principal](../README.md).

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

![Vista de componentes y conectores](../diagrams/Components-and-connectors-view.png)

> El diagrama es la versión vigente del sistema e incluye componentes
> agregados después de este laboratorio: las 3 réplicas de `operation`
> (Lab 5), y `reports-spare` y el monitor de fallas (Lab 6).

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
| `discovery` | Python | Descubrimiento LAN por UDP broadcast (puerto 5354) | — |
| PostgreSQL | postgres | Fuente de verdad transaccional, una base por dominio | — |
| MongoDB | mongo 8 | Proyecciones de lectura para reportes | — |
| RabbitMQ | rabbitmq 4 | Bus de eventos AMQP 0-9-1 sobre TLS entre servicios | — |

`discovery` es un servicio auxiliar de despliegue para que los clientes
encuentren el servidor en la LAN.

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

El [Docker Compose](../docker-compose.yml) define dos redes de borde y cinco
redes privadas con `internal: true`.

| Red | `internal` | Miembros | Propósito |
|---|---|---|---|
| `https_edge` | no | gateway | Entrada HTTPS de la API |
| `wss_edge` | no | realtime | Entrada WSS directa |
| `private_api` | sí | gateway, identity, catalog, operation, reports | HTTPS interno hacia las cuatro API |
| `database` | sí | postgres, identity, catalog, operation | Acceso a PostgreSQL |
| `analytics` | sí | mongo, reports | Proyecciones de reportes |
| `messaging` | sí | rabbitmq, identity, catalog, operation, reports | Mensajería de las API |

El repuesto frío `reports-spare` (perfil `cold-spare`, Lab 6) pertenece a las
mismas redes que `reports` (`private_api`, `analytics` y `messaging`) con el
alias `reports`, y solo corre cuando reemplaza al activo.
| `wss_messaging` | sí | rabbitmq, realtime | Mensajería de Realtime |

Realtime comparte `wss_messaging` únicamente con RabbitMQ. Las API usan
`messaging` para conectarse al mismo broker. Los siete servicios internos
carecen de puertos publicados. Identidad, Catálogo y Operación comparten
el servidor PostgreSQL en `database`. Cada rol tiene permisos para su base.

[Vista de despliegue](../docs/security/network_segmentation.md) y
[evidencia del laboratorio](../docs/security/evidence/network_segmentation.md).

#### 2.5 Cambios introducidos frente a la arquitectura anterior

- **Backend serverless → servicios locales.** Se retiró el Worker Cloudflare,
  D1 y el Durable Object. En su lugar hay cinco servicios C++/Drogon y un
  servicio de descubrimiento LAN en Python.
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
[guía de segmentación](../docs/security/network_segmentation.md) reúne el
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

Los extractos corresponden al [Docker Compose de Prometeo](../docker-compose.yml).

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
[Ver evidencia](../docs/security/evidence/network_segmentation.md).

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

### 7.1 Línea base (baseline)

Stack arrancado con `scripts/local/start_stack.sh` en operación normal:
`postgres`, `mongo` y `rabbitmq` sanos (healthchecks en verde), `operation`
sirviendo HTTPS y consumiendo catálogo por eventos.

### 7.2 Entradas de prueba, comportamiento esperado y comandos

> Los resultados de estas pruebas se registraron el 29 de noviembre de 2026 y
> están en la [evidencia del laboratorio](../docs/security/evidence/network_segmentation.md).

**a) Prueba denegada — `reports` (no comparte `database`) hacia PostgreSQL.**
Esperado: fallo de resolución/conexión en < 5 s, 5/5.

```bash
for i in $(seq 1 5); do
  timeout 5 docker compose exec -T reports \
    sh -c 'getent hosts postgres || echo "sin resolver postgres"'
done
```

**b) Prueba denegada — cliente externo a PostgreSQL (exposición externa).**
Esperado: sin respuesta; `5432` no está publicado.

```bash
# Desde otra máquina de la LAN (o el host), DIRECCION_LAN = IP del servidor
nc -vz -w 5 DIRECCION_LAN 5432     # debe fallar/time out
```

**c) Prueba legítima — `operation` sobre su propia base.** Esperado: `SELECT 1`
responde, 5/5.

```bash
for i in $(seq 1 5); do
  docker compose exec -T postgres \
    sh -c 'PGPASSWORD="$PROMETEO_OPERATION_DB_PASSWORD" psql \
      "host=postgres dbname=prometeo_operation user=$PROMETEO_OPERATION_DB_USER \
       sslmode=verify-full sslrootcert=/run/tls_source/ca.crt" \
      -tA -c "SELECT 1"'
done
```

**d) Prueba legítima — flujo de eventos.** Esperado: `operation` mantiene su
proyección `catalog_products` tras un cambio de catálogo (recarga por HTTPS si
hubo hueco; no hay reintento de eventos).

### 7.3 Comportamiento observado

- **Topología (estática, verificable ahora):** el Compose confirma que
  `database`, `messaging` y `analytics` son `internal: true`, que `reports` no
  pertenece a `database`, y que PostgreSQL/MongoDB/RabbitMQ no publican puertos.
  Esto sostiene las medidas (a), (b) y la parte de exposición externa.
- **Pruebas en vivo (a–d), 29 de noviembre de 2026:**
  - (a) `reports` → PostgreSQL por nombre y por IP: 5/5 intentos bloqueados en
    menos de 0,04 s por ronda.
  - (b) host → `127.0.0.1:5432`: conexión rechazada. La prueba desde una
    segunda máquina de la LAN no se ejecutó.
  - (c) `operation` → su propia base: 5/5 consultas `SELECT 1` con TLS
    `verify-full`.
  - (d) integración de pedidos con dos clientes: 1/1, con la proyección de
    catálogo en `operation` tras el evento de RabbitMQ.
  - La sonda TCP aprobó 47/47 verificaciones con la segmentación, frente a
    31/47 con el Compose anterior.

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

- La frontera `catalog → prometeo_operation` **no** es hoy un aislamiento de red
  puro: ambos comparten la red `database`. Se apoya en permisos de usuario por
  base. Para convertirla en aislamiento de red hay dos caminos: (1) un clúster
  PostgreSQL por dominio en su propia red interna, o (2) políticas de red más
  finas. Ambos requieren aprobación por el costo en recursos.
- `reports → MongoDB` usa `mongodb://` sin TLS dentro de la red interna; es una
  diferencia conocida frente al diagrama.
- La publicación de eventos es *best-effort*: sin outbox ni reintento.
- UI web, keystore físico y aceptación en Android/iOS físico siguen sin
  verificar.

---

# 8. Recomendaciones para otros equipos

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

- [Índice documental](../docs/README.md)
- [Requisitos y pendientes](../docs/requisitos/README.md)
- [Arquitectura objetivo](../docs/arquitectura/README.md)
- [Datos y copias](../docs/arquitectura/datos.md)
- [Decisiones arquitectónicas](../docs/arquitectura/decisiones/README.md)
- [Reglas de contribución](../CONTRIBUTING.md)
- [Organización por funcionalidades](../docs/development/adding-a-feature.md)
- [Verificación](../docs/development/testing.md)
- [Preparación, certificados y comandos Flutter](../scripts/local/README.md)
