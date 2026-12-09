# Laboratorio 5 — Rendimiento y escalabilidad: patrón Load Balancer

Guía técnica del experimento de rendimiento sobre **Panadería Express** (Team 3-H,
PanTech). Este documento sigue las diez secciones exigidas por el laboratorio y
se complementa con el plan JMeter versionado, las evidencias crudas y el PDF de
entrega.

---

## 1. Equipo e identificación

| Campo | Valor |
|---|---|
| Proyecto | Panadería Express |
| Equipo | PanTech (Team 3-H) |
| Patrón seleccionado | **Load Balancer** |
| Rama de trabajo | `g3-H/lab05-load-balancer` (base: `g3-H/lab04-segmentacion-red`) |
| Integrantes | Jaime Darley Angulo Tenorio · Diego Fernando Waitoto Quintero · Yeison Camilo Aparicio Aponte · Axel Gómez Moreno |

> La rama parte de la segmentación de red del Laboratorio 4 porque el overlay
> reutiliza sus zonas (`edge-net`, `app-net`, `data-net`, `cache-net`, `mq-net`).
> Si el PR del Laboratorio 4 aún no está en `main`, este PR debe integrarse
> después de aquel o rebasarse sobre `main` cuando se apruebe.

---

## 2. Arquitectura (vista C&C / despliegue)

Diagramas fuente y renderizado:

- Antes: [`arquitectura-antes.puml`](arquitectura-antes.puml) / `arquitectura-antes.png`
- Después: [`arquitectura-despues.puml`](arquitectura-despues.puml) / `arquitectura-despues.png`

### Antes (baseline)

`web-ssr` → `api-gateway` → **una** instancia de `order-service` → PostgreSQL /
MongoDB / Redis / RabbitMQ. El gateway resuelve un único upstream
(`ORDER_URL=http://order-service:8000`).

### Después

`web-ssr` → `api-gateway` → **`order-lb` (HAProxy :8081)** → **3 réplicas** de
`order-service` (`order-service`, `order-service-2`, `order-service-3`).
El balanceador vive solo en `app-net`; su consola de estadísticas se publica en
`127.0.0.1:8404` para evidencia.

Componentes y conectores nuevos:

| Elemento | Tipo | Función |
|---|---|---|
| `order-lb` | Componente de infraestructura | Balanceo `leastconn`, health checks activos, resolución DNS de réplicas |
| `order-service-2/3` | Réplicas de cómputo | Misma imagen y variables; sin migraciones ni seed |
| `ORDER_URL=http://order-lb:8081` | Conector | El gateway deja de conocer la instancia concreta |
| `docker-compose.lab5.yml` | Overlay de despliegue | Aplica el cambio sin duplicar el compose base |

---

## 3. Patrón y táctica asociada

- **Patrón:** Load Balancer.
- **Táctica:** *mantener múltiples copias de la computación* y *gestionar los
  recursos* (táctica de disponibilidad/rendimiento del material del curso).
- **Motivación:** `order-service` es el servicio con más trabajo por request
  (validación de JWT, consulta a PostgreSQL, reglas de pedido, outbox) y corría
  como **un solo proceso uvicorn** (`entrypoint.sh` no usa `--workers`). Con
  carga concurrente, la cola del proceso y el pool de conexiones se saturan
  antes que el resto del sistema.
- **Mecanismo esperado:** distribuir requests entre tres procesos independientes,
  reduciendo la cola por proceso y aprovechando varios núcleos de CPU. El
  health check retira réplicas enfermas; `leastconn` evita concentrar trabajo en
  una réplica lenta.
- **Limitaciones y riesgos:**
  - El balanceador es un nuevo punto único: si `order-lb` cae, se pierde el
    acceso a pedidos. En producción requeriría redundancia (p. ej. dos LB con
    IP virtual) — fuera del alcance del laboratorio.
  - Las réplicas **comparten PostgreSQL**; el pool por proceso y la CPU de la
    base siguen siendo un límite global. Se espera una rodilla cuando la base
    se sature, no un escalamiento lineal indefinido.
  - Tres réplicas consumen más RAM/CPU que una; el beneficio debe superar ese
    costo.
  - El outbox se replica: es seguro porque el relay usa
    `FOR UPDATE SKIP LOCKED` (`order-service/app/events/outbox.py`), pero se
    verificó explícitamente para no duplicar eventos.

