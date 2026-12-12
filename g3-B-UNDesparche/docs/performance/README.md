# Laboratorio 5 — Throttling y evaluación de rendimiento

Guía técnica y registro de evidencia para la entrega de rendimiento y escalabilidad de UNDesparche (2026-II). El único patrón evaluado es **Throttling**. El piloto activo se conserva como evidencia funcional separada de los ensayos comparativos.

> Esta guía conserva los resultados históricos del patrón Throttling. La
> arquitectura de la rama `g3-B/feat-load-balancer` agrega HAProxy y dos
> instancias Events; su escenario, comparación de una/dos instancias y nueva
> evidencia se documentan por separado en la [guía de Load Balancer](load-balancer.md).

## 1. Equipo y entrega

- **Proyecto/equipo:** UNDesparche, `g3-B`
- **Integrantes:** Deibyd Santiago Barragán Gaitán, Jacobo Alzate Corredor, Víctor Camilo Cañón Castellanos y David Santiago Velásquez Gómez.
- **Curso:** Arquitectura de Software, Universidad Nacional de Colombia, 2026-II.
- **Patrón:** Throttling; limitar solicitudes de suscripción.
- **Rama:** `g3-B/lab05-subscription-throttling`.
- **Informe Classroom:** [undesparche-lab-05-throttling.pdf](../../output/pdf/undesparche-lab-05-throttling.pdf)
- **PR del Lab 5:** [#38](https://github.com/unal-sw-arch/swarch-2026ii/pull/38).

## 2. Arquitectura

### Antes: sin middleware de limitación

```mermaid
flowchart LR
  JM[JMeter] -->|POST subscribe y GET /events/| GW[Gateway sin limitador]
  GW --> EV[Events]
  EV --> DB[(EventsDB)]
  EV --> MQ[[RabbitMQ]] --> NS[Notifications]
```

### Después: limitador en el Gateway

```mermaid
flowchart LR
  JM[JMeter] -->|POST subscribe| GW[Gateway]
  GW --> TL{Throttling<br/>15 admisiones / ventana móvil 1 s}
  TL -->|admitida| EV[Events]
  TL -->|exceso: 429 + Retry-After| R[Respuesta directa]
  EV --> DB[(EventsDB)]
  EV --> MQ[[RabbitMQ]] --> NS[Notifications]
  JM -->|GET /events/ independiente| GW
  GW -->|GET sin límite de suscripción| EV
```

En ambas configuraciones se conserva la ruta de confirmación `Events → RabbitMQ → Notifications`. El `429` sale desde Gateway antes de invocar Events. `GET /events/` no coincide con la regla. La figura comparativa está también en el PDF. Como apoyo: [vista C&C actual](../../images/diagrama_cnc_throttling.svg), [capas](../../images/diagrama_capas_throttling.svg), [descomposición](../../images/diagrama_descomposition_throttling.svg) y [despliegue](../../images/diagrama_despliegue_throttling.svg). El [detalle arquitectónico existente](subscription-throttling.md) describe las responsabilidades y la táctica.

## 3. Patrón y táctica

Throttling limita el ritmo de trabajo que atraviesa el Gateway para proteger Events, PostgreSQL (EventsDB) y RabbitMQ de ráfagas por encima de la capacidad disponible. El riesgo de sobrecarga motiva el control; no demuestra por sí solo que alguno de esos recursos haya llegado a su límite. Para afirmar cuello de botella se necesitan tendencias reproducibles en latencia, throughput y errores, además de observabilidad de recursos y cola.

El middleware mantiene una deque de admisiones en una ventana móvil de un segundo y deja pasar como máximo 15 solicitudes coincidentes. Rechazar temprano reduce trabajo aguas abajo, pero hace que el cliente pierda ese intento y deba respetar `Retry-After` y reintentar. El contador es global para todos los eventos dentro de **un único proceso** Gateway; no se comparte entre procesos, réplicas ni reinicios.

## 4. Escenario de calidad

| Parte | Definición |
|---|---|
| Fuente | Personas que intentan suscribirse a un evento público recién difundido, representadas por JMeter. |
| Estímulo | Objetivo de 30 POST/s durante 30 s, con una consulta pública concurrente. |
| Artefacto | Gateway, Events, EventsDB y cadena de notificaciones por RabbitMQ. |
| Entorno | Docker Compose de laboratorio, un proceso Gateway y evento publicado. |
| Respuesta | Admitir hasta 15 solicitudes en cualquier ventana móvil de un segundo; excedente recibe `429` con `Retry-After`. |
| Medida | p95 de `201` ≤ 1 s; p95 de `429` ≤ 250 ms; GET públicos exitosos; persistencia y notificaciones contrastadas. |

## 5. Implementación y ejecución

### Prerrequisitos y configuración

Se requiere Docker Compose, Apache JMeter 5.5, un evento publicado y credenciales de configuración locales (no incluidas en evidencia). Para pruebas aisladas, el override [`docker-compose.lab5.yml`](docker-compose.lab5.yml) asigna el proyecto `throttle_lab`, redes/volúmenes propios, Gateway en `8100`, proceso sin recarga automática y cuotas fijas de CPU/memoria. El generador JMeter usa 2 CPU y 2 GiB (heap de 1 GiB). Mantenga `NOTIFICATIONS_ENABLED=true`, `EMAIL_DRY_RUN=true`, `SUBSCRIPTION_RATE_LIMIT=15` y no envíe correos reales. La línea base reconstruida usa exactamente el mismo Compose y código con `SUBSCRIPTION_THROTTLE_ENABLED=false`; la variante activa usa `true` (valor por defecto también en los despliegues ordinarios).

La suscripción externa admite autenticación opcional: el cuerpo JSON requiere el correo sintético, por ejemplo `{"email":"jmeter-<uuid>@example.com"}`. No se necesita token para ese flujo.

```powershell
docker compose -p throttle_lab -f docker-compose.yml `
  -f docs/performance/docker-compose.lab5.yml up -d --build --scale frontend=0
docker compose -p throttle_lab -f docker-compose.yml `
  -f docs/performance/docker-compose.lab5.yml ps
```

Crear/publicar un evento de prueba con el flujo autenticado de administración de eventos y anotar su ID; no reutilizar un estado de base distinto entre corridas. Verificar salud de servicios, `GET /events/` → 200, POST individual → 201, fila en EventsDB y confirmación dry-run. Con el limitador activo, provocar una ráfaga corta y verificar `429`, encabezado `Retry-After` entero positivo igual a `retry_after_seconds`; el rechazo no debe crear fila ni notificación.

```powershell
docker compose logs --since 5m gateway events notifications_service rabbitmq
docker compose -p throttle_lab -f docker-compose.yml `
  -f docs/performance/docker-compose.lab5.yml down
```

Los volúmenes persistentes solo deben eliminarse en un entorno efímero dedicado después de conservar evidencia; no ejecutar `down -v` sobre datos de desarrollo.

## 6. Código y decisiones

- `gateway/app/main.py`: registro del middleware con `max_requests=config.SUBSCRIPTION_RATE_LIMIT`.
- `gateway/app/config.py`: valor por defecto `15` y validación positiva; Compose propaga `${SUBSCRIPTION_RATE_LIMIT:-15}`.
- `gateway/app/subscription_throttle.py`: coincide solo con método POST y ruta `/events/{id}/subscribe/`; deque temporal y lock asíncrono implementan la ventana móvil.
- `gateway/app/subscription_throttle.py`: contrato de exceso: HTTP 429, `Retry-After` y cuerpo `retry_after_seconds`.
- `gateway/app/routers/events.py`: autenticación opcional para suscripción pública; proxy a Events tras admisión.

El Gateway es el punto común de entrada y rechaza antes de consumir capacidad de Events, DB o RabbitMQ. El límite no controla otras rutas ni protege si se accede directamente a Events. En la línea base de rendimiento se debe omitir exclusivamente el registro del middleware en un montaje de laboratorio versionado; conservar el mismo código de negocio y topología.

## 7. Método JMeter

El plan de concurrencia versionado es [`gateway/tests/subscriptions-load.jmx`](../../gateway/tests/subscriptions-load.jmx), parametrizado con `THREADS`, `RAMP_SECONDS`, `DURATION_SECONDS`, `POST_DELAY_MS`, `EMAIL_PREFIX` y `RESULTS_FILE`; `GET /events/` corre en su propio hilo. El perfil de tasa objetivo está separado en [`gateway/tests/subscriptions-rate.jmx`](../../gateway/tests/subscriptions-rate.jmx): 60 hilos POST comparten el temporizador Constant Throughput a 1800 muestras/minuto (30/s), más el hilo GET. El modo compartido impide multiplicar el objetivo por el número de hilos. El mismo modo se usa en ambas variantes.

Comparar mismo commit/código y despliegue con middleware omitido (línea base reconstruida si no existe una revisión histórica equivalente) y middleware activo a 15. Registrar commit, diff de montaje, variables, recursos y orden real. Compose aislado: un Gateway sin reload, PostgreSQL y RabbitMQ de prueba, `NOTIFICATIONS_ENABLED=true`, `EMAIL_DRY_RUN=true`, evento publicado y correos sintéticos únicos. Preferir JMeter en segundo equipo; si corre junto a los servicios, limitar CPU/memoria del generador, medir consumo y reconocer la interferencia.

Barrido por variante: 1, 10, 15, 20, 25, 30 y 50 hilos POST, más un hilo GET; 10 s de rampa, 10 s de estabilización y 30 s medidos; tres repeticiones por nivel, orden intercalado. Recortar la misma ventana por marcas de tiempo, guardar el JTL completo y verificar el estado inicial en cada repetición. Escalar a 200 y 500 hilos solo si generador y servicios conservan margen y se recuperan. Detener ante reinicios, recursos agotados o fallos GET sostenidos. Si la transición queda amplia, añadir nivel intermedio en ambas variantes.

Validar por separado la ráfaga a tasa objetivo: 30 POST/s durante 30 s estables, control de tasa compartido y suficientes hilos; aceptar 29–31/s como media operativa y publicar distribución por segundo. Si el generador no sostiene la tasa, ajustar y repetir; separar esa conclusión del barrido por concurrencia.

El orquestador [`run-sweep.ps1`](run-sweep.ps1) prepara el evento 1 como publicado y en curso, actualiza sus fechas, borra solo sus suscripciones y guarda JTL completo, HTML nuevo, manifiesto, logs, CPU/memoria, profundidad de RabbitMQ y conciliación de EventsDB/dry-run. Genera además la distribución POST/201/429 por segundo. Usa un `RunTag` nuevo para no sobrescribir evidencia previa. Ejemplos (PowerShell desde la raíz del repositorio):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File docs/performance/run-sweep.ps1 -Levels '1,10,15,20,25,30,50' -Repetitions 3 -RunTag rerun-01
# La tasa objetivo usa el mismo override de recursos en las dos variantes:
powershell -NoProfile -ExecutionPolicy Bypass `
  -File docs/performance/run-sweep.ps1 -RateProfile -Repetitions 3 -RunTag rate-01 `
  -GeneratorCpu '4' -GeneratorMemory '4g' -JmeterXmxMb 2048
```

El perfil de concurrencia asigna 1 CPU a Events y limita JMeter a 2 CPU/2 GiB. Para la prueba independiente a 30 POST/s, `docker-compose.lab5-rate.yml` asigna 2 CPU a Events y JMeter usa 4 CPU/4 GiB/2 GiB de heap; se aplican igual a base y activa. Esta ampliación respondió a la primera corrida de tasa, que alcanzó solo 25 POST/s, registró 23 POST inesperados en la ventana (32 en todo el JTL) y un GET fallido, mientras Events llegó repetidamente a ~100% de su límite de 1 CPU. El conteo de `201` de JMeter (1.189) no coincidió con EventsDB/dry-run (1.221). Esa corrida se conserva pero se excluye; las corridas válidas son las que cumplen 29–31 POST/s de media. El temporizador compartido de JMeter 5.5 apunta a 1800 muestras/min. El conteo E2E usa la corrida completa en JMeter, EventsDB y dry-run; los caudales comparativos usan únicamente los 30 s estables. Excluir secretos y datos personales.

## 8. Resultados

### Piloto activo observado el 2026-12-07

El piloto previo registró 853 POST en unos 30 s (30.07/s), 406 `201` (13.53/s), 447 `429` (52.4%) y 29/29 GET `200`; el p95 fue 233 ms para `201` y 2 ms para `429`. EventsDB y dry-run coincidieron en las 406 altas. Sirve como evidencia de funcionamiento, no como comparación ni como parte del barrido. Véanse el [JTL](jmeter-results-2026-12-07.jtl), el [reporte HTML](jmeter-html-report-2026-12-07/index.html) y la [nota de evidencia](evidence-2026-12-07.md).

### Barrido comparable y perfil de tasa

Las corridas válidas se ejecutaron el **8 de diciembre de 2026 (COT), 19:30–21:01**. Cada perfil usa 10 s de rampa, 10 s de estabilización y una ventana estable de 30 s. Las celdas muestran mediana [mín–máx] entre repeticiones. `Media POST` usa todos los POST de la ventana; p95 `201` y p95 `429` se calculan por separado. El denominador de porcentajes es el total de POST. Los `429` validados por el JMX solo cuentan como rechazos esperados en activa. El resultado GET muestra porcentaje de 200 y los fallos se informan aparte (0 en todas las ventanas válidas). E2E muestra las repeticiones cuya cuenta de `201` de la corrida completa coincide con EventsDB y dry-run.

| Perfil (rampa/estab./medición) | Variante | Hilos POST | n | Media POST / p95 `201` (ms) | p95 `429` (ms) | Intentos/s | `201`/s | `429` (%) | Inesperados (%) | GET 200 (%) | E2E | JTL crudos |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| Concurrencia 10/10/30 s | Activa | 1 | 3 | 30.90 [26.07–35.43] / 41 [30–85] | — | 1.00 [1.00–1.03] | 1.00 [1.00–1.03] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/active-threads-1-r1-fixture-v3.jtl) · [r2](evidence/active-threads-1-r2-fixture-v3.jtl) · [r3](evidence/active-threads-1-r3-fixture-v3.jtl) |
| Concurrencia 10/10/30 s | Base | 1 | 3 | 26.97 [24.81–30.53] / 33 [28–48] | — | 1.03 [1.00–1.03] | 1.03 [1.00–1.03] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/baseline-threads-1-r1-fixture-v3.jtl) · [r2](evidence/baseline-threads-1-r2-fixture-v3.jtl) · [r3](evidence/baseline-threads-1-r3-fixture-v3.jtl) |
| Concurrencia 10/10/30 s | Activa | 10 | 3 | 32.22 [30.21–43.81] / 69 [64–87] | — | 10.13 [10.07–10.13] | 10.13 [10.07–10.13] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/active-threads-10-r1-fixture-v3.jtl) · [r2](evidence/active-threads-10-r2-fixture-v3.jtl) · [r3](evidence/active-threads-10-r3-fixture-v3.jtl) |
| Concurrencia 10/10/30 s | Base | 10 | 3 | 29.82 [29.78–37.39] / 68 [68–72] | — | 10.13 [10.10–10.17] | 10.13 [10.10–10.17] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/baseline-threads-10-r1-fixture-v3.jtl) · [r2](evidence/baseline-threads-10-r2-fixture-v3.jtl) · [r3](evidence/baseline-threads-10-r3-fixture-v3.jtl) |
| Concurrencia 10/10/30 s | Activa | 15 | 3 | 39.32 [35.38–40.60] / 78 [73–82] | 2 [2–3] | 15.17 [15.13–15.20] | 13.87 [13.80–13.93] | 8.37 [8.13–9.21] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/active-threads-15-r1-fixture-v4.jtl) · [r2](evidence/active-threads-15-r2-fixture-v4.jtl) · [r3](evidence/active-threads-15-r3-fixture-v4.jtl) |
| Concurrencia 10/10/30 s | Base | 15 | 3 | 39.82 [35.18–41.67] / 75 [71–81] | — | 15.17 [15.07–15.20] | 15.17 [15.07–15.20] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/baseline-threads-15-r1-fixture-v4.jtl) · [r2](evidence/baseline-threads-15-r2-fixture-v4.jtl) · [r3](evidence/baseline-threads-15-r3-fixture-v4.jtl) |
| Concurrencia 10/10/30 s | Activa | 20 | 3 | 29.85 [28.30–33.30] / 74 [73–94] | 2 [2–2] | 20.40 [20.27–20.53] | 14.20 [14.07–14.23] | 30.59 [30.23–30.84] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/active-threads-20-r1-fixture-v4.jtl) · [r2](evidence/active-threads-20-r2-fixture-v4.jtl) · [r3](evidence/active-threads-20-r3-fixture-v4.jtl) |
| Concurrencia 10/10/30 s | Base | 20 | 3 | 45.24 [41.37–47.02] / 78 [74–78] | — | 20.10 [20.00–20.20] | 20.10 [20.00–20.20] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/baseline-threads-20-r1-fixture-v4.jtl) · [r2](evidence/baseline-threads-20-r2-fixture-v4.jtl) · [r3](evidence/baseline-threads-20-r3-fixture-v4.jtl) |
| Concurrencia 10/10/30 s | Activa | 25 | 3 | 36.29 [29.97–43.32] / 130 [114–198] | 2 [2–2] | 25.43 [25.00–25.57] | 14.30 [14.07–14.47] | 43.73 [43.12–44.07] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/active-threads-25-r1-fixture-v6.jtl) · [r2](evidence/active-threads-25-r2-fixture-v6.jtl) · [r3](evidence/active-threads-25-r3-fixture-v6.jtl) |
| Concurrencia 10/10/30 s | Base | 25 | 3 | 52.34 [51.50–53.82] / 85 [82–85] | — | 24.93 [24.87–24.97] | 24.93 [24.87–24.97] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/baseline-threads-25-r1-fixture-v6.jtl) · [r2](evidence/baseline-threads-25-r2-fixture-v6.jtl) · [r3](evidence/baseline-threads-25-r3-fixture-v6.jtl) |
| Concurrencia 10/10/30 s | Activa | 30 | 3 | 56.36 [41.43–59.64] / 282 [211–285] | 2 [2–2] | 29.83 [29.67–30.43] | 14.20 [14.00–14.43] | 52.57 [52.13–53.07] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/active-threads-30-r1-fixture-v4.jtl) · [r2](evidence/active-threads-30-r2-fixture-v4.jtl) · [r3](evidence/active-threads-30-r3-fixture-v4.jtl) |
| Concurrencia 10/10/30 s | Base | 30 | 3 | 119.10 [72.61–202.52] / 491 [156–825] | — | 28.07 [26.00–29.30] | 28.07 [26.00–29.30] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/baseline-threads-30-r1-fixture-v4.jtl) · [r2](evidence/baseline-threads-30-r2-fixture-v4.jtl) · [r3](evidence/baseline-threads-30-r3-fixture-v4.jtl) |
| Concurrencia 10/10/30 s | Activa | 50 | 1 | 69.73 [69.73–69.73] / 398 [398–398] | 3 [3–3] | 48.40 [48.40–48.40] | 14.03 [14.03–14.03] | 71.01 [71.01–71.01] | 0 [0–0] | 100 [100–100] | 1/1 | [r1](evidence/active-threads-50-r1-fixture-v4.jtl) |
| Concurrencia 10/10/30 s | Base | 50 | 1 | 982.79 [982.79–982.79] / 1338 [1338–1338] | — | 25.73 [25.73–25.73] | 25.73 [25.73–25.73] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 1/1 | [r1](evidence/baseline-threads-50-r1-fixture-v4.jtl) |
| Tasa objetivo 10/10/30 s | Activa | 60 | 3 | 22.89 [22.25–22.93] / 79 [77–82] | 2 [2–2] | 30.30 [30.30–30.30] | 14.43 [14.43–14.47] | 52.37 [52.26–52.37] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/active-target-30rps-r1-fixture-v5.jtl) · [r2](evidence/active-target-30rps-r2-fixture-v5.jtl) · [r3](evidence/active-target-30rps-r3-fixture-v5.jtl) |
| Tasa objetivo 10/10/30 s | Base | 60 | 3 | 56.03 [53.58–61.50] / 89 [83–98] | — | 30.30 [30.27–30.33] | 30.30 [30.27–30.33] | 0 [0–0] | 0 [0–0] | 100 [100–100] | 3/3 | [r1](evidence/baseline-target-30rps-r1-fixture-v5.jtl) · [r2](evidence/baseline-target-30rps-r2-fixture-v5.jtl) · [r3](evidence/baseline-target-30rps-r3-fixture-v5.jtl) |

