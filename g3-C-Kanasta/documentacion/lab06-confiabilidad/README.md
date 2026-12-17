# Laboratorio 6: Confiabilidad — Kubernetes y réplica en espera de la Catalog DB

Guía técnica de las dos partes del laboratorio en Kanasta, el sistema de ventas a domicilio para tiendas de barrio del equipo 3-C:

- **Parte A — Cluster Pattern:** el Catalog Service corre en Kubernetes como un Deployment con 2 réplicas detrás de un Service, con autorreparación y escalamiento demostrados.
- **Parte B — Redundancia pasiva (*Warm Spare*):** la Catalog DB tiene una réplica en espera en otro nodo, sincronizada por replicación de PostgreSQL, que un monitor promueve cuando la base activa falla.

---

## 1. Información del equipo

| | |
|---|---|
| **Equipo** | 3-C |
| **Proyecto** | Kanasta |
| **Parte A** | Cluster Pattern (Kubernetes): Catalog Service, Activo/Activo |
| **Parte B** | Redundancia pasiva (*Warm Spare*) de la Catalog DB |
| **Pull Request** | *(pegar aquí la URL del Pull Request)* |

| Integrantes |
|---|
| Rene Alejandro Barrero Gonzalez |
| Cristian Alejandro Sanabria Pinzon |
| Juan Mateo Rozo Torres |
| Daniel Esteban López Guaca |

---

## 2. Vistas arquitectónicas

### Vista A — Cluster Pattern

![Vista A: Cluster Pattern en Kubernetes](vista-a-cluster.png)

- **Nodos:** un plano de control (`kanasta-control-plane`) y tres nodos de trabajo, todos contenedores de kind en el mismo computador.
- **Deployment `catalog-service`** con 2 Pods repartidos en dos nodos distintos (`kanasta-worker` y `kanasta-worker2`, por la regla `topologySpreadConstraints`). Etiqueta y selector: `app=catalog-service`.
- **Service `catalog-service`** (`NodePort` 30081 → 8001): el cliente externo entra por `http://localhost:30081`, kube-proxy lo envía a cualquiera de los Pods listos.
- Los dos Pods usan la Catalog DB por el Service interno `catalog-db` (parte B). La base activa está sola en `kanasta-worker3`; la réplica en espera y el monitor comparten nodo con el catálogo.

### Vista B — Redundancia pasiva (*Warm Spare*)

![Vista B: Warm Spare de la Catalog DB](vista-b-redundancia.png)

| Elemento | Rol |
|---|---|
| `catalog-db-a-0` (nodo `kanasta-worker3`) | **Activa**: atiende todas las lecturas y escrituras. Envía sus cambios (WAL) a la réplica. |
| `catalog-db-b-0` (nodo `kanasta-worker2`) | **En espera (*warm*)**: aplica el WAL en modo recuperación; **no recibe conexiones de la aplicación**. |
| `catalog-db-monitor` (nodo `kanasta-worker`) | **Detector de fallas y disparador de la conmutación**: verifica la activa cada segundo; tras 3 fallas seguidas aísla la activa, promueve la réplica y cambia la ruta. |
| Service `catalog-db` | **Ruta del cliente**: solo envía conexiones al Pod con la etiqueta `active=true`. |
| Operación protegida | Ver el catálogo, publicar una opinión y reservar existencias al confirmar un pedido. |

---

## 3. Parte A — Patrón y tipo de clúster

**Cluster Pattern:** un grupo de instancias administradas que actúan como un solo servicio lógico. Kubernetes mantiene el número deseado de Pods (Deployment y ReplicaSet), los reparte entre nodos (scheduler), les da una dirección estable (Service) y reemplaza los que fallan.

- **Tácticas:** *redundancia activa* (varias instancias atienden a la vez), *detección de fallas* con sondas de vida y de disponibilidad (*heartbeat* HTTP), *eliminación del servicio* de la instancia no lista y *reinicio/recreación* automática.
- **Componente elegido:** el **Catalog Service** es el más consultado del sistema (Laboratorio 5) y no guarda estado: todo está en la Catalog DB. Por eso cualquier réplica puede atender cualquier petición.

