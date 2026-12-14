# Laboratorio 6 — Confiabilidad: Cluster Pattern y redundancia en NexoPlay

**Curso:** Arquitectura de Software · 2026-II · Universidad Nacional de Colombia

> Estado: **Parte A completa** (Kubernetes, self-healing y escalado, con evidencia).
> **Parte B completa**: *Warm Spare* de la Metadata DB (PostgreSQL), con 3 failovers reales medidos.

## 1. Información del equipo

| Campo | Valor |
| --- | --- |
| Equipo | **Grupo F — NexoPlay** |
| Proyecto | NexoPlay: plataforma de video bajo demanda con microservicios |
| Componente de la Parte A | Streaming Service (catálogo, playlists HLS y segmentos) |
| Componente de la Parte B | Metadata DB (PostgreSQL 16): catálogo que lee Streaming y en el que se publican los videos |
| Patrón de redundancia (Parte B) | **Passive Redundancy — Warm Spare** (primaria + standby con replicación de WAL, promoción automática) |

| Integrante (nombre completo) |
| --- |
| Cristian Steven Motta Ojeda |
| Juan José Martin Vargas |
| Camilo Andrés Medina Sánchez |
| Nicolas Andrés Bolaños Fernandez |

### Relación con el Workshop 3 (Reliability)

| Workshop 3 | Este laboratorio |
| --- | --- |
| **Escenario 1:** redundancia activa de Streaming detrás de un balanceador. Medida: respuesta OK en ≤ 10 s, ≥ 99 % de sondas exitosas en los 60 s siguientes, ≤ 2 fallos seguidos | **Parte A:** el mismo patrón en Kubernetes. El Service y el EndpointSlice cumplen el papel de HAProxy, y las readiness probes, el de sus health checks. Al borrar un Pod (normal o forzado) hubo **0 fallos** en todas las pruebas (§5.2, §5.6), así que la medida se cumple. |
| El workshop advierte que la redundancia activa *no protege contra la caída de una dependencia o de un host* | **Parte B:** cubre justamente ese caso. El host de la Metadata DB, de la que dependen las dos réplicas de Streaming, se congela, y un Warm Spare toma su lugar (§6–§8). También responde a la preocupación del workshop de *preservar un estado consistente de los videos*: 0 escrituras confirmadas perdidas. |
| **Escenario 2:** Transactional Outbox con RabbitMQ | Fuera del alcance de este laboratorio. |

## 2. Vistas arquitectónicas

### 2.1 Vista A — Cluster

```mermaid
flowchart LR
  subgraph host["Host local · Docker Desktop (1 máquina física)"]
    subgraph kind["Clúster kind «nexoplay» (Kubernetes v1.37)"]
      cp["nexoplay-control-plane<br/>API server · scheduler · controller-manager<br/>(Deployment y ReplicaSet controllers) · CoreDNS"]
      subgraph w1["Nodo nexoplay-worker"]
        p1["Pod streaming-service-…<br/>label app=streaming-service<br/>:8082 · readiness/liveness GET /health"]
        probe["Pod probe (cliente interno)<br/>GET /videos cada 100 ms"]
      end
      subgraph w2["Nodo nexoplay-worker2"]
        p2["Pod streaming-service-…<br/>label app=streaming-service<br/>:8082 · readiness/liveness GET /health"]
      end
      dep["Deployment streaming-service<br/>replicas: 2 → ReplicaSet"]
      svc["Service streaming-service (ClusterIP :80)<br/>selector app=streaming-service<br/>EndpointSlice = Pods listos"]
    end
    subgraph compose["Docker Compose · red metadataba_restricted_data_zone"]
      pg[("metadataba-db<br/>PostgreSQL")]
      minio[("videos-db<br/>MinIO")]
      redis[("redis<br/>caché")]
    end
    dev["Operador / cliente externo<br/>kubectl port-forward"]
  end

  dep -. "crea y reconcilia" .-> p1
  dep -. "crea y reconcilia" .-> p2
  cp -. "gestiona" .-> dep
  probe -- "HTTP GET (DNS streaming-service.nexoplay.svc)" --> svc
  dev -- "HTTP (túnel a 1 Pod)" --> svc
  svc -- "kube-proxy (iptables)" --> p1
  svc -- "kube-proxy (iptables)" --> p2
  p1 -- "SQL / S3 / RESP" --> pg & minio & redis
  p2 -- "SQL / S3 / RESP" --> pg & minio & redis
```

- **Mismo nodo / nodos distintos:** con 2 réplicas, la `topologySpreadConstraint` reparte un Pod en cada worker. Con 4 réplicas quedan 2 por worker (ver §5.3). El control plane no ejecuta Pods de la aplicación.
- **Conectores:** el cliente usa el nombre DNS del Service. kube-proxy elige un Pod listo para cada conexión TCP. Los Pods llegan a PostgreSQL, MinIO y Redis por su nombre de Compose, porque los nodos kind están conectados a esa red de Docker y el DNS del clúster reenvía esos nombres a Docker.
- **Fuera del clúster:** las bases de datos y el resto de NexoPlay siguen en Docker Compose. Solo Streaming se ejecuta bajo Kubernetes.
- **Desde la Parte B** el clúster tiene dos nodos más (`nexoplay-worker3` y `nexoplay-worker4`), con taint `nexoplay/data`, donde solo corren las dos instancias de la Metadata DB. Streaming lee el catálogo del Service `metadata-db` del clúster en lugar del PostgreSQL de Compose (Vista B). MinIO y Redis siguen en Compose.

### 2.2 Vista B — Redundancia: Warm Spare de la Metadata DB

