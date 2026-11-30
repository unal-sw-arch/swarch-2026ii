/// Claves estables del editor para pruebas de widget e integración.
///
/// Los clientes pueden usarlas para localizar controles sin depender de textos
/// ni de la estructura interna del paquete.
abstract final class LayoutEditorKeys {
  static const String canvas = 'hall-layout-canvas';
  static const String background = 'layout-background';
  static const String addTable = 'layout-add-table';
  static const String addWall = 'layout-add-wall';
  static const String group = 'layout-group';
  static const String ungroup = 'layout-ungroup';
  static const String delete = 'layout-delete';
  static const String copy = 'layout-copy';
  static const String paste = 'layout-paste';
  static const String zoomIn = 'layout-zoom-in';
  static const String zoomOut = 'layout-zoom-out';
  static const String center = 'layout-center';
  static const String rotateCanvas = 'layout-rotate-canvas';

  static String table(int id) => 'layout-table-$id';
  static String wall(int id) => 'layout-wall-$id';
  static String resize(int id) => 'layout-resize-$id';
  static String rotate(int id) => 'layout-rotate-$id';
  static String wallResize(int id) => 'layout-resize-wall-$id';
  static String wallRotate(int id) => 'layout-rotate-wall-$id';
}
