# Laboratorio 6 — Confiabilidad (Reliability) · BUFF/T en Kubernetes

## 1. Información del equipo

| Campo | Respuesta |
|---|---|
| Equipo | 3-A |
| Integrantes | Joan Camilo Betancourt Gonzalez · Daniel Mauricio Marquez Cruz · Raul Felipe Rodriguez Hernandez · Nicolas Alejandro Diosa Benavides |
| Proyecto | BUFF/T — pedidos de almuerzo en los comedores de la UNAL sede Bogotá |
| Parte A (Cluster Pattern) | `gestor-pedidos` como Deployment de Kubernetes con 2 réplicas detrás de un Service — clúster **Active/Active** |
| Parte B (patrón de redundancia) | **Passive Redundancy (Warm Spare)** de la base de datos de pedidos (PostgreSQL primaria + réplica en streaming + monitor de failover) |
| Escenario | Escenario 1 del Workshop 3 (caída de la BD primaria de pedidos en hora pico) |

Todo lo de este laboratorio está en `BUFFIT/k8s/`:

```
BUFFIT/k8s/
├── 00-namespace.yaml              namespace "buffit"
├── (01-secretos.yaml)             credenciales: NO está en el repositorio, se crea en el paso 3
├── 10-dependencias.yaml           bd-usuarios, bd-inventario (Mongo), rabbitmq
├── 20-bd-pedidos-warm-spare.yaml  PARTE B: primaria, réplica y Services de la BD de pedidos
├── 30-monitor-failover.yaml       PARTE B: monitor de failover + permisos RBAC
├── 40-servicios.yaml              PARTE A: gestor-pedidos ×2, más usuarios, inventario y api-gateway
├── diagramas/                     Vista A y Vista B (PNG exportados de draw.io)
├── evidencias/                    salidas reales de kubectl, logs del monitor y resultados de la prueba
└── pruebas/                       scripts para reproducir las pruebas
```

El código del monitor está en `BUFFIT/apps/monitor-failover/` y los cambios de la aplicación en `BUFFIT/apps/gestor-pedidos/`.

---

## 2. Vistas arquitectónicas

### Vista A — Cluster Pattern (gestor-pedidos)

![Vista A](diagramas/vista-A-cluster.drawio.png)

- **Un solo nodo** (`docker-desktop`): el plano de control y todos los Pods corren en el mismo nodo. No hay Pods repartidos entre nodos.
- El cliente externo entra por el **Service `api-gateway`** (NodePort 30800). El gateway llama al **Service `gestor-pedidos`** (ClusterIP), que reparte las conexiones entre los **2 Pods** con la etiqueta `app=gestor-pedidos`.
- El **Deployment** (a través de su ReplicaSet) mantiene siempre 2 Pods. Si uno desaparece, crea otro.

### Vista B — Passive Redundancy (Warm Spare) de la BD de Pedidos

![Vista B](diagramas/vista-B-warm-spare.drawio.png)

- **Activa:** `bd-pedidos-a` atiende todas las lecturas y escrituras de pedidos.
- **Respaldo (warm spare):** `bd-pedidos-b` recibe continuamente el WAL de la primaria (replicación en streaming) pero **no recibe tráfico**. El Service `db-pedidos`, que es el que usa el gestor de pedidos, solo apunta a la primaria.
- **Detector de fallas:** `monitor-failover` envía un heartbeat SQL a la primaria cada segundo.
- **Toma de control:** cuando la primaria no responde, el monitor promueve la réplica (`pg_promote()`) y cambia el selector del Service `db-pedidos` hacia ella.
- **Operación protegida:** crear y confirmar pedidos (`POST /pedidos/crearOrden`).

---

## 3. Parte A — Patrón y tipo de clúster

**Cluster Pattern:** un grupo de instancias iguales que se comportan como un solo servicio lógico. En Kubernetes, el Deployment declara cuántas réplicas deben existir, el ReplicaSet las mantiene (reconciliación del estado deseado) y el Service da una dirección estable y reparte las peticiones entre las réplicas que están listas.

**Tácticas relacionadas:**

| Táctica | Dónde se ve |
|---|---|
| Redundancia de instancias | 2 Pods idénticos de `gestor-pedidos` |
| Detección (health checks) | `readinessProbe` y `livenessProbe` sobre `GET /health` |
| Recuperación automática | El ReplicaSet recrea el Pod borrado |
| Balanceo / Reconfiguración | El Service solo envía tráfico a Pods `Ready` |

**Tipo de clúster: Active/Active.** Lo justificamos por lo que observamos, no por la plantilla:

- Los dos Pods atienden peticiones **al mismo tiempo**. En la prueba de ruteo, de 20 peticiones al Service, un Pod atendió 11 y el otro 9 (`evidencias/parteA-1-estado-y-ruteo.txt`).
- Ningún Pod está "en espera": no hay líder ni réplica pasiva.
- No es *High Performance* porque no dividimos un cálculo entre nodos, y además hay un solo nodo.
- Esto es posible porque `gestor-pedidos` **no guarda estado**: los pedidos viven en la BD y la sesión va en el JWT. Por eso cualquier réplica puede atender cualquier petición.

**¿Por qué `gestor-pedidos` y no el API Gateway?** El gateway guarda en memoria el contador del Throttling (Lab 5). Con 2 réplicas cada una tendría su propio contador y el límite global se duplicaría. `gestor-pedidos` no tiene ese problema.

