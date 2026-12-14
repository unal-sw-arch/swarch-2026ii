# Laboratorio 6: Reliability

![Prometeo](../diagrams/Prometeo_banner.png)

> **Estado del documento.** La Parte B (Cold Spare de `reports`) está
> implementada y medida: las secciones 6 a 9 traen los resultados de tres
> corridas reales. La Parte A (Kubernetes) está pendiente y sus secciones
> conservan los marcadores `[completar]`.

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

[completar] Parte A: nodos, Deployment con al menos dos Pods, labels/selectors, Service,
cliente y conectores]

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

---

# 3. Part A — Pattern and implemented cluster type

[completar] Parte A: definición del Cluster Pattern, tácticas y tipo de clúster
(High Performance, Active/Passive o Active/Active) con su justificación]

# 4. Part A — Implementation

[completar] Parte A: pasos, manifiestos de Deployment y Service, imágenes, labels,
recursos y probes]

# 5. Part A — Evidence

[completar] Parte A: réplicas en ejecución, Service funcionando, borrado y recreación de
Pod con tiempos, escalado y continuidad de las peticiones]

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
| **Artifact** | El servicio `reports`, su consumidor de `order.closed` y la ruta `/api/v1/reports` del gateway. |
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

---

# 9. Part B — Discussion and recommendations

## 9.1 Hallazgos

- **La detección tarda unos 11 s, no los 6 s previstos.** Con el activo muerto,
  el gateway espera hasta `proxy_connect_timeout 5s` al intentar conectar con
  la IP caída, así que cada Ping/Echo agota su timeout de 2 s. Con el intervalo
  de 2 s, cada intento ocupa unos 4 s.
- **Del arranque del repuesto al primer 200 pasan 5 a 6 s.** Es la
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
- Las mediciones se hicieron en Docker Desktop sobre Windows, no en el servidor
  Linux del Lab 5. En esta máquina, `verify_network_segmentation.py` marca como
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
