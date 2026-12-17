# Análisis del throttling de recomendaciones — laboratorio 5, escenario 2

Compara ejecuciones **reales** de Apache JMeter antes y después de introducir
el throttle en el API Gateway. Before se mide con el código de `main`
(`c4a912d`, sin throttle) y after con `feature/lab05-recommendations-throttling`,
con el mismo plan, los mismos datos y los mismos recursos. La guía técnica
(diagramas, escenario, configuración, comandos) está en
[`lab05_throttling/README.md`](../lab05_throttling/README.md).

El análisis no ejecuta JMeter ni despliega servicios: solo lee los manifiestos y
JTL de `data/raw/`.

## Correspondencia con el PDF

| Requisito del enunciado | Implementación/evidencia |
| --- | --- |
| Un patrón y su táctica | Throttling; Manage Work Requests + Bound Queue Sizes (`lab05_throttling/README.md` §3) |
| Escenario de seis partes con metas medibles | `lab05_throttling/README.md` §4 |
| Funcionalidad real Frontend → Gateway → microservicio → BD | `GET /api/recommendations` con JWT → Recommendation → Qdrant + PostgreSQL |
| Baseline antes de cambiar la arquitectura | Fase before con el código de `main` y los mismos recursos (`compose.baseline-resources.yaml`) |
| Plan JMeter reproducible | `lab05_throttling/jmeter/recommendations.jmx` + `lab05.properties` + `Dockerfile` |
| Cargas 1/50/200/500, rampa gradual y ventana estable | 1/50/200/300/400/500 usuarios; 30 s de rampa, 120 s estables |
| Tabla de siete columnas | `results/tabla_pdf.csv` (más 429 y tráfico total) |
| Curvas before/after de latencia y throughput | `figures/curva_latencia_p95`, `curva_latencia_media`, `curva_throughput`, `curva_errores_429` |
| Codo | `results/codo.csv` y franja marcada en las curvas |
| 429 separado de los errores inesperados | Columnas `429 (%)` y `Error rate (%)`; definiciones en `results/resumen.md` |

## Estructura

```text
performance_lab05_throttling/
  analisis_recomendaciones.ipynb   # muestra tabla, codo, curvas y recursos (versionado sin salidas)
  analysis.py                      # cálculos, tablas y figuras
  requirements.txt
  data/raw/<run_id>/               # una carpeta por ejecución, escrita por run-load-test.sh
    run.json                       # manifiesto: fase, usuarios, tiempos, commits, imágenes, límites, hashes del plan
    results.jtl.gz                 # JTL CSV crudo de JMeter (comprimido, sin editar)
    jmeter.log, jmeter-console.log
    resources.csv                  # CPU/memoria por contenedor y conexiones de PostgreSQL
    gateway-before.json, gateway-after.json   # /health del Gateway (contadores del throttle y del WAF)
  evidence/                        # comprobaciones funcionales (1 usuario), no cuentan como medición
  results/                         # tabla_pdf.csv, comparativa.csv, codo.csv, recursos.csv, resumen.md
  figures/                         # PNG y SVG
```

## Uso

```bash
python3 -m venv performance_lab05_throttling/.venv
performance_lab05_throttling/.venv/bin/pip install -r performance_lab05_throttling/requirements.txt
performance_lab05_throttling/.venv/bin/python performance_lab05_throttling/analysis.py
```

O abrir `analisis_recomendaciones.ipynb` con ese entorno y ejecutar todas las
celdas. Sin datos en `data/raw/`, el análisis lo dice y no dibuja nada.

## Cómo se calculan las métricas

- Solo cuentan las peticiones que **empiezan** dentro de la ventana estable:
  desde el inicio de la prueba + rampa hasta + rampa + ventana. La rampa es el
  calentamiento y se excluye.
- **Admitida:** `200` con cuerpo `PERSONALIZED` (aserción JMeter correcta).
- **429:** `429` con `Retry-After`. Es el control de admisión funcionando: se
  reporta aparte y **no** cuenta como error.
- **Error inesperado:** cualquier otra cosa: `5xx`, otros códigos, timeout de
  cliente (10 s), error de conexión o aserción fallida.
- **Latencia media y p95 de la tabla:** de las peticiones admitidas, que es lo
  que vive un usuario atendido. La de todas las respuestas va en una columna
  aparte.
- **Throughput de la tabla:** peticiones admitidas por segundo. El total de
  respuestas por segundo va en una columna aparte.
- **Codo:** primer salto entre niveles consecutivos en el que el p95 admitido
  crece más del doble y supera 500 ms, o el throughput admitido crece menos de
  la mitad de lo que crecen los usuarios, o los errores inesperados pasan de
  1 %. Es una regla heurística para acotar un intervalo, no la capacidad exacta.