---

## 4. Escenario de calidad (seis partes)

| Elemento | Definición |
|---|---|
| **Fuente** | Clientes virtuales JMeter en la misma máquina del stack (generador y servidor comparten CPU; limitación declarada), con cuentas de cliente del sistema |
| **Estímulo** | Ráfaga sostenida de peticiones del flujo real a 1, 50, 200 y 500 usuarios concurrentes, con rampa gradual |
| **Artefacto** | `api-gateway:8080` → `POST /auth/login`, `GET /menu`, `POST /orders`, `GET /orders/{id}/status` |
| **Entorno** | Stack completo en Docker Compose (Máquina A); tráfico normal en los niveles bajos y sobrecarga en los altos; sin otros procesos de usuario |
| **Respuesta** | Antes: el gateway envía todo a una instancia. Después: el gateway envía al LB, que distribuye por `leastconn` y retira réplicas con health check fallido |
| **Medida** | p95 < 500 ms en el nivel de 50 usuarios, tasa de error real < 1 %, throughput sostenido creciente y rodilla identificada (o ausencia justificada) |

**SLO de referencia (objetivos, no resultados):** mantener p95 bajo 500 ms y
errores reales bajo 1 % con 50 usuarios; aumentar el throughput máximo sostenible
frente al baseline sin degradar la latencia en los niveles bajos.

---

## 5. Implementación

### Prerrequisitos

- Docker Desktop / Docker Engine con Compose v2.
- Apache **JMeter 5.6.3** en la máquina generadora (heap de 2–4 GB para 500 hilos;
  `run.ps1` lo configura con `HEAP`).
- Python 3.10+ (solo biblioteca estándar) para los scripts de datos y resumen;
  `matplotlib` para las gráficas.
- Dos máquinas en la misma LAN (recomendado). Si solo hay una, declarar la
  limitación en el informe (generador y servidor comparten CPU).

### Secuencia

La matriz completa se ejecuta con un solo comando, que hace todo por fase
(stack limpio → smoke → 500 cuentas → calentamiento → 4 niveles × 3 reps →
evidencia → gráficas):

```bash
# 1. Configuración local (no se versiona)
cp .env.lab5.example .env.lab5

# 2. Matriz completa before + after (≈ 90–110 min)
powershell -NoProfile -ExecutionPolicy Bypass `
  -File tests/performance/run-all.ps1

# 3. (Opcional) regenerar gráficas y tabla para el informe
python tests/performance/charts.py --auto-knee
python tests/performance/report_table.py
```

Si se prefiere ejecutar por partes:

```bash
# Fase BEFORE: compose base, una instancia
powershell -NoProfile -ExecutionPolicy Bypass -File tests/performance/stack.ps1 -Phase before -Fresh -Wait
python tests/performance/setup-data.py --users 500 --out tests/performance/data/users-bulk.csv
powershell -NoProfile -ExecutionPolicy Bypass -File tests/performance/smoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests/performance/run.ps1 `
  -Phase before -Warmup -UsersCsv tests/performance/data/users-bulk.csv
powershell -NoProfile -ExecutionPolicy Bypass -File tests/performance/run.ps1 `
  -Phase before -Levels 1,50,200,500 -Repeats 3 -SteadySeconds 120 `
  -UsersCsv tests/performance/data/users-bulk.csv

# Fase AFTER: overlay con LB + réplicas
powershell -NoProfile -ExecutionPolicy Bypass -File tests/performance/stack.ps1 -Phase after -Fresh -Wait
python tests/performance/setup-data.py --users 500 --out tests/performance/data/users-bulk.csv
powershell -NoProfile -ExecutionPolicy Bypass -File tests/performance/run.ps1 `
  -Phase after -Levels 1,50,200,500 -Repeats 3 -SteadySeconds 120 `
  -UsersCsv tests/performance/data/users-bulk.csv
```

