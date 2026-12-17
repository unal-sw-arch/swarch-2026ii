import 'package:flutter/material.dart';

const _tipInk = Color(0xFF222326);
const _tipMuted = Color(0xFF7A7D82);

enum TipMode { none, percent, amount }

/// Estado compartido del selector de propina de un cobro.
///
/// La propina es siempre un importe entero adicional; el porcentaje es libre y
/// se redondea al entero más cercano sobre la base indicada.
class TipSelection extends ChangeNotifier {
  TipSelection() {
    percent.addListener(notifyListeners);
    amount.addListener(notifyListeners);
  }

  final percent = TextEditingController();
  final amount = TextEditingController();
  TipMode _mode = TipMode.none;

  TipMode get mode => _mode;

  set mode(TipMode value) {
    if (_mode == value) return;
    _mode = value;
    notifyListeners();
  }

  int tipFor(int base) {
    switch (_mode) {
      case TipMode.none:
        return 0;
      case TipMode.amount:
        final value = int.tryParse(amount.text.trim());
        return value == null || value < 0 ? 0 : value;
      case TipMode.percent:
        final value = _percentage();
        if (value == null || value < 0) return 0;
        return (base * value / 100).round();
    }
  }

  String? validate(bool spanish) {
    switch (_mode) {
      case TipMode.none:
        return null;
      case TipMode.amount:
        final value = int.tryParse(amount.text.trim());
        if (value == null || value < 0) {
          return spanish
              ? 'Introduce una propina entera no negativa.'
              : 'Enter a non-negative whole tip.';
        }
      case TipMode.percent:
        final value = _percentage();
        if (value == null || value < 0) {
          return spanish
              ? 'Introduce un porcentaje no negativo.'
              : 'Enter a non-negative percentage.';
        }
    }
    return null;
  }

  double? _percentage() =>
      double.tryParse(percent.text.trim().replaceAll(',', '.'));

  @override
  void dispose() {
    percent.dispose();
    amount.dispose();
    super.dispose();
  }
}

/// Selector de propina: sin propina, porcentaje libre o importe manual.
class TipFields extends StatelessWidget {
  const TipFields({
    super.key,
    required this.selection,
    required this.spanish,
    required this.baseAmount,
  });

  final TipSelection selection;
  final bool spanish;
  final int baseAmount;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: selection,
      builder: (context, _) {
        final tip = selection.tipFor(baseAmount);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const ValueKey('payment-tip-none'),
                  label: Text(spanish ? 'Sin propina' : 'No tip'),
                  selected: selection.mode == TipMode.none,
                  onSelected: (_) => selection.mode = TipMode.none,
                ),
                ChoiceChip(
                  key: const ValueKey('payment-tip-percent-mode'),
                  label: Text(spanish ? 'Porcentaje' : 'Percentage'),
                  selected: selection.mode == TipMode.percent,
                  onSelected: (_) => selection.mode = TipMode.percent,
                ),
                ChoiceChip(
                  key: const ValueKey('payment-tip-amount-mode'),
                  label: Text(spanish ? 'Importe' : 'Amount'),
                  selected: selection.mode == TipMode.amount,
                  onSelected: (_) => selection.mode = TipMode.amount,
                ),
              ],
            ),
            if (selection.mode == TipMode.percent)
              TextField(
                key: const ValueKey('payment-tip-percent'),
                controller: selection.percent,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: spanish ? 'Porcentaje (%)' : 'Percentage (%)',
                ),
              ),
            if (selection.mode == TipMode.amount)
              TextField(
                key: const ValueKey('payment-tip-amount'),
                controller: selection.amount,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: spanish ? 'Propina' : 'Tip',
                ),
              ),
            const SizedBox(height: 4),
            Text(
              '${spanish ? 'Propina' : 'Tip'}: $tip',
              key: const ValueKey('payment-tip-value'),
              style: const TextStyle(
                color: _tipInk,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              spanish
                  ? 'Se cobra aparte del total de productos.'
                  : 'Charged separately from the product total.',
              style: const TextStyle(color: _tipMuted, fontSize: 12),
            ),
          ],
        );
      },
    );
  }
}
