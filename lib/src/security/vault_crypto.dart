import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../model/vault_entry.dart';

class VaultCryptoException implements Exception {
  const VaultCryptoException(this.message);

  final String message;

  @override
  String toString() => message;
}

class KdfParameters {
  const KdfParameters({
    required this.salt,
    this.memory = 64 * 1024,
    this.iterations = 3,
    this.parallelism = 1,
  });

  final List<int> salt;
  final int memory;
  final int iterations;
  final int parallelism;

  Map<String, Object?> toJson() => {
    'algorithm': 'argon2id',
    'salt': base64Encode(salt),
    'memoryKiB': memory,
    'iterations': iterations,
    'parallelism': parallelism,
    'hashLength': 32,
  };

  factory KdfParameters.fromJson(Map<String, Object?> json) {
    if (json['algorithm'] != 'argon2id' || json['hashLength'] != 32) {
      throw const FormatException('Parâmetros criptográficos não suportados.');
    }

    final salt = base64Decode(json['salt']! as String);
    final memory = json['memoryKiB']! as int;
    final iterations = json['iterations']! as int;
    final parallelism = json['parallelism']! as int;

    // Também impede um arquivo adulterado de consumir recursos sem limite.
    if (salt.length < 16 ||
        memory < 8 * 1024 ||
        memory > 256 * 1024 ||
        iterations < 1 ||
        iterations > 10 ||
        parallelism < 1 ||
        parallelism > 4) {
      throw const FormatException('Parâmetros criptográficos inválidos.');
    }

    return KdfParameters(
      salt: salt,
      memory: memory,
      iterations: iterations,
      parallelism: parallelism,
    );
  }
}

class UnlockedVault {
  const UnlockedVault({
    required this.document,
    required this.secretKey,
    required this.kdf,
  });

  final VaultDocument document;
  final SecretKey secretKey;
  final KdfParameters kdf;
}

class VaultCrypto {
  VaultCrypto({
    this.memory = 64 * 1024,
    this.iterations = 3,
    this.parallelism = 1,
  });

  final int memory;
  final int iterations;
  final int parallelism;
  final Cipher _cipher = AesGcm.with256bits();
  final Random _random = Random.secure();

  Future<Map<String, Object?>> createEnvelope(
    String masterPassword,
    VaultDocument document,
  ) async {
    final kdf = KdfParameters(
      salt: List<int>.generate(16, (_) => _random.nextInt(256)),
      memory: memory,
      iterations: iterations,
      parallelism: parallelism,
    );
    final key = await _deriveKey(masterPassword, kdf);
    return encryptWithKey(document, key, kdf);
  }

  Future<UnlockedVault> unlock(
    String masterPassword,
    Map<String, Object?> envelope,
  ) async {
    try {
      if (envelope['formatVersion'] != 1) {
        throw const FormatException('Versão de arquivo não suportada.');
      }

      final kdf = KdfParameters.fromJson(
        envelope['kdf']! as Map<String, Object?>,
      );
      final cipherJson = envelope['cipher']! as Map<String, Object?>;
      if (cipherJson['algorithm'] != 'aes-256-gcm') {
        throw const FormatException('Cifra não suportada.');
      }

      final key = await _deriveKey(masterPassword, kdf);
      final clearBytes = await _cipher.decrypt(
        SecretBox(
          base64Decode(cipherJson['cipherText']! as String),
          nonce: base64Decode(cipherJson['nonce']! as String),
          mac: Mac(base64Decode(cipherJson['mac']! as String)),
        ),
        secretKey: key,
      );
      final decoded = jsonDecode(utf8.decode(clearBytes));
      final document = VaultDocument.fromJson(decoded! as Map<String, Object?>);
      return UnlockedVault(document: document, secretKey: key, kdf: kdf);
    } on SecretBoxAuthenticationError {
      throw const VaultCryptoException(
        'Senha-mestra incorreta ou cofre danificado.',
      );
    } on FormatException catch (error) {
      throw VaultCryptoException(error.message);
    } on TypeError {
      throw const VaultCryptoException('O arquivo do cofre é inválido.');
    }
  }

  Future<UnlockedVault> unlockWithKey(
    SecretKey secretKey,
    KdfParameters expectedKdf,
    Map<String, Object?> envelope,
  ) async {
    try {
      if (envelope['formatVersion'] != 1) {
        throw const FormatException('Versão de arquivo não suportada.');
      }

      final kdf = KdfParameters.fromJson(
        envelope['kdf']! as Map<String, Object?>,
      );
      if (jsonEncode(kdf.toJson()) != jsonEncode(expectedKdf.toJson())) {
        throw const VaultCryptoException(
          'A chave rápida não pertence à versão atual deste cofre.',
        );
      }
      final cipherJson = envelope['cipher']! as Map<String, Object?>;
      if (cipherJson['algorithm'] != 'aes-256-gcm') {
        throw const FormatException('Cifra não suportada.');
      }

      final clearBytes = await _cipher.decrypt(
        SecretBox(
          base64Decode(cipherJson['cipherText']! as String),
          nonce: base64Decode(cipherJson['nonce']! as String),
          mac: Mac(base64Decode(cipherJson['mac']! as String)),
        ),
        secretKey: secretKey,
      );
      final decoded = jsonDecode(utf8.decode(clearBytes));
      final document = VaultDocument.fromJson(decoded! as Map<String, Object?>);
      return UnlockedVault(document: document, secretKey: secretKey, kdf: kdf);
    } on SecretBoxAuthenticationError {
      throw const VaultCryptoException(
        'A chave de desbloqueio rápido não abre este cofre.',
      );
    } on FormatException catch (error) {
      throw VaultCryptoException(error.message);
    } on TypeError {
      throw const VaultCryptoException('O arquivo do cofre é inválido.');
    }
  }

  Future<Map<String, Object?>> encryptWithKey(
    VaultDocument document,
    SecretKey secretKey,
    KdfParameters kdf,
  ) async {
    final clearBytes = utf8.encode(jsonEncode(document.toJson()));
    final box = await _cipher.encrypt(clearBytes, secretKey: secretKey);

    return {
      'formatVersion': 1,
      'kdf': kdf.toJson(),
      'cipher': {
        'algorithm': 'aes-256-gcm',
        'nonce': base64Encode(box.nonce),
        'cipherText': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      },
    };
  }

  Future<SecretKey> _deriveKey(
    String masterPassword,
    KdfParameters parameters,
  ) {
    final algorithm = Argon2id(
      memory: parameters.memory,
      iterations: parameters.iterations,
      parallelism: parameters.parallelism,
      hashLength: 32,
    );
    return algorithm.deriveKeyFromPassword(
      password: masterPassword,
      nonce: parameters.salt,
    );
  }
}