`-Levels` se recibe como texto (`'1,50,200,500'`) y `run.ps1` valida que cada
nivel esté entre 1 y 1000 antes de invocar JMeter; así un parámetro mal escrito
no puede abrir millones de hilos.

`stack.ps1` usa siempre `--env-file .env.lab5`, de modo que los límites de tasa
del gateway son idénticos en ambas fases. `run.ps1` usa el mismo `.jmx` y los
mismos niveles/rampas.

### Archivos del cambio

| Archivo | Propósito |
|---|---|
| `docker-compose.lab5.yml` | Overlay: `order-lb`, réplicas 2 y 3, upstream del gateway |
| `infrastructure/lab5/haproxy.cfg` | Algoritmo, health checks, timeouts, resolvers, stats |
| `.env.lab5.example` | Puertos y límites de tasa del experimento |
| `tests/performance/flow.jmx` | Plan JMeter del flujo real |
| `tests/performance/data/users.csv` | Cuenta demo para verificación |
| `tests/performance/setup-data.py` | Crea/verifica usuarios de carga |
| `tests/performance/summarize.py` | Convierte `.jtl` en métricas del informe (ventana estable configurable) |
| `tests/performance/report_table.py` | Genera la tabla Markdown de resultados desde `summary.csv` |
| `tests/performance/compare.py` | Calcula el delta before/after por nivel (p95 y throughput) |
| `tests/performance/charts.py` | Genera latencia vs usuarios, throughput vs usuarios y error vs usuarios |
| `tests/performance/smoke.ps1` | Verificación funcional de punta a punta (1 usuario) |
| `tests/performance/run.ps1` | Ejecuta una fase/nivel con JMeter y agrega resultados |
| `tests/performance/run-all.ps1` | Orquesta la matriz completa y captura evidencia |
| `tests/performance/sample-stats.ps1` | Muestrea CPU/RAM de Docker durante las corridas |
| `tests/performance/stack.ps1` | Levanta/baja el stack por fase |
| `docs/lab5-performance/evidence/` | Evidencia: entorno, compose ps, docker stats y HAProxy |

### Adaptaciones técnicas justificadas

1. **Migraciones:** el `entrypoint.sh` ejecuta `alembic upgrade head` al arrancar.
   Con tres réplicas eso sería una carrera. La réplica 1 (servicio base) migra;
   las réplicas 2 y 3 arrancan `uvicorn` directamente. No cambia el esquema ni
   la funcionalidad.
2. **Seed:** `main.py` siembra MongoDB en el `lifespan`. Las réplicas 2 y 3 usan
   `SEED_MENU=false` para no sembrar tres veces.
3. **Rate limit:** el gateway aplica 120 req/min por usuario y 300 por IP. Un
   experimento con cientos de usuarios desde una IP quedaría dominado por 429.
   Se eleva el límite **en ambas fases** (`.env.lab5`) y se documenta como
   configuración de prueba; el patrón evaluado es Load Balancer, no Throttling.
4. **Sin cambios de código en el gateway:** `httputil.NewSingleHostReverseProxy`
   resuelve el nuevo hostname; el cambio es solo de configuración.

---

## 6. Configuración y fragmentos relevantes

### Balanceo y health checks (`infrastructure/lab5/haproxy.cfg`)

```haproxy
backend order_back
    balance leastconn
    option httpchk GET /health
    http-check expect status 200
    server order-1 order-service:8000 check resolvers docker resolve-prefer ipv4
    server order-2 order-service-2:8000 check resolvers docker resolve-prefer ipv4
    server order-3 order-service-3:8000 check resolvers docker resolve-prefer ipv4
```

Decisiones:

- **`leastconn` vs `roundrobin`:** con requests de costo variable (crear pedido
  consulta productos y escribe varias tablas), `leastconn` evita enviar trabajo
  nuevo a una réplica que aún tiene conexiones en curso.
- **HAProxy vs Nginx:** HAProxy ofrece health checks activos y consola de
  estadísticas en la versión open source; Nginx OSS solo tiene checks pasivos.
- **`resolvers docker`:** permite refrescar la IP de una réplica recreada sin
  reiniciar el LB (el DNS de Compose rota direcciones).
- **Timeouts:** `connect 3s`, `server 30s`; un backend colgado no retiene al
  cliente indefinidamente.

