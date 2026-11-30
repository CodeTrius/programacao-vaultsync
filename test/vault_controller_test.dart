import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/quick_unlock.dart';
import 'package:vaultsync/src/security/secure_auth_storage.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';

void main() {
  late Directory directory;
  late VaultRepository repository;
  late VaultController controller;
  late _MemorySecureValueStore quickUnlockStore;
  late _FakeDeviceAuthenticator authenticator;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_controller_');
    repository = VaultRepository(
      crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
      directoryProvider: () async => directory,
    );
    quickUnlockStore = _MemorySecureValueStore();
    authenticator = _FakeDeviceAuthenticator();
    controller = VaultController(
      repository,
      quickUnlockService: QuickUnlockService(
        store: quickUnlockStore,
        authenticator: authenticator,
        platformSupported: true,
      ),
    );
    await controller.initialize();
  });

  tearDown(() async {
    controller.dispose();
    await directory.delete(recursive: true);
  });

  test('mantém a senha somente durante a sessão desbloqueada', () async {
    const password = 'frase-mestra-de-teste';

    expect(await controller.createVault(password), isTrue);
    final firstSession = controller.currentSessionSecret;
    expect(firstSession?.masterPassword, password);

    controller.lock();
    expect(controller.currentSessionSecret, isNull);
    expect(controller.status, VaultStatus.locked);

    expect(await controller.unlock(password), isTrue);
    expect(controller.currentSessionSecret?.masterPassword, password);
    expect(controller.currentSessionSecret?.id, isNot(firstSession?.id));
  });

  test('sync tardio não reabre um cofre que foi bloqueado', () async {
    const password = 'frase-mestra-de-teste';
    expect(await controller.createVault(password), isTrue);
    final session = controller.currentSessionSecret!;
    final unlocked = await repository.unlock(password);
    expect(controller.beginSynchronization(sessionId: session.id), isTrue);

    controller.lock();
    final adopted = controller.adoptSyncedVault(
      unlocked,
      sessionId: session.id,
      mutationVersion: session.mutationVersion,
    );
    controller.endSynchronization(sessionId: session.id);

    expect(adopted, isFalse);
    expect(controller.status, VaultStatus.locked);
    expect(controller.currentSessionSecret, isNull);
  });

  test('sinaliza somente alterações locais persistidas', () async {
    const password = 'frase-mestra-de-teste';
    expect(await controller.createVault(password), isTrue);
    final initialVersion = controller.localMutationVersion;

    expect(
      await controller.saveEntry(
        title: 'E-mail',
        username: 'pessoa@example.com',
        password: 'segredo',
        url: 'https://example.com',
        notes: '',
      ),
      isTrue,
    );
    expect(controller.localMutationVersion, initialVersion + 1);

    final session = controller.currentSessionSecret!;
    expect(controller.beginSynchronization(sessionId: session.id), isTrue);
    expect(
      await controller.saveEntry(
        title: 'Bloqueada durante sync',
        username: '',
        password: 'segredo',
        url: '',
        notes: '',
      ),
      isFalse,
    );
    expect(controller.localMutationVersion, initialVersion + 1);
    controller.endSynchronization(sessionId: session.id);
  });

  test(
    'desbloqueia com autenticação local sem guardar a senha-mestra',
    () async {
      const password = 'frase-mestra-de-teste';
      expect(await controller.createVault(password), isTrue);
      expect(
        await controller.saveEntry(
          title: 'E-mail',
          username: 'pessoa@example.com',
          password: 'segredo',
          url: 'https://example.com',
          notes: '',
        ),
        isTrue,
      );

      expect(await controller.enableQuickUnlock(), isTrue);
      expect(controller.quickUnlockEnabled, isTrue);
      expect(authenticator.authenticationCount, 1);
      expect(quickUnlockStore.values.values.single, isNot(contains(password)));

      controller.lock();
      expect(await controller.unlockQuickly(), isTrue);
      expect(controller.status, VaultStatus.unlocked);
      expect(controller.entries.single.title, 'E-mail');
      expect(controller.currentSessionSecret?.masterPassword, isNull);
      expect(controller.currentSessionSecret?.secretKey, isNotNull);
      expect(authenticator.authenticationCount, 2);
      controller.lock();
      expect(await controller.unlockQuickly(), isTrue);
      expect(authenticator.authenticationCount, 3);
    },
  );

  test('permanece bloqueado quando a autenticação local é recusada', () async {
    const password = 'frase-mestra-de-teste';
    expect(await controller.createVault(password), isTrue);
    expect(await controller.enableQuickUnlock(), isTrue);
    controller.lock();
    authenticator.allowed = false;

    expect(await controller.unlockQuickly(), isFalse);
    expect(controller.status, VaultStatus.locked);
    expect(controller.errorMessage, contains('cancelada'));
  });

  test('resposta biométrica tardia não reabre após bloqueio', () async {
    expect(await controller.createVault('frase-mestra-de-teste'), isTrue);
    expect(await controller.enableQuickUnlock(), isTrue);
    controller.lock();
    authenticator.pending = Completer<bool>();

    final pendingUnlock = controller.unlockQuickly();
    controller.lock();
    authenticator.pending!.complete(true);

    expect(await pendingUnlock, isFalse);
    expect(controller.status, VaultStatus.locked);
    expect(controller.currentSessionSecret, isNull);
    expect(controller.errorMessage, contains('interrompida'));
  });

  test(
    'ativação é cancelada se o cofre for bloqueado durante a confirmação',
    () async {
      expect(await controller.createVault('frase-mestra-de-teste'), isTrue);
      authenticator.pending = Completer<bool>();

      final pendingActivation = controller.enableQuickUnlock();
      controller.lock();
      authenticator.pending!.complete(true);

      expect(await pendingActivation, isFalse);
      expect(controller.quickUnlockEnabled, isFalse);
      expect(quickUnlockStore.values, isEmpty);
      expect(controller.status, VaultStatus.locked);
    },
  );

  test('restaura o acesso rápido ao reiniciar o controlador', () async {
    expect(await controller.createVault('frase-mestra-de-teste'), isTrue);
    expect(await controller.enableQuickUnlock(), isTrue);
    controller.lock();
    controller.dispose();
    controller = VaultController(
      repository,
      quickUnlockService: QuickUnlockService(
        store: quickUnlockStore,
        authenticator: authenticator,
        platformSupported: true,
      ),
    );

    await controller.initialize();
    expect(controller.status, VaultStatus.locked);
    expect(controller.quickUnlockEnabled, isTrue);
    expect(await controller.unlockQuickly(), isTrue);
    expect(controller.currentSessionSecret?.masterPassword, isNull);
  });

  test('chave desatualizada é removida sem impedir a senha-mestra', () async {
    const password = 'frase-mestra-de-teste';
    expect(await controller.createVault(password), isTrue);
    expect(await controller.enableQuickUnlock(), isTrue);
    controller.lock();
    // Somente o cofre temporário deste teste ganha outro salt/chave.
    await repository.create(password);

    expect(await controller.unlockQuickly(), isFalse);
    expect(controller.quickUnlockEnabled, isFalse);
    expect(controller.status, VaultStatus.locked);
    expect(await controller.unlock(password), isTrue);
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
  bool allowed = true;
  int authenticationCount = 0;
  Completer<bool>? pending;

  @override
  Future<bool> authenticate(String reason) async {
    authenticationCount++;
    return pending == null ? allowed : await pending!.future;
  }

  @override
  Future<bool> isSupported() async => true;
}
