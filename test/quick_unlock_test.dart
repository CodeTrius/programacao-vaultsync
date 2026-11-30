import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/security/quick_unlock.dart';
import 'package:vaultsync/src/security/secure_auth_storage.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';

void main() {
  test('protege e recupera somente a chave do cofre por dispositivo', () async {
    final store = _MemorySecureValueStore();
    final authenticator = _FakeDeviceAuthenticator();
    final service = QuickUnlockService(
      store: store,
      authenticator: authenticator,
      platformSupported: true,
    );
    final keyBytes = List<int>.generate(32, (index) => index);
    final kdf = KdfParameters(
      salt: List<int>.filled(16, 7),
      memory: 8 * 1024,
      iterations: 1,
    );

    await service.initialize();
    expect(service.supported, isTrue);
    expect(service.enabled, isFalse);
    expect(await service.authorize('Teste'), isTrue);
    expect(authenticator.authenticationCount, 1);

    await service.save(SecretKey(keyBytes), kdf);
    expect(service.enabled, isTrue);
    expect(
      store.values.values.single,
      isNot(contains('senha-mestra-de-teste')),
    );

    final recovered = await service.load();
    expect(await recovered!.secretKey.extractBytes(), keyBytes);
    expect(recovered.kdf.toJson(), kdf.toJson());

    await service.disable();
    expect(service.enabled, isFalse);
    expect(store.values, isEmpty);
  });

  test('não autoriza quando a confirmação local é recusada', () async {
    final authenticator = _FakeDeviceAuthenticator(allowed: false);
    final service = QuickUnlockService(
      store: _MemorySecureValueStore(),
      authenticator: authenticator,
      platformSupported: true,
    );

    await service.initialize();

    expect(await service.authorize('Teste'), isFalse);
    expect(authenticator.authenticationCount, 1);
  });
}

class _MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};

  @override
  Future<bool> containsKey(String key) async => values.containsKey(key);

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

class _FakeDeviceAuthenticator implements DeviceAuthenticator {
  _FakeDeviceAuthenticator({this.allowed = true});

  bool allowed;
  int authenticationCount = 0;

  @override
  Future<bool> authenticate(String reason) async {
    authenticationCount++;
    return allowed;
  }

  @override
  Future<bool> isSupported() async => true;
}