---

## 4. Parte A — Implementación

### Plataforma

| Elemento | Valor |
|---|---|
| Clúster | Kubernetes de **Docker Desktop**, modo *kubeadm*, 1 nodo, v1.34.1 |
| Por qué | Ya estaba instalado con Docker Desktop. Las imágenes que construimos con `docker build` quedan disponibles para el clúster sin subirlas a un registro. El enunciado permite "un clúster comparable documentado". |
| Imágenes | Construidas localmente con la etiqueta `lab6` (`buffit/gestor-pedidos:lab6`, etc.) e `imagePullPolicy: IfNotPresent` |

### Paso a paso

```powershell
# 1. Activar Kubernetes en Docker Desktop (Settings → Kubernetes → Enable, modo kubeadm)
kubectl config use-context docker-desktop
kubectl get nodes

# 2. Construir las imágenes del proyecto (desde BUFFIT/)
docker build -t buffit/gestor-pedidos:lab6     apps/gestor-pedidos
docker build -t buffit/gestor-usuarios:lab6    apps/gestor-usuarios
docker build -t buffit/gestor-inventario:lab6  apps/gestor-inventario
docker build -t buffit/api-gateway:lab6        apps/api-gateway
docker build -t buffit/monitor-failover:lab6   apps/monitor-failover

# 3. Crear el namespace y el Secret con las credenciales (no se suben al repositorio).
#    Usen los mismos valores del docker-compose y una clave cualquiera para la replicación.
kubectl apply -f k8s/00-namespace.yaml
kubectl -n buffit create secret generic buffit-secretos \
  --from-literal=POSTGRES_USER=<usuario> --from-literal=POSTGRES_PASSWORD=<clave> \
  --from-literal=REPLICATION_PASSWORD=<clave_replicacion> \
  --from-literal=MONGO_USER=<usuario> --from-literal=MONGO_PASSWORD=<clave> \
  --from-literal=RABBITMQ_USER=<usuario> --from-literal=RABBITMQ_PASSWORD=<clave> \
  --from-literal=JWT_SECRET_KEY=<clave_jwt>

# 4. Desplegar todo (los archivos se aplican en orden numérico)
kubectl apply -f k8s/
# OJO: volver a aplicar 20-bd-pedidos-warm-spare.yaml después de un failover devuelve el selector de
# db-pedidos a member=a. Tras un failover use pruebas/restaurar_replica.sh, no "kubectl apply".

# 5. Verificar
kubectl -n buffit get deployment,replicaset,pods,services -o wide
kubectl -n buffit get endpointslice -l kubernetes.io/service-name=gestor-pedidos
curl http://localhost:30800/health
```

### Manifiesto (extracto de `BUFFIT/k8s/40-servicios.yaml`)

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: gestor-pedidos
  namespace: buffit
  labels: {app: gestor-pedidos, tier: logica}
spec:
  replicas: 2
  selector:
    matchLabels: {app: gestor-pedidos}
  strategy:
    type: RollingUpdate
    rollingUpdate: {maxUnavailable: 0, maxSurge: 1}
  template:
    metadata:
      labels: {app: gestor-pedidos, tier: logica}
    spec:
      enableServiceLinks: false
      terminationGracePeriodSeconds: 10
      containers:
        - name: gestor-pedidos
          image: buffit/gestor-pedidos:lab6
          imagePullPolicy: IfNotPresent
          ports: [{name: http, containerPort: 8004}]
          env:
            - {name: FLASK_DEBUG, value: "0"}
            - {name: DATABASE_URL, value: "postgresql+psycopg2://$(POSTGRES_USER):$(POSTGRES_PASSWORD)@db-pedidos:5432/bd_pedidos"}
            # ... (inventario gRPC, JWT, RabbitMQ)
          readinessProbe:
            httpGet: {path: /health, port: http}
            initialDelaySeconds: 3
            periodSeconds: 3
            timeoutSeconds: 3
          livenessProbe:
            httpGet: {path: /health, port: http}
            initialDelaySeconds: 30
            periodSeconds: 10
            timeoutSeconds: 3
            failureThreshold: 3
          resources:
            requests: {cpu: 100m, memory: 128Mi}
            limits: {cpu: 500m, memory: 384Mi}
---
apiVersion: v1
kind: Service
metadata:
  name: gestor-pedidos
  namespace: buffit
spec:
  type: ClusterIP
  selector: {app: gestor-pedidos}
  ports: [{name: http, port: 8004, targetPort: http}]