### Réplicas (`docker-compose.lab5.yml`)

```yaml
order-service-2:
  extends:
    file: docker-compose.p2.yml
    service: order-service
  container_name: panaderia-p2-order-service-2
  command: ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port 8000"]
  environment:
    SEED_MENU: "false"
```

El `extends` garantiza que las réplicas usen la misma imagen, variables,
dependencias y redes que la instancia base; solo cambian el nombre y el comando.

### Gateway (`docker-compose.lab5.yml`)

```yaml
api-gateway:
  environment:
    ORDER_URL: http://order-lb:8081
    RATE_LIMIT_USER_PER_MINUTE: ${RATE_LIMIT_USER_PER_MINUTE:-10000000}
    RATE_LIMIT_IP_PER_MINUTE: ${RATE_LIMIT_IP_PER_MINUTE:-10000000}
  depends_on:
    order-lb:
      condition: service_started
```

### Verificación de la distribución

- Consola HAProxy: <http://localhost:8404/> (sesiones por servidor, estado de
  health checks).
- `docker compose ... ps` debe mostrar las tres réplicas `healthy`.
- Los logs de `order-service-2/3` deben mostrar requests atendidos.

---

## 7. Método de pruebas de carga

### Funcionalidad ejercitada

Flujo real de cliente: autenticarse, consultar el menú, crear un pedido para
llevar y consultar su estado. Ejercita gateway, identidad, JWT, PostgreSQL,
MongoDB (menú) y la lógica de pedidos. No es un endpoint artificial.

### Entorno

| Ítem | Valor |
|---|---|
| Máquina A (servidor + generador) | AMD Ryzen 5 3600 (6 núcleos / 12 hilos) · 32 GB RAM · Windows 11 IoT Enterprise LTSC 10.0.26100 · Docker Engine 29.9.3 · Compose v5.7.0 |
| VM de Docker | 12 CPUs · 16.7 GB RAM asignados |
| Máquina B (generador) | **No separada.** JMeter 5.6.3 corre en la misma Máquina A (`localhost:8080`). Sesgo declarado abajo. |
| Red | Loopback local; sin latencia LAN. Generador y stack comparten CPU, RAM y disco. |
| Réplicas (after) | 3 × `order-service` + 1 × HAProxy (`order-lb`) |
| Versión del proyecto | Rama `g3-H/lab05-load-balancer` (parámetros exactos en `results/manifest/`) |

**Independencia del generador (limitación declarada):** el entorno disponible
tenía una sola máquina, por lo que JMeter se ejecutó en `localhost` contra Docker
Desktop. La CPU, RAM y disco del generador compiten con el stack, sobre todo en
200 y 500 usuarios. La comparación before/after sigue siendo válida porque ambas
fases usaron la misma máquina, el mismo `.jmx`, el mismo heap de JMeter y la
misma ventana de medición; el sesgo se discute en la sección 9.

### Plan JMeter

`tests/performance/flow.jmx`:

- **Thread Group** parametrizado por propiedades: `-Jusers`, `-Jramp`,
  `-Jduration`, `-Jhost`, `-Jport`, `-JusersCsv`.
- **CSV Data Set Config** con `email,password` (reciclado; una cuenta demo para
  la verificación y `users-bulk.csv` con 500 cuentas para la matriz). El archivo
  **no lleva cabecera**: el plan declara `variableNames=email,password` y una
  cabecera se leería como un usuario inválido (esto se detectó y corrigió durante
  la verificación de 1 usuario).
- **Samplers:** `POST /auth/login` (extrae `access_token`), `GET /menu`,
  `POST /orders` (extrae `id`), `GET /orders/{id}/status`.
- **Aserciones:** el login debe devolver `access_token`; el menú, `product_id`;
  el pedido, `"id"`; el estado, `"status"`. Un 200 vacío no cuenta como éxito.
- **Sin listeners pesados** durante la medición: solo `.jtl` y reporte HTML.

### Niveles y tiempos

| Nivel (usuarios) | Ramp-up | Ventana estable | Duración total |
|---|---|---|---|
| 1 | 1 s | 120 s | 121 s |
| 50 | 60 s | 120 s | 180 s |
| 200 | 120 s | 120 s | 240 s |
| 500 | 180 s | 120 s | 300 s |

