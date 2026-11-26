# hall_layout_editor

Paquete Flutter reutilizable con el editor visual de salón recuperado del
cliente administrativo antiguo. Expone **modelos, controlador, lienzo y
callbacks**; no contiene HTTP, DPoP, `OperationApi`, transporte viejo ni modelos
del backend. Los clientes administrativo y operativo deciden cómo leer y
persistir cada cambio.

## Alcance

- `InteractiveViewer` con pan, zoom, centrar y rotación de lienzo en pasos de
  90°.
- Arrastre de mesas con ratón en escritorio y long-press en pantalla táctil.
- Handles de redimensionado y rotación, snap a rejilla y a otros objetos,
  rechazo de solapamientos entre mesas.
- Multiselección, menú contextual, copiar/pegar, agrupar/desagrupar y borrar.
- Persistencia inmediata y optimista al soltar un arrastre, resize o rotación;
  no existe botón global de guardado.
- Colores por estado operativo, selección, identificador y agrupación.

No importa archivos de `apps/admin_client` ni `apps/operational_client`.

## Instalación

El paquete solo depende de Flutter y `flutter_lints`:

```yaml
dependencies:
  flutter:
    sdk: flutter
  hall_layout_editor:
    path: ../packages/hall_layout_editor
```

## Modelos

```dart
class LayoutTable {
  final int id;
  final String identifier;
  final double x, y, width, height, rotation;
}

class LayoutWall {
  final int id;
  final double x, y, width, height, rotation;
}

class LayoutGroup {
  final int id;
  final String identifier;
  final List<int> tableIds;
}

class LayoutDocument {
  final int hallId;
  final int layoutVersion;
  final List<LayoutTable> tables;
  final List<LayoutWall> walls;
  final List<LayoutGroup> groups;
}

enum LayoutTableStatus { available, waiting, eating }
```

`rotation` usa radianes. `layoutVersion` es opaco para el paquete: sirve para
que el padre identifique documentos nuevos.

## Capabilities

```dart
class LayoutEditorCapabilities {
  const LayoutEditorCapabilities({
    this.canEditGeometry = true,     // arrastrar, resize, rotar
    this.canManageStructure = true,  // crear, borrar, agrupar, copiar y pegar
    this.showStatusColors = true,    // false => relleno neutro
    this.showIdentifiers = true,
    this.readOnly = false,           // anula toda edición y selección
  });

  static const readOnlyView = LayoutEditorCapabilities(
    canEditGeometry: false,
    canManageStructure: false,
    readOnly: true,
  );
}
```

Reglas efectivas:

- `allowsGeometry == !readOnly && canEditGeometry`.
- `allowsStructure == !readOnly && canManageStructure`.
- `canSelect == !readOnly && (canEditGeometry || canManageStructure)`.
- Si no puede seleccionar, tocar una mesa llama a `onTableTap` (operativo).
- Si `canManageStructure` es falso, la botonera de estructura no se muestra.

## `HallLayoutCanvas`

```dart
HallLayoutCanvas(
  document: LayoutDocument,
  capabilities: LayoutEditorCapabilities,
  statusOf: LayoutTableStatus Function(int tableId)?,
  onTableGeometryChanged: Future<void> Function(LayoutTable)?,
  onWallGeometryChanged: Future<void> Function(LayoutWall)?,
  onTableTap: void Function(LayoutTable)?,
  onCreateTable: void Function(Offset position)?,
  onCreateWall: void Function(Offset position)?,
  onDeleteTables: void Function(Set<int> tableIds)?,
  onDeleteWalls: void Function(Set<int> wallIds)?,
  onGroupTables: void Function(List<int> tableIds)?,
  onUngroupTables: void Function(Set<int> tableIds)?,
  onPasteTable: void Function(LayoutTable source, Offset position)?,
  onPasteWall: void Function(LayoutWall source, Offset position)?,
  onEditTable: void Function(LayoutTable)?,
  onEditWall: void Function(LayoutWall)?,
  onError: void Function(Object error)?,
  controller: LayoutEditorController?,
)
```

### Persistencia inmediata

Al soltar arrastre, resize o rotación el widget ya aplicó el cambio de forma
optimista y llama al callback `async`:

1. Si el callback termina bien, la copia de trabajo pasa a ser la base para
   futuros revertidos (`LayoutEditorController.markPersisted`). El padre puede
   confirmar después con un `LayoutDocument` nuevo; `layoutVersion` permite
   distinguirlo.
2. Si el callback lanza, se descarta la copia de trabajo, se vuelve al último
   documento del padre y se invoca `onError`.
3. Un arrastre de un grupo llama `onTableGeometryChanged` una vez por mesa
   cambiada, en orden.

No hay diálogo ni botón de guardar para geometría.

### Sincronización con el padre

`didUpdateWidget` compara el documento nuevo con el anterior:

- Si no hay arrastre, resize ni rotación activos, aplica el documento y
  conserva la selección de las mesas/paredes que sigan existiendo.
- Si hay una interacción activa, guarda el documento como pendiente y lo aplica
  al terminar, sin pisar el gesto en curso.
- `syncDocument` y `flushPendingDocument` del controlador exponen la misma
  regla si el cliente usa un controlador externo.

### Crear, borrar, agrupar, pegar y editar

Estas operaciones pertenecen al cliente porque dependen de identificadores y
del transporte nuevo:

- `onCreateTable` / `onCreateWall` reciben la posición del lienzo (centro
  visible o punto del menú contextual); el cliente abre su diálogo, asigna id y
  geometría y devuelve un documento nuevo.
- `onDeleteTables`, `onDeleteWalls`, `onGroupTables` y `onUngroupTables` reciben
  la selección; el paquete limpia la selección de mesas al borrar y no inventa
  identificadores de grupo.
- `onPasteTable` / `onPasteWall` reciben el objeto copiado y la posición; el
  cliente decide el id nuevo.
- `onEditTable` / `onEditWall` abren el diálogo preciso en el cliente desde el
  menú contextual.

## `LayoutEditorController`

Es público y opcional. Si no se inyecta, el widget crea y destruye el suyo.

| Miembro | Uso |
| --- | --- |
| `document` | Documento de trabajo, con cambios optimistas. |
| `baseDocument` | Último documento confirmado por el padre. |
| `tables`, `walls`, `groups` | Vistas inmutables del estado. |
| `selectedTableIds`, `selectedWallId` | Selección actual. |
| `interaction` | `idle`, `objectPressed`, `draggingTable`, `resizingTable`, `rotatingTable`, `movingWall`, `resizingWall`, `rotatingWall`, `magnetPreview`. |
| `isInteracting` | Hay un gesto que bloquea la sincronización. |
| `invalidPlacement` | El gesto actual solapa una mesa. |
| `hasPendingDocument` | Llegó un documento del padre durante un gesto. |
| `tableById`, `wallById`, `groupForTable` | Consultas. |
| `contentBounds` | Caja que envuelve mesas y paredes. |
| `syncDocument(LayoutDocument)` | Aplica o deja pendiente; devuelve si aplicó. |
| `flushPendingDocument()` | Aplica el pendiente si ya no hay gesto. |
| `markPersisted()` | Promueve la copia de trabajo a base. |
| `revertToBase()` | Descarta cambios optimistas. |
| `toggleTableSelection`, `selectTable`, `selectWall`, `clearSelection` | Selección. |
| `beginMove` / `moveBy` / `endMove` / `cancelMove` | Arrastre de mesa o grupo; `moveBy` recibe el delta acumulado. |
| `beginResize` / `resizeBy` / `endResize` / `cancelResize` | Resize; `resizeBy` usa ejes locales del objeto. |
| `beginTableRotation` / `rotateTableToward` / `endTableRotation` / `cancelTableRotation` | Rotación hacia un punto absoluto del documento. |
| `beginWallMove` / `moveWallBy` / `endWallMove` / `cancelWallMove` | Arrastre de pared. |
| `beginWallResize` / `resizeWallBy` / `endWallResize` / `cancelWallResize` | Resize de pared. |
| `beginWallRotation` / `rotateWallToward` / `endWallRotation` / `cancelWallRotation` | Rotación de pared. |
| `pressObject` / `cancelObjectPress` | Bloquea la sincronización mientras un cliente prepara un gesto propio. |

`endMove`, `endResize` y las rotaciones devuelven solo lo que debe persistirse;
devuelven vacío/`null` si no hubo cambio o si la colocación era inválida.

## Claves estables

| Clave | Widget |
| --- | --- |
| `hall-layout-canvas` | `InteractiveViewer`. |
| `layout-table-<id>` | Cuerpo de la mesa. |
| `layout-wall-<id>` | Cuerpo de la pared. |
| `layout-resize-<id>` | Handle de resize de mesa. |
| `layout-rotate-<id>` | Handle de rotación de mesa. |
| `layout-resize-wall-<id>` | Handle de resize de pared. |
| `layout-rotate-wall-<id>` | Handle de rotación de pared. |
| `layout-background` | Fondo del lienzo. |
| `layout-add-table`, `layout-add-wall` | Crear mesa/pared. |
| `layout-group`, `layout-ungroup` | Agrupar/desagrupar. |
| `layout-delete`, `layout-copy`, `layout-paste` | Borrar, copiar, pegar. |
| `layout-zoom-in`, `layout-zoom-out` | Zoom. |
| `layout-center`, `layout-rotate-canvas` | Centrar y rotar lienzo. |

Las constantes están en `LayoutEditorKeys`.

## Ejemplo de integración administrativa

