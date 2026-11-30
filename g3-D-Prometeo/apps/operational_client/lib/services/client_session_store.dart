import 'package:device_auth/device_auth.dart';

const clientSessionStorage = SecureSessionStorage(
  namespace: 'operational',
  legacyTokenKey: 'employee_session_token',
);
