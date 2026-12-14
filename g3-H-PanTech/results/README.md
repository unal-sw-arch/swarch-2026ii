# Resultados del Laboratorio 5

Este directorio guarda la evidencia cruda y los resúmenes. **No se versionan
números inventados**: todo sale de ejecutar `tests/performance/run.ps1` contra
el stack real.

## Nombres

```
results/
├── before-<usuarios>-r<rep>.jtl       # datos crudos JMeter (fase before)
├── after-<usuarios>-r<rep>.jtl        # datos crudos JMeter (fase after)
├── summary.csv                        # métricas agregadas por summarize.py
├── manifest/                          # parámetros de cada corrida (JSON)
├── latency-vs-users.png               # p95 before/after
├── throughput-vs-users.png            # req/s before/after
├── error-rate-vs-users.png            # error real before/after
├── html/
│   └── <fase>-<usuarios>-r<rep>/      # reporte HTML de JMeter
└── README.md
```

## Métricas del resumen

`summarize.py` escribe una fila por sampler y una fila `TOTAL`:

| Columna | Definición |
|---|---|
| `samples` | muestras ejecutadas |
| `avg_ms`, `p50_ms`, `p95_ms`, `p99_ms` | latencia (nearest-rank) |
| `throughput_rps` | muestras / ventana efectiva de la corrida |
| `error_pct` | `success=false` sobre el total |
| `http_429_pct` | respuestas 429 (debe ser ~0 en este laboratorio) |
| `window_s` | duración efectiva de la ventana (120 s con `--steady-seconds 120`) |

`summarize.py` descarta la rampa de subida: por defecto `run.ps1` mide solo los
últimos 120 s de cada corrida. Así el p95 y el throughput describen el estado
estable y no la transición.

## Gráficas

Para el informe se grafican, con los datos de `summary.csv` (filas `TOTAL`):

1. **Latencia p95 vs usuarios** — series `before` y `after`, misma escala.
2. **Throughput vs usuarios** — series `before` y `after`.
3. **Error real vs usuarios** — evidencia adicional.

Cada punto es el promedio de las repeticiones y las barras muestran la
desviación estándar. La tabla Markdown se regenera con:

```bash
python tests/performance/report_table.py --summary results/summary.csv
```

y el delta before/after por nivel con:

```bash
python tests/performance/compare.py --summary results/summary.csv
```
