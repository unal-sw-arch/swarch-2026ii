# Laboratorio 6: Reliability

![Prometeo](../diagrams/Prometeo_banner.png)

> **Estado del documento.** Las Partes A y B están implementadas y verificadas.
> Las secciones 2.1 y 3 a 5 documentan el clúster Kubernetes `kind` y su
> evidencia del 2026-12-15 (UTC); las secciones 6 a 9 documentan tres corridas
> con carga del Cold Spare de `reports` y una verificación en Linux sin carga.

---

# 1. Team information

**Equipo:** 3-D-Prometeo

**Integrantes:**

- Daniel Aguilar Castro
- Omar Chaparro Flechas
- Baruj Vladimir Ramirez Escalante
- David Alejandro Herrera Novoa
- Cristian Camilo Castillo Meneses

**Proyecto:** Prometeo, un sistema de operación y administración de restaurante
que corre en la red local del establecimiento: servicios C++/Drogon por dominio
detrás de un gateway NGINX, PostgreSQL por dominio, MongoDB para reportes y
RabbitMQ para los eventos entre servicios.

**Patrón de redundancia seleccionado (Parte B):** Cold Spare del servicio
`reports`.

---

# 2. Architectural views

## 2.1 Vista A — Cluster (Parte A)

El clúster `kind` `prometeo-lab06` tiene un nodo `control-plane` y dos
`worker`. El Deployment `operation` mantiene dos Pods activos con la etiqueta
`app.kubernetes.io/name=operation`; el Service `operation` los selecciona y los
expone por NodePort. Cada Pod se conecta por TLS `verify-full` al Service
`postgres`, que apunta al Pod único de PostgreSQL.

```mermaid
flowchart LR
    Client["Cliente externo<br/>curl · 127.0.0.1:18080"] -->|HTTPS · mapeo al puerto 30080| SVC
    subgraph Cluster["Clúster kind prometeo-lab06 · Kubernetes v1.34.0"]
        subgraph CP["Nodo control-plane"]
            CTRL["Controlador de Deployment"]
            Probe["Cliente interno<br/>curl desde el nodo"]
        end
        subgraph NS["namespace prometeo-lab06"]
            DEP["Deployment operation<br/>2 réplicas"]
            SVC["Service operation<br/>NodePort :30080 · ClusterIP :8080<br/>selector: app.kubernetes.io/name=operation"]
            PGS["Service postgres · ClusterIP :5432<br/>selector: app.kubernetes.io/name=postgres"]
        end
        subgraph W1["Nodo worker"]
            P1["Pod operation<br/>app.kubernetes.io/name=operation"]
        end
        subgraph W2["Nodo worker2"]
            P2["Pod operation<br/>app.kubernetes.io/name=operation"]
            PG["Pod postgres<br/>app.kubernetes.io/name=postgres"]
        end
        CTRL --> DEP
        Probe -->|HTTPS vía ClusterIP :8080| SVC
        DEP -.->|gestiona| P1 & P2
        SVC -->|HTTPS :8080| P1 & P2
        P1 & P2 -->|TLS verify-full| PGS
        PGS -->|TLS :5432| PG
    end
```

La ubicación de los Pods corresponde a la corrida registrada. El diagrama
también está disponible en [PNG](../diagrams/lab06_vista_a_cluster.png).

## 2.2 Vista B — Redundancia (Parte B)

El activo `reports` atiende las métricas del administrador. El repuesto
`reports-spare` existe pero está apagado. Un monitor externo hace Ping/Echo por
el gateway y, al detectar la caída, arranca el repuesto. El repuesto se une a
las mismas redes con el alias `reports`, el gateway lo encuentra al volver a
resolver el nombre y la cola durable le entrega los `order.closed` acumulados.

