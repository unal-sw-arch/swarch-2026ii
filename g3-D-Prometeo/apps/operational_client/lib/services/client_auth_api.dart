import 'package:device_auth/device_auth.dart';

import '../models/client_user.dart';
import 'client_session_store.dart';

class ClientLoginException implements Exception {
  const ClientLoginException(this.code);
  final String code;
}

final _identity = IdentityClient(
  origin: identityOrigin(),
  clientName: 'operational',
  expectedRole: 'waiter',
  storage: clientSessionStorage,
);

/// Instancia única ligada a la instalación; otros transportes del cliente la
/// reutilizan para no duplicar sesión ni DPoP.
IdentityClient get clientIdentity => _identity;

ClientSession _session(IdentitySession session) => ClientSession(
  token: session.token,
  expiresAt: session.expiresAt,
  user: ClientUser.fromJson(session.user),
);

Future<ClientSession> loginClient(
  String username,
  String password, {
  IdentityClient? identity,
}) async {
  try {
    return _session(await (identity ?? _identity).login(username, password));
  } on IdentityException catch (error) {
    throw ClientLoginException(error.code);
  }
}

Future<ClientSession?> verifyClientSession(
  String token, {
  IdentityClient? identity,
}) async {
  final session = await (identity ?? _identity).verify(token);
  return session == null ? null : _session(session);
}

Future<ClientSession?> restoreStoredClientSession({
  IdentityClient? identity,
}) async {
  // Unavailability propagates to the existing retry view without deleting storage.
  final session = await (identity ?? _identity).restore();
  return session == null ? null : _session(session);
}

Future<void> logoutClient(
  ClientSession session, {
  IdentityClient? identity,
}) => (identity ?? _identity).logout(session.token);
