import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import 'secure_auth_storage.dart';
import 'vault_crypto.dart';

abstract interface class DeviceAuthenticator {
  Future<bool> isSupported();

  Future<bool> authenticate(String reason);
}

class PlatformDeviceAuthenticator implements DeviceAuthenticator {
  PlatformDeviceAuthenticator([LocalAuthentication? authentication])
    : _authentication = authentication ?? LocalAuthentication();

  final LocalAuthentication _authentication;

  @override
  Future<bool> isSupported() => _authentication.isDeviceSupported();

  @override
  Future<bool> authenticate(String reason) {
    return _authentication.authenticate(
      localizedReason: reason,
      sensitiveTransaction: true,
      persistAcrossBackgrounding: false,
    );
  }
}

class PlatformQuickUnlockStore implements SecureValueStore {
  PlatformQuickUnlockStore([
    this._storage = const FlutterSecureStorage(
      // O plugin Android compartilha o cipher entre instâncias. Use o mesmo
      // algoritmo da sessão Supabase e um prefixo próprio, sem depender do
      // cache de autenticação do armazenamento para autorizar a abertura.
      aOptions: AndroidOptions(
        resetOnError: false,
        preferencesKeyPrefix: 'vaultsync_quick',
      ),
    ),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<bool> containsKey(String key) => _storage.containsKey(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class QuickUnlockCredential {
  const QuickUnlockCredential({required this.secretKey, required this.kdf});

  final SecretKey secretKey;
  final KdfParameters kdf;
}

class QuickUnlockService {
  QuickUnlockService({
    SecureValueStore? store,
    DeviceAuthenticator? authenticator,
    bool? platformSupported,
  }) : _store = store ?? PlatformQuickUnlockStore(),
       _authenticator = authenticator ?? PlatformDeviceAuthenticator(),
       _platformSupported =
           platformSupported ??
           (defaultTargetPlatform == TargetPlatform.android ||
               defaultTargetPlatform == TargetPlatform.windows);

  static const storageKey = 'vaultsync.quick_unlock.credential.v1';

  final SecureValueStore _store;
  final DeviceAuthenticator _authenticator;
  final bool _platformSupported;

  bool supported = false;
  bool enabled = false;

  Future<void> initialize() async {
    if (!_platformSupported) {
      supported = false;
      enabled = false;
      return;
    }
    supported = await _authenticator.isSupported();
    enabled = supported && await _store.containsKey(storageKey);
  }

  Future<bool> authorize(String reason) async {
    if (!supported) return false;
    return _authenticator.authenticate(reason);
  }

  Future<void> save(SecretKey secretKey, KdfParameters kdf) async {
    final extracted = await secretKey.extractBytes();
    final keyBytes = Uint8List.fromList(extracted);
    try {
      await _store.write(
        storageKey,
        jsonEncode({
          'version': 1,
          'key': base64Encode(keyBytes),
          'kdf': kdf.toJson(),
        }),
      );
      enabled = true;
    } finally {
      keyBytes.fillRange(0, keyBytes.length, 0);
    }
  }

  Future<QuickUnlockCredential?> load() async {
    final raw = await _store.read(storageKey);
    if (raw == null) {
      enabled = false;
      return null;
    }

    Uint8List? keyBytes;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?> || decoded['version'] != 1) {
        throw const FormatException('Credencial de desbloqueio inválida.');
      }
      keyBytes = base64Decode(decoded['key']! as String);
      if (keyBytes.length != 32) {
        throw const FormatException('Chave de desbloqueio inválida.');
      }
      final rawKdf = decoded['kdf'];
      if (rawKdf is! Map<String, Object?>) {
        throw const FormatException('Parâmetros de desbloqueio inválidos.');
      }
      return QuickUnlockCredential(
        secretKey: SecretKeyData(
          Uint8List.fromList(keyBytes),
          overwriteWhenDestroyed: true,
        ),
        kdf: KdfParameters.fromJson(rawKdf),
      );
    } finally {
      keyBytes?.fillRange(0, keyBytes.length, 0);
    }
  }

  Future<void> disable() async {
    await _store.delete(storageKey);
    enabled = false;
  }
}