```mermaid
flowchart LR
    Admin[Cliente administrativo] -->|HTTPS :8443<br/>/api/v1/reports| G[api_gateway NGINX<br/>upstream reports_pool<br/>server reports:8080 resolve]
    Mesero[Cliente operativo] -->|HTTPS cobro| G
    G -->|HTTPS alias reports| A[reports<br/>ACTIVO]
    G -.->|tras el failover| S[reports-spare<br/>REPUESTO FRÍO<br/>creado y apagado]
    M[monitor.py<br/>detector de fallas] -->|Ping/Echo cada 2 s<br/>/api/v1/reports/health| G
    M ==>|3 fallos: docker compose up reports-spare| S
    G -->|HTTPS| O[operation x3]
    O -->|order.closed persistente| Q[(RabbitMQ<br/>cola durable<br/>prometeo.reports.operation.q)]
    Q -->|consume y confirma| A
    Q -.->|eventos acumulados| S
    A --> DB[(MongoDB<br/>prometeo_reports)]
    S -.-> DB
    style S fill:#fde7c8,stroke:#d9822b,stroke-dasharray: 5 5
    style M fill:#e3eefc,stroke:#3b6db3
```

Las líneas punteadas solo existen después de la falla. La operación protegida
es la consulta de métricas del administrador; el cobro no depende de
`reports` y sigue durante todo el incidente.

La vista exportada a PNG para el PDF es
[`diagrams/lab06_vista_b_cold_spare.png`](../diagrams/lab06_vista_b_cold_spare.png).

---

# 3. Part A — Pattern and implemented cluster type

**Patrón:** Cluster Pattern. Varias instancias gestionadas por Kubernetes
funcionan como un solo servicio lógico.
**Tipo implementado:** **Active/Active**.

Las dos réplicas de `operation` están activas al mismo tiempo y reciben tráfico
a través del Service: se observaron respuestas HTTP 200 de ambos Pods
([traza de enrutamiento](evidence/part-a/routing.txt)). El controlador del
Deployment mantiene el número de réplicas, el scheduler asigna los Pods a
nodos y el Service enruta a los endpoints disponibles. Los pedidos, los
replays DPoP y las versiones viven en PostgreSQL; ambas réplicas usan la misma
base.

Se elige Active/Active porque la meta de la Parte A es disponibilidad y
recuperación automática del servicio `operation`: con dos réplicas activas, el
borrado de un Pod no deja una ventana sin capacidad y Kubernetes repone el
Pod sin esperar a un detector externo. No se elige Active/Passive porque
duplicaría el proceso en espera y añadiría el tiempo de conmutación; no se elige
High Performance porque el laboratorio no busca aumentar el rendimiento con
más réplicas, sino demostrar tolerancia a fallos, self-healing y continuidad
del servicio.

**Tácticas:** replicación activa dentro del Deployment, detección de
disponibilidad con probes HTTPS a `/health`, preferencia por distribuir Pods
entre nodos mediante `topologySpreadConstraints`, Service como entrada estable y
estrategia de despliegue gradual (`maxUnavailable: 0`). La diferencia frente a
la Parte B es que aquí el orquestador reinicia o reemplaza una réplica del
mismo servicio; el Cold Spare tiene un repuesto distinto, creado apagado, que
activa un monitor externo.

# 4. Part A — Implementation

## 4.1 Pasos y archivos

| Paso | Archivo | Cambio |
| :--- | :--- | :--- |
| 1 | [`infrastructure/kubernetes/lab06/kind-config.yaml`](../infrastructure/kubernetes/lab06/kind-config.yaml) | Clúster `kind` `prometeo-lab06` con un `control-plane`, dos `worker` y mapeo de `127.0.0.1:18080` al NodePort `30080` |
| 2 | [`infrastructure/kubernetes/lab06/namespace.yaml`](../infrastructure/kubernetes/lab06/namespace.yaml) | Namespace `prometeo-lab06` |
| 3 | [`infrastructure/kubernetes/lab06/create-secrets.sh`](../infrastructure/kubernetes/lab06/create-secrets.sh) | Crea cinco Secrets desde `.local` sin versionar valores |
| 4 | [`infrastructure/kubernetes/lab06/postgres.yaml`](../infrastructure/kubernetes/lab06/postgres.yaml) | Deployment y Service `postgres` con TLS y migraciones |
| 5 | [`infrastructure/kubernetes/lab06/operation.yaml`](../infrastructure/kubernetes/lab06/operation.yaml) | Deployment `operation` de 2 réplicas y Service NodePort `30080` |
| 6 | [`laboratory_06/evidence/part-a/`](evidence/part-a/) | Evidencia cruda de clúster, PostgreSQL, operación, self-healing, escalado y continuidad |