```

| Parámetro | Valor | Motivo |
|---|---|---|
| Etiquetas | `app=gestor-pedidos`, `tier=logica` | El Service y el Deployment seleccionan por `app` |
| Réplicas | 2 | Mínimo del laboratorio; las dos atienden (Active/Active) |
| Probes | `GET /health` (endpoint que ya existía) | `/health` **no** consulta la BD a propósito: durante el failover de la Parte B los Pods siguen listos y responden 503 "reintentable" en lugar de salir del Service |
| Recursos | 100m–500m CPU, 128–384 Mi | Medidos con `docker stats`: unos 57 Mi en reposo |
| `FLASK_DEBUG=0` | — | Ver "Problemas encontrados" |
| `enableServiceLinks: false` | — | Evita que Kubernetes inyecte variables como `GESTOR_PEDIDOS_PORT` que choquen con la configuración de la app |

El **cliente externo** usa el Service `api-gateway` de tipo **NodePort 30800**. Docker Desktop lo publica en `localhost:30800`. No usamos el puerto 8000 porque lo ocupa el docker-compose del proyecto.

### Problemas encontrados al desplegar

1. **Modo debug de Flask.** `app.py` arrancaba con `debug=True`. Su recargador revisa todos los archivos cada segundo: con el límite de CPU del Pod, cada réplica consumía **58 % de CPU sin tráfico**, respondía en segundos y la `livenessProbe` la reiniciaba. Se hizo configurable (`FLASK_DEBUG`, por defecto `1` para no cambiar el docker-compose) y en Kubernetes vale `0`. Después de corregirlo, el consumo en reposo bajó a 0,4 %.
2. **Sondas de 1 s.** El nodo de Docker Desktop tiene pausas cortas, sobre todo mientras se crean Pods. Las sondas con el tiempo por defecto (1 s) fallaban sin que la app tuviera problemas. Se subieron a 3 s.

---

## 5. Parte A — Evidencias

Comandos y salidas completas en `evidencias/parteA-*.txt`, generados con `bash BUFFIT/k8s/pruebas/parteA_evidencias.sh`.

> **Sobre las horas.** Todas las pruebas se hicieron el lunes 14 de diciembre de 2026, entre las 6 y las 7 p. m. En las tablas y el texto de este README las horas están en **hora de Colombia (UTC-5)**. Los archivos de `evidencias/` (logs, CSV, JSON) y los bloques de salida copiados tal cual están en **UTC**, que es lo que registran Kubernetes y PostgreSQL: allí 23:47 equivale a las 18:47 de Colombia. Por la misma razón los nombres de archivo llevan la hora UTC (`failover-20261214-234701-…` es la corrida de las 18:47).

| Prueba | Resultado observado |
|---|---|
| Nodo y clúster | `docker-desktop Ready control-plane v1.34.1` |
| Estado normal | Deployment `2/2`, ReplicaSet `DESIRED 2 / READY 2`, EndpointSlice con 2 IPs (10.1.0.24 y 10.1.0.25) |
| Ruteo por el Service | 20 peticiones desde otro Pod a `http://gestor-pedidos:8004`: **11 al Pod 9s7tn y 9 al Pod g27cc** |
| Borrado de un Pod | `kubectl delete pod gestor-pedidos-…-9s7tn` a las 18:26:51.759. El ReplicaSet creó `…-wjp4p` en menos de 1 s (`Pending`) |
| Recuperación | 2/2 réplicas listas otra vez a las 18:27:13.642: **21,9 s** desde el borrado |
| Servicio durante el borrado | Un cliente consultó "Mis pedidos" por el gateway cada 0,25 s durante 25 s: **27 de 27 respuestas HTTP 200** (`evidencias/parteA-cliente-durante-borrado.log`) |
| Escalado | `kubectl scale --replicas=4` a las 18:27:18.959 → **4/4 listas a las 18:27:38.6 (≈ 20 s)**. EndpointSlice con 4 IPs |
| Regreso a lo normal | `--replicas=2` a las 18:27:41.2 → 2/2 a las 18:27:46.1 (≈ 5 s) |

**¿El servicio siguió usable durante el reemplazo?** Sí, para este flujo: ninguna de las 27 peticiones falló. La razón es que el **otro** Pod seguía listo y el Service dejó de enviarle tráfico al Pod borrado en cuanto entró en `Terminating`. Es distinto a decir "el Pod nuevo quedó listo": el nuevo tardó 21,9 s, y en ese lapso el sistema funcionó con **una sola réplica**. Si las dos réplicas hubieran caído a la vez, sí habría habido corte. La latencia del cliente estuvo entre 0,1 s y 1,6 s; las peticiones más lentas fueron antes del borrado, así que no se deben al reemplazo sino a pausas del nodo de Docker Desktop.

**Limitaciones observadas (Parte A):**
- Un solo nodo: si el nodo cae, caen las dos réplicas. Kubernetes protege contra la caída de un **proceso o Pod**, no de la máquina.
- El Pod borrado tarda en terminar: Python corre como PID 1 y no atiende SIGTERM, así que Kubernetes lo mata al vencer el plazo de gracia (bajado de 30 s a 10 s).
- El reparto es por conexión (kube-proxy), no por petición. El gateway abre una conexión nueva por petición, así que en la práctica se reparte.

---

## 6. Parte B — Patrón y escenario de calidad

**Patrón elegido: Passive Redundancy (Warm Spare).** La primaria procesa todo. La réplica se mantiene al día recibiendo los cambios (WAL) por replicación en streaming, pero **no atiende clientes**. Ante una falla se **promueve** y se redirige el tráfico hacia ella.

**Por qué este patrón y no otro:**

| Opción | Por qué no / por qué sí |
|---|---|
| Cold Spare | Levantar una BD y restaurar un respaldo tarda minutos, y en hora pico eso detiene la entrega de almuerzos |
| Hot Spare (activa-activa) | Dos bases aceptando escrituras exigen resolver conflictos (dos estudiantes, el mismo stock) y duplican el trabajo |
| **Warm Spare** | La réplica ya tiene casi todos los datos. Promoverla tarda segundos y su costo de recursos es bajo |

**Componente:** la BD de pedidos es **con estado**. Es la fuente de verdad de pedidos confirmados y entregados. Por eso dos Pods de un Deployment no sirven como respaldo: dos Postgres independientes tendrían **datos distintos**. Lo que hace a `bd-pedidos-b` un respaldo es que **replica el estado de la primaria**.