El caudal es por ventana estable y se divide por 30 s. La tabla se generó desde [`sweep-summary-common.csv`](evidence/sweep-summary-common.csv); cada JTL enlazado tiene su manifiesto, logs, muestras de recursos, cola y conteo E2E con el mismo ID en [evidence/](evidence/). El orquestador también genera un HTML de JMeter por corrida localmente; esos tableros son salidas derivadas e ignoradas por Git, regenerables desde cada JTL. El JTL/tabla de una corrida se excluye si no alcanza estímulo o no completa reconciliación; el registro queda en [`excluded-runs.csv`](evidence/excluded-runs.csv) y todos los resultados originales en [`sweep-summary-all-runs.csv`](evidence/sweep-summary-all-runs.csv).

Figuras generadas desde el mismo resumen: [p95 de `201` frente a hilos](evidence/p95-201-by-threads.png), [intentos y altas por segundo](evidence/attempts-and-201-per-second.png), [p95 de `429` por separado](evidence/p95-429-by-threads.png) y [distribución por segundo del perfil objetivo](evidence/target-rate-per-second.png). Para esta última, la media de las tres corridas fue 30.30 POST/s en ambas variantes. Los buckets crudos oscilaron entre 28 y 32 POST/s; la mediana por segundo estuvo entre 29 y 31. En activa, las altas `201` oscilaron entre 12 y 15/s por bucket (medianas de 14–15/s) frente a 30.30 intentos/s.

