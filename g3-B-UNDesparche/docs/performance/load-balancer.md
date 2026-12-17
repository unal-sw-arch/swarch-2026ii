# Load Balancer — HAProxy para Events

Implementación del patrón **Load Balancer** para la rama `g3-B/feat-load-balancer`.
La táctica es **Maintain Multiple Copies of Computations**, dentro de la
categoría **Manage Resources** del atributo **Performance & Scalability**.

## Arquitectura desplegada

```mermaid
flowchart TB
  WEB[React Web] --> GW[API Gateway :8000]
  MOBILE[Flutter Mobile] --> GW
  GW --> USERS[Users :8001]
  GW -->|mTLS| LB[HAProxy :8080]
  GW --> INV[Inventory :8003]
  LB -->|Round Robin + mTLS| E1[Events 1 :8002]
  LB -->|Round Robin + mTLS| E2[Events 2 :8002]
  E1 --> DB[(EventsDB)]
  E2 --> DB
  E1 --> MQ[RabbitMQ]
  E2 --> MQ
  E1 -->|Programar expiraciones| REDIS[(Redis DB 0)]
  E2 -->|Programar expiraciones| REDIS
  REDIS -->|Keyspace notifications| WORKER[Events State Worker]
  WORKER --> DB
  WORKER --> MQ
```

`docker compose up -d --build` inicia **12 servicios permanentes** y el
`events-migrate` de una sola ejecución. El Gateway mantiene autenticación,
cache de usuarios y throttling; HAProxy distribuye cada solicitud de Events
entre dos instancias HTTP sin afinidad de sesión.

| Red | `internal` | Servicios |
|---|---:|---|
| `public` | No | `frontend`, `gateway` |
| `backend` | Sí | `gateway`, `users`, `inventory`, `events-lb` |
| `events_backend` | Sí | `events-lb`, `events`, `events-replica` |
| `data` | Sí | `db`, `users`, `inventory`, `events`, `events-replica`, `events-worker`, `events-migrate` durante ejecución |
| `messaging` | Sí | `rabbitmq`, `inventory`, `notifications_service`, `events`, `events-replica`, `events-worker` |
| `cache` | Sí | `redis`, `events`, `events-replica`, `events-worker`, `inventory` |
| `egress_events` | No | `events`, `events-replica` |
| `egress_inventory` | No | `inventory` |
| `egress_notifications` | No | `notifications_service` |

El Gateway no pertenece a `events_backend`, y las réplicas no pertenecen a
`backend`; por eso no puede omitir HAProxy. Solo `frontend` (`5172`) y `gateway`
(`8000`) publican puertos del host. No se publica `8080`, `8002` ni un puerto
adicional para la administración de HAProxy.

El perfil del [verificador de segmentación](../../tests/security/verify_network_segmentation.py)
comprueba la topología de nueve redes y las restricciones de acceso por nombre
y por IP. El listener de Events tiene un único dueño, `events-worker`.

## Events con varias instancias

| Servicio | HTTP | Migraciones | Redis Events |
|---|---:|---:|---:|
| `events` | Sí | No | Programa expiraciones en DB 0 |
| `events-replica` | Sí | No | Programa expiraciones en DB 0 |
| `events-migrate` | No | Una vez por `compose up` | No |
| `events-worker` | No | No | Un listener y reconciliación cada 30 s |

Las dos instancias HTTP y el worker usan la misma configuración de EventsDB,
`SECRET_KEY`, `UNSUBSCRIBE_TOKEN_SALT`, RabbitMQ y Firebase Storage. Las réplicas
usan Gunicorn con 2 workers, 4 threads por worker, `gthread`, timeout de 30 s y
access logs habilitados. `EVENTS_GUNICORN_WORKERS`,
`EVENTS_GUNICORN_WORKER_CLASS`, `EVENTS_GUNICORN_THREADS` y
`EVENTS_GUNICORN_TIMEOUT` permiten ajustar esos valores.

`events-migrate` espera a que PostgreSQL esté saludable y ejecuta
`migrate --noinput`, sin depender de Redis. Las dos réplicas y el worker
esperan a que termine correctamente, y además esperan a que Redis esté
saludable. Los tres usan `redis://redis:6379/0`. Solo `events-worker` escucha
el canal `__keyevent@0__:expired`; las dos instancias HTTP mantienen
`ENABLE_BACKGROUND_TASKS=0`.

