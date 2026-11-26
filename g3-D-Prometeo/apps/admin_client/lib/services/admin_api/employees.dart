part of '../admin_api.dart';

const _assignmentFailed = 'EMPLOYEE_ASSIGNMENT_FAILED';

/// Empleados de identidad enriquecidos con sus salones de operación.
///
/// Ambas lecturas se lanzan en paralelo; `identity` solo se inyecta en pruebas.
Future<List<EmployeeAccount>> getEmployees(
  String token, {
  IdentityClient? identity,
}) async {
  final client = identity ?? adminIdentity;
  final results = await Future.wait<Object>([
    _identityEmployees(token, client),
    _employeeAssignments(token, client),
  ]);
  final employees = results[0] as List<EmployeeAccount>;
  final assignments = results[1] as Map<int, List<int>>;
  return List.unmodifiable(
    employees.map(
      (employee) =>
          employee.copyWith(roomIds: assignments[employee.id] ?? const []),
    ),
  );
}

/// Salones para asignar en el diálogo, vía `OperationApi.halls`.
Future<List<RoomSummary>> getEmployeeRooms(
  String token, {
  IdentityClient? identity,
}) async {
  try {
    final halls = await OperationApi(token: token, identity: identity).halls();
    return List.unmodifiable(
      halls.map(
        (hall) => RoomSummary(
          id: hall.id,
          name: hall.name,
          tableCount: 0,
          orderCount: 0,
          totalSales: 0,
          averageSale: 0,
        ),
      ),
    );
  } on OperationApiException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}

/// Crea la cuenta en identidad y después asigna los salones indicados.
///
/// Si una asignación falla, la cuenta creada permanece (no se borra ni se
/// desactiva) y el error `EMPLOYEE_ASSIGNMENT_FAILED` detalla el estado parcial.
Future<EmployeeAccount> createEmployee({
  required String token,
  required String fullName,
  required String username,
  required String password,
  required String role,
  required List<int> roomIds,
  IdentityClient? identity,
}) async {
  final client = identity ?? adminIdentity;
  final body = await _identityRequest(
    identity: client,
    token: token,
    method: 'POST',
    path: '/api/v1/identity/admin/employees',
    expectedStatus: 201,
    fallbackError: 'EMPLOYEE_WRITE_FAILED',
    body: {
      'fullName': fullName,
      'username': username,
      'password': password,
      'role': role,
    },
  );
  final employee = _employeeFromJson(body['employee']);
  final desired = _normalizedRooms(roomIds);
  await _assignRooms(client, token, employee.id, desired);
  return employee.copyWith(roomIds: desired);
}

/// Actualiza la cuenta y aplica solo la diferencia de salones.
///
/// `username` no se modifica; `password` y `fullName` solo se envían si llegan
/// con contenido.
Future<EmployeeAccount> updateEmployee({
  required String token,
  required int id,
  required String role,
  required List<int> roomIds,
  String? fullName,
  String? password,
  IdentityClient? identity,
}) async {
  final client = identity ?? adminIdentity;
  final desired = _normalizedRooms(roomIds);
  final body = await _identityRequest(
    identity: client,
    token: token,
    method: 'PATCH',
    path: '/api/v1/identity/admin/employees/$id',
    fallbackError: 'EMPLOYEE_WRITE_FAILED',
    body: {
      if (fullName != null && fullName.trim().isNotEmpty)
        'fullName': fullName.trim(),
      'role': role,
      if (password != null && password.isNotEmpty) 'password': password,
    },
  );
  final employee = _employeeFromJson(body['employee']);
  await _syncAssignments(client, token, id, desired);
  return employee.copyWith(roomIds: desired);
}

/// Baja lógica en identidad y limpieza de las asignaciones actuales.
///
/// Si la limpieza falla, el error se informa pero la cuenta ya no puede iniciar
/// sesión porque el DELETE de identidad se ejecutó primero.
Future<void> deleteEmployee({
  required String token,
  required int id,
  IdentityClient? identity,
}) async {
  final client = identity ?? adminIdentity;
  await _identityEmpty(
    identity: client,
    token: token,
    method: 'DELETE',
    path: '/api/v1/identity/admin/employees/$id',
    fallbackError: 'EMPLOYEE_DELETE_FAILED',
  );
  await _removeAssignments(client, token, id);
}

Future<List<EmployeeAccount>> _identityEmployees(
  String token,
  IdentityClient identity,
) async {
  final body = await _identityRequest(
    identity: identity,
    token: token,
    method: 'GET',
    path: '/api/v1/identity/admin/employees',
    fallbackError: 'EMPLOYEES_LOAD_FAILED',
  );
  final values = body['employees'];
  if (values is! List) {
    throw const AdminRegistrationException('EMPLOYEES_LOAD_FAILED');
  }
  return List.unmodifiable(values.map(_employeeFromJson));
}

