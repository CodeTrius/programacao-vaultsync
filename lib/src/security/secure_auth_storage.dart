import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract interface class SecureValueStore {
  Future<String?> read(String key);
  Future<bool> containsKey(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class PlatformSecureValueStore implements SecureValueStore {
  PlatformSecureValueStore([
    this._storage = const FlutterSecureStorage(aOptions: AndroidOptions()),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<bool> containsKey(String key) => _storage.containsKey(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class SecureAuthStorage extends LocalStorage {
  const SecureAuthStorage(this._store);

  static const sessionKey = 'vaultsync.supabase.auth.session.v1';
  final SecureValueStore _store;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() => _store.containsKey(sessionKey);

  @override
  Future<String?> accessToken() => _store.read(sessionKey);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _store.write(sessionKey, persistSessionString);

  @override
  Future<void> removePersistedSession() => _store.delete(sessionKey);
}

class SecurePkceStorage extends GotrueAsyncStorage {
  const SecurePkceStorage(this._store);

  static const _prefix = 'vaultsync.supabase.pkce.';
  final SecureValueStore _store;

  String _key(String key) => '$_prefix$key';

  @override
  Future<String?> getItem({required String key}) => _store.read(_key(key));

  @override
  Future<void> setItem({required String key, required String value}) =>
      _store.write(_key(key), value);

  @override
  Future<void> removeItem({required String key}) => _store.delete(_key(key));
}