**Tipo de clúster: Activo/Activo.** Lo justifica el comportamiento observado, no solo el número de Pods:

- Las dos réplicas reciben tráfico al mismo tiempo: en la prueba de autorreparación, el cliente recibió 198 respuestas de un Pod y 160 de los otros dos (sección 5); con 4 réplicas, 40 peticiones se repartieron 9/8/14/9.
- No hay una réplica en espera ni promoción: si una cae, las demás siguen atendiendo con su misma configuración.
- No es *Activo/Pasivo*: ningún Pod está ocioso esperando. Tampoco es de *Alto Rendimiento*: no se reparte un cálculo grande entre nodos, sino peticiones independientes.

---

## 4. Parte A — Implementación

### Entorno

| | |
|---|---|
| Clúster | **kind v0.24.0** (Kubernetes **v1.31.0**), 1 plano de control + 3 nodos de trabajo, todos en un mismo computador (Intel Core i5-8350U, 15 GiB de RAM, Debian 13, Docker 26.1.5) |
| Cliente | `kubectl` v1.31.0 |
| Por qué kind | Corre varios nodos como contenedores de Docker, que el equipo ya usa; permite apagar un nodo completo (`docker stop`) para probar la parte B. |

### Pasos

```bash
# 1. Instalar kind y kubectl (una vez)
curl -Lo kind https://kind.sigs.k8s.io/dl/v0.24.0/kind-linux-amd64
curl -LO https://dl.k8s.io/release/v1.31.0/bin/linux/amd64/kubectl
chmod +x kind kubectl && sudo mv kind kubectl /usr/local/bin/

# 2. Crear el clúster, construir y cargar las imágenes, y desplegar todo
cd codigo
./k8s/desplegar.sh

# 3. Evidencias de la parte A (clúster, Service, autorreparación y escalamiento)
./k8s/parte-a.sh

# 4. Borrar el clúster al terminar
./k8s/borrar.sh
```

`desplegar.sh` crea el clúster con `k8s/kind-cluster.yaml`, construye `kanasta/catalog-service:lab06` y `kanasta/catalog-db-monitor:lab06`, los carga en los nodos (`kind load docker-image`), crea las credenciales y aplica los manifiestos. **Las contraseñas se generan al desplegar** (`openssl rand`) y se guardan solo en un Secret del clúster; no están en el repositorio.

### Manifiestos

| Archivo (en `codigo/k8s/`) | Contenido |
|---|---|
| `kind-cluster.yaml` | Nodos, etiquetas `kanasta/apps` y `kanasta/db`, puerto 30081 publicado |
| `00-namespace.yaml` | Namespace `kanasta` |
| `catalog-service.yaml` | Deployment y Service del Catalog Service (parte A) |
| `catalog-db.yaml` | Service `catalog-db`, StatefulSets `catalog-db-a` y `catalog-db-b` (parte B) |
| `catalog-db-monitor.yaml` | ServiceAccount, Role, RoleBinding y Deployment del monitor (parte B) |
| `catalog-db-replication.sh` | Usuario de replicación de la base activa (parte B) |

### Deployment y Service — `codigo/k8s/catalog-service.yaml`

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: catalog-service
  namespace: kanasta
spec:
  replicas: 2
  selector:
    matchLabels:
      app: catalog-service
  template:
    metadata:
      labels:
        app: catalog-service
        tier: backend
    spec:
      nodeSelector:
        kanasta/apps: "true"
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: kubernetes.io/hostname
          whenUnsatisfiable: ScheduleAnyway
          labelSelector:
            matchLabels:
              app: catalog-service
      containers:
        - name: catalog-service
          image: kanasta/catalog-service:lab06
          imagePullPolicy: Never
          ports:
            - containerPort: 8001
          env:
            - name: DATABASE_URL
              value: postgresql://$(DB_USER):$(DB_PASSWORD)@catalog-db:5432/catalog?application_name=catalog-service
          readinessProbe:
            httpGet: {path: /health/ready, port: 8001}
            initialDelaySeconds: 3
            periodSeconds: 2
            failureThreshold: 2
          livenessProbe:
            httpGet: {path: /health/live, port: 8001}
            initialDelaySeconds: 10
            periodSeconds: 10
          resources:
            requests: {cpu: 100m, memory: 128Mi}
            limits: {cpu: 500m, memory: 256Mi}
