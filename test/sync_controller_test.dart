import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/security/sync_account_binding.dart';

import 'support/memory_secure_store.dart';

import 'package:vaultsync/src/storage/device_identity_store.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';
import 'package:vaultsync/src/sync/sync_controller.dart';
import 'package:vaultsync/src/sync/vault_remote.dart';

void main() {
  late Directory directory;
  late VaultRepository repository;
  late VaultController vaultController;
  late SyncController syncController;
  late _CountingVaultRemote remote;
  late SyncAccountBinding binding;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_auto_sync_');
    repository = VaultRepository(
      crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
      directoryProvider: () async => directory,
    );
    vaultController = VaultController(repository);
    expect(await vaultController.createVault('frase-mestra-de-teste'), isTrue);
    remote = _CountingVaultRemote();
    binding = SyncAccountBinding(store: MemorySecureStore());
    await binding.bindIfUnbound(
      SyncAccountBinding.identity('test-project', 'account-a'),
    );
    syncController = SyncController.forTesting(
      repository: repository,
      vaultController: vaultController,
      remote: remote,
      isSignedIn: () => true,
      userId: () => 'account-a',
      accountBinding: binding,
      deviceIdentityStore: DeviceIdentityStore(
        directoryProvider: () async => directory,
      ),
      autoSyncDelay: const Duration(milliseconds: 20),
      pollInterval: const Duration(hours: 1),
    );
  });

  tearDown(() async {
    syncController.dispose();
    vaultController.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'sincroniza ao abrir e agrupa alterações locais automaticamente',
    () async {
      await _waitUntil(() => remote.pushCount == 1);
      expect(syncController.syncState, VaultSyncState.upToDate);

      await vaultController.saveEntry(
        title: 'E-mail',
        username: 'pessoa@example.com',
        password: 'segredo-1',
        url: 'https://example.com',
        notes: '',
      );
      await vaultController.saveEntry(
        title: 'Banco',
        username: 'pessoa',
        password: 'segredo-2',
        url: 'https://banco.example',
        notes: '',
      );

      await _waitUntil(() => remote.pushCount == 2);
      expect(remote.record?.clientRevision, 2);
      expect(syncController.syncState, VaultSyncState.upToDate);
      expect(syncController.lastSyncedAt, isNotNull);
    },
  );

  test('mantém a fila e tenta novamente após ficar offline', () async {
    syncController.dispose();
    remote = _CountingVaultRemote()..fetchFailuresRemaining = 1;
    syncController = SyncController.forTesting(
      repository: repository,
      vaultController: vaultController,
      remote: remote,
      isSignedIn: () => true,
      userId: () => 'account-a',
      accountBinding: binding,
      deviceIdentityStore: DeviceIdentityStore(
        directoryProvider: () async => directory,
      ),
      autoSyncDelay: const Duration(milliseconds: 10),
      pollInterval: const Duration(milliseconds: 30),
    );
    var sawOffline = false;
    syncController.addListener(() {
      if (syncController.syncState == VaultSyncState.offline) {
        sawOffline = true;
      }
    });

    await _waitUntil(() => remote.pushCount == 1);

    expect(sawOffline, isTrue);
    expect(remote.fetchCount, greaterThanOrEqualTo(2));
    expect(syncController.syncState, VaultSyncState.upToDate);
  });
}

Future<void> _waitUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('A condição não foi atendida dentro do prazo.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _CountingVaultRemote implements VaultRemote {
  RemoteVaultRecord? record;
  int pushCount = 0;
  int fetchCount = 0;
  int fetchFailuresRemaining = 0;

  @override
  Future<RemoteVaultRecord?> fetch() async {
    fetchCount++;
    if (fetchFailuresRemaining > 0) {
      fetchFailuresRemaining--;
      throw const SocketException('offline');
    }
    return record;
  }

  @override
  Future<int?> fetchServerRevision() async => record?.serverRevision;

  @override
  Future<RemoteVaultRecord> push({
    required int expectedServerRevision,
    required int clientRevision,
    required Map<String, Object?> encryptedEnvelope,
    required String deviceId,
  }) async {
    final current = record;
    if ((current == null && expectedServerRevision != 0) ||
        (current != null &&
            (current.serverRevision != expectedServerRevision ||
                clientRevision <= current.clientRevision))) {
      throw const RemoteSyncConflictException();
    }
    pushCount++;
    record = RemoteVaultRecord(
      serverRevision: (current?.serverRevision ?? 0) + 1,
      clientRevision: clientRevision,
      encryptedEnvelope: encryptedEnvelope,
      updatedAt: DateTime.now().toUtc(),
      lastDeviceId: deviceId,
    );
    return record!;
  }
}