### Escenario (adaptado a Kubernetes)

| Elemento | Escenario |
|---|---|
| **Fuente** | Falla del proceso o del Pod de la base de datos primaria de pedidos (caída, corrupción, el nodo lo mata) |
| **Estímulo** | El proceso PostgreSQL de la primaria muere de forma abrupta (`docker kill` a su contenedor, como en el plan del Workshop 3; también se probó borrando el Pod a la fuerza) y deja de aceptar conexiones SQL mientras se están creando pedidos |
| **Artefacto** | Base de datos de pedidos (PostgreSQL 15), Pods `bd-pedidos-a` / `bd-pedidos-b` y el Service `db-pedidos` |
| **Entorno** | Hora pico de almuerzo simulada: 20 estudiantes virtuales creando pedidos sin parar a través del API Gateway, con el sistema en operación normal |
| **Respuesta** | El monitor detecta por heartbeat que la primaria no responde, confirma la falla, **promueve la réplica** y **redirige** el Service `db-pedidos` hacia ella. Los clientes reintentan con la misma clave de idempotencia |
| **Medida de respuesta** | (1) De la falla a la primera respuesta correcta: **menos de 15 s**. (2) Pedidos confirmados al cliente y perdidos en la ventana de ±15 s alrededor de la falla: **menos del 5 %**. (3) **Cero pedidos duplicados** por los reintentos. (4) Sin intervención humana |

---

## 7. Parte B — Implementación

### Piezas

| Pieza | Archivo | Qué hace |
|---|---|---|
| Primaria | `k8s/20-bd-pedidos-warm-spare.yaml` (Pod `bd-pedidos-a`) | PostgreSQL con `wal_level=replica`. Al crearse, su script de inicio crea el usuario `replicator` y permite conexiones de replicación |
| Réplica | mismo archivo (Pod `bd-pedidos-b`) | Su initContainer copia la primaria con `pg_basebackup -R -X stream -C -S slot_b`, lo que deja configurado el streaming y un *replication slot*. Arranca en modo recuperación: aplica el WAL y no acepta escrituras |
| Services por miembro | `bd-pedidos-a`, `bd-pedidos-b` | Dirección fija de cada miembro, para el heartbeat y para la replicación |
| Service de cliente | `db-pedidos` (selector `member: "a"`) | El único que conoce `gestor-pedidos`. Cambiarle el selector es la reconfiguración |
| Monitor | `apps/monitor-failover/monitor.py` + `k8s/30-monitor-failover.yaml` | Heartbeat, detección, promoción y reconfiguración |
| Permisos | Role `monitor-failover` | Solo `get` y `patch` sobre el Service `db-pedidos` |
| Servicio de pedidos | `apps/gestor-pedidos/` | Reconexión, 503 reintentable e idempotencia |
| Portal | `apps/portal/src/pages/OrderSummary.jsx`, `services/api.js` | Genera una `Idempotency-Key` por pedido y la reutiliza en cada reintento (también tras un 503 o sin respuesta del servidor) |

### Estado del respaldo antes de la falla (lo que lo hace "warm")

- **Sincronizado:** `pg_stat_replication` en la primaria muestra la réplica en estado `streaming`. El monitor registra cada segundo el retraso (`lag_bytes`, `replay_lag_ms`) y, cada 5 s, el estado de la réplica: `in_recovery: true`, la última transacción aplicada y el número de pedidos que ya tiene.
- **Sin tráfico:** el Service `db-pedidos` tiene un solo endpoint, la IP de la primaria. La réplica no recibe peticiones de la aplicación.
- **Lista para tomar el control:** solo le falta `pg_promote()`, que tarda alrededor de 1 s. No hay que restaurar nada.

### Detección y promoción (`apps/monitor-failover/monitor.py`)

```python
# Cada HEARTBEAT_INTERVAL (1 s): conexión nueva + consulta a la primaria (timeout 2 s)
in_recovery, replicas = heartbeat(primary)            # pg_stat_replication → lag de la réplica
...
if misses >= THRESHOLD:                               # 3 heartbeats fallidos seguidos
    heartbeat(primary, timeout=CONFIRM_TIMEOUT)       # confirmación con 5 s de margen
    log("DETECCION_falla_primaria", ...)
    status = spare_status(spare)                      # la réplica debe existir y estar en recuperación
    threading.Thread(target=reroute).start()          # en paralelo: PATCH /api/v1/namespaces/buffit/services/db-pedidos
                                                      #   {"spec":{"selector":{"member":"b"}}}
    promote(spare)                                    # SELECT pg_promote(true, 10)
```

- **El Service es la fuente de verdad.** Si el monitor se reinicia, lee el selector de `db-pedidos` y sabe quién es la primaria. Por eso basta un Deployment de 1 réplica con `strategy: Recreate`, para que **nunca haya dos monitores a la vez** (con el `RollingUpdate` por defecto, durante una actualización conviven el viejo y el nuevo, y ambos podrían promover).
- **Protección contra dos primarias:** los Pods de la BD **no** están bajo un Deployment y tienen `restartPolicy: Never`. Si la primaria cae, no revive sola (podría volver como una segunda primaria con datos viejos). Además, el monitor solo promueve si la réplica sigue en recuperación.
- **Services con `publishNotReadyAddresses: true`:** quien decide el ruteo es el monitor, no la sonda de Kubernetes (ver "Falsos positivos" en la sección 9).