---
apiVersion: v1
kind: Service
metadata:
  name: catalog-service
  namespace: kanasta
spec:
  type: NodePort
  selector:
    app: catalog-service
  ports:
    - name: http
      port: 8001
      targetPort: 8001
      nodePort: 30081
```

- **Imagen:** la misma del proyecto (`codigo/catalog-service/Dockerfile`), construida localmente. `imagePullPolicy: Never` porque kind la recibe con `kind load`, no desde un registro.
- **Sondas:** se agregaron al Catalog Service dos rutas nuevas. `/health/live` responde si el proceso está vivo. `/health/ready` responde si el proceso puede atender (su pool de conexiones está abierto). La disponibilidad **no depende de la base de datos**: si la Catalog DB falla, sacar a todas las réplicas del Service no ayuda y solo alarga la recuperación.
- **Tipo `NodePort`:** permite que un cliente externo al clúster (el navegador o los scripts de prueba) llegue al Service sin `kubectl port-forward`, que se corta cuando se borra el Pod al que apunta.
- **Encabezado `X-Served-By`:** el Catalog Service ahora responde con el nombre del Pod (o del contenedor) que atendió. Sirve para ver el reparto entre réplicas.

---

## 5. Parte A — Evidencias

Todas las salidas completas están en `evidencias/parte-a/`. Horas locales (UTC−5), 14 de diciembre de 2026.

### Clúster, réplicas y Service (`01-cluster-y-servicio.txt`)

```text
NAME                    STATUS   ROLES           AGE     VERSION
kanasta-control-plane   Ready    control-plane   5m12s   v1.31.0
kanasta-worker          Ready    <none>          4m58s   v1.31.0
kanasta-worker2         Ready    <none>          4m59s   v1.31.0
kanasta-worker3         Ready    <none>          4m59s   v1.31.0

pod/catalog-service-88958687-trd7v   1/1   Running   10.244.3.6   kanasta-worker
pod/catalog-service-88958687-xrwn5   1/1   Running   10.244.1.8   kanasta-worker2
service/catalog-service   NodePort   10.96.40.72   8001:30081/TCP   app=catalog-service
```

Las 10 peticiones de prueba desde fuera del clúster (`curl http://localhost:30081/api/catalog/products/1`) respondieron `HTTP 200`, atendidas por los dos Pods; `/health/ready` respondió `{"status":"ready"}`.

### Autorreparación (`02-autorreparacion.txt`)

```text
18:07:46.749  se borra el Pod catalog-service-88958687-trd7v
catalog-service-88958687-r26vj   0/1   ContainerCreating   kanasta-worker
catalog-service-88958687-xrwn5   1/1   Running             kanasta-worker2
18:07:51.484  el Deployment vuelve a 2 réplicas listas
catalog-service-88958687-r26vj   1/1   Running   kanasta-worker
catalog-service-88958687-xrwn5   1/1   Running   kanasta-worker2
Tiempo hasta volver a 2 réplicas listas: 4.7 s
Cliente durante la prueba: 358 peticiones, 0 fallidas
```

| Medida | Resultado |
|---|---|
| Réplicas listas antes / después | 2 / 2 |
| Tiempo desde el borrado hasta 2 réplicas listas | **4,7 s** (Pod nuevo creado al instante, listo cuando pasó la sonda `/health/ready`) |
| Peticiones del cliente durante 40 s (una cada 0,1 s) | **358, 0 fallidas** |
| Respuestas por Pod | `xrwn5`: 198 · `trd7v` (borrado): 26 · `r26vj` (nuevo): 134 |

