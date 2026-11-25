# Lecturas de operación y edición de geometría

Vista de los salones y su layout según el servicio de operación. Lista
`halls()` y muestra metadatos, mesas, paredes y grupos de `layout(id)`; añade la
edición de geometría de una mesa o pared seleccionada mediante un diálogo. No
filtra salones por asignación ni ocultación en la UI, y tampoco habilita o
deshabilita la edición con reglas locales: el backend decide si el mesero puede
escribir y la vista solo traduce su error.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token de la sesión del
  mesero y usa `OperationApi`, que reutiliza la identidad única del cliente
  operativo. `api` solo se inyecta en pruebas.
- `parts/geometry_edit_dialog.dart`: `GeometryEditDialog` valida localmente
  (números finitos, `width`/`height` > 0, rotación en `[0,360)`) y envía solo
  los campos modificados. Un error mantiene el diálogo abierto para reintentar.
- Navegación: botón «Salones (solo lectura)» en la barra de la pantalla de
  salones asignados; el texto del botón no cambia en este incremento.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista y
de layout son reintentables. Tras un 200, la mesa o pared y la `layoutVersion`
mostrada se actualizan sin recargar el layout completo. `403 HALL_FORBIDDEN`,
`404` de salón/mesa/pared y `401 INVALID_SESSION` tienen mensajes distintos.
Pendiente: otras escrituras de salón, WSS e historial.
