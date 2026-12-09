# Resultados del flujo de pedidos

| Fase | Usuarios | Subida / ventana | Corridas | Peticiones | Promedio (ms) | p95 (ms) | Éxitos (req/s) | Errores (%) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Antes | 1 | 30 s / 2 min | 1 | 2097 | 56.268 | 65.000 | 17.475 | 0.000 |
| Antes | 50 | 30 s / 2 min | 1 | 48029 | 1009.526 | 1136.000 | 33.667 | 91.588 |
| Antes | 200 | 30 s / 2 min | 1 | 233892 | 1759.716 | 1891.000 | 19.775 | 98.985 |
| Antes | 500 | 30 s / 2 min | 1 | 247888 | 1874.799 | 2132.000 | 20.100 | 99.027 |
| Después | 1 | 30 s / 2 min | 1 | 2192 | 53.836 | 62.000 | 18.267 | 0.000 |
| Después | 50 | 30 s / 2 min | 1 | 8841 | 677.428 | 835.000 | 73.675 | 0.000 |
| Después | 200 | 30 s / 2 min | 1 | 202413 | 3312.768 | 3791.000 | 30.742 | 98.177 |
| Después | 500 | 30 s / 2 min | 1 | 259922 | 5667.720 | 6209.000 | 18.200 | 99.160 |

El promedio y el p95 usan las peticiones exitosas de todas las corridas válidas.
El throughput divide los éxitos por la duración acumulada de las ventanas estables.
El porcentaje de errores usa todas las peticiones incluidas.

## Rodilla de la curva

- **Antes:** entre 1 y 50 usuarios. los errores superan 1 %.
- **Después:** entre 50 y 200 usuarios. los errores superan 1 %.

## Metas del escenario con 500 usuarios

- **Antes:** no cumple las tres metas simultáneamente.
- **Después:** no cumple las tres metas simultáneamente.

## Gráficos

![p95](p95.svg)

![Throughput exitoso](throughput.svg)

![Errores](errores.svg)

[Desglose de errores](errores.csv)