Preparación local, creación del clúster y carga de imágenes:

```bash
python3 -B scripts/local/prepare_dev.py \
    --host prometeo --host 127.0.0.1 --enable-development-fixtures
kind create cluster --name prometeo-lab06 \
    --config infrastructure/kubernetes/lab06/kind-config.yaml --wait 180s
docker build -t prometeo-operation:lab06 services/operation
docker build -t prometeo-postgres:lab06 -f database/postgres/Dockerfile .
kind load docker-image prometeo-operation:lab06 --name prometeo-lab06
kind load docker-image prometeo-postgres:lab06 --name prometeo-lab06
kubectl apply -f infrastructure/kubernetes/lab06/namespace.yaml
bash infrastructure/kubernetes/lab06/create-secrets.sh
kubectl apply -f infrastructure/kubernetes/lab06/postgres.yaml
kubectl apply -f infrastructure/kubernetes/lab06/operation.yaml
```

El procedimiento completo y las verificaciones están en
[`infrastructure/kubernetes/lab06/README.md`](../infrastructure/kubernetes/lab06/README.md).

## 4.2 Manifiestos, imágenes, labels, recursos y probes

| Elemento | Configuración implementada |
| :--- | :--- |
| Clúster | `kind` v0.30.0; Kubernetes v1.34.0; nodos `prometeo-lab06-control-plane`, `prometeo-lab06-worker` y `prometeo-lab06-worker2` |
| Namespace | `prometeo-lab06` |
| Imágenes | `prometeo-operation:lab06` (etiqueta local de `prometeologin-operation:latest`) y `prometeo-postgres:lab06` (etiqueta local de `prometeologin-postgres:latest`), cargadas en los tres nodos con `kind load docker-image` |
| Secrets | `postgres-credentials`, `operation-credentials`, `postgres-tls`, `operation-tls`, `operation-jwt`; creados desde `.local` con `create-secrets.sh` |
| PostgreSQL | Deployment `postgres` de 1 réplica; `Service postgres` ClusterIP `5432`; `emptyDir` en `/var/lib/postgresql/data`; TLS en `/run/tls_source`; wrapper que valida certificado/CA y aplica migraciones; Secret de entorno con las credenciales de los tres dominios |
| Labels y selectors | `app.kubernetes.io/name: operation` en Deployment, Pods y selector del Service; `app.kubernetes.io/name: postgres` en PostgreSQL y su Service; además `app.kubernetes.io/part-of: prometeo` y `lab: lab06` |
| Deployment `operation` | `replicas: 2`; `RollingUpdate` con `maxUnavailable: 0` y `maxSurge: 1`; `topologySpreadConstraints` por `kubernetes.io/hostname` con `maxSkew: 1` y `ScheduleAnyway`; `fsGroup: 10001`; montajes TLS `/run/tls` y JWT `/run/jwt` con modo `0440` |
| Service `operation` | `NodePort`; `port: 8080`, `targetPort: 8080`, `nodePort: 30080`; selector `app.kubernetes.io/name: operation`; publicado en el host como `127.0.0.1:18080` |
| Recursos | Ambos contenedores: requests `100m` CPU y `128Mi` memoria; limits `500m` CPU y `512Mi` memoria |
| Probes `operation` | Readiness y liveness `httpGet` HTTPS `/health` en el puerto `8080`; readiness `initialDelaySeconds: 3`, `periodSeconds: 5`; liveness `initialDelaySeconds: 10`, `periodSeconds: 10`; `timeoutSeconds: 3`, `failureThreshold: 3` |
| Probes `postgres` | Readiness y liveness `exec pg_isready -h 127.0.0.1 -p 5432`; readiness cada 5 s y liveness cada 10 s |

`operation` recibe por `envFrom` el Secret `operation-credentials` con
`OPERATION_DATABASE_URL` (`host=postgres ... sslmode=verify-full
sslrootcert=/run/tls/ca.crt`), `JWT_KEY_ID`, `JWT_ISSUER` y
`PUBLIC_API_ORIGIN`. Las variables de RabbitMQ se omiten en esta Parte A, por
lo que los consumidores y el publicador de eventos quedan deshabilitados sin
impedir el arranque HTTPS.

# 5. Part A — Evidence

