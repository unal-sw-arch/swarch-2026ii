import '../../../services/operation_api/operation_api.dart';

/// Mensaje accionable para un fallo de pedidos, sin ocultar el código.
String ordersErrorMessage(Object error, bool spanish) {
  if (error is OperationApiException) {
    switch (error.code) {
      case 'HALL_FORBIDDEN':
      case 'ADMIN_REQUIRED':
        return spanish
            ? 'No tienes permiso para operar en este salón.'
            : 'You cannot operate in this hall.';
      case 'HALL_NOT_FOUND':
        return spanish
            ? 'El salón ya no está disponible.'
            : 'The hall is no longer available.';
      case 'ORDER_NOT_FOUND':
        return spanish
            ? 'El pedido ya no existe o se cerró.'
            : 'The order no longer exists or was closed.';
      case 'TABLE_NOT_FOUND':
        return spanish
            ? 'La mesa ya no existe en este salón.'
            : 'The table no longer exists in this hall.';
      case 'ITEM_NOT_FOUND':
        return spanish
            ? 'La línea ya no existe en el pedido.'
            : 'The line no longer exists in the order.';
      case 'ITEM_HAS_CHILDREN':
        return spanish
            ? 'No se puede quitar una línea que tiene productos especiales '
                  'asociados.'
            : 'A line with special products cannot be removed.';
      case 'ITEM_NOT_DELIVERED':
        return spanish
            ? 'La línea no tiene unidades entregadas que deshacer.'
            : 'The line has no delivered units to undo.';
      case 'PARENT_NOT_FOUND':
      case 'PARENT_NOT_ELIGIBLE':
        return spanish
            ? 'Ese producto especial necesita una línea padre válida del '
                  'mismo pedido.'
            : 'That special product needs a valid parent line in the order.';
      case 'TABLE_OCCUPIED':
        return spanish
            ? 'La mesa destino ya tiene un pedido abierto.'
            : 'The target table already has an open order.';
      case 'ITEM_ALREADY_DELIVERED':
        return spanish
            ? 'La línea ya tiene unidades entregadas.'
            : 'The line already has delivered units.';
      case 'PRODUCT_UNAVAILABLE':
        return spanish
            ? 'El producto no está disponible en este salón.'
            : 'The product is unavailable in this hall.';
      case 'PAYMENT_EXCEEDS_TOTAL':
        return spanish
            ? 'El importe supera lo pendiente del pedido.'
            : 'The amount exceeds the order balance.';
      case 'PAYMENT_METHOD_REQUIRED':
        return spanish
            ? 'El medio de pago es obligatorio si queda pendiente.'
            : 'A payment method is required when a balance remains.';
      case 'ORDER_CLOSED':
        return spanish
            ? 'El pedido ya está cerrado.'
            : 'The order is already closed.';
      case 'INVALID_PAYMENT':
        return spanish
            ? 'El pago no es válido para el servidor.'
            : 'The payment is not valid for the server.';
      case 'INVALID_DELIVERY':
        return spanish
            ? 'No se pueden entregar más unidades de las pedidas.'
            : 'You cannot deliver more units than ordered.';
      case 'INVALID_SESSION':
        return spanish
            ? 'La sesión no es válida. Vuelve a iniciar sesión.'
            : 'The session is invalid. Sign in again.';
      case 'VALIDATION_ERROR':
        return spanish
            ? 'Los valores no son válidos para el servidor.'
            : 'The values are not valid for the server.';
      case 'INVALID_JSON':
        return spanish
            ? 'El servidor rechazó los datos enviados.'
            : 'The server rejected the submitted data.';
      case 'DATABASE_UNAVAILABLE':
        return spanish
            ? 'El servicio no está disponible. Inténtalo de nuevo.'
            : 'The service is unavailable. Try again.';
    }
    if (error.statusCode == 403) {
      return spanish
          ? 'No tienes permiso para esta acción.'
          : 'You cannot perform this action.';
    }
    if (error.statusCode == 404) {
      return spanish
          ? 'El recurso ya no está disponible.'
          : 'The resource is no longer available.';
    }
    if (error.statusCode == 409) {
      return spanish
          ? 'El pedido cambió o está en uso. Revisa los datos.'
          : 'The order changed or is in use. Check the data.';
    }
    if (error.statusCode == 422) {
      return spanish
          ? 'El servidor rechazó la operación solicitada.'
          : 'The server rejected the requested operation.';
    }
    if (error.statusCode == 503) {
      return spanish
          ? 'El servicio no está disponible. Inténtalo de nuevo.'
          : 'The service is unavailable. Try again.';
    }
  }
  return spanish
      ? 'No se pudo completar la operación de pedidos.'
      : 'The order operation could not be completed.';
}
