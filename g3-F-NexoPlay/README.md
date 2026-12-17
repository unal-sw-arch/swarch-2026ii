# 3. Delivery

## 3.1. Artifact


### Team

**Grupo F - Nexo play**

#### Full names of the team members

| Integrante |
| --- |
| Cristian Steven Motta Ojeda | 
| Juan Jose Martin | 
| Camilo Andrés Medina Sánchez |
| Nicolas Andrés Bolaños Fernandez |

### Software System

#### Name

**NexoPlay**

#### Logo

![Logo de NexoPlay](media/nexoplay-logo.svg)

#### Description

NexoPlay es una plataforma académica de video bajo demanda desarrollada para Arquitectura de Software, Universidad Nacional de Colombia, Bogotá, 2026-II. Integra registro e inicio de sesión, carga y administración de videos, procesamiento asíncrono, reproducción HLS, interacciones y recomendaciones basadas en perfiles vectoriales.

El MVP1 estableció la publicación y reproducción de videos. MVP2 amplió la funcionalidad con interacciones, embeddings y recomendaciones personalizadas. Esta entrega formal del MVP3 se enfoca en atributos de calidad: seguridad (Lab4), rendimiento (Lab5) y confiabilidad (Lab6). El alcance descrito abajo corresponde a lo implementado y a la evidencia disponible en este repositorio.

El producto permite publicar contenido y recuperarlo para reproducción, y añade una ruta de descubrimiento basada en intereses del usuario. La personalización se apoya en metadatos e interacciones; no analiza imágenes o audio ni existe una medición de satisfacción de usuarios reales.

**Alcance de la entrega (MVP3)**

- **Funcionalidad base:** acceso de usuarios y administración de videos propios; procesamiento asíncrono, catálogo, miniaturas y reproducción HLS; registro de reproducciones, likes y comentarios; embeddings y recomendaciones personalizadas con respaldo al catálogo general.
- **Seguridad — Lab 4:** el problema abordado fue el agotamiento del servicio de recomendaciones por tráfico automatizado desde pocas direcciones IP. Se aplicó la táctica **Detect Service Denial** mediante un **Web Application Firewall (WAF)** en el API Gateway: más de 30 solicitudes por IP en 10 segundos generan una alerta, bloquean temporalmente esa IP por 10 segundos y reciben `429`. En la prueba, las solicitudes del atacante que llegaron al servicio bajaron de 981 a 30; 951 (97 %) fueron bloqueadas. El éxito de usuarios legítimos fue del 100 %, frente a una meta del 95 %. Como escenario complementario, un proxy de borde Nginx acepta HTTPS con TLS 1.2 o superior y rechaza el tráfico HTTP sin cifrar antes de que llegue al Gateway.
- **Rendimiento — Lab 5:** para proteger Recommendation ante concurrencia legítima se aplicaron las tácticas **Manage Work Requests** y **Bound Queue Sizes**, con el patrón **Throttling** en el API Gateway. El token bucket admite en promedio 300 solicitudes por segundo, ráfagas de hasta 50 y un máximo de 64 solicitudes en curso; el exceso recibe `429` y la interfaz vuelve al catálogo general. En JMeter, hasta 300 usuarios no hubo diferencia; con 400, el p95 bajó de 1 321 ms a 73 ms, y con 500, de 1 604 ms a 36 ms, cumpliendo la meta de 800 ms sin errores inesperados. Como táctica adicional, HAProxy distribuye Streaming en round-robin entre dos réplicas: a 500 usuarios los errores inesperados bajaron de 1,6 % a casi cero, sin una mejora de latencia.
- **Confiabilidad — Lab 6:** para evitar que la caída de Metadata DB interrumpa el catálogo se implementó **Passive Redundancy with Warm Spare**. Un controlador verifica la primaria cada segundo y, tras tres fallos consecutivos, la aísla y promueve el standby, que recibe continuamente sus cambios. En tres pruebas de failover con lecturas y escrituras activas, la conmutación completa tomó 3,7 segundos o menos (meta: 5 segundos), el catálogo volvió a estar estable en 6,2 segundos o menos (meta: 10 segundos) y no se perdieron ni duplicaron escrituras confirmadas.

### Architectural Structures

#### Component-and Connector (C&C) Structure

##### C&C View

![C&C View actualizada de NexoPlay](media/cyc.png)

##### Description of architectural elements and relations