```mermaid
flowchart LR
  user["Usuario / frontend"]
  subgraph kind["Clúster kind «nexoplay»"]
    subgraph cp["Nodo nexoplay-control-plane"]
      ctl["metadata-db-failover (Deployment, 1 réplica)<br/>DETECTOR: SQL a cada instancia cada 1 s (timeout 800 ms)<br/>DISPARADOR: 3 fallos seguidos de la primaria"]
      state[("ConfigMap metadata-db-state<br/>primary · standby · epoch")]
    end
    subgraph app["Nodos nexoplay-worker / worker2"]
      s1["Streaming ×2 (Parte A)<br/>GET /videos → SELECT video_metadata"]
      writer["writer (prueba)<br/>INSERT video_metadata cada 200 ms"]
    end
    svc["Service metadata-db (ClusterIP, SIN selector)<br/>EndpointSlice metadata-db-primary<br/>= solo la IP de la primaria actual"]
    subgraph w3["Nodo nexoplay-worker3 · slot a"]
      a[("metadata-db-a-0 · PRIMARIA ACTIVA<br/>lecturas y escrituras · PVC local")]
    end
    subgraph w4["Nodo nexoplay-worker4 · slot b"]
      b[("metadata-db-b-0 · STANDBY TIBIO<br/>reproduce el WAL · 0 sesiones de clientes · PVC local")]
    end
  end
  user -- "HTTP: catálogo (operación protegida)" --> s1
  s1 -- "SQL" --> svc
  writer -- "SQL" --> svc
  svc == "ruta normal" ==> a
  a == "streaming replication: WAL asíncrono por slot<br/>(estado sincronizado antes del fallo)" ==> b
  ctl -. "(1) salud: pg_is_in_recovery() + LSN" .-> a
  ctl -. "(1) salud y replay LSN" .-> b
  ctl -- "(2) quita la ruta · (3) fencing: StatefulSet a → 0" --> a
  ctl -- "(4) pg_promote()" --> b
  ctl -- "(5) EndpointSlice → b" --> svc
  ctl <--> state
  svc -. "ruta tras el failover" .-> b
```

- **Roles asimétricos:** solo la primaria recibe clientes; el standby recibe y reproduce el WAL (estado al día) pero ninguna aplicación lo usa. Esa es la diferencia con las 2 réplicas de Streaming de la Vista A, que son iguales y atienden las dos.
- **Por qué no basta Kubernetes:** cada instancia tiene su volumen en el disco de su nodo. Si el nodo falla, el Pod de un StatefulSet no se recrea en otro lado (garantía de *a lo sumo uno*) y sus datos no están en otro nodo. Lo que protege el servicio es la copia viva del estado en el otro nodo y la promoción.
- **Sin failback automático:** después de un failover los roles quedan invertidos y la antigua primaria queda aislada (0 réplicas) hasta que un operador la reconstruye como nuevo standby (`scripts/rejoin.sh`).

## 3. Parte A — Patrón y tipo de clúster

**Cluster Pattern.** Varias instancias gestionadas funcionan como un único servicio lógico. Kubernetes aporta tres cosas:

- el **estado deseado:** el Deployment pide 2 réplicas y el ReplicaSet controller reconcilia continuamente lo que existe con lo pedido;
- el **descubrimiento de servicio:** un Service con nombre DNS estable cuyo EndpointSlice contiene solo los Pods listos;
- la **recuperación** de ciertas fallas.

**Tácticas involucradas:**

| Táctica | Dónde se aplica |
| --- | --- |
| Detectar: monitor / ping-echo | `readinessProbe` y `livenessProbe` sobre `GET /health` cada 2 s y cada 10 s |
| Detectar y aislar: quitar de servicio | Un Pod no listo, o un Pod que se está borrando, sale del EndpointSlice y deja de recibir tráfico |
| Recuperar: reconciliación del estado deseado | El ReplicaSet controller crea un Pod nuevo cuando hay menos réplicas de las deseadas |
| Recuperar: reinicio | El kubelet reinicia el contenedor si la liveness probe falla 3 veces |
| Redundancia: mantener varias copias del cómputo | 2 réplicas idénticas y sin estado, ambas atendiendo |

**Tipo de clúster: Active/Active.** Lo justificamos con lo observado, no con la configuración:

- **Las dos réplicas atienden peticiones al mismo tiempo.** En los 10 s previos al fallo de la prueba de self-healing, la sonda recibió respuestas de los dos Pods (`X-Served-By`), y en la prueba de rutas consecutivas las respuestas alternan entre ambos (`evidence/setup-*.txt`).
- **No hay un repuesto inactivo.** Ningún Pod espera sin tráfico ni tiene un rol distinto, así que no es Active/Passive. Que Kubernetes reemplace un Pod borrado no convierte a ninguno en "pasivo".
- **No es de alto rendimiento.** No se reparte un cómputo grande entre nodos: cada petición la resuelve entera una sola réplica.
- Streaming no tiene estado propio. El estado está en PostgreSQL y MinIO, y Redis es solo caché. Por eso cualquier réplica puede atender cualquier petición.

## 4. Parte A — Implementación

### 4.1 Archivos

| Archivo | Contenido |
| --- | --- |
| `k8s/kind-cluster.yaml` | Clúster kind `nexoplay`: 1 control plane y 2 workers |
| `k8s/namespace.yaml` | Namespace `nexoplay` |
| `k8s/configmap.yaml` | Configuración no secreta de Streaming (hosts de PostgreSQL, MinIO y Redis, puerto, bucket) |
| `k8s/deployment.yaml` | Deployment `streaming-service` |
| `k8s/service.yaml` | Service ClusterIP `streaming-service` (puerto 80 → 8082) |
| `scripts/up.sh` | Crea el clúster, lo conecta a la red de datos de Compose, construye y carga la imagen, crea el Secret y aplica los manifiestos |
| `scripts/probe.sh`, `scripts/probe.mjs` | Cliente dentro del clúster: `GET /videos` por el Service cada 100 ms, con timeout de 2 s. Registra estado, latencia y Pod que respondió |
| `scripts/self-healing.sh` | Prueba de borrado de un Pod. `FORCE=1` hace un borrado forzado |
| `scripts/scale.sh` | Prueba de escalado a N réplicas y vuelta a 2 |
| `scripts/summarize_probe.py` | Resumen del registro de la sonda |
| `scripts/down.sh` | Elimina el clúster |
| Parte B | ver §7.1 |
| `streaming_service/src/app.js` | **Cambio en el servicio real:** cabecera `X-Served-By` y campo `instance` en `/health` con el nombre del host (el nombre del Pod en Kubernetes), para observar qué réplica responde |

### 4.2 Deployment (`k8s/deployment.yaml`, extracto)

