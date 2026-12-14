import 'package:device_auth/device_auth.dart';

import 'admin_session_store.dart';

final adminIdentity = IdentityClient(
  origin: identityOrigin(),
  clientName: 'admin',
  expectedRole: 'admin',
  storage: adminSessionStorage,
);
