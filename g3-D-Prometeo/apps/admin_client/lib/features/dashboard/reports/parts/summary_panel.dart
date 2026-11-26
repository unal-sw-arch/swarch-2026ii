part of '../reports_page.dart';

class _SummaryPanel extends StatelessWidget {
  const _SummaryPanel({required this.spanish, required this.summary});

  final bool spanish;
  final ReportSummary summary;

  @override
  Widget build(BuildContext context) {
    final average = summary.orders == 0 ? 0 : summary.total / summary.orders;
    return Container(
      key: const ValueKey('reports-summary'),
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
            spanish ? 'Resumen del día' : 'Day summary',
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _SummaryCard(
                key: const ValueKey('reports-summary-orders'),
                label: spanish ? 'Pedidos cerrados' : 'Closed orders',
                value: '${summary.orders}',
              ),
              _SummaryCard(
                key: const ValueKey('reports-summary-total'),
                label: spanish ? 'Total vendido' : 'Total sold',
                value: formatPesos(summary.total),
              ),
              _SummaryCard(
                key: const ValueKey('reports-summary-tip'),
                label: spanish ? 'Propina del día' : 'Tips today',
                value: formatPesos(summary.tip),
              ),
              _SummaryCard(
                key: const ValueKey('reports-summary-payments'),
                label: spanish ? 'Pagos' : 'Payments',
                value:
                    '${summary.payments.count} · '
                    '${formatPesos(summary.payments.total)}',
              ),
              _SummaryCard(
                key: const ValueKey('reports-summary-average'),
                label: spanish ? 'Ticket promedio' : 'Average ticket',
                value: formatPesos(average),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Text(
            spanish ? 'Pagos por método' : 'Payments by method',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('reports-summary-methods'),
            child: summary.payments.byMethod.isEmpty
                ? _SummaryEmpty(
                    text: spanish
                        ? 'Sin pagos registrados.'
                        : 'No payments recorded.',
                  )
                : Column(
                    children: [
                      for (final entry in summary.payments.byMethod.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(child: Text(entry.key)),
                              Text(
                                formatPesos(entry.value),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 22),
          Text(
            spanish ? 'Productos top' : 'Top products',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('reports-summary-top-products'),
            child: summary.topProducts.isEmpty
                ? _SummaryEmpty(
                    text: spanish
                        ? 'Sin productos vendidos.'
                        : 'No products sold.',
                  )
                : Column(
                    children: [
                      for (final product in summary.topProducts)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(child: Text(product.name)),
                              Text(
                                '${product.quantity} ×',
                                style: const TextStyle(
                                  color: Color(0xFF73777C),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Text(
                                formatPesos(product.total),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 176,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F7F9),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: Color(0xFF73777C), fontSize: 12),
          ),
          const SizedBox(height: 5),
          Text(
            value,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _SummaryEmpty extends StatelessWidget {
  const _SummaryEmpty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(color: Color(0xFF73777C), fontSize: 13),
  );
}