```yaml
spec:
  replicas: 2
  selector: { matchLabels: { app: streaming-service } }
  strategy: { type: RollingUpdate, rollingUpdate: { maxUnavailable: 0, maxSurge: 1 } }
  template:
    metadata: { labels: { app: streaming-service } }
    spec:
      topologySpreadConstraints:
        - { maxSkew: 1, topologyKey: kubernetes.io/hostname, whenUnsatisfiable: ScheduleAnyway,
            labelSelector: { matchLabels: { app: streaming-service } } }
      containers:
        - name: streaming
          image: nexoplay/streaming-service:lab06   # construida desde streaming_service/
          imagePullPolicy: Never                     # cargada en los nodos con kind load
          ports: [{ name: http, containerPort: 8082 }]
          envFrom: [{ configMapRef: { name: streaming-config } }, { secretRef: { name: streaming-credentials } }]
          readinessProbe: { httpGet: { path: /health, port: http }, initialDelaySeconds: 2, periodSeconds: 2, failureThreshold: 2 }
          livenessProbe:  { httpGet: { path: /health, port: http }, initialDelaySeconds: 10, periodSeconds: 10, failureThreshold: 3 }
          lifecycle: { preStop: { exec: { command: ["sleep", "5"] } } }
          resources: { requests: { cpu: 100m, memory: 96Mi }, limits: { cpu: 500m, memory: 256Mi } }
```

**Decisiones de diseño:**

- **Una sola ruta de salud.** `/health` es el único endpoint de salud que expone el servicio, así que lo usan las dos probes. Comprueba que el proceso atiende HTTP, pero no que PostgreSQL, Redis y MinIO respondan (ver §5.5).
- **`preStop: sleep 5`.** Al borrar un Pod, su salida del EndpointSlice y la señal SIGTERM ocurren en paralelo. La espera da tiempo a que kube-proxy deje de enviarle conexiones antes de que Node cierre el servidor (el servicio ya maneja SIGTERM en `src/server.js`).
- **Credenciales fuera del repositorio.** `up.sh` crea el Secret `streaming-credentials` a partir del `.env` local, que no está en git.

### 4.3 Service (`k8s/service.yaml`)

```yaml
spec:
  type: ClusterIP
  selector: { app: streaming-service }
  ports: [{ name: http, port: 80, targetPort: http }]
```

Se eligió ClusterIP porque los clientes reales de Streaming (el frontend y el Gateway) viven en la red interna. Desde fuera del clúster se accede con `kubectl port-forward`, pero ese túnel se conecta a **un solo Pod**: para observar el reparto entre réplicas hay que usar el cliente interno (`probe`).

### 4.4 Cómo reproducirlo

Requisitos: Docker Desktop, `kind` (`brew install kind`), `kubectl` y el stack de Compose levantado con su `.env`.

```bash
docker compose up -d                       # desde la raíz del repositorio
lab06_reliability/scripts/up.sh            # clúster + imagen + manifiestos (2 réplicas)

# Inspección
kubectl -n nexoplay get deployment,replicaset,pods,services -o wide
kubectl -n nexoplay get endpointslice -l kubernetes.io/service-name=streaming-service
kubectl -n nexoplay port-forward service/streaming-service 8090:80 &
curl -i http://localhost:8090/health        # muestra X-Served-By

# Pruebas (cada una guarda su evidencia en evidence/)
lab06_reliability/scripts/self-healing.sh           # borrado normal
FORCE=1 lab06_reliability/scripts/self-healing.sh   # borrado forzado
lab06_reliability/scripts/scale.sh 4                # 2 → 4 → 2

lab06_reliability/scripts/down.sh          # elimina el clúster
```

## 5. Parte A — Evidencia

Todo se ejecutó el 14-12-2026 en una sola máquina: Docker Desktop con 8 CPU y 3,9 GiB, y kind v0.33.0 con Kubernetes v1.37.0. Los archivos citados están en `evidence/`.

### 5.1 Clúster, réplicas y Service (`setup-20261214T151524Z.txt`)

- `kind get clusters` muestra `nexoplay`. Los 3 nodos están `Ready`: `nexoplay-control-plane`, `nexoplay-worker` y `nexoplay-worker2`.
- El Deployment muestra `streaming-service 2/2`: 2 Pods `Running` y listos, uno en cada worker.
- El Service `streaming-service` es ClusterIP `10.96.118.15:80`, y su EndpointSlice contiene las IP de los 2 Pods en el puerto 8082.
- **Prueba de rutas:** 20 peticiones consecutivas desde un Pod interno a `/health` y `/videos` dieron 20 respuestas `200`, alternando entre los dos Pods según `X-Served-By`. `/videos` devuelve el catálogo real consultando PostgreSQL y Redis. En ese momento estaba vacío: `{"items":[],"nextCursor":null}`.
- `kubectl port-forward` + `curl /health` → `200` con `X-Served-By` de un Pod.

### 5.2 Self-healing: borrar un Pod vivo

La sonda envía `GET /videos` por el Service cada 100 ms durante 10 s antes del borrado, mientras dura la recuperación y 15 s después.

| Medida | Borrado normal (`self-healing-graceful-…`) | Borrado forzado `--grace-period=0 --force` (`self-healing-forced-…`) |
| --- | --- | --- |
| Pod borrado | `…-2snxf` (worker2), 15:12:51.975Z | `…-d7qsg` (worker2), 15:13:52.016Z |
| Pod de reemplazo creado | `…-d7qsg`, **+64 ms** | `…-m6rs4`, **+74 ms** |
| Deployment otra vez en 2/2 listos | **+3,10 s** | **+3,06 s** |
| Última respuesta del Pod borrado | 61 ms *después* del borrado (aún drenaba) | 306 ms *antes* del borrado |
| Peticiones totales / fallidas | 288 / **0** | 287 / **0** |
| Fallidas después del fallo | 0 de 184 | 0 de 183 |
| Latencia p50 / p95 / máx. | 5 / 11 / 51 ms | 6 / 13 / 197 ms |

**Lectura:**

- **El controlador reaccionó casi al instante.** El ReplicaSet creó el Pod de reemplazo en menos de 0,1 s.
- **Casi todo el tiempo de recuperación es arranque.** De los ~3 s hasta volver a 2/2, la mayor parte se va en arrancar el contenedor, conectarse a Redis y esperar la primera readiness probe.
- **El reemplazo cayó en el mismo worker.** En los dos casos el Pod nuevo quedó en `nexoplay-worker2`, porque la restricción de reparto lo devuelve al nodo que quedó con una réplica menos (`after.txt`).
- **Los clientes no notaron el reemplazo.** Ninguna petición falló, porque el Pod que se borraba salió del EndpointSlice y la otra réplica absorbió todo el tráfico mientras tanto. En el borrado normal se ve además el `preStop`: el Pod viejo atendió una petición más mientras se retiraba.
- **Pod listo no es lo mismo que servicio continuo.** Si hubiera una sola réplica, durante esos ~3 s no habría nadie que atendiera. La continuidad la da la redundancia, no la velocidad del reemplazo.

