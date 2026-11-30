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

#### Elementos principales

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

#### Relaciones

- **Clientes ↔ gateway:** HTTPS/TLS (REST) hacia `api_gateway:443` (publicado en
  `8443` del host). Los clientes **solo** hablan con el gateway y con `realtime`.
- **Clientes ↔ realtime:** WSS directo (por defecto `wss://…:9443`), con
  handshake DPoP y suscripciones por salón.
- **Gateway → servicios:** HTTPS/TLS interno a `identity`, `catalog`,
  `operation` y `reports`.
- **Servicios ↔ PostgreSQL:** cada servicio abre su propia base con
  `sslmode=verify-full` contra la CA de desarrollo. **No** accede a la base de
  otro dominio.
- **Servicios ↔ RabbitMQ:** AMQP 0-9-1 sobre TLS. `catalog` publica eventos de
  producto; `operation` los consume y mantiene su proyección local; `reports`
  consume `order.closed`; `realtime` consume eventos de operación y valida
  sesiones/permisos por petición-respuesta sobre el broker.
- **reports → MongoDB:** conexión interna `mongodb://` (sin TLS hoy, red Docker
  interna).
- **discovery → LAN:** UDP broadcast en `5354` para que los clientes encuentren
  al servidor sin DNS ni IP fija.

### 2.4 Zonas de red (segmentación Docker)

El `docker-compose.yml` define cuatro redes; tres son **`internal: true`**, lo
que las aísla del host y de la LAN:

| Red | `internal` | Miembros | Propósito |
|---|---|---|---|
| `api` | no | gateway, identity, catalog, operation, reports, realtime | Tráfico HTTPS gateway↔servicios |
| `database` | **sí** | postgres, identity, catalog, operation | Acceso a PostgreSQL |
| `messaging` | **sí** | rabbitmq, identity, catalog, operation, reports, realtime | Bus de eventos |
| `analytics` | **sí** | mongo, reports | Proyecciones de reportes |

Consecuencias de seguridad de esta topología:

- Un servicio solo alcanza una base si **comparte la red** de esa base. `reports`
  no está en `database`, así que **no puede** abrir PostgreSQL; `mongo` solo es
  alcanzable desde `reports` (red `analytics`).
- Las redes de datos y mensajería son internas: **ningún puerto de PostgreSQL,
  MongoDB o RabbitMQ se publica al host**. No son accesibles desde otra máquina
  de la LAN.
- Solo el gateway (`8443`) y `realtime` (`9443`) publican puertos al host.

### 2.5 Cambios introducidos frente a la arquitectura anterior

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

### 2.6 Otras tácticas de seguridad incorporadas en esta entrega

El patrón elegido para el escenario de calidad es **Network Segmentation**
(táctica *limitar el acceso*). Además, esta entrega incorpora otras tácticas del
documento guía del laboratorio, que antes no estaban en el proyecto:

- **Secure Channel (cifrar datos / resistir ataques).** Todo el transporte va
  cifrado: HTTPS/TLS clientes↔gateway y gateway↔servicios, WSS para tiempo real,
  PostgreSQL con `sslmode=verify-full` contra la CA de desarrollo y RabbitMQ por
  AMQP 0-9-1 sobre TLS. (Diferencia conocida: `reports`→MongoDB aún usa
  `mongodb://` sin TLS dentro de la red interna.)
- **Reverse Proxy (limitar el acceso / resistir ataques).** El gateway NGINX es
  el único punto de entrada publicado: enruta a cada servicio dueño del
  comportamiento, sin reglas de negocio, de modo que los backends no quedan
  expuestos directamente a la red no confiable.
- **Autenticación con prueba de posesión (JWT + DPoP).** Los tokens duran 12
  horas y van ligados a la clave de la instalación; copiar solo el token no
  permite reutilizarlo en otro dispositivo.
- **Secretos fuera del repositorio y mínimo privilegio.** El material TLS/JWT y
  las credenciales se generan en `.local/` (archivos `0600`) y se montan de solo
  lectura; cada servicio recibe un usuario de base distinto por dominio. Los
  contenedores corren como usuario no root (`no-new-privileges`, `read_only`
  donde aplica).