Todas las mediciones se capturaron el **2026-12-15 (UTC)** en el clúster
`kind` local. Los archivos crudos están en
[`evidence/part-a/`](evidence/part-a/).

| Evidencia | Resultado medido | Archivo |
| :--- | :--- | :--- |
| Clúster y nodos | 3 nodos `Ready` con Kubernetes v1.34.0; imágenes `prometeo-operation:lab06` y `prometeo-postgres:lab06` presentes en los nodos | [`cluster.txt`](evidence/part-a/cluster.txt) |
| PostgreSQL en el clúster | Pod `postgres` `1/1 Running`; `Service postgres` con endpoint `10.244.1.2:5432`; `SHOW ssl` = `on`; conexión `verify-full` como `prometeo_operation_service` por TLSv1.3; bases `prometeo_identity`, `prometeo_catalog` y `prometeo_operation`; 7 migraciones (`0001` a `0007`) aplicadas a las `00:04:54` UTC | [`postgres.txt`](evidence/part-a/postgres.txt) |
| `operation` y Service | Deployment `2/2` con dos Pods en `worker` y `worker2`; `Service operation` NodePort con dos endpoints; `/health` por HTTPS devuelve `200` y `{"database":"ok","status":"ok"}` | [`operation.txt`](evidence/part-a/operation.txt) |
| Reparto de peticiones | 20 conexiones nuevas a `/health` por el ClusterIP, con TLS verificado: **20/20 HTTP 200**, 8 atendidas por el Pod de `worker2` y 12 por el de `worker`. Se correlacionó cada respuesta con el destino en `conntrack` por puerto de origen | [`routing.txt`](evidence/part-a/routing.txt) |
| Self-healing | Se borró el Pod `operation-65fffbdb9f-h926c` a las `00:07:55` UTC; el Deployment creó el reemplazo `operation-65fffbdb9f-g6x4c` y quedó `Ready` en **7,593 s**; el Deployment volvió a `2/2` | [`self-healing.txt`](evidence/part-a/self-healing.txt) |
| Escalado | Escalar de 2 a 3 réplicas tardó **7,522 s** hasta `3/3` y tres endpoints; volver a 2 dejó el Deployment `2/2` y los endpoints bajaron a dos tras la terminación del Pod retirado | [`scaling.txt`](evidence/part-a/scaling.txt) |
| Continuidad | Cliente HTTPS cada 0,1 s durante 20 s a través del NodePort; se borró un Pod en `t=5,05 s`: **200/200 peticiones exitosas, 0 fallidas**, brecha máxima entre éxitos **0,148 s**, latencia mediana 10,55 ms y p95 12,12 ms (máx. 23,91 ms); el Pod reemplazado quedó `Running` y el Service actualizó sus endpoints | [`continuity.txt`](evidence/part-a/continuity.txt) |

Las pruebas de self-healing, escalado y continuidad se hicieron contra el mismo
Service NodePort, con verificación TLS usando la CA de `operation` y el nombre
`operation`. El Pod borrado se retiró de los endpoints mientras el otro Pod
siguió respondiendo, y el Deployment repuso la segunda réplica sin intervención
manual. La prueba de continuidad cubre peticiones a `/health`, que consulta
PostgreSQL. No mide pedidos, cobros ni la caída de un nodo.

La liveness y la readiness de `operation` usan `/health`, que también consulta
PostgreSQL. Si PostgreSQL cae, la readiness saca los Pods del Service, que es
lo esperado, pero la liveness también falla y Kubernetes reinicia los Pods en
bucle aunque el proceso esté sano. En estas pruebas PostgreSQL nunca cayó. La
corrección recomendada es una liveness `tcpSocket` al puerto `8080`, dejando
`/health` solo para la readiness.

PostgreSQL tiene una sola réplica y usa `emptyDir`: si se recrea su Pod, se
pierden los datos y se repite la inicialización. Ambos Pods de `operation`
dependen de esa instancia. Los tres nodos de `kind` comparten un host y en
esta parte no se despliegan identidad, gateway ni RabbitMQ.

---

# 6. Part B — Pattern and six-part quality scenario

**Patrón:** Cold Spare. **Táctica:** Redundant Spare, con Ping/Echo
(detección) y Reconfiguration (el tráfico pasa al repuesto).