Los archivos de cada prueba son:

- `run.log`: comandos y marcas de tiempo;
- `watch.txt`: estado de los Pods cada ~0,2 s;
- `before.txt` / `after.txt`: Deployment, ReplicaSet, Pods y EndpointSlice antes y después;
- `events.txt`: eventos de Kubernetes;
- `probe.jsonl`: cada petición de la sonda;
- `summary.txt`: el resumen.

### 5.3 Escalado (`scale-20261214T151423Z`)

| Paso | Comando | Resultado |
| --- | --- | --- |
| Subir | `kubectl scale deployment/streaming-service --replicas=4` (15:14:41.935Z) | 4/4 listos en **3,53 s**. Hay 2 Pods en cada worker |
| Tráfico con 4 réplicas | sonda durante 14 s | 140 peticiones, **0 fallidas**, repartidas entre los 4 Pods: 45 / 41 / 32 / 22 |
| Bajar | `kubectl scale deployment/streaming-service --replicas=2` (15:14:55.896Z) | 2/2 en **0,35 s**. Los 2 Pods sobrantes terminan con su `preStop` |
| Prueba completa | sonda de 25 s | 253 peticiones, **0 fallidas** |

El estado normal documentado (2 réplicas) queda restaurado (`after.txt`).

### 5.4 ¿Siguieron funcionando las peticiones?

Sí, para clientes que abren una conexión por petición, como la sonda: 0 fallos en las cuatro pruebas. Hay dos matices:

- **Peticiones en curso:** una petición que ya estaba en curso en el Pod borrado con un borrado forzado sí podría perderse. Con peticiones de ~5 ms la ventana es muy pequeña y no se observó.
- **Conexiones persistentes:** un cliente que reutiliza la conexión (keep-alive) se queda pegado al mismo Pod. Si ese Pod muere, tiene que reconectar. kube-proxy reparte **conexiones**, no peticiones.

### 5.5 Limitaciones observadas

- **Hay una sola máquina física.** Los nodos kind son contenedores en el mismo Docker Desktop. El reparto entre workers protege contra la falla de un Pod o de un nodo lógico, pero no contra la caída de la máquina. Además, el control plane es único.
- **Solo Streaming está en Kubernetes.** PostgreSQL, MinIO y Redis siguen en Compose como instancias únicas, así que si fallan, fallan las dos réplicas a la vez.
- **`/health` es superficial.** Una réplica sin acceso a PostgreSQL seguiría marcada como lista. Una ruta `/health/ready` que comprobara las dependencias evitaría enviar tráfico a una réplica que no puede responder.
- **El catálogo estaba vacío.** Se probó `/videos` (lectura real de PostgreSQL y Redis), pero no playlists ni segmentos HLS de un video publicado.
- **Una sola ejecución por prueba.** Los tiempos (~3 s de recuperación, ~3,5 s de escalado) son de un equipo de desarrollo con la imagen ya cargada en los nodos. Si hubiera que descargar la imagen de un registro, serían mayores.
- **No es el despliegue normal de NexoPlay.** El `compose.yaml` sigue ejecutando su propio `streaming-service`. El clúster es un despliegue paralelo para el laboratorio.
- **La base de datos era una sola instancia.** Esta limitación es la que aborda la Parte B.

### 5.6 Re-ejecución en el clúster de la Parte B

Al agregar los dos nodos de datos se volvieron a correr las pruebas de la Parte A (con Streaming ya leyendo de la Metadata DB del clúster) para comprobar que nada cambió:

| Prueba | Resultado |
| --- | --- |
| `self-healing-graceful-20261214T190949Z` | Reemplazo creado en 39 ms, 2/2 listos en **3,46 s**, 289 peticiones y **0 fallidas** |
| `scale-20261214T191019Z` | 4/4 listos en **2,66 s**, 2 Pods en cada worker de aplicación y ninguno en los nodos de datos; vuelta a 2/2; **0 fallidas** |

El Deployment de Streaming tiene ahora `nodeTaintsPolicy: Honor` en su `topologySpreadConstraint`, para que los nodos de datos (que no puede usar por el taint) no cuenten en el reparto.

## 6. Parte B — Patrón y escenario de calidad

### 6.1 Componente y patrón elegido

**Componente: Metadata DB (PostgreSQL).** Guarda `video_metadata`, el catálogo de NexoPlay. Streaming la consulta en cada `GET /videos` (la página principal del frontend) y Processing/Encoder publican ahí los videos procesados. Es **con estado** y, en la Parte A, era el punto único de falla de las dos réplicas de Streaming (§5.5).

**Patrón: Passive Redundancy — Warm Spare.**

| Opción | Por qué sí / por qué no para este componente |
| --- | --- |
| Cold Spare | Levantar una instancia nueva y restaurar un respaldo toma minutos y pierde todo lo escrito desde el último respaldo. El catálogo es la primera pantalla del producto, así que es demasiado lento. |
| Hot Spare | Dos PostgreSQL aceptando escrituras a la vez (multi-master) no lo soporta PostgreSQL de forma nativa; repartir lecturas al standby obligaría a separar lecturas y escrituras en Streaming y a manejar lecturas atrasadas. Es más complejo de lo que el caso necesita. |
| **Warm Spare** | La replicación por WAL de PostgreSQL mantiene una copia casi al instante con poco costo (12 mCPU y 87 MiB medidos para el standby), y la promoción tarda ~110 ms. Encaja con la tolerancia del catálogo: unos segundos de interrupción, sin perder publicaciones confirmadas. |