## 9. Discusión y limitaciones

El nivel intermedio estrecha el cambio por variante. En base, p95 `201` se mantiene entre 78 ms [74–78] a 20 hilos y 85 ms [82–85] a 25; el salto repetido aparece entre **25 y 30 hilos**, donde llega a 491 ms [156–825]. En activa el p95 aumenta ya entre **20 y 25 hilos** (74 [73–94] a 130 [114–198] ms) y continúa a 282 [211–285] ms a 30. Las repeticiones de 25 y 30 no se solapan en activa. Por eso se informa el intervalo observado por variante y no un punto único universal. El mayor p95 base coincide con Events llegando repetidamente al presupuesto de CPU; el limitador mantiene las admisiones cerca de 14/s y devuelve rechazos rápidos. A 50 hilos, una corrida de base llegó a p95 1338 ms y mantuvo Events aproximadamente 95–101% del límite de 1 CPU; el control detuvo la escalada. Se hizo una corrida activa de referencia al mismo nivel, que mantuvo p95 398 ms y GET 100%, pero n=1 impide estimar variabilidad. No se probaron 200/500 por falta de margen en Events. No confundir estas inflexiones con la meseta de admisión: activa rechazó 8.37% a 15 hilos, 30.59% a 20, 43.73% a 25, 52.57% a 30 y 71.01% a 50.