```dart
class HallEditorScreen extends StatefulWidget {
  const HallEditorScreen({super.key, required this.hallId});
  final int hallId;

  @override
  State<HallEditorScreen> createState() => _HallEditorScreenState();
}

class _HallEditorScreenState extends State<HallEditorScreen> {
  final _controller = LayoutEditorController(
    document: LayoutDocument.empty(hallId: 0),
  );
  LayoutDocument? _document;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final loaded = await hallApi.loadLayout(widget.hallId); // transporte nuevo
    if (!mounted) return;
    setState(() => _document = loaded);
    _controller.syncDocument(loaded);
  }

  Future<void> _saveTable(LayoutTable table) async {
    final updated = await hallApi.updateTable(widget.hallId, table);
    if (mounted) setState(() => _document = updated);
  }

  Future<void> _saveWall(LayoutWall wall) async {
    final updated = await hallApi.updateWall(widget.hallId, wall);
    if (mounted) setState(() => _document = updated);
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    if (document == null) return const CircularProgressIndicator();
    return HallLayoutCanvas(
      document: document,
      controller: _controller,
      statusOf: (id) => statusByTable[id] ?? LayoutTableStatus.available,
      onTableGeometryChanged: _saveTable,
      onWallGeometryChanged: _saveWall,
      onCreateTable: (position) => unawaited(_createTable(position)),
      onCreateWall: (position) => unawaited(_createWall(position)),
      onDeleteTables: (ids) => unawaited(_deleteTables(ids)),
      onDeleteWalls: (ids) => unawaited(_deleteWalls(ids)),
      onGroupTables: (ids) => unawaited(_group(ids)),
      onUngroupTables: (ids) => unawaited(_ungroup(ids)),
      onPasteTable: (source, position) =>
          unawaited(_pasteTable(source, position)),
      onPasteWall: (source, position) =>
          unawaited(_pasteWall(source, position)),
      onEditTable: (table) => unawaited(_editTable(table)),
      onEditWall: (wall) => unawaited(_editWall(wall)),
      onError: (error) => _showMessage('No se pudo guardar: $error'),
    );
  }
}
```

El cliente debe tratar `onCreate*`, `onDelete*`, `onGroup*`, `onPaste*` y
`onEdit*` como comandos: al terminar su llamada HTTP entrega un
`LayoutDocument` nuevo (o el mismo actualizado) para que el lienzo refleje el
resultado real.

## Ejemplo operativo

```dart
HallLayoutCanvas(
  document: liveDocument,
  capabilities: LayoutEditorCapabilities.readOnlyView,
  statusOf: (id) => liveStatus[id] ?? LayoutTableStatus.available,
  onTableTap: (table) => openOrderFor(table),
)
```

Permite pan, zoom, centrar y rotar; muestra colores/identificadores y abre el
pedido al tocar, sin habilitar edición ni selección.

## Comportamiento y límites

- Snap: 12 unidades a bordes de mesas/paredes y 20 unidades a rejilla. El snap
  nunca provoca solapamiento; si lo provocara, se descarta el gesto.
- Tamaño mínimo: mesa 44 × 44; pared 4 × 4.
- Rotación fijada a múltiplos de 90° dentro de ±5°. Las rotaciones de mesa se
  rechazan si la caja rotada solapa otra mesa.
- Las paredes son referencia visual: se mueven, redimensionan y rotan, pero no
  bloquean mesas.
- Mover una mesa de un grupo mueve todo el grupo; el resto de operaciones usan
  la selección actual.
- El snap y las colisiones se calculan sobre la caja alineada a los ejes.
- El lienzo es un espacio lógico fijo de 30000 × 30000 con origen en
  (12000, 12000): admite coordenadas negativas (hasta -12000) y lejanas (hasta
  18000) sin redimensionarse ni desplazar la cámara durante un arrastre.
- El encuadre inicial centra el contenido al cargar y al cambiar de salón
  (`hallId`). No se reencuadra en actualizaciones del mismo salón ni después de
  un pan/zoom del usuario; `layout-center` fuerza el encuadre cuando se pide.
- Se puede arrastrar una mesa más allá del área visible; sigue existiendo en el
  documento y `layout-center` la recupera.
- En pantalla táctil el arrastre empieza con long-press; un deslizamiento normal
  sobre el fondo hace pan.
- `showIdentifiers = false` oculta los textos, pero conserva el icono de grupo.
- En mesas pequeñas, el contenido (icono de grupo + identificador) se escala
  hacia abajo dentro de la mesa en vez de desbordar.

## Verificación

```sh
cd apps/packages/hall_layout_editor
flutter pub get --offline
flutter analyze --no-pub
flutter test --no-pub
```

Cobertura actual: geometría pura (bounds, colisiones, snap, ángulos, resize),
controlador (selección, grupos, arrastre, resize, rotación, paredes, límites,
sincronización diferida y revertido) y widget (arrastre con ratón, handles,
selección, colores, toolbar por capabilities, callbacks async, reversión,
menú contextual, roles y cámara).