Al crear, editar, publicar o eliminar, el callback posterior a la transacción
vuelve a leer el evento bajo `SELECT FOR UPDATE` y reemplaza las dos claves
mediante una transacción Redis. El bloqueo de fila serializa cambios concurrentes
entre las réplicas y evita que un callback atrasado reprograme una fecha vieja.
El listener reconcilia al iniciar y al reconectar. Además, el worker vuelve a
avanzar estados y programar claves cada 30 s para recuperar expiraciones
perdidas. Inventory usa la base lógica Redis 1 y conserva su propio listener.

### Health checks

- `GET /health/live/` informa que el proceso HTTP responde.
- `GET /health/ready/` ejecuta `SELECT 1` con timeout de conexión y de consulta;
  devuelve `503` si EventsDB no está disponible.
- Ambos endpoints solo existen en Events; no se agregan como rutas públicas del
  Gateway. HAProxy usa `/health/ready/` para cada backend.
- `GET /healthz` es el monitor interno de HAProxy: responde saludable cuando al
  menos una instancia de Events está disponible.

### HAProxy

La configuración está en [`infra/load-balancer/`](../../infra/load-balancer/).
Usa Round Robin, servidores con peso 1, afinidad desactivada y reintentos
desactivados. Las comprobaciones ocurren cada 2 s, retiran el backend tras 3
fallos y lo reincorporan tras 2 éxitos. La configuración usa DNS embebido de
Docker para reconocer nuevas IP al recrear contenedores.

Los timeouts son: conexión 2 s, chequeo HTTP 1 s tras establecer la conexión,
servidor 25 s, cliente 30 s, cola 3 s y solicitud HTTP 10 s. Para las sondas,
HAProxy limita el establecimiento por `min(timeout connect, inter)` —2 s con
esta configuración— y aplica `timeout check 1s` adicionalmente a la lectura de
la respuesta. Por tanto, 1 s es el límite de espera de respuesta, no el máximo
total de establecimiento más respuesta. Sin backends disponibles, HAProxy responde `503`; un
timeout de servidor responde `504`. Esos errores son JSON. El Gateway convierte
fallos de conexión/timeout al balanceador en respuestas JSON `503`/`504`.

La prueba aislada [`run-load-balancer-timeout-checks.ps1`](run-load-balancer-timeout-checks.ps1)
separa ambas fases: una conexión TCP sin respuesta agotó `timeout connect` en
2.001 ms; un backend HTTP que aceptó la conexión y demoró su respuesta fue
retirado por el chequeo de capa 7 tras 1.002 ms, y el monitor devolvió `503` en
1.797 ms. Al restaurar la respuesta rápida, volvió a `200`. La [evidencia](evidence/load-balancer/20261212T181330Z-timeout-check.json)
y su log de HAProxy están conservados. Estos valores aíslan los límites por
sonda; el tiempo total de detección de la configuración real también depende
del intervalo de 2 s y los tres fallos consecutivos configurados para retirar
un backend.

### Arranque degradado

Gateway depende de `events-lb` con `condition: service_started`, no de su estado
saludable. Así puede iniciar aunque HAProxy aún no tenga backends saludables;
`GET /events/` devuelve `503` JSON hasta que al menos una réplica supere sus
comprobaciones. Esta decisión mantiene Users e Inventory disponibles durante
una caída total de Events. El [escenario reproducible](run-load-balancer-degraded-startup.ps1)
detiene ambas réplicas, reinicia Gateway y HAProxy, comprueba las horas de inicio, el estado saludable
de Gateway y el `503` de Events, y después valida `200` cuando arranca una
réplica. El script restaura ambas instancias al terminar. La ejecución
[20261212T174547Z](evidence/load-balancer/20261212T174547Z-degraded-startup.json)
confirmó Gateway saludable y HAProxy no saludable durante la ausencia de Events,
un `503` JSON en el listado, un `200` con evento publicado al arrancar Events 1 y
la restauración saludable de ambas réplicas.

La imagen oficial `haproxy:3.2-alpine` se fija por digest en Compose. HAProxy
termina TLS en el frontend y vuelve a abrir TLS hacia cada instancia de Events,
de modo que el tráfico interno viaja cifrado con autenticación mutua (mTLS) en
los dos tramos. El generador de certificados crea el PEM de servidor `events-lb`
y el PEM de cliente `events-lb-client`; ejecuta `bash certs/generate_certs.sh`
antes de iniciar Compose.

## Escenario de calidad y aceptación

| Campo | Escenario |
|---|---|
| Fuente | Estudiantes, comunidad universitaria y visitantes, simulados por JMeter. |
| Estímulo | 100 usuarios virtuales consultan `GET /events/` a 30 solicitudes/s durante 5 min. |
| Artefacto | Gateway, HAProxy, dos Events y EventsDB compartida. |
| Ambiente | Docker Compose; eventos disponibles, instancias listas y presupuesto controlado por el override de rendimiento. |
| Respuesta | HAProxy distribuye Round Robin a instancias saludables; cada una consulta EventsDB. |
| Medida | p95 ≤ 2.000 ms, errores inesperados < 1 %, 2/2 instancias activas y reparto 40/60–60/40. |

