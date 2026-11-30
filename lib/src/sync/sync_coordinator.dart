import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../model/vault_entry.dart';
import '../security/vault_crypto.dart';
import '../storage/vault_repository.dart';
import 'vault_remote.dart';

enum SyncAction { uploaded, downloaded, merged, linked, upToDate }

class SyncOutcome {
  const SyncOutcome({
    required this.action,
    required this.vault,
    required this.serverRevision,
  });

  final SyncAction action;
  final UnlockedVault vault;
  final int serverRevision;
}

class VaultSyncException implements Exception {
  const VaultSyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

class VaultSyncCoordinator {
  VaultSyncCoordinator({
    required VaultRepository repository,
    required VaultRemote remote,
  }) : this._(repository, remote);

  VaultSyncCoordinator._(this._repository, this._remote);

  final VaultRepository _repository;
  final VaultRemote _remote;

  Future<SyncOutcome> synchronize({
    String? masterPassword,
    SecretKey? secretKey,
    KdfParameters? keyKdf,
    required String deviceId,
    bool Function()? isCurrent,
    void Function(UnlockedVault vault)? onLocalCommit,
  }) async {
    void checkCurrent() {
      if (isCurrent != null && !isCurrent()) {
        throw const VaultSyncException(
          'A sessão mudou. Sincronização interrompida.',
        );
      }
    }

    Future<void> commitRemote(
      UnlockedVault vault,
      Map<String, Object?> envelope,
    ) async {
      checkCurrent();
      await _repository.replaceEnvelope(envelope);
      onLocalCommit?.call(vault);
      checkCurrent();
    }

    if (masterPassword == null && (secretKey == null || keyKdf == null)) {
      throw const VaultSyncException(
        'Nenhuma credencial foi fornecida para abrir o cofre.',
      );
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      checkCurrent();
      final localEnvelope = await _repository.readEnvelope();
      final local = await _unlockEnvelope(
        localEnvelope,
        masterPassword: masterPassword,
        secretKey: secretKey,
        keyKdf: keyKdf,
      );
      checkCurrent();
      final remoteRecord = await _remote.fetch();
      checkCurrent();

      if (remoteRecord == null) {
        try {
          final pushed = await _remote.push(
            expectedServerRevision: 0,
            clientRevision: local.document.revision,
            encryptedEnvelope: localEnvelope,
            deviceId: deviceId,
          );
          checkCurrent();
          return SyncOutcome(
            action: SyncAction.uploaded,
            vault: local,
            serverRevision: pushed.serverRevision,
          );
        } on RemoteSyncConflictException {
          continue;
        }
      }

      final remote = await _unlockEnvelope(
        remoteRecord.encryptedEnvelope,
        masterPassword: masterPassword,
        secretKey: secretKey,
        keyKdf: keyKdf,
      );
      checkCurrent();
      if (remote.document.revision != remoteRecord.clientRevision) {
        throw const VaultSyncException(
          'Os metadados da cópia remota são inconsistentes.',
        );
      }

      if (_documentsEquivalent(local.document, remote.document)) {
        if (!_envelopesEqual(localEnvelope, remoteRecord.encryptedEnvelope)) {
          await commitRemote(remote, remoteRecord.encryptedEnvelope);
          return SyncOutcome(
            action: SyncAction.linked,
            vault: remote,
            serverRevision: remoteRecord.serverRevision,
          );
        }
        return SyncOutcome(
          action: SyncAction.upToDate,
          vault: local,
          serverRevision: remoteRecord.serverRevision,
        );
      }

      if (_isPristine(local.document)) {
        await commitRemote(remote, remoteRecord.encryptedEnvelope);
        return SyncOutcome(
          action: SyncAction.downloaded,
          vault: remote,
          serverRevision: remoteRecord.serverRevision,
        );
      }

      if (_isPristine(remote.document)) {
        try {
          final pushed = await _remote.push(
            expectedServerRevision: remoteRecord.serverRevision,
            clientRevision: local.document.revision,
            encryptedEnvelope: localEnvelope,
            deviceId: deviceId,
          );
          checkCurrent();
          return SyncOutcome(
            action: SyncAction.uploaded,
            vault: local,
            serverRevision: pushed.serverRevision,
          );
        } on RemoteSyncConflictException {
          continue;
        }
      }

      final mergedDocument = mergeDocuments(local.document, remote.document);
      checkCurrent();
      final mergedEnvelope = await _repository.saveAndReturnEnvelope(
        mergedDocument,
        local.secretKey,
        local.kdf,
      );
      final mergedVault = UnlockedVault(
        document: mergedDocument,
        secretKey: local.secretKey,
        kdf: local.kdf,
      );
      // Disco e interface avançam juntos, inclusive se o envio abaixo falhar.
      onLocalCommit?.call(mergedVault);
      checkCurrent();

      try {
        final pushed = await _remote.push(
          expectedServerRevision: remoteRecord.serverRevision,
          clientRevision: mergedDocument.revision,
          encryptedEnvelope: mergedEnvelope,
          deviceId: deviceId,
        );
        checkCurrent();
        return SyncOutcome(
          action: SyncAction.merged,
          vault: mergedVault,
          serverRevision: pushed.serverRevision,
        );
      } on RemoteSyncConflictException {
        continue;
      }
    }

    throw const VaultSyncException(
      'O cofre mudou em outro dispositivo. Tente sincronizar novamente.',
    );
  }

