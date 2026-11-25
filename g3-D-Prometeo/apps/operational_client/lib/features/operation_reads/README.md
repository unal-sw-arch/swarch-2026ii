# Lecturas de operación

Vista de solo lectura de los salones y su layout según el servicio de
operación. Lista `halls()` y muestra metadatos, mesas, paredes y grupos de
`layout(id)`; no filtra salones por asignación ni ocultación en la UI, porque el
backend ya aplica esas reglas al mesero, y no ofrece escrituras.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token de la sesión del
  mesero y usa `OperationApi`, que reutiliza la identidad única del cliente
  operativo. `api` solo se inyecta en pruebas.
- Navegación: botón «Salones (solo lectura)» en la barra de la pantalla de
  salones asignados.

Los errores de lista y de layout son reintentables. Pendiente: escrituras de
salón, WSS e historial.