### Cambios en `gestor-pedidos` para sobrevivir al cambio de primaria

| Cambio | Archivo | Motivo |
|---|---|---|
| `pool_pre_ping`, `connect_timeout=3`, keepalives | `app/config.py` | Las conexiones viejas del pool apuntan a la primaria muerta: se descartan y se abren nuevas hacia el Service |
| Error de BD → **HTTP 503** `{"retryable": true}` | `app/__init__.py` | El cliente sabe que puede reintentar |
| Cabecera **`Idempotency-Key`** + columna única `orders.idempotency_key` | `app/routes.py`, `app/models.py` | Si un reintento llega después de que el pedido sí se guardó, se devuelve el **mismo** pedido (`200`, `Idempotent-Replay: true`) sin descontar inventario otra vez |
| Pedido e ítems en **una sola transacción** | `app/routes.py` | Antes eran dos commits: una falla entre los dos dejaba un pedido sin ítems |
| Si la BD falla después de reservar inventario, **se devuelve el stock** | `app/routes.py` | Evita que el inventario quede descontado por un pedido que no existe |

El API Gateway ya reenviaba todas las cabeceras, así que `Idempotency-Key` llega al servicio sin cambios en el gateway.

### Reproducir la prueba

```powershell
bash BUFFIT/k8s/pruebas/reiniciar_bd_pedidos.sh       # opcional: a = primaria, b = réplica, BD vacía
py BUFFIT/k8s/pruebas/prueba_failover.py --users 20 --duration 90 --fault-at 40 --fault-mode docker-kill
kubectl -n buffit logs deploy/monitor-failover > BUFFIT/k8s/evidencias/monitor.log
bash BUFFIT/k8s/pruebas/restaurar_replica.sh          # vuelve a dejar un respaldo
```

`prueba_failover.py` crea 20 estudiantes, recarga el stock y lanza la carga. En el segundo 40 hace `docker kill` al contenedor de PostgreSQL de la primaria. Al final compara las claves de idempotencia confirmadas al cliente con las que hay en la **nueva** primaria. Escribe un CSV con cada petición y un JSON con el resumen en `evidencias/`.

---

## 8. Parte B — Evidencia del failover

Hicimos tres corridas completas con carga. La **corrida 2** usa el estímulo del escenario (`docker kill`) y es el resultado principal. La corrida 1 sirvió para encontrar dos cuellos de botella. La corrida 3 repite el borrado forzado del Pod con el monitor ya corregido, para ver cuál de los dos cambios pesó más (ver más abajo).

| | Corrida 1 (`failover-20261214-234221-*`) | **Corrida 2 (`failover-20261214-234701-*`)** |
|---|---|---|
| Primaria → réplica | a → b | **b → a** (después de restaurar a como réplica) |
| Cómo se inyectó la falla | `kubectl delete pod --grace-period=0 --force` | **`docker kill` al contenedor de PostgreSQL** (como en el Workshop 3) |
| Monitor | Promoción y luego reconfiguración, en serie | Promoción y reconfiguración **en paralelo** |
| Falla → failover completo | 24,8 s (`pg_promote` 13 s + PATCH al Service 8,5 s) | **3,1 s** |
| Falla → primer pedido confirmado | ≈ 21 s | **4,2 s** |
| Falla → último error del cliente | 35,7 s (incluye 429 del Throttling) | **6,9 s** (sin contar 429) |
| Pedidos confirmados al cliente | 741 | **1052** |
| Pedidos perdidos (confirmados y ausentes en la nueva primaria) | 0 | **0** |
| Pedidos duplicados | 0 | **0** |
| Pedidos abandonados tras 8 reintentos | 5 | **0** |
| Respuestas `Idempotent-Replay` | 3 | **1** |

**¿Por qué la corrida 1 fue lenta?** En la corrida 1, `pg_promote()` tardó 13 s (el log de la réplica muestra 4 s solo para elegir la nueva línea de tiempo) y la API de Kubernetes tardó 8,5 s en aceptar el cambio del Service, que el monitor hacía **después** de promover. Nuestra hipótesis es que borrar el Pod a la fuerza hace que el nodo elimine el contenedor y sus datos (`emptyDir`) justo en ese momento, y esa carga de disco frena al resto. Entre las dos corridas cambiaron **dos** cosas: la forma de inyectar la falla (`docker kill`, como en el Workshop: el proceso muere y el Pod queda en `Error`, sin borrar datos) y el monitor (promoción y reconfiguración en paralelo). Para separar las dos causas hicimos una **corrida 3**: monitor nuevo (en paralelo) pero inyectando la falla otra vez con `kubectl delete pod --force` (`evidencias/failover-20261214-235614-*`). Resultado:

| Corrida 3 (borrado forzado del Pod, monitor en paralelo) | Valor |
|---|---|
| Borrado del Pod → primer heartbeat fallido | 9 s: PostgreSQL recibe SIGTERM, deja de aceptar conexiones nuevas, pero las sesiones abiertas siguen hasta que lo matan |
| `pg_promote()` | 27 s |
| PATCH del Service (en paralelo) | 48 s: la API de Kubernetes casi no respondía |
| Failover completo | ≈ 59 s desde el borrado (**no cumple** la meta de 15 s) |
| Pedidos perdidos | **0** de 207 confirmados |
| Pedidos abandonados tras 8 reintentos | 18 (el cliente recibió el error; no quedaron "confirmados y perdidos") |
| Errores del cliente | 19 peticiones sin respuesta a tiempo (gateway lento) y 5 HTTP 500 entre 18:57:37 y 18:57:45, cuando la réplica ya estaba promovida pero el Service aún apuntaba a la primaria borrada |
| Efecto colateral | Una réplica de `gestor-pedidos` fue reiniciada por su `livenessProbe` durante la pausa |

