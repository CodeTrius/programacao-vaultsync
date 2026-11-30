import 'package:supabase_flutter/supabase_flutter.dart';

class RemoteVaultRecord {
  const RemoteVaultRecord({
    required this.serverRevision,
    required this.clientRevision,
    required this.encryptedEnvelope,
    required this.updatedAt,
    required this.lastDeviceId,
  });

  final int serverRevision;
  final int clientRevision;
  final Map<String, Object?> encryptedEnvelope;
  final DateTime updatedAt;
  final String lastDeviceId;
}

class RemoteSyncConflictException implements Exception {
  const RemoteSyncConflictException();
}

abstract interface class VaultRemote {
  Future<RemoteVaultRecord?> fetch();

  Future<int?> fetchServerRevision();

  Future<RemoteVaultRecord> push({
    required int expectedServerRevision,
    required int clientRevision,
    required Map<String, Object?> encryptedEnvelope,
    required String deviceId,
  });
}

class SupabaseVaultRemote implements VaultRemote {
  SupabaseVaultRemote(this._client)
    : _userId = _client.auth.currentSession?.user.id,
      _accessToken = _client.auth.currentSession?.accessToken;

  final SupabaseClient _client;
  final String? _userId;
  final String? _accessToken;

  void _checkSession() {
    if (_userId == null ||
        _accessToken == null ||
        _client.auth.currentUser?.id != _userId) {
      throw const AuthException('A conta mudou. Sincronização interrompida.');
    }
  }

  @override
  Future<RemoteVaultRecord?> fetch() async {
    _checkSession();
    final data = await _client
        .from('vault_blobs')
        .select(
          'server_revision, client_revision, encrypted_payload, updated_at, last_device_id',
        )
        .eq('user_id', _userId!)
        .setHeader('Authorization', 'Bearer $_accessToken')
        .maybeSingle();
    _checkSession();
    if (data == null) return null;
    return _fromJson(data);
  }

  @override
  Future<int?> fetchServerRevision() async {
    _checkSession();
    final data = await _client
        .from('vault_blobs')
        .select('server_revision')
        .eq('user_id', _userId!)
        .setHeader('Authorization', 'Bearer $_accessToken')
        .maybeSingle();
    _checkSession();
    return data?['server_revision'] as int?;
  }

  @override
  Future<RemoteVaultRecord> push({
    required int expectedServerRevision,
    required int clientRevision,
    required Map<String, Object?> encryptedEnvelope,
    required String deviceId,
  }) async {
    _checkSession();
    try {
      final data = await _client
          .rpc(
            'push_vault',
            params: {
              'p_expected_server_revision': expectedServerRevision,
              'p_client_revision': clientRevision,
              'p_encrypted_payload': encryptedEnvelope,
              'p_last_device_id': deviceId,
            },
          )
          .setHeader('Authorization', 'Bearer $_accessToken')
          .single();
      _checkSession();
      return _fromJson(data);
    } on PostgrestException catch (error) {
      if (error.code == '40001' || error.message == 'vault_sync_conflict') {
        throw const RemoteSyncConflictException();
      }
      rethrow;
    }
  }

  RemoteVaultRecord _fromJson(Map<String, dynamic> json) {
    final rawEnvelope = json['encrypted_payload'];
    if (rawEnvelope is! Map) {
      throw const FormatException('Envelope remoto inválido.');
    }
    return RemoteVaultRecord(
      serverRevision: json['server_revision']! as int,
      clientRevision: json['client_revision']! as int,
      encryptedEnvelope: Map<String, Object?>.from(rawEnvelope),
      updatedAt: DateTime.parse(json['updated_at']! as String),
      lastDeviceId: json['last_device_id']! as String,
    );
  }
}