El plan JMeter [`load-balancer-events.jmx`](../../gateway/tests/load-balancer-events.jmx)
usa un temporizador compartido de 1.800 muestras/minuto; los 100 hilos no
multiplican la tasa objetivo. Se aplica una rampa de 15 s, 5 s de estabilización
y una ventana estable de 300 s (aproximadamente 9.000 solicitudes). Una corrida se
considera válida si alcanza 29–31 solicitudes/s durante esa ventana. Cada
solicitud lleva un identificador UUID único de correlación en la query; el plan
falla si la respuesta no es HTTP 200 con una lista JSON que contenga eventos
publicados. Antes de medir, el runner comprueba que el conjunto tenga al menos un
evento publicado.

[`run-load-balancer.ps1`](run-load-balancer.ps1) ejecuta el escenario y
[`summarize_load_balancer.py`](summarize_load_balancer.py) calcula p95, tasa de
errores, usuarios activos y reparto usando el JTL y los access logs de HAProxy.
El resumen correlaciona cada UUID y código HTTP, exige que al menos 95 % de las
muestras medidas tenga exactamente un access log y que todos los IDs sean
únicos; los mensajes de health check y transición de estado no cuentan como
solicitudes. También genera el reporte HTML de JMeter. Los resultados y logs quedan en
`docs/performance/evidence/load-balancer/`.

```powershell
# Dos réplicas activas (1 CPU y 768 MiB para cada instancia Events)
.\docs\performance\run-load-balancer.ps1 -Mode two

# Comparación con una réplica y el mismo presupuesto agregado (2 CPU y 1.5 GiB)
.\docs\performance\run-load-balancer.ps1 -Mode one
```

El runner crea/reconstruye el stack con límites de recursos reproducibles,
espera a que los componentes estén saludables, guarda la salida de Compose y
JMeter, captura de `docker inspect` las cuotas efectivas (NanoCPUs, memoria,
quota y periodo) de los contenedores persistentes y del generador JMeter, y
produce un resumen JSON. Si Events ya estaba activo, el script identifica el
perfil Compose original por las etiquetas de Docker y restaura el perfil base
o el de dos réplicas con límites. Para configuraciones personalizadas conviene
usar un proyecto aislado. Sin despliegue previo deja el perfil doble de pruebas.
Los cambios manuales de cuotas fuera de Compose quedan fuera de esta restauración.

El evaluador toma los 300 s a partir del final de la rampa y la estabilización.
Exige muestras en cada segundo y compara la media con `--target-rps` con una
tolerancia de 1/30 del objetivo. A 30 solicitudes/s admite de 29 a 31.
Los scripts de disponibilidad admiten `-ComposeFiles` con los archivos del
proyecto de pruebas. El identificador de proyecto se selecciona con
`COMPOSE_PROJECT_NAME`. Ambos detienen servicios y deben ejecutarse en un
entorno de prueba. El fallo total exige monitor 503 y un acceso correlacionado
con `<NOSRV>`. Tras la recuperación se exigen ocho éxitos consecutivos.

### Resultados registrados

Las mediciones actualizadas se ejecutaron el 12 de diciembre de 2026 con 100
usuarios, una ventana de 300 s y un presupuesto total de Events de 2 CPU y
1,5 GiB. El manifiesto registra el commit base, si el worktree tenía cambios,
los cambios rastreados y un hash del estado Git más el diff rastreado,
porque esta rama aún no se ha integrado. No enumera rutas locales ajenas a la
implementación ni archivos adjuntos.

| Perfil | Instancias | Solicitudes medidas | RPS | p95 | Errores | Access logs correlacionados | Reparto HAProxy |
|---|---:|---:|---:|---:|---:|---:|---|
| Una instancia | 1/1 | 9.090 | 30,300 | 20 ms | 0 % | 99,989 % (9.089) | events-1: 100 % |
| Balanceador | 2/2 | 9.091 | 30,303 | 20 ms | 0 % | 99,978 % (9.089) | events-1: 49,994 %, events-2: 50,006 % |

