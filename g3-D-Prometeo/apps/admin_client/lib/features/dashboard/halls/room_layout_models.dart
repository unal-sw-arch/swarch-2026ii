/// Salón resumido que consumen menús, empleados e historial.
///
/// Las estadísticas se conservan por compatibilidad con la UI existente; las
/// lecturas nuevas de operación las rellenan con cero porque no las usan.
class RoomSummary {
  const RoomSummary({
    required this.id,
    required this.name,
    required this.tableCount,
    required this.orderCount,
    required this.totalSales,
    required this.averageSale,
  });

  final int id;
  final String name;
  final int tableCount;
  final int orderCount;
  final double totalSales;
  final double averageSale;
}
