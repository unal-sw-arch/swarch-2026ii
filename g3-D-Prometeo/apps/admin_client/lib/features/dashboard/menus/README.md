# Menús

Administración de menús, categorías anidadas, productos, orden visual y asignación a salones.

`menus_page.dart` carga catálogo y salones independientemente. Los salones se
leen con `getOperationRooms`, que adapta `OperationApi.halls()` a `RoomSummary`
con estadísticas en cero; ya no usa la ruta heredada `getRooms`. Cada recurso
conserva su error/reintento; un fallo o espera de salones no bloquea catálogo
ni sus mutaciones. Se muestra el fallo y las asignaciones quedan no disponibles
hasta recuperar salones, sin presentar una lista vacía como dato confirmado.

Los diálogos de menú/producto reciben salones opcionales: `null` significa
inaccesibles, no cero salones. Se puede crear sin asignación. Al editar producto,
`hallIds` se inicializa desde el catálogo y no se limpia si salones falla;
los IDs no mostrados tampoco se descartan. Las asignaciones de menú existentes
siguen procediendo del catálogo. Guardar refresca únicamente catálogo.

Pruebas: `test/catalog_partial_loading_test.dart` cubre espera/fallo/recuperación,
reintentos independientes, creación sin salones, preservación de asignaciones y
entrada desde dashboard con overview/actividad antiguos rechazados.