**¿El servicio siguió usable durante el reemplazo?** Sí. Al borrar un Pod, Kubernetes lo saca primero de las direcciones del Service y el proceso termina las peticiones en curso, así que el cliente siguió recibiendo respuestas del Pod sobreviviente. El Pod nuevo empezó a recibir tráfico solo cuando estuvo listo. Esto vale para una salida ordenada del Pod; si un nodo completo cae, Kubernetes tarda unos 40 s en marcarlo `NotReady` y en ese tiempo puede enviar peticiones a un Pod muerto (ver sección 9).

### Escalamiento (`03-escalamiento.txt`)

| Acción | Hora | Resultado |
|---|---|---|
| `kubectl scale deployment/catalog-service --replicas=4` | 18:08:21.759 | **4 réplicas listas en 4,6 s**, 2 por nodo de aplicación |
| 40 peticiones al Service | | repartidas 9 / 8 / 14 / 9 entre los 4 Pods |
| `kubectl scale deployment/catalog-service --replicas=2` | 18:08:27.159 | **2 réplicas en 1,4 s** (estado normal) |

---

## 6. Parte B — Patrón y escenario de calidad

**Patrón: redundancia pasiva (*Warm Spare*)** con la táctica *repuesto redundante* (*redundant spare*), apoyada en *detección de fallas* (ping/eco) y *recuperación* (promoción y cambio de ruta).

**Por qué la Catalog DB:** es un componente **con estado** y es único en todo el sistema. Si su servidor se pierde, nadie puede ver productos, publicar opiniones ni confirmar pedidos (el Orders Service reserva existencias en el catálogo). Más réplicas del Catalog Service no ayudan: todas dependen de la misma base.

**Por qué *Warm Spare* y no otro:**

| Patrón | En la Catalog DB | Decisión |
|---|---|---|
| *Hot Spare* (activa-activa) | Dos bases aceptando escrituras exigen replicación multi-maestro y resolver conflictos (por ejemplo, dos reservas de la última unidad). | Descartado: complejo y riesgoso para el inventario. |
| ***Warm Spare*** | La réplica recibe cada cambio por *streaming replication*, pero no atiende clientes; se promueve en segundos. | **Elegido**: recuperación rápida con datos casi al día y un costo bajo (≈ 40 MiB de memoria). |
| *Cold Spare* | Crear una base nueva y restaurar el último respaldo. | Descartado: minutos de caída y pérdida de lo escrito desde el respaldo. |

**Diferencia con tener varios Pods:** dos Pods de un Deployment son copias iguales y sin estado que atienden a la vez. Aquí los dos Pods tienen **roles distintos**: uno escribe, el otro solo replica y no recibe clientes. Además hay un **detector**, una **promoción** (`pg_promote()`) que cambia el rol de la réplica, un **aislamiento** de la activa caída y un **cambio de ruta** explícito. Kubernetes por sí solo no haría nada de esto: un Pod de base de datos en un nodo apagado se queda en ese nodo con su volumen.

### Escenario de confiabilidad

| Parte | Descripción |
|---|---|
| **Fuente** | Falla del servidor (*host failure*). |
| **Estímulo** | Se apaga de golpe el nodo `kanasta-worker3`, que aloja la base activa `catalog-db-a-0` (`docker stop` del nodo): sin apagado ordenado y con conexiones abiertas. |
| **Artefacto** | Catalog DB (PostgreSQL 16) y la operación *ver producto* + *publicar opinión*. |
| **Entorno** | Operación normal: un cliente lee un producto y publica una opinión (con un usuario distinto cada vez) cada 0,1 s por el Service del Catalog Service; la réplica está sincronizada (0 bytes de retraso). |
| **Respuesta** | El monitor detecta la falla, aísla la base caída, promueve la réplica y mueve la ruta del Service `catalog-db`; el Catalog Service se reconecta solo. |
| **Medida de respuesta** | **Detección ≤ 10 s**; **primera lectura y primera escritura correctas ≤ 20 s** después de la falla; **≤ 5 peticiones fallidas** por conmutación; **0 escrituras confirmadas perdidas**. |

