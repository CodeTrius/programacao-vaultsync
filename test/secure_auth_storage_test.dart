import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/security/secure_auth_storage.dart';

void main() {
  group('SecureAuthStorage', () {
    test('persiste, restaura e remove a sessão', () async {
      final store = _MemorySecureValueStore();
      final storage = SecureAuthStorage(store);

      await storage.initialize();
      expect(await storage.hasAccessToken(), isFalse);

      await storage.persistSession('sessao-cifrada-pela-plataforma');
      expect(await storage.hasAccessToken(), isTrue);
      expect(await storage.accessToken(), 'sessao-cifrada-pela-plataforma');

      await storage.removePersistedSession();
      expect(await storage.hasAccessToken(), isFalse);
      expect(await storage.accessToken(), isNull);
    });
  });

  test('PKCE usa namespace separado da sessão', () async {
    final store = _MemorySecureValueStore();
    final authStorage = SecureAuthStorage(store);
    final pkceStorage = SecurePkceStorage(store);

    await authStorage.persistSession('sessao');
    await pkceStorage.setItem(key: 'verifier', value: 'codigo');

    expect(await authStorage.accessToken(), 'sessao');
    expect(await pkceStorage.getItem(key: 'verifier'), 'codigo');

    await pkceStorage.removeItem(key: 'verifier');
    expect(await authStorage.accessToken(), 'sessao');
    expect(await pkceStorage.getItem(key: 'verifier'), isNull);
  });
}

class _MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> _values = {};

  @override
  Future<bool> containsKey(String key) async => _values.containsKey(key);

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }
}
