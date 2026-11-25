# Lecturas de operación

Vista de solo lectura de los salones y su layout según el servicio de
operación. Lista `halls()` y muestra metadatos, mesas, paredes y grupos de
`layout(id)`; no aplica reglas de visibilidad locales ni ofrece escrituras.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token vigente y usa
  `OperationApi`, que reutiliza la identidad única del cliente administrativo.
  `api` solo se inyecta en pruebas.
- Navegación: sección «Operación (solo lectura)» del panel lateral.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista y
de layout son reintentables. Pendiente: escrituras de salón, WSS e historial.