**Por qué Cold Spare.** `reports` solo atiende las métricas del administrador.
Su caída no detiene los cobros, así que unos segundos sin reportes son
tolerables y no justifican mantener otra instancia encendida todo el tiempo.
El repuesto apagado no consume recursos mientras el activo funciona, y no
necesita copiar estado antes de la falla: las ventas viven en MongoDB y los
eventos `order.closed` esperan en la cola durable de RabbitMQ hasta que el
repuesto arranca y los procesa sin duplicarlos. El costo es una ventana sin
reportes mientras el monitor detecta la falla y el repuesto arranca, y una
vuelta manual al activo original.

| Elemento | Escenario |
| :--- | :--- |
| **Source** | Falla de software: el proceso de reportes termina de forma inesperada. |
| **Stimulus** | El servicio `reports` activo se cae mientras los meseros cierran pedidos y el administrador consulta métricas. |
| **Artifact** | El servicio de reportes (`reports`). |
| **Environment** | Operación normal con cobros continuos (150 ciclos de pedido y cobro con 2 clientes concurrentes). |
| **Response** | Un monitor consulta `/api/v1/reports/health` cada 2 s. Tras 3 fallos seguidos arranca `reports-spare`, que estaba creado pero apagado, con el mismo alias de red `reports` y el mismo certificado. El gateway vuelve a resolver el nombre y le envía el tráfico. Al arrancar, el repuesto consume los `order.closed` acumulados en la cola durable. |
| **Response measure** | Reportes disponibles otra vez en **≤ 30 s** desde la caída. **0 cobros fallidos** durante el incidente. **0 ventas perdidas**: los pedidos cerrados en PostgreSQL y las ventas en MongoDB coinciden en **≤ 60 s** después de restaurar el servicio. |

**Diferencia con tener varios Pods.** En la Parte A, Kubernetes reemplaza un
Pod borrado por otro igual porque el Deployment declara un número de réplicas.
Aquí el repuesto es una instancia distinta que **no corre** antes de la falla,
y la activa un detector externo según una regla explícita (3 fallos de
transporte, 502 o 504). No hay reinicio del activo: el activo caído queda
detenido hasta la vuelta manual.

---

# 7. Part B — Implementation

## 7.1 Estado antes de la falla

| Componente | Estado | Evidencia |
| :--- | :--- | :--- |
| `reports` (activo) | En ejecución, atiende `/api/v1/reports/*` y consume la cola | `states-before.txt`: `reports running` |
| `reports-spare` (repuesto) | Creado y apagado: no hay proceso, no aparece en `docker stats` | `states-before.txt`: `reports-spare created`/`exited`; ausente en `stats-before.txt` |
| Estado de negocio | En MongoDB (`sales`, `daily`) y en la cola durable; el repuesto no necesita copia previa | `compare.jsonl` |

## 7.2 Archivos

| Archivo | Cambio |
| :--- | :--- |
| [`docker-compose.yml`](../docker-compose.yml) | Servicio `reports-spare` con perfil `cold-spare`, mismo build, entorno, volúmenes y usuario que `reports`, y alias `reports` en `private_api`, `analytics` y `messaging`; sin puertos ni `restart` |
| [`api_gateway/default.conf.template`](../api_gateway/default.conf.template) | `upstream reports_pool { zone reports_pool 64k; server reports:8080 resolve; }` y `proxy_pass https://reports_pool` |
| [`laboratory_06/cold_spare/monitor.py`](cold_spare/monitor.py) | Detector y disparador (`prepare`, `watch`, `status`, `failback`) |
| [`laboratory_06/cold_spare/reports_probe.py`](cold_spare/reports_probe.py) | Flujo de usuario: el administrador consulta `GET /api/v1/reports/summary` cada segundo con DPoP |
| [`laboratory_06/cold_spare/compare_sales.py`](cold_spare/compare_sales.py) | Corrección del estado: ids de pedidos cerrados en PostgreSQL contra `_id` de ventas en MongoDB |
| [`laboratory_06/cold_spare/run_failover.sh`](cold_spare/run_failover.sh) | Prueba controlada completa: carga, inyección, cola, convergencia y estados |
| [`laboratory_06/cold_spare/summarize_runs.py`](cold_spare/summarize_runs.py) | Tabla de medidas a partir de los JSONL |
| [`docs/arquitectura/decisiones/0008_cold_spare_reports_lab06.md`](../docs/arquitectura/decisiones/0008_cold_spare_reports_lab06.md) | Decisión de arquitectura |

