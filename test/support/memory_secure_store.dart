import 'package:vaultsync/src/security/secure_auth_storage.dart';

class MemorySecureStore implements SecureValueStore {
  final values = <String, String>{};
  bool failReads = false;
  @override
  Future<String?> read(String key) async {
    if (failReads) throw StateError('storage unavailable');
    return values[key];
  }

  @override
  Future<bool> containsKey(String key) async => values.containsKey(key);
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}
