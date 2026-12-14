import '../../../services/operation_api/operation_api.dart';

/// Resultado de una mutación de cuenta: pedido actualizado o error legible.
typedef AccountMutation = ({OperationOrder? order, String? error});

AccountMutation accountSuccess(OperationOrder order) =>
    (order: order, error: null);

AccountMutation accountFailure(String error) => (order: null, error: error);
