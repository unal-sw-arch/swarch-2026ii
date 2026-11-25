part of '../admin_api.dart';

AdminSession _adminSession(IdentitySession session) {
  final user = session.user;
  return AdminSession(
    token: session.token,
    expiresAt: session.expiresAt,
    admin: RegisteredAdmin(
      id: user['id'] as int,
      fullName: user['fullName'] as String,
      username: user['username'] as String,
      role: user['role'] as String,
    ),
  );
}

Future<AdminSession> loginAdmin({
  required String username,
  required String password,
  IdentityClient? identity,
}) async {
  try {
    return _adminSession(
      await (identity ?? adminIdentity).login(username, password),
    );
  } on IdentityException catch (error) {
    throw AdminRegistrationException(error.code, statusCode: error.statusCode);
  }
}

Future<AdminSession?> verifyAdminSession(
  String token, {
  IdentityClient? identity,
}) async {
  final session = await (identity ?? adminIdentity).verify(token);
  return session == null ? null : _adminSession(session);
}

Future<AdminSession?> restoreStoredAdminSession({
  IdentityClient? identity,
}) async {
  final session = await (identity ?? adminIdentity).restore();
  return session == null ? null : _adminSession(session);
}

Future<void> logoutAdmin(String token, {IdentityClient? identity}) =>
    (identity ?? adminIdentity).logout(token);

// Name retained because the existing catalog/halls APIs also use this exception.
class AdminRegistrationException implements Exception {
  const AdminRegistrationException(this.code, {this.statusCode, this.details});
  final String code;
  final int? statusCode;
  final String? details;
  @override
  String toString() => 'AdminRegistrationException($code, $statusCode)';
}

// Legacy domain modules are not migrated to the identity-only backend here.
Map<String, String> _headers(
  String token, {
  bool mutation = false,
  bool json = false,
}) {
  final key = mutation ? _newIdempotencyKey() : null;
  if (key != null) {
    _localMutationIds.add(key);
    if (_localMutationIds.length > 256) {
      _localMutationIds.remove(_localMutationIds.first);
    }
  }
  return {
    'authorization': 'Bearer $token',
    if (json) 'content-type': 'application/json',
    'Idempotency-Key': ?key,
  };
}

final _localMutationIds = <String>{};

bool isLocalAdminMutation(String? mutationId) =>
    mutationId != null && _localMutationIds.contains(mutationId);

String _newIdempotencyKey() {
  final random = math.Random.secure();
  final bytes = List<int>.generate(18, (_) => random.nextInt(256));
  return 'flutter-${base64Url.encode(bytes).replaceAll('=', '')}';
}