El patrón **WAF** del documento guía no se implementa en esta entrega.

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

El script `prepare_dev.py` genera el material TLS, las claves JWT y las
credenciales en `.local/`; `start_stack.sh` espera a PostgreSQL/RabbitMQ, aplica
migraciones, ejecuta la provisión AMQP idempotente y levanta todos los
servicios. Sustituye `DIRECCION_LAN` por la IP o nombre del servidor.

```bash
# Primera vez: prepara .local y arranca TODO el stack
scripts/local/start_stack.sh --prepare \
  --host prometeo --host DIRECCION_LAN --enable-development-fixtures

# Siguientes veces (--no-build reutiliza las imágenes ya construidas)
scripts/local/start_stack.sh
```

El stack levanta: PostgreSQL, MongoDB, RabbitMQ, los servicios `identity`,
`catalog`, `operation`, `reports`, `realtime`, el gateway NGINX y el
descubrimiento LAN.

### 5.4 Puertos publicados

| Puerto host | Servicio | Protocolo |
|---|---|---|
| `8443` | `api_gateway` (NGINX) | HTTPS (REST) |
| `9443` | `realtime` | WSS |
| `5354/udp` | `discovery` | UDP broadcast (red del host) |

PostgreSQL, MongoDB y RabbitMQ **no publican puertos**: viven en redes Docker
internas. Si hay firewall en la LAN, debe permitir `5354/udp`, `8443/tcp` y
`9443/tcp`.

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


### 6.1 Redes internas — `docker-compose.yml`

La segmentación que sostiene el escenario de seguridad se declara al final del
Compose:

```yaml
networks:
  api:
  database:
    internal: true
  messaging:
    internal: true
  analytics:
    internal: true
```

`internal: true` impide que esas redes tengan gateway hacia el host/LAN. Como
PostgreSQL, MongoDB y RabbitMQ solo están en redes internas y no declaran
`ports:`, quedan inalcanzables desde fuera de Docker.

### 6.2 Pertenencia de red por servicio — `docker-compose.yml`

`reports` nunca entra en la red `database`, por lo que no puede abrir
PostgreSQL:

```yaml
  reports:
    # ...
    networks:
      - api
      - analytics
      - messaging
```

Mientras que `operation` sí comparte `database` para su propia base:

```yaml
  operation:
    # ...
    networks:
      - api
      - database
      - messaging
```

### 6.3 Conexión por dominio con TLS verificado — `docker-compose.yml`

Cada servicio recibe su propia base, con usuario propio y verificación TLS
completa contra la CA de desarrollo:

```yaml
      OPERATION_DATABASE_URL: >-
        host=postgres port=5432 dbname=prometeo_operation
        user=${PROMETEO_OPERATION_DB_USER:?Falta usuario operación}
        password=${PROMETEO_OPERATION_DB_PASSWORD:?Falta secreto operación}
        sslmode=verify-full sslrootcert=/run/tls/ca.crt connect_timeout=5
```

### 6.4 Único punto de entrada publicado — `docker-compose.yml`

Solo el gateway expone un puerto al host; es la única ruta HTTPS de los
clientes:

```yaml
  gateway:
    build:
      context: ./api_gateway
      target: runtime
    ports:
      - "${PUBLIC_HTTPS_PORT:-8443}:443"
```

---

# 7. Verificación y resultados

### 7.1 Línea base (baseline)

Stack arrancado con `scripts/local/start_stack.sh` en operación normal:
`postgres`, `mongo` y `rabbitmq` sanos (healthchecks en verde), `operation`
sirviendo HTTPS y consumiendo catálogo por eventos.

### 7.2 Entradas de prueba, comportamiento esperado y comandos

> Las medidas provienen de la topología de red del Compose. Donde todavía no se
> ejecutó el comando en vivo, se marca **No ejecutada** y se indica cómo
> reproducirla. No se declara aprobada ninguna verificación no corrida.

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
- **Pruebas en vivo (a–d):** **No ejecutadas** en esta entrega; se dejan los
  comandos exactos para reproducirlas con el stack levantado.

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
