import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/sync_account_binding.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/storage/device_identity_store.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';
import 'package:vaultsync/src/sync/sync_controller.dart';
import 'package:vaultsync/src/sync/vault_remote.dart';

import 'support/memory_secure_store.dart';

void main() {
  late Directory directory;
  late VaultRepository repository;
  late VaultController vault;
  late SyncController sync;
  late MemorySecureStore store;
  late SyncAccountBinding binding;
  late _Remote remote;
  String? userId;
  const master = 'senha-ficticia-de-teste';

  Future<void> start({bool bind = true}) async {
    if (bind) {
      await binding.bindIfUnbound(
        SyncAccountBinding.identity('test-project', 'account-a'),
      );
    }
    sync = SyncController.forTesting(
      repository: repository,
      vaultController: vault,
      remote: remote,
      isSignedIn: () => userId != null,
      userId: () => userId,
      accountBinding: binding,
      deviceIdentityStore: DeviceIdentityStore(
        directoryProvider: () async => directory,
      ),
      pollInterval: const Duration(hours: 1),
    );
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_security_');
    repository = VaultRepository(
      crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
      directoryProvider: () async => directory,
    );
    vault = VaultController(repository);
    await vault.createVault(master);
    userId = 'account-a';
    store = MemorySecureStore();
    binding = SyncAccountBinding(store: store);
    remote = _Remote();
  });
  tearDown(() async {
    sync.dispose();
    vault.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'instalação antiga não transmite antes da confirmação explícita',
    () async {
      await start(bind: false);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(sync.needsAccountBinding, isTrue);
      expect(remote.fetchCount, 0);
      expect(await sync.synchronize(), isFalse);
      expect(remote.pushCount, 0);
      expect(await sync.confirmAccountBinding(), isTrue);
      await _until(() => sync.syncState == VaultSyncState.upToDate);
      expect(remote.pushCount, 1);
      expect(
        await binding.readOwner(),
        SyncAccountBinding.identity('test-project', 'account-a'),
      );
    },
  );

  test(
    'troca de conta bloqueia upload e vínculo persiste após reiniciar',
    () async {
      await start();
      await _until(() => sync.syncState == VaultSyncState.upToDate);
      final original = await repository.readEnvelope();
      final fetches = remote.fetchCount;
      userId = 'account-b';
      sync.refreshAccountForTesting();
      expect(vault.isUnlocked, isFalse);
      await vault.unlock(master);
      expect(sync.accountMismatch, isTrue);
      expect(await sync.synchronize(), isFalse);
      expect(await sync.confirmAccountBinding(), isFalse);
      expect(remote.fetchCount, fetches);
      expect(await repository.readEnvelope(), original);
      sync.dispose();
      await start(bind: false);
      expect(sync.accountMismatch, isTrue);
      expect(await sync.synchronize(), isFalse);
      expect(remote.fetchCount, fetches);
    },
  );

  test('falha ao ler vínculo protegido impede todo acesso remoto', () async {
    store.failReads = true;
    await start(bind: false);
    expect(sync.accountBindingReady, isFalse);
    expect(sync.needsAccountBinding, isFalse);
    expect(await sync.synchronize(), isFalse);
    expect(remote.fetchCount, 0);
  });

  for (final nextAccount in ['account-b', null]) {
    test(
      'troca de sessão durante fetch não envia nem adota resposta ($nextAccount)',
      () async {
        final gate = Completer<RemoteVaultRecord?>();
        remote.pendingFetch = gate;
        await start();
        await _until(() => remote.fetchCount == 1);
        userId = nextAccount;
        sync.refreshAccountForTesting();
        gate.complete(null);
        await _until(() => !sync.isBusy);
        expect(remote.pushCount, 0);
        expect(vault.isUnlocked, isFalse);
      },
    );
  }

  for (final failure in ['network', 'conflict']) {
    test(
      'memória acompanha arquivo após mesclagem e falha de $failure',
      () async {
        await vault.saveEntry(
          title: 'Conta',
          username: '',
          password: 'antiga',
          url: '',
          notes: '',
        );
        final session = vault.currentSessionSecret!;
        final local = await repository.unlock(master);
        final updated = local.document.entries.single.copyWith(
          password: 'nova-remota',
          updatedAt: DateTime.now().toUtc().add(
            const Duration(microseconds: 1),
          ),
        );
        final document = local.document.copyWith(entries: [updated]);
        remote.record = RemoteVaultRecord(
          serverRevision: 2,
          clientRevision: document.revision,
          encryptedEnvelope: await VaultCrypto().encryptWithKey(
            document,
            session.secretKey,
            session.kdf,
          ),
          updatedAt: DateTime.now(),
          lastDeviceId: 'test-device',
        );
        local.secretKey.destroy();
        if (failure == 'network') {
          remote.pushFailures = 1;
        } else {
          remote.pushConflicts = 3;
          var concurrent = document;
          remote.onConflict = () async {
            concurrent = concurrent.copyWith(
              entries: [
                updated.copyWith(
                  notes: 'edição concorrente ${concurrent.revision}',
                  updatedAt: DateTime.now().toUtc(),
                ),
              ],
            );
            remote.record = RemoteVaultRecord(
              serverRevision: remote.record!.serverRevision + 1,
              clientRevision: concurrent.revision,
              encryptedEnvelope: await VaultCrypto().encryptWithKey(
                concurrent,
                session.secretKey,
                session.kdf,
              ),
              updatedAt: DateTime.now(),
              lastDeviceId: 'other-device',
            );
          };
        }
        await start();
        await _until(
          () =>
              !sync.isBusy &&
              (sync.syncState == VaultSyncState.offline ||
                  sync.syncState == VaultSyncState.error),
        );
        expect(vault.entries.single.password, 'nova-remota');
        final disk = await repository.unlock(master);
        expect(disk.document.entries.single.password, 'nova-remota');
        disk.secretKey.destroy();
        await vault.toggleFavorite(vault.entries.single);
        await _until(() => sync.syncState == VaultSyncState.upToDate);
        final sent = await repository.unlockEnvelope(
          master,
          remote.record!.encryptedEnvelope,
        );
        expect(sent.document.entries.single.password, 'nova-remota');
        expect(sent.document.entries.single.isFavorite, isTrue);
        sent.secretKey.destroy();
      },
    );
  }
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Tempo de teste esgotado');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _Remote implements VaultRemote {
  RemoteVaultRecord? record;
  Completer<RemoteVaultRecord?>? pendingFetch;
  int fetchCount = 0;
  int pushCount = 0;
  int pushFailures = 0;
  int pushConflicts = 0;
  Future<void> Function()? onConflict;
  @override
  Future<RemoteVaultRecord?> fetch() async {
    fetchCount++;
    return pendingFetch == null ? record : await pendingFetch!.future;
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
    pushCount++;
    if (pushFailures > 0) {
      pushFailures--;
      throw const SocketException('offline');
    }
    if (pushConflicts > 0) {
      pushConflicts--;
      await onConflict?.call();
      throw const RemoteSyncConflictException();
    }
    record = RemoteVaultRecord(
      serverRevision: (record?.serverRevision ?? 0) + 1,
      clientRevision: clientRevision,
      encryptedEnvelope: encryptedEnvelope,
      updatedAt: DateTime.now(),
      lastDeviceId: deviceId,
    );
    return record!;
  }
}
