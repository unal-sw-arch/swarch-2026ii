import 'package:device_auth/device_auth.dart';

const adminSessionStorage = SecureSessionStorage(
  namespace: 'admin',
  legacyTokenKey: 'admin_session_token',
);