  Future<UnlockedVault> _unlockEnvelope(
    Map<String, Object?> envelope, {
    required String? masterPassword,
    required SecretKey? secretKey,
    required KdfParameters? keyKdf,
  }) {
    if (masterPassword != null) {
      return _repository.unlockEnvelope(masterPassword, envelope);
    }
    return _repository.unlockEnvelopeWithKey(secretKey!, keyKdf!, envelope);
  }

  static VaultDocument mergeDocuments(
    VaultDocument local,
    VaultDocument remote,
  ) {
    final entries = <String, VaultEntry>{};
    final tombstones = <String, VaultTombstone>{};

    for (final entry in [...local.entries, ...remote.entries]) {
      final current = entries[entry.id];
      if (current == null || _preferEntry(entry, current)) {
        entries[entry.id] = entry;
      }
    }
    for (final tombstone in [...local.tombstones, ...remote.tombstones]) {
      final current = tombstones[tombstone.entryId];
      if (current == null || tombstone.deletedAt.isAfter(current.deletedAt)) {
        tombstones[tombstone.entryId] = tombstone;
      }
    }

    final mergedEntries = <VaultEntry>[];
    final mergedTombstones = <VaultTombstone>[];
    final ids = {...entries.keys, ...tombstones.keys}.toList()..sort();
    for (final id in ids) {
      final entry = entries[id];
      final tombstone = tombstones[id];
      if (tombstone != null &&
          (entry == null || !entry.updatedAt.isAfter(tombstone.deletedAt))) {
        mergedTombstones.add(tombstone);
      } else if (entry != null) {
        mergedEntries.add(entry);
      }
    }

    return VaultDocument(
      entries: List.unmodifiable(mergedEntries),
      tombstones: List.unmodifiable(mergedTombstones),
      revision: max(local.revision, remote.revision) + 1,
      updatedAt: DateTime.now().toUtc(),
    );
  }

  static bool _preferEntry(VaultEntry candidate, VaultEntry current) {
    if (candidate.updatedAt != current.updatedAt) {
      return candidate.updatedAt.isAfter(current.updatedAt);
    }
    return jsonEncode(candidate.toJson())
            .compareTo(jsonEncode(current.toJson())) >
        0;
  }

  static bool _isPristine(VaultDocument document) =>
      document.revision == 0 &&
      document.entries.isEmpty &&
      document.tombstones.isEmpty;

  static bool _documentsEquivalent(VaultDocument a, VaultDocument b) {
    return _canonicalDocument(a) == _canonicalDocument(b);
  }

  static String _canonicalDocument(VaultDocument document) {
    final entries = [...document.entries]..sort((a, b) => a.id.compareTo(b.id));
    final tombstones = [...document.tombstones]
      ..sort((a, b) => a.entryId.compareTo(b.entryId));
    return jsonEncode({
      'entries': entries.map((item) => item.toJson()).toList(),
      'tombstones': tombstones.map((item) => item.toJson()).toList(),
    });
  }

  static bool _envelopesEqual(Map<String, Object?> a, Map<String, Object?> b) =>
      jsonEncode(a) == jsonEncode(b);
}