---

## 7. Parte B — Implementación

### Estado de la réplica

- **Antes de la falla:** `catalog-db-b-0` se crea con `pg_basebackup` desde la activa y queda en **modo recuperación** (`pg_is_in_recovery() = true`), recibiendo el WAL en flujo por un *slot* de replicación (`standby_b`). Acepta consultas de solo lectura, pero **ningún cliente la usa**: el Service `catalog-db` no la selecciona.
- **Replicación asíncrona:** la activa confirma la escritura sin esperar a la réplica. El retraso medido antes de cada falla fue **0 bytes**, pero una escritura confirmada en el último instante podría no haber llegado. Las 3 pruebas lo verifican (sección 8).
- **Después de la promoción:** `catalog-db-b-0` sale de recuperación y acepta escrituras. Queda **sin réplica en espera** hasta que el equipo reconstruya la pareja.

### Copia inicial de la réplica — `codigo/k8s/catalog-db.yaml`

```yaml
      initContainers:
        # Copies the active database and configures streaming replication (only for the standby, only once).
        - name: clone
          image: postgres:16-alpine
          command:
            - sh
            - -c
            - |
              if [ -z "$PEER" ] || [ -s "$PGDATA/PG_VERSION" ]; then exit 0; fi
              until pg_isready -h "$PEER" -U "$POSTGRES_USER" -d catalog; do sleep 2; done
              PGPASSWORD="$REPLICATION_PASSWORD" pg_basebackup -d "host=$PEER user=replicator application_name=$SLOT" -D "$PGDATA" -R -X stream -C -S "$SLOT"
              chown -R postgres:postgres "$PGDATA" && chmod 700 "$PGDATA"
      containers:
        - name: postgres
          image: postgres:16-alpine
          args: ["-c", "max_connections=200", "-c", "wal_level=replica", "-c", "hot_standby=on"]
```

Los dos StatefulSets usan la misma plantilla. `catalog-db-a` no tiene `PEER` y se crea con los datos iniciales del proyecto (`catalog-service/db/init.sql`). `catalog-db-b` tiene `PEER=catalog-db-a-0.catalog-db-a`, así que copia la activa. Cada uno tiene su propio volumen (`volumeClaimTemplates`) y su propio nodo (`nodeSelector: kanasta/db: a` y `b`).

### Ruta del cliente — `codigo/k8s/catalog-db.yaml`

```yaml
kind: Service
metadata:
  name: catalog-db
spec:
  # Only the pod labeled active=true (set by the monitor) receives connections.
  selector:
    app: catalog-db
    active: "true"
```

### Detección y promoción — `codigo/catalog-db-monitor/monitor.py`

```python
def fail_over(old_name, pods):
    candidates = [p for name, p in pods.items() if name != old_name and p["ip"] and in_recovery(p["ip"])]
    ...
    set_active(old_name, False)                       # 1. no more new connections to the old primary
    fence(old_name.rsplit("-", 1)[0])                 # 2. its StatefulSet goes to 0 replicas
    query(standby["ip"], "SELECT pg_promote(true, 30)")   # 3. the standby becomes the primary
    set_active(standby["name"], True)                 # 4. the Service now selects it
```

- **Detección:** cada segundo ejecuta `SELECT pg_is_in_recovery()` en la base activa (conexión con tiempo límite). La activa está sana si responde `false`. **3 fallas seguidas** = falla detectada. Así un corte de un segundo no provoca una conmutación.
- **Aislamiento (*fencing*) antes de promover:** el StatefulSet de la base caída pasa a 0 réplicas. Si el nodo vuelve, esa base **no regresa** como segunda activa (sin *split brain*).
- **Promoción:** `pg_promote()` en la réplica. **Cambio de ruta:** la etiqueta `active=true` pasa a la réplica, y el Service la selecciona.
- **Permisos mínimos** (`codigo/k8s/catalog-db-monitor.yaml`): un Role que solo permite leer y etiquetar Pods y cambiar la escala de StatefulSets en el namespace `kanasta`.
- **Registro:** cada paso queda en una línea JSON con hora UTC (`kubectl -n kanasta logs deploy/catalog-db-monitor`). Cada 5 s también registra el estado de la replicación (`pg_stat_replication`).