**Estado del spare antes del fallo:** el standby arrancó con `pg_basebackup` desde la primaria y recibe su WAL de forma continua (`streaming replication`, asíncrona, con *replication slot* para que la primaria no borre WAL que el standby aún necesita). Está en modo recuperación (`pg_is_in_recovery() = true`), por lo que no acepta escrituras, y **no recibe tráfico de la aplicación**: el Service `metadata-db` no tiene selector y su único EndpointSlice lo escribe el controlador con la IP de la primaria. Se dejó `hot_standby=on` solo para poder observar el estado del standby (filas replicadas, LSN), pero ninguna aplicación lo usa: la evidencia muestra 0 sesiones de clientes en el standby (§8.1).

**Diferencia con tener varios Pods:** las réplicas de Streaming son idénticas, no tienen estado y atienden las dos. Aquí hay un único escritor, el estado se copia de una instancia a otra, el cambio de rol es explícito (promoción) y hay que aislar a la antigua primaria para no tener dos. Kubernetes no hace nada de esto: un StatefulSet no recrea un Pod cuyo nodo dejó de responder, y aunque lo hiciera, el volumen local quedó en el nodo caído.

**Tipo de clúster de esta pareja:** Active/Passive (una instancia activa y una pasiva con roles distintos), a diferencia del Active/Active de Streaming.

### 6.2 Escenario de confiabilidad (seis partes)

| Elemento | Valor |
| --- | --- |
| **Fuente** | Falla del host donde corre la primaria: el nodo se congela (cuelgue del kernel o del hipervisor, o partición de red). |
| **Estímulo** | `docker pause nexoplay-worker3`: todos los procesos del nodo se detienen sin cerrarse. Las conexiones TCP siguen abiertas pero nada responde. Kubernetes tarda ~40 s en marcar el nodo NotReady y nunca mueve el Pod (volumen local, StatefulSet). |
| **Artefacto** | Instancia primaria de la Metadata DB (`metadata-db-a-0`, PostgreSQL 16) y su volumen local. Se ven afectados el catálogo (`GET /videos` de Streaming) y la publicación de entradas en `video_metadata`. |
| **Entorno** | Operación normal: 10 peticiones/s al catálogo a través de las 2 réplicas de Streaming y 5 `INSERT`/s en `video_metadata`; replicación asíncrona con retraso medido de 0 bytes (`replay_lag` < 1 ms). |
| **Respuesta** | El controlador detecta 3 chequeos fallidos seguidos, quita la ruta a la primaria, la aísla (StatefulSet a 0 réplicas), promueve el standby con `pg_promote()` y apunta el Service a él. Streaming descarta las conexiones muertas (`query_timeout` de 1,5 s) y abre conexiones nuevas por el Service. |
| **Medida de respuesta (objetivo)** | Failover completo (promoción y nueva ruta) **≤ 5 s** después del fallo; catálogo restablecido **≤ 10 s**; **0** escrituras confirmadas perdidas y **0** duplicadas; la primera respuesta del catálogo después del failover contiene la última escritura confirmada antes del fallo. |
| **Resultado medido (3 ejecuciones)** | Failover en **3,20 / 3,66 / 3,74 s**; catálogo estable en **6,13 / 6,21 / 5,34 s**; **0** escrituras confirmadas perdidas, **0** duplicadas; frescura correcta en las tres. Se cumple el objetivo. |

## 7. Parte B — Implementación

### 7.1 Archivos

| Archivo | Contenido |
| --- | --- |
| `k8s/kind-cluster.yaml` | Se agregan `nexoplay-worker3` (label `nexoplay/data-slot=a`) y `nexoplay-worker4` (`=b`), con taint `nexoplay/data:NoSchedule` |
| `k8s/partb/metadata-db.yaml` | Service cliente `metadata-db` (sin selector), Services headless y StatefulSets `metadata-db-a` (primaria inicial) y `metadata-db-b` (standby inicial) |
| `k8s/partb/failover-controller.yaml` | ServiceAccount, Role (permisos mínimos), RoleBinding y Deployment del controlador de failover |
| `k8s/partb/streaming-config.yaml` | Configuración de Streaming para la Parte B: `POSTGRES_HOST=metadata-db` y `POSTGRES_QUERY_TIMEOUT_MS=1500` |
| `failover/db-entrypoint.sh` | Arranque de cada instancia: inicializa como primaria o clona un standby con `pg_basebackup -R` |
| `failover/10-replication.sh` | En la primera primaria: rol `replicator` y regla de `pg_hba` para replicación |
| `failover/controller.mjs` | Detector de fallas y disparador del failover |
| `failover/writer.mjs` | Carga de escritura de la prueba: un `INSERT` en `video_metadata` cada 200 ms, con número de secuencia |
| `scripts/up-partb.sh` | Despliega todo lo anterior y cambia Streaming a la base del clúster |
| `scripts/failover-test.sh` | Prueba de failover de punta a punta con evidencia |
| `scripts/rejoin.sh` | Reconstruye la antigua primaria como nuevo standby (paso manual; no hay failback automático) |
| `scripts/summarize_failover.py` | Resumen de cada prueba: línea de tiempo, impacto en el usuario y verificación del estado |
| `scripts/probe.mjs` | La sonda de la Parte A ahora registra la entrada más nueva del catálogo (`newest`) y tiene un modo `CONCURRENT=1` |
| `streaming_service/src/clients/postgres.client.js` | **Cambio en el servicio real:** `query_timeout` configurable y `keepAlive` en el pool de PostgreSQL |
| `processing_service/migrations/001_reset_video_metadata.sql` | Esquema del catálogo (migración existente del proyecto, se carga al crear la primera primaria) |

### 7.2 Instancias de la base de datos (`k8s/partb/metadata-db.yaml`, extracto de `metadata-db-b`)

```yaml
spec:
  serviceName: metadata-db-b
  replicas: 1
  template:
    spec:
      nodeSelector: { nexoplay/data-slot: "b" }          # un nodo de datos por instancia
      tolerations: [{ key: nexoplay/data, operator: Exists, effect: NoSchedule }]
      containers:
        - name: postgres
          image: postgres:16-alpine
          command: ["/bin/sh", "/scripts/entrypoint.sh"]
          env:
            - { name: BOOTSTRAP, value: standby }         # solo se usa con el directorio de datos vacío
            - { name: UPSTREAM_HOST, value: "metadata-db-a-0.metadata-db-a.nexoplay.svc.cluster.local" }
            # credenciales y contraseña de replicación desde el Secret metadata-db-credentials
          startupProbe:   { exec: { command: [sh, -c, pg_isready ...] }, periodSeconds: 2, failureThreshold: 90 }
          readinessProbe: { exec: { command: [sh, -c, pg_isready ...] }, periodSeconds: 5 }
          livenessProbe:  { exec: { command: [sh, -c, pg_isready ...] }, periodSeconds: 10, failureThreshold: 3 }
          resources: { requests: { cpu: 100m, memory: 128Mi }, limits: { cpu: "1", memory: 512Mi } }
  volumeClaimTemplates:
    - metadata: { name: data }
      spec: { accessModes: [ReadWriteOnce], resources: { requests: { storage: 1Gi } } }
```

