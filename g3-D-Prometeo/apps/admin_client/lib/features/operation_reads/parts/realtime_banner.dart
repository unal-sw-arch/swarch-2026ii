import 'package:flutter/material.dart';

const _bannerInk = Color(0xFF6B5B3E);
const _bannerSurface = Color(0xFFFBF4E6);

/// Aviso discreto y accionable del estado del tiempo real.
///
/// No usa `SnackBar` para no interrumpir la edición; se muestra dentro de la
/// vista y desaparece al recuperar la conexión o elegir otro salón.
class OperationRealtimeBanner extends StatelessWidget {
  const OperationRealtimeBanner({
    super.key,
    required this.message,
    required this.retryLabel,
    this.onRetry,
  });

  final String message;
  final String retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('operation-realtime-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: _bannerSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFEADFC8)),
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_off_outlined, size: 18, color: _bannerInk),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              key: const ValueKey('operation-realtime-notice'),
              style: const TextStyle(color: _bannerInk, fontSize: 13),
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: 10),
            OutlinedButton.icon(
              key: const ValueKey('operation-realtime-retry'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(retryLabel),
            ),
          ],
        ],
      ),
    );
  }
}