- **Calentamiento** (`-Warmup`): 1 usuario, 30 s, resultados descartados.
- **Repeticiones:** 3 por nivel y fase (24 corridas).
- **Misma semántica de request** antes y después. El único cambio es el stack.
- **Reset de estado:** `stack.ps1 -Fresh` recrea volúmenes antes de cada fase;
  los 500 usuarios de carga se recrean con `setup-data.py`. Dentro de una fase
  las repeticiones acumulan pedidos; se declara como limitación y se usan
  ventanas estables de 120 s.
- **Ventana de medición:** `summarize.py --steady-seconds 120` descarta la rampa
  de subida y calcula p95/throughput solo con los últimos 120 s de cada corrida.

### Ejecución headless

```bash
jmeter -n -t tests/performance/flow.jmx \
  -l results/after-50-r1.jtl \
  -e -o results/html/after-50-r1 \
  -Jusers=50 -Jramp=60 -Jduration=180 \
  -Jhost=192.168.1.10 -Jport=8080 \
  -JusersCsv=tests/performance/data/users-bulk.csv
```

### Definición de métricas

- **p95:** percentil nearest-rank sobre `elapsed` de las muestras dentro de la
  ventana estable (últimos 120 s), no sobre la rampa.
- **Throughput:** muestras / ventana efectiva de la corrida (120 s).
- **Error real:** muestras con `success=false`, incluyendo aserciones.
- **429:** se reporta aparte. En este laboratorio debe ser ~0; un 429 indica que
  el límite del gateway contaminó la medición.

`summarize.py` calcula y agrega estas métricas en `results/summary.csv`.

---

## 8. Resultados

Matriz ejecutada el **8 de diciembre de 2026** con 500 cuentas de carga, 3
repeticiones por nivel y ventana estable de 120 s (la rampa se descarta). Todos
los números salen de `results/summary.csv`; no hay valores estimados.

### Tabla de resultados (promedio de 3 repeticiones)

| Fase | Usuarios | Ramp-up / estable | Lat. prom (ms) | p95 (ms) | Throughput (req/s) | Error real (%) | 429 (%) |
|---|---|---|---|---|---|---|---|
| Before | 1 | 1 s / 120 s | 23.7 | 73.3 | 41.65 | 0.00 | 0.00 |
| Before | 50 | 60 s / 120 s | 270.6 | 570.0 | 184.23 | 0.00 | 0.00 |
| Before | 200 | 120 s / 120 s | 20 797.8 | 30 005.0 | 7.35 | 76.56 | 0.00 |
| Before | 500 | 180 s / 120 s | 20 879.4 | 30 006.0 | 18.45 | 70.63 | 0.00 |
| After | 1 | 1 s / 120 s | 25.7 | 77.0 | 38.46 | 0.00 | 0.00 |
| After | 50 | 60 s / 120 s | 154.7 | 615.7 | 325.62 | 0.00 | 0.00 |
| After | 200 | 120 s / 120 s | 563.8 | 2 314.0 | 348.70 | 0.17 | 0.00 |
| After | 500 | 180 s / 120 s | 1 524.0 | 7 571.0 | 319.25 | 4.48 | 0.00 |

Dispersión entre repeticiones (rango observado):

- Before: 1 → 41.3–41.9 req/s; 50 → 183.8–184.8 req/s (muy estable).
- After: 1 → 38.1–39.2 req/s; 50 → **279.4–365.1** req/s (mayor varianza,
  probablemente por calentamiento de conexiones de HAProxy y del pool);
  200 → 348.3–349.0 req/s (muy estable); 500 → 264.2–347.5 req/s con 4.0–4.8 %
  de error.

**Los 30 000 ms son el techo del timeout, no una latencia real.** El plan JMeter
fija `response_timeout = 30000`; en Before 200/500 el p95 coincide exactamente
con ese valor porque las peticiones no terminan y se cuentan como error. Por eso
el promedio de ≈20.8 s es una **cota inferior** y el throughput de esos niveles
mide solo lo que alcanzó a completarse antes del corte.