**Conclusión honesta:** el monitor en paralelo no basta. Lo que más pesa es **cómo muere la primaria en este entorno**. Cuando muere el proceso (`docker kill`, el estímulo del escenario), la meta se cumple con holgura: 3,1 s de failover y 4,2 s hasta el primer pedido. Cuando se borra el Pod a la fuerza, todo el nodo de Docker Desktop (un solo nodo, el mismo que corre la API de Kubernetes) se queda casi sin responder durante decenas de segundos, y ni la promoción ni la reconfiguración pueden avanzar. En ese caso **no se perdió ningún pedido confirmado**, pero la meta de tiempo **no se cumple**. En un clúster de varios nodos, con la réplica y el plano de control en máquinas distintas, este efecto no debería darse, pero **no lo medimos**.

### Línea de tiempo de la corrida 2

Fuente: `evidencias/failover-20261214-234701-monitor.log` (monitor), `…-peticiones.csv` (una fila por petición HTTP) y `…-resumen.json`.

| Hora (Colombia) | Evento | Fuente |
|---|---|---|
| 18:47:01.163 | Arranca la carga: 20 estudiantes creando pedidos sin parar | script |
| 18:47:00 → 18:47:40 | **La réplica se actualiza mientras la primaria atiende:** pedidos en la réplica 741 → 788 → 858 → 929 → 989 → 1030 → 1102 → 1155. Retraso de replicación entre 0 y 2824 bytes (2–13 ms) | `estado_replica`, `heartbeat_ok` |
| 18:47:29.829 | Tres heartbeats lentos por la carga del nodo → **`falso_positivo_descartado`**: la confirmación de 5 s respondió y no se promovió nada | monitor |
| **18:47:41.415** | **FALLA:** `docker kill` del contenedor `postgres` de `bd-pedidos-b` | script |
| 18:47:41.450 | Primer error que ve un cliente después de la falla (HTTP 503 "reintentable") | CSV |
| 18:47:41.855 | Primer heartbeat fallido (`Connection refused`) | monitor |
| **18:47:43.856** | **DETECCIÓN:** 3 fallos + confirmación fallida (2,4 s después de la falla) | monitor |
| 18:47:43.897 | Estado de la réplica antes de promover: `in_recovery: true`, **1166 pedidos**, última transacción aplicada **18:47:41.469** (alcanzó a recibir todo hasta el instante de la falla) | monitor |
| 18:47:44.448 | **PROMOCIÓN:** `pg_promote()` terminó (0,6 s) | monitor |
| 18:47:44.495 | **RECONFIGURACIÓN:** selector de `db-pedidos` → `member: a` | monitor |
| **18:47:44.529** | **FAILOVER COMPLETO**, la nueva primaria acepta escrituras (**3,1 s después de la falla**) | monitor |
| **18:47:45.573** | **Primer pedido confirmado** (HTTP 201) por el flujo real: estudiante → gateway → gestor-pedidos → nueva primaria (**4,2 s después de la falla**) | CSV |
| 18:47:48.304 | Último 503 (conexiones viejas del pool, todavía reintentando) | CSV |
| 18:47:48 → 18:48:34 | 11–19 pedidos confirmados por segundo, igual que antes de la falla | CSV |

Respuestas por segundo alrededor de la falla (inicio de la petición):

```
47:39  201×11
47:40  201×13
47:41  201×3   503×9      ← falla a las 47:41.415
47:42  429×11  503×11     ← los reintentos chocan con el Throttling (Lab 5): 429 esperado
47:43  429×9   503×10
47:44  503×10             ← 47:44.53 failover completo
47:45  201×6   503×9      ← vuelven los pedidos confirmados
47:46  201×7
47:47  201×12
47:50  200×1   201×17     ← 200 = reintento idempotente (ver abajo)
```

### Exactitud del estado después del failover

- **Pedidos perdidos: 0 de 1052.** Las 1052 claves que el cliente recibió como confirmadas (201/200) están en la nueva primaria. En la ventana de ±15 s alrededor de la falla hubo 289 pedidos confirmados y ninguno se perdió: **0 % frente a la meta de < 5 %**.
- **Duplicados: 0.** Después de las corridas 1 y 2 la tabla `orders` tiene 1793 filas y 1793 claves distintas (`SELECT COUNT(*), COUNT(DISTINCT idempotency_key)`).
- **El reintento idempotente en acción** (clave `lab6-4-494c3e70d09e`):

  | Intento | Inicio | Resultado |
  |---|---|---|
  | 1 | 18:47:41.351 | **503**. Pero el pedido **sí** se guardó a las 18:47:41.461, 50 ms antes del `docker kill`, y alcanzó a replicarse. Lo que falló fue la respuesta |
  | 2 | 18:47:42.265 | 429 (Throttling) |
  | 3 | 18:47:43.475 | 503 (failover en curso) |
  | 4 | 18:47:45.175 | 503 (conexión vieja del pool) |
  | 5 | 18:47:50.199 | **200 `Idempotent-Replay: true`, pedido #1172**: el mismo pedido, sin crear otro ni descontar inventario otra vez |

  Sin la clave, este estudiante habría terminado con **dos** pedidos.