Future<Map<int, List<int>>> _employeeAssignments(
  String token,
  IdentityClient identity,
) async {
  try {
    return await OperationApi(
      token: token,
      identity: identity,
    ).employeeAssignments();
  } on OperationApiException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}

Future<void> _assignRooms(
  IdentityClient identity,
  String token,
  int userId,
  List<int> hallIds,
) async {
  final api = OperationApi(token: token, identity: identity);
  for (final hallId in hallIds) {
    await _assignmentStep(
      () => api.assignEmployee(hallId, userId),
      userId: userId,
      hallId: hallId,
    );
  }
}

Future<void> _syncAssignments(
  IdentityClient identity,
  String token,
  int userId,
  List<int> desired,
) async {
  final current = await _currentAssignments(identity, token);
  final existing = (current[userId] ?? const <int>[]).toSet();
  final wanted = desired.toSet();
  final api = OperationApi(token: token, identity: identity);
  for (final hallId in existing.where((id) => !wanted.contains(id))) {
    await _assignmentStep(
      () => api.removeEmployee(hallId, userId),
      userId: userId,
      hallId: hallId,
    );
  }
  for (final hallId in wanted.where((id) => !existing.contains(id))) {
    await _assignmentStep(
      () => api.assignEmployee(hallId, userId),
      userId: userId,
      hallId: hallId,
    );
  }
}

Future<void> _removeAssignments(
  IdentityClient identity,
  String token,
  int userId,
) async {
  final current = await _currentAssignments(identity, token);
  final api = OperationApi(token: token, identity: identity);
  for (final hallId in current[userId] ?? const <int>[]) {
    await _assignmentStep(
      () => api.removeEmployee(hallId, userId),
      userId: userId,
      hallId: hallId,
    );
  }
}

Future<Map<int, List<int>>> _currentAssignments(
  IdentityClient identity,
  String token,
) async {
  try {
    return await _employeeAssignments(token, identity);
  } on AdminRegistrationException catch (error) {
    throw AdminRegistrationException(
      _assignmentFailed,
      statusCode: error.statusCode,
      details: 'No se pudieron leer las asignaciones: ${error.code}',
    );
  }
}

Future<void> _assignmentStep(
  Future<void> Function() action, {
  required int userId,
  required int hallId,
}) async {
  try {
    await action();
  } on OperationApiException catch (error) {
    throw AdminRegistrationException(
      _assignmentFailed,
      statusCode: error.statusCode,
      details: 'userId=$userId hallId=$hallId ${error.code}',
    );
  }
}

List<int> _normalizedRooms(List<int> roomIds) =>
    List.unmodifiable(roomIds.toSet().toList()..sort());

EmployeeAccount _employeeFromJson(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const AdminRegistrationException('INVALID_RESPONSE');
  }
  return EmployeeAccount.fromJson(value);
}

Future<Map<String, dynamic>> _identityRequest({
  required IdentityClient identity,
  required String token,
  required String method,
  required String path,
  Map<String, Object?>? body,
  int expectedStatus = 200,
  required String fallbackError,
}) async {
  final response = await _identityResponse(
    identity: identity,
    token: token,
    method: method,
    path: path,
    body: body,
  );
  final decoded = _decodeBody(response.body);
  if (response.statusCode == expectedStatus &&
      decoded is Map<String, dynamic>) {
    return decoded;
  }
  throw AdminRegistrationException(
    _errorCode(decoded, fallbackError),
    statusCode: response.statusCode,
  );
}

Future<void> _identityEmpty({
  required IdentityClient identity,
  required String token,
  required String method,
  required String path,
  required String fallbackError,
}) async {
  final response = await _identityResponse(
    identity: identity,
    token: token,
    method: method,
    path: path,
  );
  if (response.statusCode == 204) return;
  final decoded = _decodeBody(response.body);
  throw AdminRegistrationException(
    _errorCode(decoded, fallbackError),
    statusCode: response.statusCode,
  );
}

Future<http.Response> _identityResponse({
  required IdentityClient identity,
  required String token,
  required String method,
  required String path,
  Map<String, Object?>? body,
}) async {
  try {
    return await identity.authenticatedRequest(
      token: token,
      method: method,
      path: path,
      body: body,
    );
  } on IdentityException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}

Object? _decodeBody(String body) {
  try {
    return jsonDecode(body);
  } on FormatException {
    return null;
  }
}

String _errorCode(Object? decoded, String fallback) =>
    decoded is Map<String, dynamic> && decoded['error'] is String
    ? decoded['error'] as String
    : fallback;
