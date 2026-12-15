# Kanasta — Presentación final (equipo 3-C)

Recorrido interactivo por el proceso de desarrollo de Kanasta: para cada atributo de calidad (seguridad, rendimiento y escalabilidad, confiabilidad), cuál es el problema, qué patrón se aplicó y qué beneficios y costos trajo. Las vistas son los diagramas reales del proyecto y las gráficas usan los datos medidos en los laboratorios.

## Cómo verla

Con Docker:

```bash
docker compose up -d --build
```

y abrir <http://localhost:8090>. Para apagarla: `docker compose down`.

Sin Docker: abrir `sitio/index.html` en el navegador.

## Controles

| Tecla | Acción |
|---|---|
| → · espacio · clic | Siguiente paso (cada clic muestra una tarjeta y resalta su parte del diagrama) |
| ← · clic derecho | Paso anterior |
| F | Pantalla completa |
| Inicio / Fin | Primera / última diapositiva |

Las rayas de abajo a la izquierda llevan a cualquier diapositiva; los puntos de la derecha muestran los pasos de la diapositiva actual. La dirección (`#6-3`) guarda la diapositiva y el paso.

## Contenido

| Archivo | Qué tiene |
|---|---|
| `sitio/js/diapositivas.js` | Diapositivas, tarjetas, partes resaltadas de cada diagrama y estados de las gráficas |
| `sitio/js/recorrido.js` | Navegación, aparición de tarjetas y acercamiento a los diagramas |
| `sitio/js/graficas.js` | Gráficas animadas (líneas, barras y línea de tiempo de la conmutación) |
| `sitio/js/datos.js` | Diagramas en SVG y datos medidos (se genera, no se edita a mano) |
| `herramientas/generar_datos.py` | Regenera `datos.js` desde los `.dot` y las evidencias del repositorio |

Para regenerar los datos después de cambiar un diagrama o una medición (requiere Graphviz):

```bash
python3 herramientas/generar_datos.py /ruta/a/PROJECT
```