Extracto de Compose:

```yaml
  reports-spare:
    build:
      context: ./services/reports
    profiles:
      - cold-spare
    # mismo user, environment, env_file y volumes que reports
    networks:
      private_api:
        aliases:
          - reports
      analytics:
        aliases:
          - reports
      messaging:
        aliases:
          - reports
```

## 7.3 Detección y activación

- `monitor.py watch` hace `GET /api/v1/reports/health` por el gateway cada 2 s
  con un timeout de 2 s.
- Un fallo de transporte, un 502 o un 504 cuentan como fallo. Con 3 seguidos
  ejecuta:

  ```bash
  docker compose --profile cold-spare up --detach --no-deps --no-build --no-recreate reports-spare
  ```

- Un 503 **no** dispara el failover: significa que el proceso responde pero
  MongoDB no, y el repuesto también respondería 503.
- Después de activar el repuesto, el monitor sigue consultando hasta recibir
  200 (o falla tras 120 s).
- El monitor corre fuera del stack, en el contenedor de herramientas del Lab 5,
  para que ningún servicio reciba el socket de Docker.

**Automático y manual.** La detección y la activación del repuesto son
automáticas: las hace `monitor.py watch` sin intervención. Son manuales la
preparación (`prepare`, una vez) y la vuelta al activo (`failback`).

## 7.4 Vuelta al activo (manual)

`monitor.py failback` arranca `reports`, espera 200 y detiene `reports-spare`,
que vuelve a quedar inactivo (`exited`) para la siguiente prueba. No hay vuelta
automática. Mientras ambos corren, el DNS devuelve las dos IP y los dos
consumen la cola compitiendo; el upsert por id de venta evita duplicados.

## 7.5 Cómo reproducir

Desde la raíz de Prometeo en el servidor Linux, con el stack levantado con
fixtures de desarrollo (`admin`/`admin`):

```bash
tools() { laboratory_05/environment/lab05-docker.sh shell -c "$*"; }
tools python3 -B laboratory_06/cold_spare/monitor.py prepare
PROMETEO_LAB05_ADMIN_PASSWORD=admin tools bash laboratory_06/cold_spare/run_failover.sh \
    --delay 20 --duration 90 --wait 60 --load-cycles 150
tools python3 -B laboratory_06/cold_spare/monitor.py failback
tools python3 -B laboratory_06/cold_spare/summarize_runs.py \
    --bundle-to laboratory_06/evidence .local/lab06/run-*
```

Cada corrida deja su evidencia en `.local/lab06/run-<fecha>/`, un archivo por
fuente. Para publicarla, `summarize_runs.py --bundle-to laboratory_06/evidence`
la agrupa en un archivo único por corrida, con una sección `=== fuente ===` por
archivo original. Las tres corridas de este documento están en
[`evidence/`](evidence/); las referencias a `states-before.txt`,
`monitor.jsonl` y demás son secciones de esos archivos.

---

# 8. Part B — Failover evidence

## 8.1 Entorno

| Elemento | Valor |
| :--- | :--- |
| Máquina | Docker Desktop 28.5.1 sobre Windows (VM Linux WSL2), 8 CPU y 9,3 GB asignados |
| Ejecución | Contenedor de herramientas del Lab 5 con el socket de Docker; copia Linux del repositorio con los cambios de esta rama |
| Stack | Compose completo, 3 réplicas de `operation`, proyecto `prometeolab06` |
| Carga | `laboratory_05/smoke_load_balancer.py`: 150 ciclos (crear pedido, lote de 3 productos y cobro en efectivo) con 2 clientes |
| Sonda | Administrador consultando `GET /api/v1/reports/summary?hallId=1` cada segundo durante 90 s |
| Falla | `docker kill --signal KILL` del contenedor `reports` activo, 20 s después de empezar |

No es el servidor de mediciones del Lab 5: los tiempos dependen de esta
máquina.

## 8.2 Resultados

Los tiempos se cuentan desde la inyección de la falla.