| Componente | Responsabilidad y relación |
| --- | --- |
| Frontend (`frontend`) | Presenta acceso, catálogo, reproductor e interacciones, y enlaza al portal de creadores para las cargas. Consulta el API Gateway y recibe HLS directamente de Streaming. |
| NexoPlay Studio (`creator-frontend`) | Portal independiente de creadores: acceso con la misma cuenta, inventario privado, carga, seguimiento de procesamiento, edición y eliminación de videos propios. Consulta el API Gateway y obtiene miniaturas de Streaming. |
| API Gateway (`api-gateway`) | Verifica la identidad y dirige solicitudes HTTP a Auth, Processing, Interactions y Recommendation. |
| Streaming Load Balancer (`streaming-load-balancer`) | HAProxy publica Streaming en el host local y distribuye las solicitudes entre las réplicas de Streaming. |
| Auth Service (`auth-service`) | Gestiona registro e inicio de sesión, conserva cuentas en Users DB y se integra con Google cuando se habilita OAuth. |
| Processing Service (`processing-service`) | Guarda metadatos y trabajos en Metadata DB, y originales en Videos DB. Registra trabajos y notificaciones de embeddings de forma durable para que puedan despacharse y reintentarse. |
| Job Dispatcher (`job-dispatcher`) | Recupera trabajos pendientes o vencidos de Metadata DB y los publica en RabbitMQ para su procesamiento. |
| Encoder Worker (`encoder-worker`) | Consume trabajos de transcodificación, genera HLS y miniaturas con FFmpeg, guarda archivos en Videos DB y actualiza el estado en Metadata DB. |
| Embeddings Dispatcher (`embeddings-dispatcher`) | Recupera de Metadata DB las notificaciones pendientes y reintenta su entrega HTTP a Embeddings; no utiliza RabbitMQ. |
| Streaming Service (`streaming-service`) | Consulta Metadata DB para servir el catálogo, recupera HLS y miniaturas de Videos DB y utiliza Streaming Cache para las listas de reproducción. |
| Interactions Service (`interactions-service`) | Recibe reproducciones, likes y comentarios, valida el video en Metadata DB, publica eventos en RabbitMQ y consulta Interactions DB para mostrar likes y comentarios. |
| Interaction Worker (`interaction-worker`) | Consume eventos, los conserva en Interactions DB y envía a Embeddings el resumen acumulado del usuario al completar diez eventos nuevos desde la última actualización confirmada. |
| Embeddings API (`embeddings-service`) | Genera vectores de videos y perfiles de usuarios, los guarda en Qdrant y conserva estado de recuperación en diarios SQLite locales. Recibe metadatos de Processing y resúmenes del Interaction Worker. |
| Recommendation Service (`recommendation-service`) | Consulta los vectores de usuario y video en Qdrant, verifica disponibilidad en Metadata DB y devuelve recomendaciones ordenadas al Gateway. |
| RabbitMQ (`transcoding-broker`) | Una instancia RabbitMQ entrega trabajos al Encoder Worker y eventos al Interaction Worker mediante colas y exchanges separados. Ambos flujos usan AMQP interno en el puerto `5672`. |
| Metadata DB (`metadataba-db`) | PostgreSQL para metadatos, estados de procesamiento, trabajos y notificaciones pendientes de embeddings. Lo utilizan Processing, dispatchers, Encoder, Streaming, Interactions y Recommendation. |
| Users DB (`users-db`) | PostgreSQL para cuentas y credenciales, utilizado por Auth Service. |
| Videos DB (`videos-db`) | MinIO para originales, segmentos HLS y miniaturas. Processing y Encoder escriben objetos; Streaming los recupera para entregarlos al navegador. |
| Streaming Cache (`redis`) | Conserva listas de reproducción en caché para reducir lecturas repetidas desde Streaming. |
| Interactions DB (`interactions-db`) | MongoDB para eventos, likes, comentarios y estado de actualización de perfiles. El Worker persiste la actividad y el servicio de interacciones consulta sus resultados. |
| Qdrant (`qdrant`) | Una instancia aloja las colecciones `video_embeddings` y `user_embeddings`. Embeddings las actualiza y Recommendation las consulta; ambas comparten el endpoint interno REST `6333`. |
| Google Identity | Proveedor externo de identidad que se comunica con Auth Service mediante OAuth 2.0 cuando se habilita el acceso con Google. |

En la vista C&C, **Transcoding Broker** e **Interaction Broker** representan los dos flujos lógicos de mensajería: Compose ejecuta una sola instancia RabbitMQ (`transcoding-broker`). Qdrant también es una sola instancia; `video_embeddings` y `user_embeddings` son colecciones, no bases de datos independientes.

