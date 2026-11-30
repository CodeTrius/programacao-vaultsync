import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'vault_backup.dart';

class SelectedBackup {
  const SelectedBackup({required this.name, required this.bytes});
  final String name;
  final Uint8List bytes;
}

abstract interface class BackupFileAccess {
  Future<SelectedBackup?> pick();
  Future<bool> save(Uint8List bytes);
}

class NativeBackupFileAccess implements BackupFileAccess {
  @override
  Future<SelectedBackup?> pick() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Abrir backup VaultSync',
    );
    if (file == null) return null;
    if (await file.length() > VaultBackupService.maxFileBytes) {
      throw const VaultBackupException('Escolha um backup de até 16 MB.');
    }
    final builder = BytesBuilder(copy: false);
    // O limite também é verificado durante a leitura, sem confiar no tamanho declarado.
    await for (final chunk in file.readAsByteStream()) {
      if (builder.length + chunk.length > VaultBackupService.maxFileBytes) {
        throw const VaultBackupException('Escolha um backup de até 16 MB.');
      }
      builder.add(chunk);
    }
    return SelectedBackup(name: file.name, bytes: builder.takeBytes());
  }

  @override
  Future<bool> save(Uint8List bytes) async {
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    final location = await FilePicker.saveFile(
      fileName: 'VaultSync-backup-$stamp.vaultsync',
      bytes: bytes,
      dialogTitle: 'Salvar backup criptografado',
    );
    return location != null;
  }
}