| Corrida | Falla inyectada (UTC) | Detección (s) | Repuesto corriendo (s) | Primer 200 del monitor (s) | Primer 200 de la sonda (s) | Consultas fallidas | Interrupción (s) | Cola máx. | Convergencia (s) | Ventas Mongo/PostgreSQL | Cobros |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| [run-20261214-032619](evidence/run-20261214-032619.txt) | 2026-12-14T03:26:44.381Z | 11.2 | 12.9 | 19.0 | 20.2 | 4/70 | 19.258 | 63 | 3.524 | 150/150 | 150/150 ciclos |
| [run-20261214-032818](evidence/run-20261214-032818.txt) | 2026-12-14T03:28:41.789Z | 10.9 | 13.0 | 19.1 | 18.8 | 3/70 | 13.149 | 48 | 3.301 | 150/150 | 150/150 ciclos |
| [run-20261214-033016](evidence/run-20261214-033016.txt) | 2026-12-14T03:30:40.203Z | 10.8 | 12.5 | 18.6 | 19.0 | 3/70 | 13.287 | 55 | 3.701 | 150/150 | 150/150 ciclos |

- **Detección:** hasta el evento `fault_detected` del monitor.
- **Repuesto corriendo:** hasta que termina `docker compose up` del repuesto.
- **Primer 200:** primera respuesta correcta de `/health` (monitor) o del
  resumen del administrador (sonda) después de la falla.
- **Interrupción:** la más larga entre una consulta fallida de la sonda y la
  siguiente correcta.
- **Cola máx.:** mensajes sin consumidor en `prometeo.reports.operation.q`,
  muestreados cada 2 s (`queue.jsonl`).
- **Convergencia:** desde la restauración hasta que los pedidos cerrados en
  PostgreSQL coinciden con las ventas en MongoDB.
- **Ventas:** comparación final de toda la ventana de la corrida.

## 8.3 Comparación con la medida de respuesta

| Meta | Resultado en las 3 corridas | ¿Se cumple? |
| :--- | :--- | :--- |
| Reportes otra vez disponibles en ≤ 30 s | Primer 200 entre 18,6 y 20,2 s | Sí |
| 0 cobros fallidos | 450 de 450 ciclos con 201/200/200 | Sí |
| 0 ventas perdidas | 150 de 150 en cada corrida; sin ids faltantes ni sobrantes | Sí |
| Convergencia en ≤ 60 s | Entre 3,3 y 3,7 s | Sí |

## 8.4 Línea de tiempo de una corrida

Corrida [`run-20261214-032619`](evidence/run-20261214-032619.txt), secciones
`monitor.jsonl`, `queue.jsonl`, `injection.jsonl` y `failback.jsonl`:

| Hora UTC | Evento |
| :--- | :--- |
| 03:26:24.823 | `baseline`: `reports` en ejecución, `reports-spare` apagado (`exited`) |
| 03:26:42.314 | Cola: 1 mensaje, 1 consumidor |
| 03:26:44.381 | **Falla inyectada** (SIGKILL al activo) |
| 03:26:47.550 | Primer Ping/Echo fallido (timeout de 2 s) |
| 03:26:48.923 | Cola: 23 mensajes, **0 consumidores** |
| 03:26:53.387 | Cola: 63 mensajes, 0 consumidores |
| 03:26:55.568 | **Falla detectada** (3 fallos seguidos) y arranque del repuesto |
| 03:26:57.263 | Repuesto en ejecución |
| 03:27:00.782 | Cola: 0 mensajes, 1 consumidor (el repuesto vació la cola) |
| 03:27:03.370 | **Primer 200** de `/api/v1/reports/health` |
| 03:28:05.523 | Vuelta manual al activo: 200 en 1,1 s y repuesto detenido en 2,7 s |

## 8.5 Recursos del repuesto

| Momento | `reports-spare` en `docker stats` |
| :--- | :--- |
| Antes de la falla | No aparece: el contenedor no corre (`stats-before.txt`) |
| Después del failover | 0,10 % de CPU y 5,1 MiB de memoria (`stats-after.txt`) |

## 8.6 Corrida de verificación en el servidor Linux