- El monitor no hizo nada más después del failover: la antigua primaria quedó en estado `Error` y **no revivió** (`evidencias/failover-20261214-234701-pods-despues.txt`).

### Estado normal antes de la falla (el respaldo no atiende tráfico)

`evidencias/parteB-1-estado-normal.txt`:

```
selector={"app":"bd-pedidos","member":"a"}
NAME               ADDRESSTYPE   PORTS   ENDPOINTS
db-pedidos-jg94q   IPv4          5432    10.1.0.43        ← solo la IP de la primaria (la réplica es 10.1.0.46)

 application_name | client_addr |   state   | sync_state | lag_bytes
 walreceiver      | 10.1.0.46   | streaming | async      |         0

 es_replica | pedidos
 t          |    1793
ERROR:  cannot execute INSERT in a read-only transaction     ← la réplica no acepta escrituras

k8s_postgres_bd-pedidos-b  CPU=0.15%  MEM=18.57MiB / 512MiB   ← costo del respaldo en reposo
k8s_monitor_monitor-…      CPU=0.68%  MEM=12.46MiB / 128MiB
k8s_postgres_bd-pedidos-a  CPU=2.63%  MEM=44.84MiB / 512MiB
```

### Medidas solicitadas

| Medida | Valor (corrida 2) | Meta |
|---|---|---|
| Inyección de la falla | 18:47:41.415 | — |
| Detección | 18:47:43.856 (+2,4 s) | — |
| Failover completo (promoción + reconfiguración) | 18:47:44.529 (+3,1 s) | — |
| Primera respuesta correcta tras la falla | 18:47:45.573 (**+4,2 s**) | **< 15 s ✔** (caída del proceso). Con borrado forzado del Pod: ✘, ver corrida 3 |
| Peticiones fallidas (503) | 49 intentos alrededor de la falla (18:47:41–45), todos reintentados; 0 pedidos abandonados. Hubo otros 16 entre 18:47:20 y 18:47:25, con la primaria sana: una pausa del nodo hizo vencer el `connect_timeout` (3 s). Es la misma pausa que generó el falso positivo que el monitor descartó | — |
| Pérdida de datos | **0 %** (0 de 289 en la ventana; 0 de 1052 en total) | **< 5 % ✔** |
| Duplicados | **0** | **0 ✔** |
| Intervención humana | Ninguna: el monitor detectó, promovió y reconfiguró solo | **✔** |
| Recursos del respaldo | ~19 MiB de RAM, 0,15 % de CPU en reposo + el monitor (~12 MiB) | — |

### Restauración (no automática, a propósito)

Después de cada failover, el sistema queda **sin respaldo**. Para reconstruirlo se corre:

```powershell
bash BUFFIT/k8s/pruebas/restaurar_replica.sh
```

El script borra el Pod caído y lo vuelve a crear como **réplica de la primaria actual** (`pg_basebackup` desde ella). La primaria actual **se queda** como primaria: no devolvemos los roles, porque eso sería otro corte. Resultado real (`evidencias/restauracion-20261214.txt` y `restauracion-2-20261214.txt`):

```
2026-12-14T23:45:05.242Z primaria actual: bd-pedidos-b · se reconstruye bd-pedidos-a como réplica
[a] copia base lista; standby.signal y primary_conninfo configurados
2026-12-14T23:45:30.599Z estado de la replicación en la primaria bd-pedidos-b:
 walreceiver | 10.1.0.43 | streaming | async
 es_replica | pedidos
 t          |     741
```

El respaldo volvió a estar sincronizado en **25 s**. El monitor lo detecta solo, porque lee del Service quién es la primaria. Con el respaldo restaurado se hizo la corrida 2 en el sentido contrario (b → a): el ciclo completo funciona en ambas direcciones.

---

## 9. Parte B — Discusión y recomendaciones

### Lo que aprendimos: los falsos positivos

Antes de la prueba final el monitor **promovió la réplica dos veces sin que la primaria se hubiera caído**. Los dos casos están documentados en las evidencias:

1. **La sonda de Kubernetes decidía el ruteo.** La `readinessProbe` de las BD era un `pg_isready` por *exec* con 1 s de plazo. En Docker Desktop un *exec* puede tardar más que eso (149 fallos en 10 min), así que Kubernetes marcaba los Pods como no listos y los **sacaba del Service**. El monitor recibía "connection refused" y lo tomaba como una caída. **Corrección:** sonda TCP con 3 s de plazo y `publishNotReadyAddresses: true` en los Services de la BD. Quien decide a dónde va el tráfico es el monitor, no la sonda.
2. **El detector era demasiado sensible** (`evidencias/parteB-0-falso-positivo-monitor-v1.log`). Con 1 s de plazo por heartbeat, una pausa del nodo mientras se escalaban Pods bastó para sumar 3 fallos y promover la réplica: un *failover* innecesario que además deja al sistema **sin respaldo**. **Corrección:** plazo de 2 s y un **intento de confirmación de 5 s** antes de promover. Una caída real responde "connection refused" al instante, así que la confirmación casi no suma tiempo. En los logs posteriores se ve el evento `falso_positivo_descartado` funcionando.

