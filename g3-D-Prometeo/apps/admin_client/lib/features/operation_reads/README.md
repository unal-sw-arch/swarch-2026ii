# Lecturas de operación y edición de geometría

Vista de los salones y su layout según el servicio de operación. Lista
`halls()` y muestra metadatos, mesas, paredes y grupos de `layout(id)`; añade la
edición de geometría de una mesa o pared seleccionada mediante un diálogo.

## Puntos de entrada

- `OperationHallsView`: cuerpo de la vista. Recibe el token vigente y usa
  `OperationApi`, que reutiliza la identidad única del cliente administrativo.
  `api` solo se inyecta en pruebas.
- `parts/geometry_edit_dialog.dart`: `GeometryEditDialog` valida localmente
  (`width`/`height` > 0, rotación en `[0,360)`, números finitos) y envía solo
  los campos modificados. Un error mantiene el diálogo abierto para reintentar.
- Navegación: sección «Operación» del panel lateral; la vista permite editar
  geometría con los `PATCH` parciales aprobados.

Los salones ocultos se marcan con el indicador «Oculto»; los errores de lista y
de layout son reintentables. Tras un 200, la tabla o pared y la `layoutVersion`
mostrada se actualizan sin recargar el layout completo. `HALL_FORBIDDEN`,
`ADMIN_REQUIRED`, `HALL_NOT_FOUND`, `TABLE_NOT_FOUND`, `WALL_NOT_FOUND`,
validación, conflictos y 503 tienen mensajes propios. Pendiente: otras
escrituras de salón, WSS e historial.