### Reconexión del Catalog Service — `codigo/catalog-service/app/database.py`

```python
pool = ConnectionPool(
    conninfo=DATABASE_URL,
    min_size=2,
    max_size=int(os.getenv("DB_POOL_MAX", "20")),
    kwargs={"row_factory": dict_row, "connect_timeout": 3, "tcp_user_timeout": 3000},
    check=ConnectionPool.check_connection,
    timeout=5,
    open=True,
)
```

Sin estos cambios, las conexiones del pool hacia la base caída quedarían colgadas esperando a TCP durante minutos. Con ellos, una conexión muerta falla en 3 s, se descarta al revisarla antes de usarla y la siguiente se abre hacia la base promovida. Los mismos cambios aplican cuando el sistema corre en Docker Compose. La revisión antes de usar agrega una consulta corta por petición; las mediciones del Laboratorio 5 son anteriores a este cambio.

### Prueba de falla

```bash
cd codigo
./k8s/parte-b.sh 1          # cliente 75 s; a los ~25 s se apaga kanasta-worker3
./k8s/restablecer-bd.sh     # vuelve a la pareja normal (a activa, b en espera)
./k8s/parte-b.sh 2
./k8s/restablecer-bd.sh
./k8s/parte-b.sh 3
```

`parte-b.sh` guarda el estado antes de la falla, la hora exacta de la falla, el estado después, el registro del monitor, el registro del cliente (`cliente.csv`, una línea por petición) y las opiniones que quedaron en la base. `analizar-failover.py` cruza los tres y escribe `resumen.txt`.

**Sin retorno automático (*failback*):** después de la conmutación, `catalog-db-b-0` sigue como activa aunque el nodo de `a` vuelva. Devolver la pareja a su estado normal es una acción manual (`restablecer-bd.sh`). En este montaje reconstruye las dos copias desde los datos iniciales; en producción, la base anterior se reconstruiría como réplica de la nueva activa.

---

## 8. Parte B — Evidencias de la conmutación

Salidas completas en `evidencias/parte-b/corrida-1`, `corrida-2` y `corrida-3`.

### Antes de la falla (corrida 1, `01-antes.txt`)

```text
catalog-db-a-0   Running   kanasta-worker3   member=a   active=true
catalog-db-b-0   Running   kanasta-worker2   member=b
Service catalog-db → 10.244.2.6 (catalog-db-a-0)

catalog-db-a-0: en recuperación (réplica)? f  | conexiones de la aplicación: 4
catalog-db-b-0: en recuperación (réplica)? t  | conexiones de la aplicación: 0

Replicación vista desde catalog-db-a-0:
standby_b|streaming|async|0/3037BF0|0/3037BF0|0          ← enviado = aplicado, 0 bytes de retraso
23:08:52.348Z  opiniones de prueba en a: 147  en b: 149
23:08:53.645Z  opiniones de prueba en a: 158  en b: 159
23:08:54.985Z  opiniones de prueba en a: 168  en b: 170
Memoria usada por la réplica en espera: 39 MiB
```

La réplica recibe cada opinión nueva casi al mismo tiempo que la activa (los conteos se toman uno después del otro, por eso b a veces va 1 o 2 adelante), pero **no tiene ninguna conexión de la aplicación**.

### Registro del monitor (corrida 1, `monitor.log`)

```text
23:08:56.579Z  FALLA: se apaga el nodo kanasta-worker3 (docker stop)
23:08:59.134Z  primary_check_failed   catalog-db-a-0  failures=1
23:09:02.269Z  primary_check_failed   catalog-db-a-0  failures=2
23:09:05.408Z  primary_check_failed   catalog-db-a-0  failures=3
23:09:05.408Z  failure_detected       catalog-db-a-0
23:09:05.637Z  old_primary_fenced     catalog-db-a-0
23:09:05.795Z  standby_promoted       catalog-db-b-0
23:09:05.839Z  route_switched         service=catalog-db → catalog-db-b-0
```

