class IdentityException implements Exception {
  const IdentityException(this.code, {this.statusCode});
  final String code;
  final int? statusCode;
  @override
  String toString() => 'IdentityException($code, $statusCode)';
}

/// User fields are accepted only from the HTTPS identity response, never JWT decode.
class IdentitySession {
  const IdentitySession({
    required this.token,
    required this.expiresAt,
    required this.user,
  });
  final String token;
  final DateTime expiresAt;
  final Map<String, dynamic> user;

  factory IdentitySession.parse(
    Map<String, dynamic> body, {
    required String token,
    required String expectedRole,
    required DateTime now,
  }) {
    final user = body['user'];
    final expiry = body['expiresAt'];
    if (token.isEmpty ||
        user is! Map<String, dynamic> ||
        user['id'] is! int ||
        user['fullName'] is! String ||
        user['username'] is! String ||
        user['role'] is! String ||
        expiry is! String) {
      throw const IdentityException('INVALID_RESPONSE');
    }
    if (user['role'] != expectedRole) {
      throw const IdentityException('CLIENT_NOT_ALLOWED', statusCode: 403);
    }
    final expiresAt = DateTime.tryParse(expiry);
    if (expiresAt == null || !expiresAt.isUtc) {
      throw const IdentityException('INVALID_RESPONSE');
    }
    if (!expiresAt.isAfter(now)) {
      throw const IdentityException('INVALID_SESSION', statusCode: 401);
    }
    return IdentitySession(
      token: token,
      expiresAt: expiresAt,
      user: Map.unmodifiable(user),
    );
  }
}