Se repitió el failover en el servidor Linux del laboratorio, con el stack
Compose aislado en el proyecto `prometeolab06p3` y sin ciclos de carga
(`--load-cycles 0`), para capturar los logs de arranque del repuesto. La
evidencia completa está en
[`run-20261215-001128.txt`](evidence/run-20261215-001128.txt).

| Medida | Valor |
| :--- | :--- |
| Falla inyectada (UTC) | `2026-12-15T00:11:50.620Z` |
| Detección / repuesto corriendo | 10,4 s / 10,7 s |
| Primer 200 del monitor / de la sonda | 12,7 s / 12,4 s |
| Consultas fallidas / interrupción | 2/77 / 7,06 s |
| Estado de ventas | 0 pedidos y 0 ventas (sin carga); no se midió convergencia con trabajo pendiente |
| Vuelta manual al activo | Primer HTTP 200 a las `00:13:28.271Z`; `reports running` y `reports-spare exited` a las `00:13:29.564Z` |

El contenedor `reports-spare` arrancó a las `00:12:01.178Z` (inicio registrado
por Docker). El arranque se acredita con `monitor.jsonl`: el monitor confirmó
la activación a las `00:12:01.357Z` y recibió HTTP 200 del gateway a las
`00:12:03.362Z`. `spare-logs.txt` contiene mensajes `shutdownWrite` de
Drogon (`errno=107`), sin un desglose de la inicialización de TLS, MongoDB o
AMQP. La vuelta manual quedó registrada en `failback.jsonl`.

---

# 9. Part B — Discussion and recommendations

## 9.1 Hallazgos

- **La detección tarda unos 11 s, no los 6 s previstos.** Con el activo muerto,
  el gateway espera hasta `proxy_connect_timeout 5s` al intentar conectar con
  la IP caída, así que cada Ping/Echo agota su timeout de 2 s. Con el intervalo
  de 2 s, cada intento ocupa unos 4 s.
- **En las tres corridas con carga, del arranque del repuesto al primer 200
  del monitor pasan unos 6 s.** Influyen la
  re-resolución DNS del gateway (`resolver 127.0.0.11 valid=10s`) más el
  arranque de Drogon.
- **La cola cumple su papel.** Entre 48 y 63 `order.closed` quedaron sin
  consumidor durante la ventana y el repuesto los procesó en unos 3 s, sin
  pérdidas ni duplicados.
- **Los cobros no se enteraron.** Los 450 ciclos terminaron con 201/200/200,
  porque `operation` solo publica el evento y nunca espera a `reports`.

## 9.2 Limitaciones

- La vuelta al activo es manual y el monitor vigila un solo failover por
  ejecución.
- El monitor es un punto único de falla y usa el socket de Docker, que da
  control total del daemon: solo en máquinas de laboratorio.
- Si MongoDB y `reports` caen a la vez, el repuesto arranca pero responde 503;
  el monitor no lo activa ante 503 por diseño.
- La cola no tiene `x-max-length`: una caída larga la hace crecer sin límite.
- Las tres mediciones con carga se hicieron en Docker Desktop sobre Windows.
  En ese entorno, `verify_network_segmentation.py` marca como
  fallidas las rutas bloqueadas que responden `EAI_NODATA` (DNS -5) en lugar de
  `EAI_NONAME`; las 38 comprobaciones restantes pasan, incluidas las de
  `reports-spare` sirviendo como `reports`.

## 9.3 Recomendaciones para otros equipos

1. **Usen el mismo nombre de red para el activo y el repuesto, y un upstream
   con `resolve`.** Así el failover no exige cambiar certificados, URL ni
   reiniciar el proxy: basta con arrancar el repuesto.
2. **Pongan una cola durable entre productor y consumidor antes de elegir un
   repuesto frío.** Si el componente que cae no guarda estado propio y sus
   entradas esperan en la cola, el repuesto no necesita sincronización previa
   y la pérdida de trabajo es cero.
3. **Distingan "el proceso no responde" de "su dependencia no responde".**
   Activar el repuesto ante un 503 de base de datos solo agrega otra instancia
   que también falla.
4. **Ajusten el detector a los timeouts del proxy.** El tiempo real de
   detección es el número de fallos por la suma del intervalo y del timeout,
   y el timeout efectivo lo puede fijar el proxy (aquí, 5 s de conexión).