Las dos mediciones pasaron todos los criterios, incluido el mínimo de 95 % de
correlación, la actividad de 100 usuarios, el intervalo de 29–31 req/s y la
coincidencia de códigos HTTP entre JMeter y HAProxy. La evidencia de [dos
instancias: resumen](evidence/load-balancer/20261212T180800Z-summary.json) ·
[manifiesto](evidence/load-balancer/20261212T180800Z-manifest.json) y [una
instancia: resumen](evidence/load-balancer/20261212T181500Z-summary.json) ·
[manifiesto](evidence/load-balancer/20261212T181500Z-manifest.json) enlaza los
JTL y logs asociados. Los manifiestos registran el commit base, el estado Git y
las cuotas CPU/memoria efectivas de cada contenedor; los resúmenes guardan solo
nombres de archivo para que no dependan de rutas locales.

Las primeras variantes, ejecutadas antes de exigir correlación individual por solicitud, se conservan localmente como antecedentes y no se usan para aceptar esta versión.

| Recurso del escenario | Límite |
|---|---:|
| Events (una instancia) | 2 CPU, 1.5 GiB |
| Events (dos instancias) | 1 CPU y 768 MiB por instancia |
| Gateway | 1 CPU, 512 MiB |
| PostgreSQL | 1 CPU, 768 MiB |
| JMeter | 2 CPU, 2 GiB |
| HAProxy | 0.25 CPU, 128 MiB |

Los restantes límites de Users, Inventory, Notifications, RabbitMQ, frontend,
worker y migraciones están declarados en el Compose de rendimiento.

### Reconstrucción limpia del commit versionado

Se exportó el commit `fda637a8959f50b9dd3d77bf40f89401bc18d0eb` a una carpeta
temporal limpia, se prepararon archivos `.env.example` y una clave Firebase
efímera no productiva, y `docker compose up -d --build` levantó la topología con
dos instancias. Los diez servicios con health check quedaron saludables,
`events-migrate` terminó con código 0 y `events-worker` quedó en ejecución. El
override aislado no publicó puertos al host. La [evidencia de build](evidence/load-balancer/20261212T192200Z-clean-build.json)
registra los IDs SHA-256 de las imágenes construidas, los digests de las imágenes
fijadas y las huellas SHA-256 de Compose, HAProxy y JMX. Al finalizar se retiró
el proyecto temporal y sus volúmenes.

### Recuperación ante fallos

La prueba complementaria confirma que HAProxy retira y reincorpora una
instancia sin reiniciarse:

```powershell
.\docs\performance\run-load-balancer-failover.ps1
```

El script comprueba `200` en ambas direcciones con solo una instancia activa,
`503` JSON cuando las dos están detenidas y ocho respuestas `200` después de la
recuperación, con solicitudes correlacionadas que deben alcanzar ambas
instancias. Verifica que HAProxy no se reinicie durante el escenario. Restaura
las dos instancias incluso si falla una comprobación y guarda el resultado en
`docs/performance/evidence/load-balancer/`.

La ejecución aprobada está en [20261212T170555Z-failover.json](evidence/load-balancer/20261212T170555Z-failover.json): las dos pruebas de backend único respondieron `200`, el caso sin instancias respondió `503` con JSON, las ocho solicitudes de recuperación llegaron a ambas instancias y el contador de reinicios de HAProxy permaneció en cero.

## Integración con throttling y Secure Channel

El middleware de suscripciones continúa en el único proceso Gateway y rechaza
el exceso antes de invocar HAProxy. El límite sigue siendo 15 admisiones/s para
`POST /events/{id}/subscribe/`; el listado `GET /events/` no coincide con esa
regla.

El camino del Gateway a Events va cifrado con autenticación mutua (mTLS) en los
dos tramos, integrado con Secure Channel. HAProxy no hace *passthrough*: termina
el TLS del Gateway y reabre una conexión TLS nueva hacia cada instancia de
Events, porque necesita el tráfico en claro dentro del proceso para balancear
por HTTP y ejecutar las comprobaciones de capa 7 sobre `/health/ready/`. El
tráfico nunca viaja sin cifrar por la red; solo se descifra en memoria dentro
del contenedor de HAProxy.

- **Frontend (Gateway → HAProxy):** `bind :8080 ssl crt events-lb.pem ca-file ca.crt verify required`. HAProxy presenta su certificado de servidor y exige el certificado de cliente del Gateway, firmado por la CA interna.
- **Backend (HAProxy → Events):** cada `server` usa `ssl verify required ca-file ca.crt verifyhost <nombre> sni ... crt events-lb-client.pem`. HAProxy verifica el certificado de servidor de cada instancia de Events y presenta su propio certificado de cliente `events-lb-client`.

Como consecuencia, el par de cliente que Events autentica dejó de ser el Gateway
y pasó a ser `events-lb`. Los encabezados `X-From-Gateway` y `X-User-*` siguen
protegidos frente a interceptación y falsificación, porque ambos saltos están
cifrados y mutuamente autenticados.