### Después de la falla (corrida 1, `03-despues.txt`)

```text
kanasta-worker3   NotReady
statefulset catalog-db-a   0/0        ← aislada por el monitor
statefulset catalog-db-b   1/1
catalog-db-a-0   Terminating   kanasta-worker3
catalog-db-b-0   Running       kanasta-worker2   active=true
Service catalog-db → 10.244.1.7 (catalog-db-b-0)
catalog-db-b-0: en recuperación? f  | conexiones de la aplicación: 7
```

### Resultados de las 3 corridas

Tiempos en segundos desde la falla. La primera respuesta correcta se mide cuando llega la respuesta.

| Medida | Corrida 1 | Corrida 2 | Corrida 3 | Meta |
|---|---:|---:|---:|---|
| Falla detectada (3 chequeos fallidos) | 8,83 | 6,12 | 6,54 | ≤ 10 |
| Base anterior aislada | 9,06 | 6,29 | 6,78 | |
| Réplica promovida | 9,22 | 6,43 | 7,04 | |
| Service `catalog-db` apunta a la réplica | 9,26 | 6,48 | 7,07 | |
| Primera lectura correcta | 10,08 | 10,34 | 7,25 | ≤ 20 |
| Primera escritura correcta | 9,97 | 10,22 | 7,30 | ≤ 20 |
| Mayor tiempo sin respuestas correctas | 9,93 | 10,22 | 7,25 | |
| Peticiones fallidas (lecturas + escrituras) | 3 (2 + 1) | 3 (2 + 1) | 2 (1 + 1) | ≤ 5 |
| Peticiones totales del cliente | 960 | 976 | 978 | |
| Escrituras confirmadas (`201`) | 479 | 487 | 488 | |
| **Escrituras confirmadas perdidas** | **0** | **0** | **0** | 0 |
| Escrituras sin confirmar que sí quedaron guardadas | 0 | 1 | 1 | |
| Memoria de la réplica en espera | 39 MiB | 38 MiB | 40 MiB | |

**Las 4 metas se cumplen en las 3 corridas.**

- **Peticiones fallidas:** son las que estaban en curso o empezaron mientras la base no respondía. El cliente espera 3 s y recibe error, así que cada una ocupa 3 s del intervalo sin servicio.
- **Por qué la primera respuesta correcta llega entre 0,2 y 3,7 s después del cambio de ruta:** las peticiones que esperaban en ese momento terminan por tiempo límite (3 s) antes de que la siguiente use la base nueva. En la corrida 3 el cambio de ruta coincidió con el final de una espera y el servicio volvió 0,2 s después.
- **Estado correcto:** todas las opiniones confirmadas (1.454 en total) están en la base promovida, sin duplicados (una opinión por usuario y producto). En las corridas 2 y 3 una escritura que el cliente vio fallar sí quedó guardada (se confirmó en la base pero la respuesta no llegó). Reintentarla no duplica nada, porque la opinión se guarda con `ON CONFLICT ... DO UPDATE`.

### El nodo vuelve: sin segunda base activa (`sin-retorno-automatico.txt`)

```text
23:15:38.879Z  Vuelve el nodo kanasta-worker3 (docker start), después de la corrida 3
kanasta-worker3   Ready
statefulset catalog-db-a   0/0
statefulset catalog-db-b   1/1
catalog-db-b-0   Running   kanasta-worker2   active=true
{"event": "replication", "primary": "catalog-db-b-0", "standbys": []}
```

Cuando el nodo regresa, Kubernetes elimina el Pod viejo de `catalog-db-a` (su StatefulSet está en 0) y la base activa sigue siendo `b`. El monitor registra que **ya no hay réplica en espera** (`standbys: []`): el sistema funciona pero sin protección hasta reconstruir la pareja.

---

## 9. Parte B — Discusión y recomendaciones

### Lo que se observó

