import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/backup/vault_backup.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/quick_unlock.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';
import 'package:vaultsync/src/sync/sync_coordinator.dart';
import 'package:vaultsync/src/model/vault_entry.dart';

const _sourcePassword = 'senha-mestra-do-backup';
const _targetPassword = 'outra-senha-do-destino';
const _entryPassword = 'senha-secreta-nao-exportar-em-texto';

void main() {
  late Directory directory;
  late VaultRepository sourceRepository;
  late VaultRepository targetRepository;
  late VaultController source;
  late VaultController target;
  late Uint8List bytes;
  final service = VaultBackupService();

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_backup_test_');
    sourceRepository = VaultRepository(
      crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
      directoryProvider: () async => Directory('${directory.path}/source'),
    );
    targetRepository = VaultRepository(
      crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
      directoryProvider: () async => Directory('${directory.path}/target'),
    );
    source = VaultController(
      sourceRepository,
      quickUnlockService: QuickUnlockService(platformSupported: false),
    );
    target = VaultController(
      targetRepository,
      quickUnlockService: QuickUnlockService(platformSupported: false),
    );
    await source.initialize();
    await target.initialize();
    await source.createVault(_sourcePassword);
    await _addEntry(source);
    bytes = (await source.exportEncryptedBackup())!;
  });

  tearDown(() async {
    source.dispose();
    target.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'arquivo contém somente envelope cifrado e abre em outra instância',
    () async {
      final text = utf8.decode(bytes);
      expect(text, isNot(contains(_sourcePassword)));
      expect(text, isNot(contains(_entryPassword)));
      expect(text, isNot(contains('pessoa@example.com')));
      expect(text, isNot(contains('session')));
      final restored = await VaultBackupService().open(bytes, _sourcePassword);
      expect(restored.document.entries.single.password, _entryPassword);
      restored.secretKey.destroy();
    },
  );

  test('exportação não inclui campos extras do arquivo local', () async {
    final envelope = await sourceRepository.readEnvelope();
    envelope['debugPassword'] = 'marcador-que-nao-pode-sair';
    final exported = service.encode(envelope);
    expect(
      utf8.decode(exported),
      isNot(contains('marcador-que-nao-pode-sair')),
    );
  });

  test('senha errada não cria cofre nem prévia', () async {
    expect(await target.prepareBackupRestore(bytes, 'senha errada'), isFalse);
    expect(await targetRepository.exists(), isFalse);
    expect(target.backupPreview, isNull);
  });

  test('arquivo adulterado é rejeitado sem alterar o destino', () async {
    final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final cipher = raw['envelope']['cipher'] as Map<String, dynamic>;
    final original = cipher['cipherText'] as String;
    cipher['cipherText'] =
        '${original.startsWith('A') ? 'B' : 'A'}${original.substring(1)}';
    expect(
      await target.prepareBackupRestore(
        Uint8List.fromList(utf8.encode(jsonEncode(raw))),
        _sourcePassword,
      ),
      isFalse,
    );
    expect(await targetRepository.exists(), isFalse);
  });

  test('arquivo grande e versão desconhecida são rejeitados', () async {
    await expectLater(
      service.open(
        Uint8List(VaultBackupService.maxFileBytes + 1),
        _sourcePassword,
      ),
      throwsA(isA<VaultBackupException>()),
    );
    final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    raw['backupVersion'] = 99;
    await expectLater(
      service.open(
        Uint8List.fromList(utf8.encode(jsonEncode(raw))),
        _sourcePassword,
      ),
      throwsA(isA<VaultBackupException>()),
    );
  });

  test(
    'primeiro acesso exige prévia e confirmação antes de criar o cofre',
    () async {
      expect(await target.restorePreparedBackup(), isFalse);
      expect(await target.prepareBackupRestore(bytes, _sourcePassword), isTrue);
      expect(target.backupPreview!.createsVault, isTrue);
      expect(target.backupPreview!.addedCount, 1);
      expect(await targetRepository.exists(), isFalse);

      expect(await target.restorePreparedBackup(), isTrue);
      expect(target.entries.single.password, _entryPassword);
      expect(target.currentSessionSecret?.masterPassword, isNull);
      expect(await target.exportEncryptedBackup(), isNotNull);
      target.lock();
      expect(await target.unlock(_sourcePassword), isTrue);
    },
  );

  test('restauração preserva entradas e senha do cofre atual', () async {
    await target.createVault(_targetPassword);
    await _addEntry(
      target,
      title: 'Somente no destino',
      password: 'segredo-do-destino',
    );
    final previousKey = await target.currentSessionSecret!.secretKey
        .extractBytes();
    final expectedKey = List<int>.from(previousKey);
    expect(await target.prepareBackupRestore(bytes, _sourcePassword), isTrue);
    expect(target.entries, hasLength(1));
    expect(await target.restorePreparedBackup(), isTrue);
    expect(target.entries, hasLength(2));
    expect(target.entries.first.title, 'Somente no destino');
    expect(
      await target.currentSessionSecret!.secretKey.extractBytes(),
      expectedKey,
    );
    target.lock();
    expect(await target.unlock(_targetPassword), isTrue);
    expect(await target.unlock(_sourcePassword), isFalse);
  });

  test('cancelar ou bloquear uma prévia não grava mudanças', () async {
    await target.createVault(_targetPassword);
    final before = await targetRepository.readEnvelope();
    expect(await target.prepareBackupRestore(bytes, _sourcePassword), isTrue);
    target.discardBackupPreview();
    expect(await target.restorePreparedBackup(), isFalse);
    expect(await targetRepository.readEnvelope(), before);
    expect(await target.prepareBackupRestore(bytes, _sourcePassword), isTrue);
    target.lock();
    expect(target.backupPreview, isNull);
    expect(await target.restorePreparedBackup(), isFalse);
    expect(await targetRepository.readEnvelope(), before);
  });

  test('itens idênticos são ignorados e reimportação não duplica', () async {
    await target.createVault(_targetPassword);
    await _addEntry(target);
    final before = await targetRepository.readEnvelope();
    final mutation = target.localMutationVersion;
    expect(await target.prepareBackupRestore(bytes, _sourcePassword), isTrue);
    expect(target.backupPreview!.addedCount, 0);
    expect(target.backupPreview!.skippedCount, 1);
    expect(await target.restorePreparedBackup(), isTrue);
    expect(target.entries, hasLength(1));
    expect(target.localMutationVersion, mutation);
    expect(await targetRepository.readEnvelope(), before);
  });

  test('credencial alterada mantém ambas as versões e exclusão antiga não vence a restauração', () async {
    await targetRepository.replaceEnvelope(
      await sourceRepository.readEnvelope(),
    );
    await target.initialize();
    await target.unlock(_sourcePassword);
    final original = target.entries.single;
    await target.saveEntry(
      existing: original,
      title: original.title,
      username: original.username,
      password: 'senha-nova',
      url: original.url,
      notes: original.notes,
    );
    expect(await target.prepareBackupRestore(bytes, _sourcePassword), isTrue);
    expect(await target.restorePreparedBackup(), isTrue);
    expect(
      target.entries.map((entry) => entry.password),
      containsAll(['senha-nova', _entryPassword]),
    );
    final restored = target.entries.last;
    expect(restored.id, isNot(original.id));
    final local = (await targetRepository.unlock(_sourcePassword)).document;
    final remoteDeletion = VaultDocument(
      entries: [],
      revision: 500,
      updatedAt: DateTime.now().toUtc(),
      tombstones: [
        VaultTombstone(entryId: original.id, deletedAt: DateTime.utc(2035)),
      ],
    );
    final merged = VaultSyncCoordinator.mergeDocuments(local, remoteDeletion);
    expect(merged.entries.single.id, restored.id);
  });

  test('mudança local invalida a prévia antes da confirmação', () async {
    await target.createVault(_targetPassword);
    expect(await target.prepareBackupRestore(bytes, _sourcePassword), isTrue);
    await _addEntry(target, title: 'Alteração depois da prévia');
    expect(target.backupPreview, isNull);
    expect(await target.restorePreparedBackup(), isFalse);
    expect(target.entries.single.title, 'Alteração depois da prévia');
  });

  test(
    'primeiro acesso não sobrescreve um arquivo criado depois da prévia',
    () async {
      expect(await target.prepareBackupRestore(bytes, _sourcePassword), isTrue);
      await targetRepository.create(_targetPassword);
      final before = await targetRepository.readEnvelope();
      expect(await target.restorePreparedBackup(), isFalse);
      expect(await targetRepository.readEnvelope(), before);
    },
  );

  test('cofre bloqueado não exporta nem revela prévia', () async {
    source.lock();
    expect(await source.exportEncryptedBackup(), isNull);
    expect(await source.prepareBackupRestore(bytes, _sourcePassword), isFalse);
    expect(source.backupPreview, isNull);
  });

  test('cancelamento durante a validação descarta a resposta tardia', () async {
    final pending = target.prepareBackupRestore(bytes, _sourcePassword);
    target.discardBackupPreview();
    expect(await pending, isFalse);
    expect(target.backupPreview, isNull);
    expect(await targetRepository.exists(), isFalse);
  });

  test('backup vazio pode criar um cofre sem credenciais', () async {
    final envelope = await VaultCrypto(
      memory: 8 * 1024,
      iterations: 1,
    ).createEnvelope(_sourcePassword, VaultDocument.empty());
    expect(
      await target.prepareBackupRestore(
        service.encode(envelope),
        _sourcePassword,
      ),
      isTrue,
    );
    expect(target.backupPreview!.totalCount, 0);
    expect(await target.restorePreparedBackup(), isTrue);
    expect(target.entries, isEmpty);
    expect(await targetRepository.exists(), isTrue);
  });
}

Future<bool> _addEntry(
  VaultController controller, {
  String title = 'E-mail do backup',
  String password = _entryPassword,
}) => controller.saveEntry(
  title: title,
  username: 'pessoa@example.com',
  password: password,
  url: 'https://example.com',
  notes: 'anotação protegida',
);