### Comparación before/after

| Usuarios | p95 before | p95 after | Δ p95 | req/s before | req/s after | Δ req/s | Error before | Error after |
|---|---|---|---|---|---|---|---|---|
| 1 | 73.3 | 77.0 | +5.0 % | 41.65 | 38.46 | −7.7 % | 0.00 | 0.00 |
| 50 | 570.0 | 615.7 | +8.0 % | 184.23 | 325.62 | **+76.7 %** | 0.00 | 0.00 |
| 200 | 30 005.0¹ | 2 314.0 | −92.3 % | 7.35 | 348.70 | ≈×47² | 76.56 | 0.17 |
| 500 | 30 006.0¹ | 7 571.0 | −74.8 % | 18.45 | 319.25 | ≈×17² | 70.63 | 4.48 |

¹ techo del timeout de 30 s. ² el multiplicador es real en throughput, pero el
valor base de *before* está subestimado por los timeouts: no representa
capacidad, representa lo que sobrevivió.

### Gráficas

1. **Latencia p95 vs usuarios** — `results/latency-vs-users.png`
2. **Throughput vs usuarios** — `results/throughput-vs-users.png`
3. **Error real vs usuarios** — `results/error-rate-vs-users.png` (evidencia adicional)

![Latencia p95 vs usuarios](../../results/latency-vs-users.png)

![Throughput vs usuarios](../../results/throughput-vs-users.png)

![Error real vs usuarios](../../results/error-rate-vs-users.png)

Cada punto es el promedio de 3 repeticiones y las barras muestran la desviación
estándar. La banda naranja marca el intervalo de rodilla.

### Análisis de rodilla

Criterio aplicado: se marca el intervalo donde **(a)** el p95 crece más rápido
que proporcionalmente, **(b)** el throughput deja de crecer y se aplana, o
**(c)** aparecen errores/timeouts.

- **Before — rodilla en 50–200 usuarios, con colapso.** Entre 50 y 200 el
  throughput cae de 184 a 7.4 req/s (−96 %), el p95 salta de 570 ms al techo de
  30 s y el error pasa de 0 % a 77 %. El `order-service` único deja de responder
  incluso a `/health` y Docker lo marca `unhealthy`; el script lo reinició en las
  cuatro repeticiones de 200/500 (`results/lab5-warnings.log`).
- **After — misma rodilla (50–200), pero sin colapso.** El throughput se aplana
  en ~320–350 req/s desde 50 usuarios y ya no se derrumba; el p95 crece de
  616 ms a 2.3 s (200) y 7.6 s (500), y el error sube de 0 % a 0.17 % y 4.5 %.
  Es saturación por cola, no caída del servicio.

Conclusión de la rodilla: el balanceador **no mueve el punto de saturación** en
este entorno, porque el recurso que se agota no está detrás de él
(`identity-service`). Lo que cambia es el **modo de falla**: de caída total
(7 req/s, 77 % de error) a degradación controlada (~320 req/s, 0.2–4.5 % de
error).

### Evidencias

- `.jtl` crudos: `results/<fase>-<usuarios>-r<rep>.jtl` (no versionados por
  tamaño; se adjuntan al PDF o se conservan localmente).
- Reportes HTML de JMeter: `results/html/<fase>-<usuarios>-r<rep>/`.
- Resumen y gráficas: `results/summary.csv`, `results/*.png`.
- Entorno: `docs/lab5-performance/evidence/environment.txt`.
- Estado de contenedores: `docs/lab5-performance/evidence/compose-ps-<fase>*.txt`.
- CPU/RAM por contenedor durante cada corrida:
  `docs/lab5-performance/evidence/stats-<fase>-<nivel>.csv`.
- HAProxy (estado y reparto por réplica):
  `docs/lab5-performance/evidence/haproxy-stats-after-*.csv`,
  `docs/lab5-performance/evidence/haproxy-stats-after-*.html` y
  `docs/lab5-performance/evidence/haproxy-console.png`.
- Reinicios por `unhealthy`: `results/lab5-warnings.log`.

---

## 9. Discusión

### Qué mejora y cuánto (observación)

