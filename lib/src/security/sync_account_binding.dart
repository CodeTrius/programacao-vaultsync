import 'dart:convert';

import 'secure_auth_storage.dart';

class SyncAccountBinding {
  SyncAccountBinding({SecureValueStore? store})
    : _store = store ?? PlatformSecureValueStore();

  static const storageKey = 'vaultsync.sync.owner.v1';
  final SecureValueStore _store;

  static String identity(String project, String userId) =>
      jsonEncode({'project': project, 'userId': userId});

  Future<String?> readOwner() async {
    final raw = await _store.read(storageKey);
    if (raw == null) return null;
    final data = jsonDecode(raw);
    if (data is! Map ||
        data['project'] is! String ||
        data['userId'] is! String ||
        (data['userId'] as String).isEmpty) {
      throw const FormatException('Vínculo de conta inválido.');
    }
    return identity(data['project'] as String, data['userId'] as String);
  }

  Future<void> bindIfUnbound(String owner) async {
    final existing = await readOwner();
    if (existing != null && existing != owner) {
      throw StateError('Este cofre já pertence a outra conta.');
    }
    if (existing == null) await _store.write(storageKey, owner);
  }
}