Arranque (`failover/db-entrypoint.sh`, extracto):

```sh
if [ ! -s "$PGDATA/PG_VERSION" ] && [ "${BOOTSTRAP:-primary}" = standby ]; then
  pg_basebackup -h "$UPSTREAM_HOST" -U replicator -D "$PGDATA" -R -X stream -C -S "$slot" --checkpoint=fast
fi
exec docker-entrypoint.sh postgres -c cluster_name="$INSTANCE" -c wal_level=replica \
  -c max_wal_senders=5 -c max_replication_slots=5 -c wal_keep_size=128MB -c hot_standby=on \
  -c wal_receiver_status_interval=1s -c wal_sender_timeout=10s
```

- `-R` escribe `standby.signal` y `primary_conninfo`: la instancia arranca como standby y se conecta a la primaria.
- Un directorio de datos que ya existe conserva su rol. Un standby promovido ya no tiene `standby.signal`, así que, si su Pod se reinicia, vuelve como primaria.
- `cluster_name` hace que el standby aparezca con su nombre en `pg_stat_replication` de la primaria.

**Service cliente sin selector:**

```yaml
apiVersion: v1
kind: Service
metadata: { name: metadata-db, namespace: nexoplay }
spec:
  type: ClusterIP
  ports: [{ name: postgres, port: 5432, targetPort: 5432, protocol: TCP }]
```

Un Service con selector `app=metadata-db` mandaría tráfico también al standby. Sin selector, Kubernetes no crea endpoints y el controlador escribe el único EndpointSlice (`metadata-db-primary`, con `endpointslice.kubernetes.io/managed-by: metadata-db-failover.nexoplay`).

### 7.3 Detección y promoción (`failover/controller.mjs`)

El controlador corre en el nodo control-plane, fuera de los nodos de datos que vigila, con estos parámetros (`k8s/partb/failover-controller.yaml`):

```yaml
env:
  - { name: PERIOD_MS, value: "1000" }        # un chequeo por segundo
  - { name: CHECK_TIMEOUT_MS, value: "800" }  # conexión + consulta
  - { name: FAILURE_THRESHOLD, value: "3" }   # fallos seguidos antes del failover
```

En cada ciclo lee los roles del ConfigMap `metadata-db-state` y consulta a las dos instancias:

- **primaria sana** = responde a tiempo y `pg_is_in_recovery()` es `false`. Se registran su LSN y `pg_stat_replication` (estado y retraso del standby);
- **standby sano** = responde y está en recuperación. Se registran el LSN recibido y reproducido y la hora del último commit reproducido.

Con la primaria sana, mantiene el EndpointSlice en su IP (también la corrige si el Pod se reinicia con otra IP). Tras 3 fallos seguidos, **y solo si el standby está sano**, ejecuta el failover en este orden:

```js
await route(null);                                  // 1. ningún cliente nuevo llega a la primaria fallida
await kube("PATCH", `.../statefulsets/${oldPrimary}/scale`,
  { spec: { replicas: 0 } }, "application/merge-patch+json");   // 2. fencing
const result = await promote(pods[newPrimary]);     // 3. SELECT pg_promote(true, 30)
if (!result.promoted || result.recovery) throw ...; //    verifica que salió de recuperación
await route(pods[newPrimary]);                      // 4. EndpointSlice -> nueva primaria
await writeState({ primary: newPrimary, standby: "", previous_primary: oldPrimary, epoch, ... }); // 5.
```

- **El fencing va antes de la promoción.** Si el nodo vuelve, su kubelet ve que el Pod fue borrado y lo termina en lugar de dejarlo funcionar como segunda primaria.
- **Si no hay standby sano**, registra `failover_blocked` y no hace nada.
- **Permisos mínimos.** El Role permite solo: leer Pods, `get/patch` del ConfigMap `metadata-db-state`, `get/create/patch` de EndpointSlices y `get/patch` de `statefulsets/scale`.

### 7.4 Cambio en Streaming

`streaming_service/src/clients/postgres.client.js`:

```js
export const pool = new Pool({
  ...env.postgres,
  max: 10,
  connectionTimeoutMillis: 5000,
  idleTimeoutMillis: 30000,
  query_timeout: Number(process.env.POSTGRES_QUERY_TIMEOUT_MS || 10000),
  keepAlive: true
});
```

Sin `query_timeout`, una consulta en una conexión abierta hacia un host congelado espera a que TCP se rinda (minutos). Con el límite, la consulta falla, `pool.query` descarta esa conexión y la siguiente se abre por el Service, que ya apunta a la nueva primaria. En la Parte B se usa 1,5 s; el valor por omisión (10 s) no cambia el comportamiento en Compose.

### 7.5 Cómo reproducirlo

```bash
docker compose up -d videos-db redis           # MinIO y Redis (la red de datos de Compose)
lab06_reliability/scripts/up.sh                # clúster de 5 nodos + Streaming (Parte A)
lab06_reliability/scripts/up-partb.sh          # Metadata DB primaria + standby, controlador, Streaming -> metadata-db

kubectl -n nexoplay logs -f deploy/metadata-db-failover   # latidos con LSN y retraso de replicación
lab06_reliability/scripts/failover-test.sh     # congela el nodo de la primaria y mide (evidence/failover-*)
lab06_reliability/scripts/rejoin.sh            # reconstruye la antigua primaria como standby (evidence/rejoin-*)
```

`failover-test.sh` falla de inmediato si no hay standby registrado: entre dos pruebas hay que ejecutar `rejoin.sh`.

## 8. Parte B — Evidencia de failover

Todo se ejecutó el 14-12-2026, en el mismo equipo y clúster que §5.6. Hubo tres pruebas: a→b, b→a (después de reconstruir a) y a→b otra vez. Cada carpeta `evidence/failover-*` contiene:

