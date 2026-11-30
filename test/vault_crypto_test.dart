import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/model/vault_entry.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';

void main() {
  group('VaultCrypto', () {
    final crypto = VaultCrypto(memory: 8 * 1024, iterations: 1);
    final now = DateTime.utc(2026, 8, 28, 12);
    final entry = VaultEntry(
      id: 'entry-1',
      title: 'Banco Exemplo',
      username: 'usuario@example.com',
      password: 'segredo-que-nao-pode-vazar',
      url: 'https://example.com',
      notes: 'Conta principal',
      createdAt: now,
      updatedAt: now,
    );
    final document = VaultDocument(
      entries: [entry],
      revision: 1,
      updatedAt: now,
    );

    test(
      'cifra e decifra o documento sem texto sensível no envelope',
      () async {
        final envelope = await crypto.createEnvelope(
          'frase-mestra-segura',
          document,
        );
        final serialized = jsonEncode(envelope);

        expect(serialized, isNot(contains(entry.password)));
        expect(serialized, isNot(contains(entry.title)));

        final unlocked = await crypto.unlock('frase-mestra-segura', envelope);
        expect(unlocked.document.entries.single.password, entry.password);
        expect(unlocked.document.entries.single.title, entry.title);
      },
    );

    test('rejeita senha-mestra incorreta', () async {
      final envelope = await crypto.createEnvelope(
        'frase-mestra-segura',
        document,
      );

      expect(
        () => crypto.unlock('senha-incorreta', envelope),
        throwsA(isA<VaultCryptoException>()),
      );
    });

    test('migra documento do schema 1 sem perder credenciais', () {
      final legacy = VaultDocument.fromJson({
        'schemaVersion': 1,
        'revision': 1,
        'updatedAt': now.toIso8601String(),
        'entries': [entry.toJson()],
      });

      expect(legacy.entries.single.title, entry.title);
      expect(legacy.tombstones, isEmpty);
      expect(legacy.toJson()['schemaVersion'], 2);
    });
  });
}