En el perfil separado de 30 POST/s, base sostuvo 30.30/s con p95 `201` de 89 ms; activa conservó la misma tasa de intentos, admitió 14.43/s y rechazó 52.37%, con p95 `201` de 79 ms y p95 `429` de 2 ms. GET fue 100% exitoso en cada ventana de ambas variantes; no hubo fallos POST inesperados en las corridas válidas. Las 44 corridas válidas conciliaron `201` del JTL completo con EventsDB y dry-run. Son observaciones de esta topología y presupuesto de recursos; no constituyen una prueba de causalidad universal.

La línea base es reconstruida en el mismo código y Compose con `SUBSCRIPTION_THROTTLE_ENABLED=false`; la activa registra el middleware con límite 15. JMeter y servicios corrieron en el mismo host Windows/Docker Desktop, por lo que comparten CPU física. Para el perfil objetivo se elevó el límite de Events a 2 CPU y el generador a 4 CPU/4 GiB; ambas variantes usan el mismo presupuesto. La primera corrida objetivo, a 25/s, tuvo 23 POST inesperados en la ventana (32 en la corrida completa), un GET fallido y un desfase E2E (1.189 `201` en JMeter frente a 1.221 en EventsDB/dry-run); se excluyó y se repitió tras ajustar recursos. La corrida base a 50 hilos se detuvo tras mantener Events entre 95–101% de su presupuesto de 1 CPU; por esa señal se omitieron niveles 200/500 y las otras repeticiones de 50. El reporte conserva la fecha real COT por manifiesto y clasifica cada omisión en `excluded-runs.csv`.

## 10. Recomendaciones

1. **Ajustar `SUBSCRIPTION_RATE_LIMIT`** con p95 de `201`, rechazos, tasa objetivo y cola de notificaciones. Verificar al menos tres repeticiones antes/después en los mismos niveles; confirmar p95, `429`, GET, persistencia y drenaje de cola.
2. **Adoptar contador compartido** si se agregan procesos o réplicas para conservar el límite global. Verificar con dos Gateway concurrentes que la admisión agregada no exceda el umbral de ventana; probar disponibilidad y comportamiento del almacén compartido.

### Criterios de publicación

La guía, el resumen común y las figuras contienen las mediciones válidas y las omisiones. El informe PDF enlaza el [PR del Lab 5](https://github.com/unal-sw-arch/swarch-2026ii/pull/38). Mantener tablas, cifras y curvas alineadas con [`sweep-summary-common.csv`](evidence/sweep-summary-common.csv) al regenerar el PDF.