- **Throughput:** con 50 usuarios el LB entrega **325.6 req/s frente a 184.2**
  (+76.7 %). Con 200, *before* se derrumba a 7.35 req/s (77 % de error) mientras
  *after* sostiene **348.7 req/s con 0.17 % de error**. Con 500, *after*
  mantiene 319.3 req/s y 4.5 % de error, frente a 18.5 req/s y 70.6 % de
  *before*.
- **Latencia de los endpoints balanceados:** en *after* 500, `GET /menu`
  promedia 11 ms (p95 21 ms), `POST /orders` 26 ms (p95 45 ms) y
  `GET /orders/{id}/status` 16 ms (p95 28 ms). Las tres réplicas responden
  rápido incluso con 500 hilos.
- **Costo del proxy:** con 1 usuario el p95 sube de 73.3 a 77.0 ms (+5 %) y el
  throughput baja de 41.7 a 38.5 req/s (−7.7 %). Es el precio del salto
  adicional, sin contención que compensar.
- **429:** cero en las 24 corridas. El límite elevado de `.env.lab5` aisló el
  patrón; los errores observados son timeouts de JMeter o 5xx, no *throttling*.

### Qué empeora y por qué (observación → inferencia)

- **En *after* el p95 crece con los usuarios aunque el throughput se mantenga:**
  616 ms (50) → 2.3 s (200) → 7.6 s (500). El culpable es `POST /auth/login`:
  promedia 500 ms (50), 2 208 ms (200) y 5 421 ms (500), mientras los demás
  endpoints siguen en decenas de milisegundos.
- **El cuello de botella se movió de `order-service` a `identity-service`.**
  Evidencia de CPU tomada durante las corridas (`evidence/stats-*.csv`, % sobre
  un núcleo): `identity-service` alcanza 719 % en *before* 200 y **768–813 % en
  *after* con 50–500 usuarios** (≈8 de los 12 vCPU del host). Cada réplica de
  `order-service` se queda en ~100 % y nunca satura.
- **Antes, el fallo era del servicio de pedidos:** en *before* 200/500
  `POST /orders`, `/menu` y `/status` dan 100 % de timeout a 30 s, mientras el
  login responde en 146–231 ms. El `/health` de `order-service` (que ejecuta
  `SELECT 1`) falla, Docker lo marca `unhealthy` y en *after* HAProxy lo saca de
  rotación; en *before* no hay LB y el gateway sigue enviando tráfico a la
  instancia moribunda. De ahí los 4 reinicios registrados en
  `results/lab5-warnings.log`.
- **El host también es un límite:** identity (~8 vCPU) + RabbitMQ (2.2–2.9) +
  las tres réplicas de pedidos (~1 cada una) superan los 12 vCPU. Por eso el
  throughput se aplana en ~330–350 req/s: no es el balanceador, es la máquina.
- **HAProxy repartió casi perfecto:** en *after* 500, 184 481 / 184 252 / 184 651
  peticiones por réplica (`leastconn`). Registró 3–4 fallos de health check por
  réplica bajo carga y todas volvieron a `UP`: el chequeo depende de la base y es
  frágil, pero el balanceador nunca sacó las tres a la vez.
- **Before 500 (18.5 req/s) rinde más que before 200 (7.35 req/s).** No es
  capacidad: con más hilos algunos alcanzan a completar antes del timeout. Es un
  artefacto de la censura a 30 s.

### Validez

Misma máquina, mismo `.jmx`, mismo heap de JMeter, mismos datos iniciales
(`-Fresh` + 500 cuentas) y 3 repeticiones por nivel. La comparación before/after
es consistente; el sesgo de una sola máquina se declara en la sección 11.

---

## 10. Recomendaciones

1. **Escalar el servicio que realmente se satura.** El LB resolvió la capa de
   pedidos, pero el techo medido está en `identity-service`: ~8 de 12 vCPU y
   logins de 2.2–5.4 s con 200–500 usuarios. Antes de agregar más réplicas de
   `order-service`, replicar la identidad y/o reducir el costo por login
   (reutilizar el JWT dentro de la sesión, cachear el resultado de bcrypt para
   el mismo usuario o bajar el *cost* si la política de seguridad lo permite).
