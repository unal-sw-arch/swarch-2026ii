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
