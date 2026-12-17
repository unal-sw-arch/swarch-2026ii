# Validación del laboratorio integrado

El laboratorio reúne las mediciones originales en `before` y `after` dentro
de main. El estado actual sustituye la validación inicial con un clip corto:
ya existen cuatro ejecuciones reales por fase con un video HLS 720p de más
de veinte minutos. Esta reorganización no ejecuta carga nueva.

## Integridad y análisis

- Los ocho JTL conservan sus bytes y se verifican contra los hashes registrados.
- Cada fase conserva sus manifiestos, capturas y logs originales.
- El notebook before analiza únicamente before; el notebook after incorpora
  before mediante una ruta relativa y permite la comparación.
- Los notebooks públicos contienen código sin salidas; los ejecutados,
  informes derivados y gráficas se generan localmente y están ignorados.
- `lab05/README.md` es el informe local pendiente de publicación.
- Los límites por instancia son 2 CPU y 2 GiB; after añade otra instancia
  y un proxy con presupuesto propio. No es una comparación con presupuesto
  agregado constante.

## Comprobaciones reproducibles

Con las dependencias de `analysis/requirements.txt` instaladas:

```powershell
python -m unittest discover -s lab05/analysis/checks -p 'test_*.py' -v
python -m unittest discover -s lab05/checks -p 'test_*.py' -v
python lab05/analysis/checks/validate_notebook.py
python lab05/analysis/execute_notebook.py --phase before
python lab05/analysis/execute_notebook.py --phase after
```

Los checks de notebooks usan fixtures sintéticos aislados. Ejecutar los
notebooks reales vuelve a analizar archivos existentes, sin lanzar JMeter
ni cambiar el despliegue. Consultar `GUIA.md` para activar cada arquitectura
y ejecutar carga nueva deliberadamente.

La protección del helper before compara el código de `streaming_service`
contra la referencia histórica de `baseline.json`. El Compose de main ya
contiene el balanceador: la entrada directa se activa con el overlay before.

## Límites de la evidencia

Hay una repetición por nivel y un host compartido. El mayor nivel acreditado
fue 200 usuarios en ambas fases. Los intentos de 500 se conservan completos,
incluyendo errores, pérdidas de usuarios y fallos de ritmo; no acreditaron
todo el protocolo. Los checks de salud comprueban vida del proceso y no
garantizan continuidad de descargas ni salud de todas sus dependencias.
