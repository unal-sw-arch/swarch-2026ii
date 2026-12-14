# Lab 6 · Parte B: herramientas del repuesto frío de `reports`

Herramientas del operador para preparar, vigilar y medir el repuesto frío
`reports-spare` ([decisión 0008](../../docs/arquitectura/decisiones/0008_cold_spare_reports_lab06.md)).
Solo usan la biblioteca estándar de Python, OpenSSL y la CLI de Docker, y
reutilizan `laboratory_05/environment/lab05_common.py`. Guardan sus registros
JSONL en `.local/lab06/` (ignorado por Git) y no imprimen secretos.

| Archivo | Responsabilidad |
| :--- | :--- |
| `monitor.py` | `prepare` crea el repuesto apagado; `watch` hace Ping/Echo a `/api/v1/reports/health` y arranca el repuesto tras 3 fallos de transporte, 502 o 504 (un 503 no lo dispara); `status` muestra los estados; `failback` vuelve manualmente al activo |
| `reports_probe.py` | Sesión DPoP de administrador que consulta `GET /api/v1/reports/summary` cada segundo y resume fallas, recuperación e interrupción más larga |
| `compare_sales.py` | Compara los pedidos cerrados en PostgreSQL con las ventas en MongoDB en una ventana UTC; con `--wait` mide cuánto tarda en converger y la profundidad de la cola |
| `run_failover.sh` | Prueba controlada: estados y `docker stats` previos, monitor, sonda, carga opcional, SIGKILL al activo, profundidad de la cola, convergencia y comparación final, todo en `.local/lab06/run-<fecha>/` |
| `summarize_runs.py` | Tabla Markdown de las medidas de una o varias corridas; con `--bundle-to` agrupa cada corrida en un archivo único `run-<fecha>.txt` |
| `lab06_common.py` | Registro JSONL con marcas de tiempo UTC, orden de Compose con el perfil `cold-spare` y estados del activo y del repuesto |
| `tests/` | Pruebas sin red ni Docker |

## Ejecución

En el servidor Linux, dentro del contenedor de herramientas del Lab 5 (tiene
Python, OpenSSL, la CLI de Docker y el socket del daemon). El nombre de
`PUBLIC_API_ORIGIN` resuelve a `127.0.0.1` dentro del contenedor:

```bash
tools() { laboratory_05/environment/lab05-docker.sh shell -c "$*"; }

tools python3 -B laboratory_06/cold_spare/monitor.py prepare
tools python3 -B laboratory_06/cold_spare/monitor.py status
tools python3 -B laboratory_06/cold_spare/monitor.py watch          # terminal 1
PROMETEO_LAB05_ADMIN_PASSWORD=... \
  tools python3 -B laboratory_06/cold_spare/reports_probe.py --hall-id 1 --duration 180   # terminal 2
tools python3 -B laboratory_06/cold_spare/compare_sales.py \
  --from 2026-12-14T15:00:00Z --to 2026-12-14T15:10:00Z --wait 60
tools python3 -B laboratory_06/cold_spare/monitor.py failback
```

Prueba completa en una sola orden (después de `prepare`):

```bash
PROMETEO_LAB05_ADMIN_PASSWORD=admin tools bash laboratory_06/cold_spare/run_failover.sh \
    --delay 20 --duration 90 --wait 60 --load-cycles 150
tools python3 -B laboratory_06/cold_spare/monitor.py failback
tools python3 -B laboratory_06/cold_spare/summarize_runs.py .local/lab06/run-*
# Publicar como evidencia: un archivo único por corrida
tools python3 -B laboratory_06/cold_spare/summarize_runs.py \
    --bundle-to laboratory_06/evidence .local/lab06/run-*
```

Sin el contenedor funcionan igual con `python3 -B` en un host con Python 3,
OpenSSL y la CLI de Docker; en ese caso, `--connect 127.0.0.1` conserva el
nombre del origen para TLS y DPoP.

Pruebas:

```bash
python3 -B -m unittest discover -s laboratory_06/cold_spare/tests -v
```

## Límites

- `watch` termina al restaurar el servicio o tras `--restore-timeout` (120 s):
  vigila un solo failover por ejecución.
- `compare_sales.py` compara por segundo completo: elija una ventana con margen
  alrededor de la prueba para no cortar un cierre en el borde.
- El acceso al socket de Docker da control total del daemon: úselo solo en las
  máquinas del laboratorio.
