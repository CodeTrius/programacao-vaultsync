import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/model/vault_entry.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';
import 'package:vaultsync/src/sync/sync_coordinator.dart';
import 'package:vaultsync/src/sync/vault_remote.dart';

void main() {
  group('VaultSyncCoordinator', () {
    late Directory firstDirectory;
    late Directory secondDirectory;
    late VaultRepository firstRepository;
    late VaultRepository secondRepository;
    late _FakeVaultRemote remote;

    setUp(() async {
      firstDirectory = await Directory.systemTemp.createTemp('vaultsync_a_');
      secondDirectory = await Directory.systemTemp.createTemp('vaultsync_b_');
      final crypto = VaultCrypto(memory: 8 * 1024, iterations: 1);
      firstRepository = VaultRepository(
        crypto: crypto,
        directoryProvider: () async => firstDirectory,
      );
      secondRepository = VaultRepository(
        crypto: crypto,
        directoryProvider: () async => secondDirectory,
      );
      remote = _FakeVaultRemote();
    });

    tearDown(() async {
      await firstDirectory.delete(recursive: true);
      await secondDirectory.delete(recursive: true);
    });

    test('envia, baixa e mescla alterações de dois dispositivos', () async {
      const password = 'frase-mestra-de-teste';
      final firstVault = await firstRepository.create(password);
      final createdAt = DateTime.utc(2026, 8, 28, 12);
      final firstDocument = firstVault.document.copyWith(
        entries: [
          VaultEntry(
            id: 'entry-1',
            title: 'Conta original',
            username: 'user@example.com',
            password: 'segredo',
            url: 'https://example.com',
            notes: '',
            createdAt: createdAt,
            updatedAt: createdAt,
          ),
        ],
      );
      await firstRepository.save(
        firstDocument,
        firstVault.secretKey,
        firstVault.kdf,
      );

      final firstUpload = await VaultSyncCoordinator(
        repository: firstRepository,
        remote: remote,
      ).synchronize(masterPassword: password, deviceId: _deviceA);
      expect(firstUpload.action, SyncAction.uploaded);

      await secondRepository.create(password);
      final secondDownload = await VaultSyncCoordinator(
        repository: secondRepository,
        remote: remote,
      ).synchronize(masterPassword: password, deviceId: _deviceB);
      expect(secondDownload.action, SyncAction.downloaded);
      expect(
        secondDownload.vault.document.entries.single.title,
        'Conta original',
      );

      final edited = secondDownload.vault.document.entries.single.copyWith(
        title: 'Conta editada no Android',
        updatedAt: createdAt.add(const Duration(hours: 1)),
      );
      final editedDocument = secondDownload.vault.document.copyWith(
        entries: [edited],
      );
      await secondRepository.save(
        editedDocument,
        secondDownload.vault.secretKey,
        secondDownload.vault.kdf,
      );
      final secondUpload =
          await VaultSyncCoordinator(
            repository: secondRepository,
            remote: remote,
          ).synchronize(
            secretKey: secondDownload.vault.secretKey,
            keyKdf: secondDownload.vault.kdf,
            deviceId: _deviceB,
          );
      expect(secondUpload.action, SyncAction.merged);

      final firstRefresh =
          await VaultSyncCoordinator(
            repository: firstRepository,
            remote: remote,
          ).synchronize(
            secretKey: firstVault.secretKey,
            keyKdf: firstVault.kdf,
            deviceId: _deviceA,
          );
      expect(
        firstRefresh.vault.document.entries.single.title,
        'Conta editada no Android',
      );
      expect(remote.record, isNotNull);
    });

    test('sincroniza usando a chave da sessão sem senha-mestra', () async {
      const password = 'frase-mestra-de-teste';
      final vault = await firstRepository.create(password);

      final outcome =
          await VaultSyncCoordinator(
            repository: firstRepository,
            remote: remote,
          ).synchronize(
            secretKey: vault.secretKey,
            keyKdf: vault.kdf,
            deviceId: _deviceA,
          );

      expect(outcome.action, SyncAction.uploaded);
      expect(remote.record, isNotNull);
    });

    test('tombstone mais novo impede ressurreição da credencial', () {
      final createdAt = DateTime.utc(2026, 8, 28, 12);
      final local = VaultDocument(
        entries: [
          VaultEntry(
            id: 'deleted-entry',
            title: 'Antiga',
            username: '',
            password: 'segredo',
            url: '',
            notes: '',
            createdAt: createdAt,
            updatedAt: createdAt,
          ),
        ],
        revision: 2,
        updatedAt: createdAt,
      );
      final remoteDocument = VaultDocument(
        entries: const [],
        tombstones: [
          VaultTombstone(
            entryId: 'deleted-entry',
            deletedAt: createdAt.add(const Duration(minutes: 1)),
          ),
        ],
        revision: 3,
        updatedAt: createdAt.add(const Duration(minutes: 1)),
      );

      final merged = VaultSyncCoordinator.mergeDocuments(local, remoteDocument);

      expect(merged.entries, isEmpty);
      expect(merged.tombstones.single.entryId, 'deleted-entry');
    });
  });
}

const _deviceA = '10000000-0000-4000-8000-000000000001';
const _deviceB = '20000000-0000-4000-8000-000000000002';

class _FakeVaultRemote implements VaultRemote {
  RemoteVaultRecord? record;

  @override
  Future<RemoteVaultRecord?> fetch() async => record;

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