| Archivo | Contenido |
| --- | --- |
| `run.log` | Comandos y marcas de tiempo |
| `before.txt`, `after.txt`, `restored.txt` | Nodos, StatefulSets, Pods, EndpointSlice y ConfigMap de roles antes, después y al restaurar el nodo |
| `roles-before.txt`, `roles-after.txt` | Consultas a cada instancia: `pg_stat_replication`, `pg_is_in_recovery()`, sesiones de clientes |
| `replication-before.txt` | Muestras cada ~1,3 s de filas y LSN en la primaria y en el standby mientras se escribe |
| `controller.jsonl` | Log del controlador (un evento JSON por línea) |
| `writer.jsonl`, `probe.jsonl` | Cada escritura y cada petición al catálogo |
| `rows-new-primary.txt` | Filas de la prueba en la nueva primaria |
| `events.txt` | Eventos de Kubernetes |
| `summary.txt` | El resumen de `summarize_failover.py` |

### 8.1 Antes del fallo: el standby está al día y no atiende

En `failover-20261214T190725Z`:

- **`roles-before.txt`:** la primaria `metadata-db-a` tiene **3 sesiones de clientes** (las conexiones de Streaming y del writer) y el standby `metadata-db-b` aparece `streaming` / `async` en `pg_stat_replication` con `replay_lag` de 0,4 ms. El standby: `pg_is_in_recovery = t`, receptor de WAL `streaming` y **0 sesiones de clientes**.
- **`before.txt`:** el EndpointSlice `metadata-db-primary` contiene **solo** la IP de la primaria (`10.244.1.9`).
- **`replication-before.txt`:** mientras el writer inserta 5 filas/s, el standby alcanza a la primaria en cada muestra. Ejemplo:

```
[19:07:36.582Z] primary rows=8  lsn=0/700F0D8 repl=[metadata-db-b streaming lag_bytes=0 replay_lag=00:00:00.000328]
[19:07:36.764Z] standby rows=9  replay_lsn=0/700F1F0 recovery=t client_sessions=0
[19:07:37.948Z] primary rows=15 lsn=0/700F880 repl=[metadata-db-b streaming lag_bytes=0 replay_lag=00:00:00.000688]
[19:07:38.136Z] standby rows=16 replay_lsn=0/70107F8 recovery=t client_sessions=0
```

El standby muestra a veces una fila más porque se consulta ~0,2 s después que la primaria.

- **`controller.jsonl`:** el controlador registra cada 5 s un `heartbeat` con el LSN de la primaria, el `replay_lsn` del standby y `lag_bytes: 0`.

### 8.2 Línea de tiempo del failover (segundos desde el fallo)

| Evento (`controller.jsonl`) | a→b `190414Z` | b→a `190620Z` | a→b `190725Z` |
| --- | --- | --- | --- |
| Fallo inyectado (`docker pause`) | 19:04:29.367Z | 19:06:34.940Z | 19:07:48.894Z |
| Primer chequeo fallido (`timeout expired`, 800 ms) | +1,060 | +1,512 | +1,599 |
| **Detección** (3.er fallo → `failure_detected`) | **+3,061** | **+3,515** | **+3,603** |
| Ruta retirada + fencing (StatefulSet → 0) | +3,070 / +3,081 | +3,529 / +3,543 | +3,617 / +3,628 |
| Standby promovido (`pg_promote`) | +3,192 (111 ms) | +3,656 (113 ms) | +3,738 (110 ms) |
| **Failover completo** (EndpointSlice → nueva primaria) | **+3,198** | **+3,660** | **+3,742** |

La detección tarda entre 3,1 y 3,6 s según en qué momento del ciclo de 1 s cae el fallo: 3 chequeos de 1 s más el timeout del primero. Una vez detectado el fallo, el cambio de roles tarda **~140 ms** (`takeover_ms` = 137 / 145 / 139).

### 8.3 Impacto en el flujo real del usuario y en las escrituras

| Medida | a→b `190414Z` ¹ | b→a `190620Z` | a→b `190725Z` |
| --- | --- | --- | --- |
| Peticiones al catálogo antes del fallo / fallidas | 138 / 0 | 138 / 0 | 137 / 0 |
| Peticiones después del fallo / fallidas | 229 / 3 | 292 / 27 | 293 / 23 |
| Causas de los fallos | 2× `503`, 1× timeout | 2× `503`, 25× timeout de 3 s | 2× `503`, 21× timeout de 3 s |
| **Catálogo restablecido** (respuesta OK sin fallos posteriores) | **+6,125** | **+6,212** | **+5,338** |
| Escrituras: intentos / confirmadas / fallidas | 198 / 192 / 6 | 201 / 193 / 8 | 197 / 192 / 5 |
| Última escritura confirmada antes del fallo | seq 69, −0,130 s, primaria a | seq 69, −0,111 s, primaria b | seq 69, −0,121 s, primaria a |
| **Primera escritura confirmada después** | seq 76, **+4,190**, ya en b | seq 78, **+4,605**, ya en a | seq 75, **+4,802**, ya en b |

¹ La primera ejecución usó la sonda secuencial de la Parte A: una petición que esperaba 3 s bloqueaba a las siguientes, así que el momento de la restauración se conoce con menos precisión. Desde la segunda, la sonda lanza una petición cada 100 ms sin esperar a la anterior (`CONCURRENT=1`) y las horas se miden cuando llega la respuesta.

**Lectura:**

- **Peticiones en curso con la primaria congelada.** Las consultas que estaban en conexiones ya abiertas hacia ella fallan a los 1,5 s (`query_timeout`) y Streaming responde `503`.
- **Conexiones nuevas antes de la detección.** Las conexiones que se abrieron antes de la detección todavía iban hacia la primaria congelada y esperaron el `connectionTimeoutMillis` de 5 s de Streaming. Como la sonda corta a los 3 s, esas peticiones aparecen como *timeout*. Por eso el catálogo se restablece ~1,6–2,5 s después de que el Service ya apunta a la nueva primaria.
- **Las escrituras vuelven ~0,5–1,1 s después del cambio de ruta.** Entre la nueva ruta y la primera escritura confirmada, el writer recibe `ECONNREFUSED`: es lo que tarda kube-proxy en aplicar el EndpointSlice nuevo en las reglas de iptables.
- **Fuera de esa ventana, nada falló:** 0 fallos en las ~140 peticiones previas a cada fallo y después de la restauración.

