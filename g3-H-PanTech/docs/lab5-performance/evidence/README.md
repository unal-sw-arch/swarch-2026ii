# Evidencia del Laboratorio 5

Capturas generadas automáticamente por `tests/performance/run-all.ps1` durante
la matriz before/after. No son números inventados: son salidas de Docker,
HAProxy y JMeter en la máquina de laboratorio.

## Archivos

| Archivo | Contenido |
|---|---|
| `environment.txt` | Fecha, rama/commit, versiones de Docker/Compose/JMeter/Python, CPU, RAM y SO. |
| `compose-ps-<fase>.txt` | `docker compose ps` al inicio de cada fase. |
| `compose-ps-<fase>-<nivel>.txt` | `docker compose ps` al terminar cada nivel. |
| `docker-stats-<fase>-idle.csv` | CPU/RAM de los contenedores antes de la carga. |
| `docker-stats-<fase>-after-<nivel>.csv` | CPU/RAM al terminar el nivel. |
| `stats-<fase>-<nivel>.csv` | Muestreo de CPU/RAM cada 10 s **durante** la corrida. |
| `haproxy-stats-after-*.csv` | Consola CSV de HAProxy: estado y sesiones por réplica. |
| `haproxy-stats-after-*.html` | Página de estadísticas de HAProxy guardada. |
| `haproxy-console.png` | Captura de la consola de HAProxy (3 réplicas `UP`, reparto y errores). |
| `../../results/lab5-warnings.log` | Contenedores que quedaron `unhealthy` tras una corrida (si hubo). |

## Limitación

El generador JMeter y el stack Docker comparten la misma máquina (Ryzen 5 3600,
12 hilos, 32 GB; VM Docker de 12 CPUs y 16.7 GB). La comparación before/after es
válida porque ambas fases usaron el mismo hardware y el mismo plan, pero los
niveles de 200/500 usuarios incluyen la competencia de CPU/RAM del generador.
