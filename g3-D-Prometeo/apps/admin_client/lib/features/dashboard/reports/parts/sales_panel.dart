part of '../reports_page.dart';

class _SalesPanel extends StatelessWidget {
  const _SalesPanel({required this.spanish, required this.sales});

  final bool spanish;
  final HallSales sales;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('reports-sales'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE0E3E6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            spanish ? 'Ventas cerradas recientes' : 'Recent closed sales',
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 5),
          Text(
            spanish
                ? 'Las últimas 50 ventas del salón.'
                : 'The 50 most recent sales for the hall.',
            style: const TextStyle(color: Color(0xFF73777C), fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (sales.sales.isEmpty)
            Container(
              key: const ValueKey('reports-sales-empty'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F7F9),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                spanish
                    ? 'No hay ventas cerradas recientes.'
                    : 'There are no recent closed sales.',
                style: const TextStyle(color: Color(0xFF73777C)),
              ),
            )
          else
            for (final sale in sales.sales) ...[
              _SaleTile(spanish: spanish, sale: sale),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }
}

class _SaleTile extends StatelessWidget {
  const _SaleTile({required this.spanish, required this.sale});

  final bool spanish;
  final ReportSale sale;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('reports-sale-${sale.orderId}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE0E3E6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  _label,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _timestamp,
                style: const TextStyle(color: Color(0xFF73777C), fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 18,
            runSpacing: 4,
            children: [
              Text(
                '${spanish ? 'Total' : 'Total'}: ${formatPesos(sale.total)}',
              ),
              Text(
                '${spanish ? 'Cobrado' : 'Paid'}: '
                '${formatPesos(sale.totalPaid)}',
              ),
              if (sale.tip > 0)
                Text(
                  '${spanish ? 'Propina' : 'Tip'}: ${formatPesos(sale.tip)}',
                ),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final payment in sale.payments)
                Text(
                  '${payment.method} ${formatPesos(payment.amount)}',
                  style: const TextStyle(
                    color: Color(0xFF73777C),
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String get _label {
    if (sale.tableId != null) {
      return spanish ? 'Mesa ${sale.tableId}' : 'Table ${sale.tableId}';
    }
    final base = spanish ? 'Externo' : 'External';
    final name = sale.customerName;
    if (sale.external) return name == null ? base : '$base · $name';
    return spanish ? 'Pedido #${sale.orderId}' : 'Order #${sale.orderId}';
  }

  String get _timestamp {
    final local = sale.closedAt.toLocal();
    return '${_two(local.day)}/${_two(local.month)}/${local.year} '
        '${_two(local.hour)}:${_two(local.minute)}';
  }

  String _two(int value) => value.toString().padLeft(2, '0');
}