2. **Separar el costo de autenticación del de negocio.** El plan actual hace
   login en cada iteración, así que 25 % de las peticiones pagan bcrypt. Un
   cliente real inicia sesión una vez y luego navega; con `Once Only Controller`
   o un token de duración de corrida, el mismo nivel de usuarios mediría el
   patrón sin amplificar el costo de autenticación.
3. **Hacer redundante el balanceador.** HAProxy quedó como un único punto de
   fallo y su health check depende de PostgreSQL (`SELECT 1`). En producción:
   dos instancias con keepalived/IP virtual (o el LB del proveedor) y un chequeo
   que no dependa de la base (p. ej. un endpoint de vida que no consulte la BD).
4. **Mantener el rate limiting como política, separado de la medición.** El
   límite elevado de `.env.lab5` fue correcto para aislar el patrón; en
   operación conviene un límite por usuario y otro por IP, con 429 explícitos.
5. **Repetir con think time y con dos máquinas.** Sin pausa entre peticiones, el
   nivel de 500 hilos es presión máxima por usuario y satura el host. Una pausa
   aleatoria (p. ej. 0.5–1.5 s) y un generador separado darían una curva más
   representativa y menos sesgada por la CPU del generador.

---

## 11. Limitaciones y reproducibilidad

- **Una sola máquina (sesgo declarado).** JMeter 5.6.3 y el stack Docker corren
  en el mismo host (Ryzen 5 3600, 6 núcleos/12 hilos, 32 GB; VM Docker de 12
  vCPU y 16.7 GB). La comparación before/after es válida porque ambos usaron el
  mismo hardware y plan, pero los niveles de 200/500 incluyen la competencia del
  generador. Durante la matriz el host quedó saturado: `identity-service` usó
  ~8 vCPU y RabbitMQ ~2.4, más las réplicas de pedidos.
- **Censura por timeout en before 200/500.** El plan corta a los 30 s; el p95 de
  esos niveles es el techo y el promedio es una cota inferior. No deben leerse
  como latencias reales, solo como evidencia de colapso.
- **Before 500 rinde más que before 200.** Artefacto de la censura: algunos
  hilos completan antes del timeout. No es capacidad adicional.
- **Reinicios durante la fase before.** `order-service` quedó `unhealthy` en las
  repeticiones de 200 y 500 y el orquestador lo reinició 4 veces
  (`results/lab5-warnings.log`). Eso restablece el servicio, pero altera el
  estado de esa repetición; se documenta en lugar de ocultarlo.
- **Bucle cerrado sin think time.** Cada hilo encadena peticiones sin pausa, así
  que "500 usuarios" significa presión máxima, no 500 clientes humanos.
- **Login en cada iteración.** 25 % de las peticiones son `POST /auth/login`
  (bcrypt). Esto sobrestima el peso de la autenticación frente a una sesión real.
- **Estado acumulado dentro de una fase.** `stack.ps1 -Fresh` reinicia los
  volúmenes solo al inicio de cada fase; entre repeticiones se acumulan pedidos.
  Se mitiga con la ventana estable de 120 s y se compara contra la misma
  condición en ambas fases.
- **Base de datos compartida.** PostgreSQL tiene `max_connections=100` para
  todos los servicios; con tres réplicas de pedidos el pool se reparte y puede
  saturarse antes que la CPU.
- **Health check frágil.** El chequeo de HAProxy ejecuta `SELECT 1`; bajo carga
  registró 3–4 fallos por réplica. Un chequeo de vida sin base sería más estable.
- **Dependencia de la rama del Laboratorio 4:** el overlay usa sus redes. Si
  `main` aún no la contiene, el PR debe integrarse después.
- **Docker Desktop en Windows:** la virtualización y el disco agregan varianza;
  se documenta la máquina y se repite 3 veces.
- **Rate limit elevado:** decisión explícita para aislar el patrón; queda en
  `.env.lab5.example` y en este README.
- **Sin WebSocket:** el flujo usa polling, igual que el sistema actual.

---

## 12. Pull Request

- Rama: `g3-H/lab05-load-balancer`
- PR: **pendiente de abrir** (se agregará la URL completa aquí y en el PDF).