- **Parte A:** al borrar un Pod, el Deployment volvió a 2 réplicas listas en 4,7 s y el cliente no vio errores (358 de 358). El escalamiento a 4 tardó 4,6 s y el regreso a 2, 1,4 s.
- **Parte B:** tras perder el nodo de la base activa, la réplica tomó el control entre 6,4 y 9,3 s, el cliente volvió a leer y a escribir entre 7,3 y 10,3 s, hubo 2 o 3 peticiones fallidas por corrida y **ninguna escritura confirmada se perdió**.

### Limitaciones

- **Un solo computador:** los 4 nodos de kind son contenedores en el mismo equipo. `docker stop` simula bien la pérdida de un servidor (sin apagado ordenado, sin red), pero no una falla de red parcial ni de disco.
- **El monitor es único:** si cae, su Deployment lo recrea en segundos y retoma por la etiqueta `active=true`, pero si cae justo durante una conmutación esta podría quedar a medias. No tiene elección de líder.
- **Partición de red no probada:** si la base activa quedara aislada pero viva, podría seguir recibiendo conexiones ya abiertas desde su lado de la red. El aislamiento por la API de Kubernetes no la apagaría hasta que su nodo vuelva a comunicarse.
- **Replicación asíncrona:** 0 escrituras perdidas con esta carga (unas 6 escrituras por segundo y 0 bytes de retraso), pero con más carga podría perderse lo confirmado en el último instante. La réplica síncrona lo evitaría, a costa de que la activa se detenga si la réplica cae.
- **Detección más lenta de lo configurado:** cada chequeo a un nodo caído tarda unos 2 s (el tiempo mínimo de conexión de PostgreSQL), así que "3 fallas cada 1 s" son en realidad 6 a 9 s.
- **Sin *failback* automático** y, tras la conmutación, el sistema queda sin réplica hasta que alguien la reconstruya.
- **Parte A:** solo el Catalog Service y su base corren en Kubernetes; el resto de Kanasta sigue en Docker Compose. Si se apaga un nodo con un Pod del catálogo, Kubernetes tarda unos 40 s en notarlo y en ese tiempo el Service puede enviar peticiones a ese Pod.

### Ventajas y desventajas

| | Parte A (Activo/Activo) | Parte B (*Warm Spare*) |
|---|---|---|
| ➕ | Sin estado que sincronizar; reemplazo en segundos sin que el cliente lo note | Los datos sobreviven a la pérdida del servidor; recuperación en segundos, no minutos |
| ➖ | Cada réplica extra cuesta CPU y memoria (límites de 500m y 256 MiB por Pod) | El doble de disco, un monitor más, ≈ 40 MiB para la réplica ociosa, y riesgo de *split brain* si el aislamiento falla |

### Recomendaciones para otros equipos

1. **Separar la disponibilidad de las dependencias compartidas.** Si la sonda `readiness` revisa la base de datos, una caída de la base saca a todas las réplicas del Service a la vez, y al volver la base hay que esperar otra ronda de sondas. Revisen la base en otra parte (métricas, monitor), no en la sonda de cada réplica.
2. **Poner tiempos límite cortos en los clientes de base de datos.** Sin `connect_timeout`, `tcp_user_timeout` y la revisión de conexiones del pool, una conmutación de segundos se vuelve una caída de minutos, porque las conexiones a la base muerta quedan colgadas esperando a TCP.
3. **Aislar antes de promover.** Primero hay que impedir que la base vieja vuelva (StatefulSet en 0, etiqueta fuera), y solo después promover la réplica. Al revés, si el nodo regresa hay dos bases activas aceptando escrituras distintas.
4. **Medir desde el punto de vista del cliente, con identificadores únicos en las escrituras.** Que el Pod nuevo esté `Running` no prueba que el usuario pueda comprar. Un cliente que registra cada petición permite contar las fallas reales y comprobar que no se perdió nada.
5. **Para producción, usar una herramienta probada.** Patroni o el operador CloudNativePG agregan elección de líder, reconstrucción automática de la réplica y *failback*, que este monitor no tiene.