3. **Dos monitores a la vez.** Al actualizar el monitor, el `RollingUpdate` por defecto dejó corriendo el viejo y el nuevo al mismo tiempo. Si la primaria hubiera caído en ese momento, los dos habrían intentado promover. **Corrección:** `strategy: Recreate`.

La lección: en un Warm Spare, un failover innecesario no es gratis. Cambia la primaria, corta conexiones y gasta el único respaldo. El detector debe equilibrar **rapidez** (meta de 15 s) contra **falsas alarmas**.

### Limitaciones y trade-offs

| Tema | Detalle |
|---|---|
| Replicación asíncrona | La primaria confirma el pedido sin esperar a la réplica. Lo que no alcanzó a viajar en el último instante se puede perder (por eso la meta es "< 5 %" y no "0 %"). Con `synchronous_commit` y `synchronous_standby_names` sería 0, pero cada pedido esperaría a la réplica y, si la réplica cae, la primaria se bloquea |
| Sin failback automático | Tras el failover el sistema queda **sin respaldo** hasta que alguien reconstruya el otro miembro como réplica (ver "Restauración" en la sección 8). Es intencional: volver solo podría crear dos primarias |
| El monitor es un punto único | Si el monitor está caído no hay failover (la BD sigue funcionando). Kubernetes lo recrea en segundos porque no guarda estado. En producción se usaría algo con elección de líder (Patroni, CloudNativePG) |
| Un solo nodo | La primaria y la réplica están en la misma máquina: protege contra la caída de un proceso o Pod, no de la máquina. En un clúster real irían en nodos distintos (`podAntiAffinity`) |
| `emptyDir` | Los datos viven mientras viva el Pod. Es coherente con "el Pod caído no vuelve", pero en producción se usarían volúmenes persistentes |
| Costo del respaldo | En reposo la réplica usa ~19 MiB de RAM y 0,15 % de CPU (`docker stats`, `evidencias/parteB-1-estado-normal.txt`), más el monitor (~12 MiB). Duplica el espacio en disco de la BD |
| Commit ambiguo | Si la BD cae justo durante el `commit`, el servicio no sabe si se guardó. Responde 503 y devuelve el stock. Si sí se había guardado, el reintento lo encuentra por su clave (no hay duplicado), pero el stock queda sumado de más en esa unidad |
| Portal sin probar en navegador | El cambio del portal (clave de idempotencia) compila (`npm run build`), pero la prueba de carga usó un script, no el navegador |
| Portal fuera del clúster | El portal no se desplegó en Kubernetes (apunta a `localhost:8000`, el gateway del docker-compose). El flujo se probó contra el gateway del clúster en `localhost:30800` |
| Promoción fallida | El monitor cambia el Service **mientras** promueve. Si `pg_promote()` fallara, el tráfico quedaría apuntando a una réplica de solo lectura (todas las escrituras darían 503) y un monitor reiniciado creería que esa es la primaria. Se registra en el log, pero no se revierte solo |
| Meta de 15 s según el tipo de falla | Se cumple cuando muere el proceso de PostgreSQL (corrida 2), pero no cuando se borra el Pod a la fuerza en este clúster de un nodo (corrida 3, ≈ 59 s) |
| Pausas del nodo | Docker Desktop tiene pausas de 2–5 s bajo carga. Producen 503 pasajeros (que el cliente reintenta) y heartbeats lentos (que la confirmación descarta) |
| Credenciales | Las credenciales viven en un Secret de Kubernetes que se crea a mano (paso 3 de la sección 4) y no se suben al repositorio. Son las mismas de desarrollo del `docker-compose.yml`. En un entorno real vendrían de un gestor de secretos |
| Segmentación de red | Docker Desktop no aplica `NetworkPolicy`, así que las redes del Lab 4 no se reproducen en Kubernetes |

### Recomendaciones para otros equipos

1. **No dejen que la sonda de Kubernetes y su detector de fallas peleen por el ruteo.** Si su monitor decide quién es el activo, usen `publishNotReadyAddresses: true` o sondas muy tolerantes en los Services que él controla. Si no, una sonda lenta parece una caída.
2. **Confirmen antes de promover y midan los falsos positivos, no solo el tiempo de failover.** Un umbral agresivo gana segundos en la prueba, pero en un nodo cargado produce failovers innecesarios que dejan el sistema sin respaldo.
3. **Sin idempotencia, el reintento crea duplicados.** Durante el failover el cliente no sabe si su pedido se guardó. Una clave única por operación (cabecera `Idempotency-Key` + índice único en la BD) convierte el reintento en algo seguro. Revisen también que el reintento **no repita efectos secundarios** (aquí, descontar inventario).
4. **Que la réplica no pueda revivir como primaria.** Un Deployment recrea el Pod caído; en una BD eso puede producir dos primarias con datos distintos. Usen Pods sin controlador (o un operador) y un procedimiento explícito para reincorporar el nodo caído como réplica.
5. **Inyecten la falla de más de una forma.** En nuestro caso, matar el proceso (`docker kill`) y borrar el Pod parecen la misma falla, pero dieron 3 s contra 59 s de failover. Una sola forma de romper el sistema puede dar una conclusión equivocada.
6. **Quiten el modo debug antes de medir.** El recargador de Flask consumía más de la mitad de la CPU del Pod sin tráfico y falseaba todas las mediciones.
