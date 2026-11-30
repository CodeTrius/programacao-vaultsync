import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';

import '../model/vault_entry.dart';
import '../security/vault_crypto.dart';

typedef DirectoryProvider = Future<Directory> Function();

class VaultRepository {
  VaultRepository({
    VaultCrypto? crypto,
    DirectoryProvider? directoryProvider,
    this.readOnly = false,
  }) : _crypto = crypto ?? VaultCrypto(),
       _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final VaultCrypto _crypto;
  final DirectoryProvider _directoryProvider;
  final bool readOnly;

  Future<File> get _vaultFile async {
    final directory = await _directoryProvider();
    if (readOnly) {
      // The autofill engine must not recover/rename files during a main-engine save.
      return File('${directory.path}${Platform.pathSeparator}vault.vlt');
    }
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    final file = File('${directory.path}${Platform.pathSeparator}vault.vlt');
    if (!await file.exists()) {
      final backup = File('${file.path}.bak');
      final temporary = File('${file.path}.tmp');
      if (await backup.exists()) {
        await backup.rename(file.path);
      } else if (await temporary.exists()) {
        await temporary.rename(file.path);
      }
    }
    return file;
  }

  Future<bool> exists() async => (await _vaultFile).exists();

  Future<UnlockedVault> create(String masterPassword) async {
    final document = VaultDocument.empty();
    final envelope = await _crypto.createEnvelope(masterPassword, document);
    await _writeEnvelope(envelope);
    return _crypto.unlock(masterPassword, envelope);
  }

  Future<UnlockedVault> unlock(String masterPassword) async {
    return unlockEnvelope(masterPassword, await readEnvelope());
  }

  Future<Map<String, Object?>> readEnvelope() async {
    final file = await _vaultFile;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, Object?>) {
      throw const VaultCryptoException('O arquivo do cofre é inválido.');
    }
    return decoded;
  }

  Future<UnlockedVault> unlockEnvelope(
    String masterPassword,
    Map<String, Object?> envelope,
  ) {
    return _crypto.unlock(masterPassword, envelope);
  }

  Future<UnlockedVault> unlockEnvelopeWithKey(
    SecretKey secretKey,
    KdfParameters expectedKdf,
    Map<String, Object?> envelope,
  ) {
    return _crypto.unlockWithKey(secretKey, expectedKdf, envelope);
  }

  Future<UnlockedVault> unlockWithKey(
    SecretKey secretKey,
    KdfParameters expectedKdf,
  ) async {
    return unlockEnvelopeWithKey(secretKey, expectedKdf, await readEnvelope());
  }

  Future<void> replaceEnvelope(Map<String, Object?> envelope) {
    return _writeEnvelope(envelope);
  }

  Future<void> save(
    VaultDocument document,
    SecretKey secretKey,
    KdfParameters kdf,
  ) async {
    await saveAndReturnEnvelope(document, secretKey, kdf);
  }

  Future<Map<String, Object?>> saveAndReturnEnvelope(
    VaultDocument document,
    SecretKey secretKey,
    KdfParameters kdf,
  ) async {
    final envelope = await _crypto.encryptWithKey(document, secretKey, kdf);
    await _writeEnvelope(envelope);
    return envelope;
  }

  Future<void> _writeEnvelope(Map<String, Object?> envelope) async {
    if (readOnly) throw StateError('Este acesso ao cofre é somente leitura.');
    final file = await _vaultFile;
    final temporary = File('${file.path}.tmp');
    final backup = File('${file.path}.bak');
    await temporary.writeAsString(jsonEncode(envelope), flush: true);

    if (!await file.exists()) {
      await temporary.rename(file.path);
      return;
    }

    if (await backup.exists()) {
      await backup.delete();
    }
    await file.rename(backup.path);
    try {
      await temporary.rename(file.path);
      await backup.delete();
    } catch (_) {
      if (!await file.exists() && await backup.exists()) {
        await backup.rename(file.path);
      }
      rethrow;
    }
  }
}