### 8.4 Corrección del estado después del failover

| Verificación (`summary.txt`, `rows-new-primary.txt`) | `190414Z` | `190620Z` | `190725Z` |
| --- | --- | --- | --- |
| Escrituras confirmadas al cliente que faltan en la nueva primaria | **0** de 192 | **0** de 193 | **0** de 192 |
| Filas duplicadas | **0** | **0** | **0** |
| Escrituras fallidas (el cliente vio error) presentes en la nueva primaria | 0 de 6 | 0 de 8 | 0 de 5 |
| Primera respuesta del catálogo tras el failover (entrada más nueva) | `…-000085` | `…-000081` | `…-000069` |

- **Frescura.** En las tres pruebas la última escritura confirmada antes del fallo fue la `seq 69`. La primera respuesta del catálogo después del failover muestra esa entrada o una posterior, así que no se sirvieron datos anteriores al fallo.
- **Las escrituras fallidas no quedaron a medias.** Ninguna de las que dieron error quedó escrita: un cliente que reintenta no crea duplicados.
- **Límite de la garantía.** Con replicación asíncrona no se puede asegurar pérdida cero. Lo que se pierde en el peor caso es el retraso de replicación, que se midió en 0 bytes y < 1 ms con esta carga (§9.1).

### 8.5 Restauración del sistema y ausencia de failback

| Paso | Resultado |
| --- | --- |
| `docker unpause` del nodo caído (`run.log`) | El nodo vuelve a `Ready` y la antigua primaria **no** vuelve a atender: su StatefulSet quedó en `0/0` y el kubelet termina el Pod (en `events.txt`: `SuccessfulDelete` del Pod y `Killing ... Stopping container postgres` al volver el nodo). Los roles nuevos se mantienen (`restored.txt`). |
| `scripts/rejoin.sh` (`evidence/rejoin-*`) | Borra el volumen de la antigua primaria (su historia divergió de la nueva línea de tiempo), la clona desde la nueva primaria y la registra como standby. Tarda **5,9 / 7,3 / 5,5 s**. Después, `pg_stat_replication` de la nueva primaria la muestra `streaming` con 0 bytes de retraso. |
| Estado final | `metadata-db-b` primaria y `metadata-db-a` standby (`epoch` 4). No hay failback automático: volver a los roles originales sería otro failover controlado. |

**Recursos del spare** (`resources-20261214T190922Z.txt`, consumo sin carga de escritura):

- **Standby:** 12 mCPU y 87 MiB; **primaria:** 13 mCPU y 144 MiB.
- **Disco:** el spare ocupa un segundo volumen de 1 GiB con una copia completa de los datos y un nodo dedicado.

## 9. Parte B — Discusión y recomendaciones

### 9.1 Limitaciones

- **El controlador es único.** Si se cae, el servicio sigue funcionando, pero no habría failover hasta que el Deployment lo recree en el control plane. Si cae el control plane, tampoco. Una versión robusta usaría dos réplicas con elección de líder (`Lease`) o un operador probado (CloudNativePG, Patroni).
- **El fencing es lógico, no físico.** Mientras el nodo está congelado, la antigua primaria sigue existiendo. Lo que impide que reciba tráfico es que se quitó del Service y que su StatefulSet quedó en 0. Un cliente con una conexión directa abierta podría escribirle al volver el nodo y antes de que el kubelet la termine (en la prueba fueron ~0,1 s y ningún cliente lo hizo). En kind no hay STONITH real.
- **La replicación es asíncrona.** Cero pérdidas *observadas* no es lo mismo que cero pérdidas *garantizadas*. Con `synchronous_standby_names` y `synchronous_commit=remote_apply` el RPO sería 0, a cambio de más latencia de escritura y de que la primaria se bloquee si el standby cae.
- **Hay un compromiso entre detección rápida y falsos failovers.** El umbral de ~3 s hace que un reinicio normal de la primaria que dure más que eso (un liveness restart o borrar su Pod como en la Parte A) dispare un failover innecesario. Un umbral mayor reduce ese riesgo pero alarga la interrupción.
- **Los timeouts de los clientes dominan la interrupción.** El failover termina en ~3,7 s, pero el catálogo vuelve en ~5,3–6,2 s por el `connectionTimeoutMillis` de 5 s de Streaming y el retraso de kube-proxy.
- **El entorno es un solo equipo.** Los 5 nodos kind son contenedores del mismo Docker Desktop: la falla de un nodo se simula con `docker pause`, y la caída del equipo se lleva todo. Además son solo 3 ejecuciones.
- **Las escrituras son sintéticas.** Las hace `writer.mjs` con el mismo `INSERT` que publicaría Processing, pero no pasan por su API. El NexoPlay completo de Compose sigue usando su propio `metadataba-db`.
- **El controlador usa el superusuario de PostgreSQL** para los chequeos y `pg_promote()`. Bastaría un rol con `pg_monitor` y permiso de ejecutar `pg_promote`.

### 9.2 Recomendaciones para otros equipos

1. **Elegir para la Parte B un componente donde el self-healing de Kubernetes no alcance:** con estado y con almacenamiento local al nodo, o con un rol único (un solo escritor o consumidor). Con un servicio sin estado, la Parte B no se distingue de "tener 2 réplicas".
2. **Medir desde el cliente, con una sonda concurrente, y usar la hora en que llega la respuesta.** Nuestra primera prueba con sonda secuencial ocultó cuándo volvió realmente el servicio. Además, el failover "interno" (3,7 s) no es lo que ve el usuario (5,3–6,2 s).
3. **Aislar a la primaria antes de promover y probar qué pasa cuando el nodo vuelve.** El fencing es lo que evita tener dos primarias, y solo se comprueba restaurando el nodo.
4. **Acotar los timeouts del cliente** (consulta, conexión, keep-alive). Sin `query_timeout`, Streaming habría quedado esperando a un host congelado aunque el failover hubiera terminado. Bajar `connectionTimeoutMillis` (hoy 5 s) acortaría aún más la interrupción.
5. **Registrar cada escritura confirmada y compararla contra la nueva primaria.** Así "no se perdieron datos" pasa de afirmación a medición, y se distinguen las escrituras fallidas de las perdidas.
