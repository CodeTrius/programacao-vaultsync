import 'dart:convert';
import 'dart:typed_data';

import '../model/vault_entry.dart';
import '../security/vault_crypto.dart';

class VaultBackupException implements Exception {
  const VaultBackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

class BackupEntrySummary {
  const BackupEntrySummary(this.title, this.username);
  final String title;
  final String username;
}

class BackupPreview {
  BackupPreview({
    required this.totalCount,
    required this.skippedCount,
    required this.snapshotAt,
    required this.createsVault,
    required List<VaultEntry> additions,
  }) : entries = List.unmodifiable(
         additions.map(
           (entry) => BackupEntrySummary(entry.title, entry.username),
         ),
       );

  final int totalCount;
  final int skippedCount;
  final DateTime snapshotAt;
  final bool createsVault;
  final List<BackupEntrySummary> entries;
  int get addedCount => entries.length;
}

class VaultBackupService {
  VaultBackupService({VaultCrypto? crypto}) : _crypto = crypto ?? VaultCrypto();

  static const maxFileBytes = 16 * 1024 * 1024;
  static const maxEntries = 10000;
  final VaultCrypto _crypto;

  Uint8List encode(Map<String, Object?> envelope) {
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'backupFormat': 'vaultsync',
          'backupVersion': 1,
          // Somente campos criptográficos conhecidos; nunca sessão, chave ou senha.
          'envelope': _validateEnvelope(envelope),
        }),
      ),
    );
    _checkSize(bytes.length);
    return bytes;
  }

  Future<UnlockedVault> open(Uint8List bytes, String password) async {
    _checkSize(bytes.length);
    if (password.isEmpty) {
      throw const VaultBackupException(
        'Informe a senha-mestra usada no backup.',
      );
    }
    UnlockedVault? unlocked;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, Object?> ||
          decoded['backupFormat'] != 'vaultsync' ||
          decoded['backupVersion'] != 1) {
        throw const VaultBackupException(
          'Este arquivo não é um backup VaultSync compatível.',
        );
      }
      final rawEnvelope = decoded['envelope'];
      if (rawEnvelope is! Map<String, Object?>) {
        throw const VaultBackupException('O backup está incompleto.');
      }
      unlocked = await _crypto.unlock(password, _validateEnvelope(rawEnvelope));
      _validateDocument(unlocked.document);
      return unlocked;
    } on VaultBackupException {
      unlocked?.secretKey.destroy();
      rethrow;
    } on VaultCryptoException {
      unlocked?.secretKey.destroy();
      throw const VaultBackupException(
        'Senha do backup incorreta ou arquivo danificado.',
      );
    } on FormatException {
      unlocked?.secretKey.destroy();
      throw const VaultBackupException('O formato do backup é inválido.');
    } on TypeError {
      unlocked?.secretKey.destroy();
      throw const VaultBackupException('O formato do backup é inválido.');
    }
  }

  static List<VaultEntry> additions(
    VaultDocument source,
    VaultDocument? current,
  ) {
    final seen = {
      for (final entry in current?.entries ?? <VaultEntry>[]) _content(entry),
    };
    return List.unmodifiable(
      source.entries.where((entry) => seen.add(_content(entry))),
    );
  }

  static String _content(VaultEntry entry) => jsonEncode([
    entry.title,
    entry.username,
    entry.password,
    entry.url,
    entry.notes,
    entry.isFavorite,
  ]);

  static void _checkSize(int length) {
    if (length == 0 || length > maxFileBytes) {
      throw const VaultBackupException(
        'O arquivo deve ter entre 1 byte e 16 MB.',
      );
    }
  }

  static Map<String, Object?> _validateEnvelope(Map<String, Object?> envelope) {
    try {
      if (envelope['formatVersion'] != 1) throw const FormatException();
      final kdf = KdfParameters.fromJson(
        envelope['kdf']! as Map<String, Object?>,
      );
      final cipher = envelope['cipher']! as Map<String, Object?>;
      if (kdf.salt.length > 64 ||
          cipher['algorithm'] != 'aes-256-gcm' ||
          base64Decode(cipher['nonce']! as String).length != 12 ||
          base64Decode(cipher['mac']! as String).length != 16 ||
          base64Decode(cipher['cipherText']! as String).isEmpty) {
        throw const FormatException();
      }
      return {
        'formatVersion': 1,
        'kdf': kdf.toJson(),
        'cipher': {
          'algorithm': 'aes-256-gcm',
          'nonce': cipher['nonce'],
          'mac': cipher['mac'],
          'cipherText': cipher['cipherText'],
        },
      };
    } on Object {
      throw const VaultBackupException(
        'Os dados criptográficos do backup são inválidos.',
      );
    }
  }

  static void _validateDocument(VaultDocument document) {
    if (document.entries.length > maxEntries ||
        document.tombstones.length > 50000 ||
        document.revision < 0) {
      throw const VaultBackupException(
        'O backup excede os limites desta versão.',
      );
    }
    final ids = <String>{};
    for (final entry in document.entries) {
      if (entry.id.isEmpty ||
          entry.id.length > 512 ||
          !ids.add(entry.id) ||
          [
            entry.title,
            entry.username,
            entry.password,
            entry.url,
            entry.notes,
          ].any((value) => value.length > 256 * 1024)) {
        throw const VaultBackupException(
          'O backup contém uma credencial inválida.',
        );
      }
    }
  }
}
