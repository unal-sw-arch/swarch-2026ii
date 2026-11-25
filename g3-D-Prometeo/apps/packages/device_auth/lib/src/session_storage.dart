import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// One atomic record holds key and token; a partial write cannot pair old/new keys.
abstract interface class SessionStorage {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

class SecureSessionStorage implements SessionStorage {
  const SecureSessionStorage({
    required this.namespace,
    this.legacyTokenKey,
    this.storage = const FlutterSecureStorage(),
  });

  final String namespace;
  final String? legacyTokenKey;
  final FlutterSecureStorage storage;
  String get _key => '${namespace}_dpop_installation_v1';

  @override
  Future<String?> read() async {
    // Legacy Bearer tokens are not imported into the new installation identity.
    if (legacyTokenKey != null) await storage.delete(key: legacyTokenKey!);
    return storage.read(key: _key);
  }

  @override
  Future<void> write(String value) => storage.write(key: _key, value: value);

  @override
  Future<void> delete() async {
    try {
      await storage.delete(key: _key);
    } finally {
      if (legacyTokenKey != null) await storage.delete(key: legacyTokenKey!);
    }
  }
}
