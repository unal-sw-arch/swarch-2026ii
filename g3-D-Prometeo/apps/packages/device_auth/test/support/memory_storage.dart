import 'package:device_auth/device_auth.dart';

class MemoryStorage implements SessionStorage {
  String? value;
  bool failWrite = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async {
    if (failWrite) throw StateError('storage unavailable');
    this.value = value;
  }
  @override
  Future<void> delete() async => value = null;
}