##### Description of architectural styles and patterns used

- **Estilos arquitectónicos:**
  - **Cliente-servidor:** las interfaces y el Gateway realizan solicitudes a los servicios mediante HTTP.
  - **Orientado a eventos:** el procesamiento de videos y las interacciones se desacoplan mediante mensajería asíncrona.
  - **Capas:** el código separa presentación/entradas, lógica de negocio y acceso a datos e integración.
  - **Microservicios:** las capacidades del sistema se distribuyen en servicios con responsabilidades diferenciadas.


- **Patrones arquitectónicos:**
  - **API Gateway:** centraliza la entrada HTTP y enruta solicitudes a los servicios.
  - **Broker:** RabbitMQ distribuye trabajos y eventos mediante colas y exchanges.
  - **Load Balancer:** HAProxy distribuye solicitudes entre las réplicas de Streaming.
  - **Transactional Outbox:** trabajos y notificaciones pendientes se persisten con los metadatos y los dispatchers los entregan con reintentos.

#### Deployment Structure

##### Deployment View

![Deployment View actualizada de NexoPlay](media/deployment.png)

##### Description of architectural elements and relations

El despliegue local usa un host con Docker Compose y redes para las zonas pública, de aplicación interna y de datos restringidos; Auth cuenta además con una red de salida para el proveedor externo de identidad. Compose define 21 servicios y ocho volúmenes persistentes. Las interfaces, el Gateway y Streaming son accesibles desde el host según la tabla de puertos de esta guía; los demás componentes se comunican por las redes de Docker.

##### Description of architectural patterns used

- Contenedores para reproducir el entorno de desarrollo y volúmenes para conservar datos y estado después de reinicios.
- HAProxy como balanceador de Streaming, con dos réplicas configuradas por defecto.
- Un host local como alcance de demostración.
- Réplicas estáticas configuradas para los Workers, sin prometer autoscaling ni alta disponibilidad.


#### Layered Structure

##### Logical Layers

![Vista de capas lógicas de NexoPlay](media/layered-layer.png)

##### Description of architectural elements and relations

| Capa lógica | Responsabilidad |
| --- | --- |
| L1 — Presentation | Interfaces y puntos de entrada HTTP o asíncronos. |
| L2 — Business Logic | Reglas y operaciones de videos, identidad, interacciones y recomendaciones. |
| L3 — Data Access | Acceso a datos, caché, almacenamiento de objetos y servicios de integración. |

##### Description of architectural patterns used

Las capas representan responsabilidades lógicas del código, no máquinas ni contenedores. L1 contiene interfaces y puntos de entrada HTTP o asíncronos; L2, casos de uso y lógica de negocio; y L3, repositorios y adaptadores de acceso a datos e integración. Las dependencias de código apuntan de L1 hacia L2 y L3. Los almacenes y brokers son recursos externos a los que se conectan esos adaptadores.

Los workers ejecutan lógica de negocio a partir de mensajes; el broker entrega los mensajes al consumidor. Ese flujo en ejecución se distingue de las dependencias de código entre capas.

##### System-level Grouping (T1–T7)

![Vista de organización T1-T7 de NexoPlay](media/layered-tier.png)

La figura T1–T7 agrupa responsabilidades del sistema —presentación, orquestación, lógica, procesos asíncronos, comunicación, servicio interno y datos—; no representa siete tiers físicos. El [Deployment View](media/deployment.png) muestra que el Compose local ejecuta los contenedores en un solo host Docker.

#### Decomposition Structure

##### Decomposition View

![Vista de descomposición de NexoPlay](media/decomposition.jpeg)

### Prototype

#### Instructions for deploying the software system locally

**Preparación del operador**

1. Clonar el repositorio y situarse en su raíz.
2. Disponer de Docker Engine con Docker Compose v2 y contenedores Linux. En Windows y macOS se puede usar Docker Desktop.
3. Tener conexión a Internet para construir las imágenes y descargar el modelo fijado de Hugging Face.
4. Crear y completar `.env` desde `.env.example`, conservando las credenciales fuera del repositorio.

El despliegue completo se construye y ejecuta dentro de Docker. No requiere Python,
PyTorch, Node.js ni FFmpeg instalados en el host. El modelo de Embeddings se descarga
al construir su imagen, se valida con una inferencia CPU y queda incluido en ella.
No se necesita preparar `artifacts/` ni montar pesos desde el host.

**Preparar el entorno**

Copia `.env.example` a `.env` con tu editor o gestor de archivos. Si `.env` ya
existe, conserva sus valores. También puedes usar el comando de tu terminal:

| Terminal | Copiar únicamente si `.env` no existe |
| --- | --- |
| Linux/macOS, bash o zsh | `test -f .env \|\| cp .env.example .env` |
| Windows PowerShell | `if (-not (Test-Path .env)) { Copy-Item .env.example .env }` |
| Windows CMD | `if not exist .env copy .env.example .env` |

Completa las credenciales de PostgreSQL, MinIO, MongoDB, RabbitMQ y `JWT_SECRET`
antes de arrancar. Para el acceso con Google en ambas interfaces, completa además
`GOOGLE_CLIENT_ID` y `GOOGLE_CLIENT_SECRET`; el callback predeterminado registrado
en Google es `http://localhost:6767/auth/google/callback`.

**Construir y levantar los servicios**

Estos comandos son iguales en Windows, macOS y Linux, ejecutados desde la raíz:

```text
docker compose config --quiet
docker compose up -d --build --wait --wait-timeout 180
docker compose ps
```

La primera construcción descarga dependencias y los pesos; puede tardar varios
minutos. El tiempo de espera de 180 segundos corresponde al arranque posterior a la
construcción. Las siguientes construcciones reutilizan las capas de Docker cuando
no cambian sus entradas. Si falla la descarga, la construcción falla antes de
reemplazar el servicio: revisar el acceso a Hugging Face y repetir el comando.

La revisión exacta y el marcador de identidad provienen de
[models.json](embeddings_service/models.json). El modelo se guarda en `/models`
dentro de `mvp1-embeddings-service:local`. Durante la ejecución, la API usa
`HF_HUB_OFFLINE=1`, carga archivos locales y mantiene deshabilitado el código remoto.
`EMBEDDING_MODEL_KEY` selecciona el candidato al construir y ejecutar; su revisión
debe coincidir con `EMBEDDING_MODEL_VERSION` en Embeddings y Recommendation.

**Puertos y URLs de acceso**

Valores predeterminados de Compose para acceder desde el mismo equipo:

| Componente | Puerto del host → contenedor | URL de acceso | Variable del host |
| --- | --- | --- | --- |
| NexoPlay, catálogo | `8080 → 80` | [http://localhost:8080/catalog](http://localhost:8080/catalog) | `FRONTEND_HOST_PORT` |
| Creator Studio, acceso | `8083 → 80` | [http://localhost:8083/login](http://localhost:8083/login) | `STUDIO_HOST_PORT` |
| API Gateway | `6767 → 6767` | [http://localhost:6767/health](http://localhost:6767/health) | `API_GATEWAY_HOST_PORT` |
| Streaming mediante HAProxy | `8082 → 8082`, ligado a `127.0.0.1` | [http://localhost:8082/videos](http://localhost:8082/videos), [salud](http://localhost:8082/health) | `STREAMING_PORT` |

Las bases de datos, MinIO, los brokers y Embeddings permanecen en las redes internas;
no publican puertos al host en el Compose principal. Por tanto, no hay un dashboard
de Qdrant o MinIO accesible desde `localhost` con esta configuración. Las variables
de puertos internos o de desarrollo en `.env.example` no publican puertos por sí solas.

| Servicio interno | Dirección en la red Docker |
| --- | --- |
| Embeddings, disponibilidad | `http://embeddings-service:8090/ready` |
| Qdrant | `http://qdrant:6333` |
| Auth | `http://auth-service:8081` |
| Processing | `http://processing-service:8086` |
| Interactions | `http://interactions-service:8087` |
| Recommendation | `http://recommendation-service:8088` por defecto |
| MinIO, API S3 / consola interna | `http://videos-db:9000` / `http://videos-db:9001` |

Si modificas los puertos de acceso, reconstruye las interfaces con el comando de
arranque anterior para actualizar sus URLs. Si cambia el puerto del Gateway,
actualiza también el callback registrado en Google.

**Comprobar Embeddings sin Python en el host**

La salud del contenedor consulta `/ready`: exige el modelo cargado, diarios de
estado disponibles, Qdrant y colecciones compatibles. `/health` sigue siendo una
comprobación de vida del proceso. Para consultar disponibilidad desde cualquier
terminal, Python se ejecuta dentro del contenedor:

```text
docker compose exec -T embeddings-service python -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:8090/ready').read().decode())"
```

Para verificar que la imagen contiene el modelo y puede inferir sin red, sin Qdrant
y sin montar archivos del host, después de construirla:

```text
docker run --rm --network none mvp1-embeddings-service:local python -m app.validate_model
```

El resultado esperado incluye `status: ready`, dimensión `384`, revisión fijada y
norma del vector cercana a `1`. Este contenedor temporal no utiliza los volúmenes
del despliegue.

**Actualizar un despliegue anterior**

Para reemplazar la imagen antigua que dependía de los pesos del host:

```text
docker compose up -d --build --wait --wait-timeout 180 embeddings-service
```

Se conserva el volumen de estado `mvp1_embeddings_state` y los datos de Qdrant. La
carpeta anterior de modelos del host deja de ser necesaria y no se modifica. Cambiar
de modelo o revisión requiere coordinar `EMBEDDING_MODEL_VERSION` con Recommendation
y migrar las colecciones o usar colecciones nuevas compatibles.


**Portal de creadores: NexoPlay Studio**

El segundo frontend se incluye en Compose y está disponible en
http://localhost:8083. Permite iniciar sesión con correo y contraseña o con Google (OAuth 2.0), listar y
filtrar videos propios, cargar contenido, consultar su procesamiento, editar
metadatos y eliminar videos. El enlace **Creator Studio** del frontend de
espectadores abre el portal; la ruta anterior `/upload` redirige a Studio.
Cada aplicación mantiene su sesión usando las mismas cuentas.

Consultar [la guía de Studio](creator_frontend/README.md) para desarrollo local,
configuración de puertos, contrato del inventario privado y verificaciones.

### Quality attribute labs

Cada laboratorio resumido en el alcance de la entrega (MVP3) tiene su guía, su configuración y su evidencia en este directorio:

| Laboratorio | Guía y evidencia | Código en el sistema |
| --- | --- | --- |
| **Lab 4 — Seguridad:** WAF (Detect Service Denial) | [lab04_security/README.md](lab04_security/README.md) | `api_gateway/src/rateLimiter.js`, `wafConfig.js`, `resourceMonitor.js` |
| **Lab 5 — Rendimiento:** throttling de recomendaciones | [lab05_throttling/README.md](lab05_throttling/README.md), [validación](lab05_throttling/VALIDATION.md) y análisis en [performance_lab05_throttling/](performance_lab05_throttling/README.md) | `api_gateway/src/throttle.js` |
| **Lab 5 — Rendimiento:** balanceo de carga de Streaming con HAProxy | [lab05/GUIA.md](lab05/GUIA.md), [validación](lab05/VALIDATION.md) | servicio `streaming-load-balancer` de `compose.yaml`, `lab05/haproxy/haproxy.cfg` |
| **Lab 6 — Confiabilidad:** Cluster Pattern en Kubernetes y Warm Spare de Metadata DB | [lab06_reliability/README.md](lab06_reliability/README.md) | `lab06_reliability/k8s/`, `lab06_reliability/failover/`, `streaming_service/src/clients/postgres.client.js` |

El proxy de borde Nginx con TLS que se menciona en el Lab 4 como escenario complementario está en la rama `feat/security-tls-edge` del repositorio del equipo. No forma parte de este despliegue porque cambia los puertos y las URL públicas que usan Studio, HAProxy y el acceso con Google.
El API Gateway aplica un throttle por capacidad a `/api/recommendations`
(token bucket de 300 req/s, ráfaga 50, máximo 64 peticiones en curso, `429` con
`Retry-After`). Consultar [lab05_throttling/README.md](lab05_throttling/README.md)
para el escenario, los diagramas, la configuración y los resultados, y
[lab05_throttling/VALIDATION.md](lab05_throttling/VALIDATION.md) para la
validación. Datos, análisis y gráficas en
[performance_lab05_throttling/](performance_lab05_throttling/).

## Laboratorio 6 — Confiabilidad

- **Parte A (Cluster Pattern):** Streaming Service desplegado en Kubernetes (kind) como un Deployment de 2 réplicas detrás de un Service ClusterIP, con evidencia de self-healing al borrar un Pod y de escalado 2 → 4 → 2.
- **Parte B (Warm Spare):** la Metadata DB (PostgreSQL) funciona como primaria más un standby tibio, con replicación de WAL. Un controlador de failover detecta la caída de la primaria, la aísla, promueve el standby y redirige el Service. En 3 failovers medidos: failover en 3,2–3,7 s, catálogo restablecido en 5,3–6,2 s y 0 escrituras confirmadas perdidas.

La guía completa (vistas, escenario, manifiestos, evidencia y recomendaciones) está en [lab06_reliability/README.md](lab06_reliability/README.md).
