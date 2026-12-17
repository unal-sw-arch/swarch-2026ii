# Laboratorio 5: uso del estudio de rendimiento

El laboratorio está unificado en main. Before y after mantienen sus datos por
separado y comparten el código de análisis y el plan JMeter.

```text
lab05/
  before/                 # Notebook, datos, manifiestos, evidencia y Compose directo
  after/                  # Notebook, datos, manifiestos, evidencia y Compose balanceado
  analysis/               # Cálculos, presentación, captura, importación y comprobaciones
  jmeter/                 # JMX, Groovy, properties y Dockerfile del generador
  haproxy/                # Configuración del balanceador
  scripts/                # Despliegue, carga, inspección y colector de recursos
  GUIA.md                 # Esta guía pública
  README.md               # Informe local, excluido del commit
  figures/                # Gráficas locales, excluidas del commit
```

## Datos medidos

Cada fase contiene una ejecución real para 1, 50, 200 y 500 usuarios: 60 s de
incorporación y 300 s estables por nivel. Los intentos de 500 no acreditaron todo
el protocolo; se conservan sus fallos y limitaciones. Hay una repetición por
nivel, no tres. No se fabrican mediciones ni se eliminan solicitudes fallidas.

`before/data/raw` y `after/data/raw` contienen los JTL originales, con sus
recursos y manifiestos en `data/metadata/runs.json`. `evidence/publication.json`
indexa los archivos de cada fase. Los hashes de los JTL se conservan y se
comprueban al leerlos. La versión de la medición se guarda como trazabilidad
interna, sin mostrar IDs de commits en las celdas.

## Ejecutar el análisis

Desde la raíz del proyecto:

```powershell
python -m venv .venv
./.venv/Scripts/python.exe -m pip install -r lab05/analysis/requirements.txt
./.venv/Scripts/python.exe lab05/analysis/execute_notebook.py --phase before
./.venv/Scripts/python.exe lab05/analysis/execute_notebook.py --phase after
```

También se pueden abrir `before/analisis_streaming.ipynb` y
`after/analisis_streaming.ipynb` y ejecutar todas sus celdas. La comparación de
after lee `../before`; no requiere otras ramas o worktrees. Se usan las capturas
archivadas del equipo por defecto, para no confundir el despliegue actual con el
de una medición pasada.

Esto **no genera carga**. Las copias ejecutadas, CSV, informes y figuras se
guardan en `before/results`, `after/results`, `before/figures` y `after/figures`,
todos locales. Los notebooks versionados no incorporan salidas gráficas ni el
informe final. `lab05/README.md`, `lab05/results` y `lab05/figures` también están
excluidos: se pueden revisar antes de decidir su publicación.

## Preparar un despliegue para una nueva medición

Los siguientes comandos sí cambian el servicio de Streaming. Requieren Docker,
el `.env` privado en la raíz, las dependencias saludables y las imágenes
disponibles. Cambian solo Streaming y HAProxy; no borran volúmenes ni recrean
PostgreSQL, Redis o MinIO.

```powershell
./lab05/scripts/Set-Architecture.ps1 -Phase before
# O, para balanceador y dos réplicas:
./lab05/scripts/Set-Architecture.ps1 -Phase after
```

Before publica Streaming directamente en `127.0.0.1:8082`, con una réplica de
2 CPU/2 GiB. After publica HAProxy en ese puerto y mantiene dos réplicas internas
de 2 CPU/2 GiB cada una, más HAProxy de 1 CPU/256 MiB. Son límites, no reservas.
Ambas fases conservan las dependencias compartidas. El Compose raíz usa after
por defecto; el overlay before y el script retiran el proxy de la entrada.

HAProxy distribuye solicitudes round-robin. Sus checks `/health` verifican vida
HTTP, no salud completa de las dependencias. La detección de fallos no es
instantánea y no garantiza recuperar una descarga en curso.

## Generar e importar una nueva ejecución

Seleccionar un video real COMPLETED con HLS 720p de al menos 600 s según el
protocolo actual. El video de la serie registrada tiene UUID
`a6d084af-b091-4c9c-91c5-884ffd314260`; su caracterización está en
`before/evidence/video-720p.json` y `after/evidence/video-720p.json`.

```powershell
python lab05/scripts/inspect_video.py --video-id UUID_REAL --all-heads
./lab05/scripts/Run-LoadTest.ps1 -Docker -Architecture baseline -VideoId UUID_REAL -RunId before-NUEVO -Users 1 -RampSeconds 60 -SteadySeconds 300 -BaseUrl http://host.docker.internal:8082
# Para after usar -Architecture lb2 y un RunId distinto, con after ya desplegado.
./.venv/Scripts/python.exe lab05/analysis/register_run.py --phase before --source artifacts/lab05/before-NUEVO --repetition 1 --video-report lab05/before/evidence/video-720p.json
```

`Architecture` etiqueta la prueba; no despliega la topología. El helper comprueba
que el código de Streaming coincide con la referencia del baseline y no
sobrescribe una ejecución existente. Completar límites, capturas, imágenes,
ventana y terminación del log con evidencia antes de comparar. El colector
`lab05/scripts/collect_metrics.py` puede ejecutarse en paralelo a JMeter.

Mantener video, plan, ritmo, caché, generador y ventanas iguales por comparación.
Registrar la competencia con otros procesos. Los resultados de 500 se deben
interpretar con sus usuarios efectivos y continuidad de demanda; una latencia
baja después de perder usuarios no demuestra recuperación a la carga original.

## Comprobaciones sin carga

```powershell
./.venv/Scripts/python.exe -m unittest discover -s lab05/analysis/checks -p 'test_*.py' -v
./.venv/Scripts/python.exe lab05/analysis/checks/validate_notebook.py
python -m unittest discover -s lab05/checks -p 'test_*.py' -v
```

El QA usa fixtures sintéticos aislados, claramente identificados, y comprueba
ambos notebooks, métricas y conservación de los originales. No los incorpora al
estudio real ni solicita carga a NexoPlay.
