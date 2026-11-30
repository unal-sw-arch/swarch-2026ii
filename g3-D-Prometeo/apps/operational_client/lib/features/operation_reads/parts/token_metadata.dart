import 'dart:convert';

/// Local hints only; JWT signature/authorization remain server-owned.
class OperationTokenMetadata {
  const OperationTokenMetadata({this.userId, this.expiresAt});

  final int? userId;
  final DateTime? expiresAt;

  static OperationTokenMetadata parse(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return const OperationTokenMetadata();
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      if (claims is! Map) return const OperationTokenMetadata();
      final subject = claims['sub'];
      final id = subject is String ? int.tryParse(subject) : null;
      final exp = claims['exp'];
      return OperationTokenMetadata(
        userId: id != null && id > 0 ? id : null,
        expiresAt: exp is int
            ? DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true)
            : null,
      );
    } on FormatException {
      return const OperationTokenMetadata();
    } on ArgumentError {
      return const OperationTokenMetadata();
    }
  }
}
