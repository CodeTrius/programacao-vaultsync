import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/storage/session_settings_store.dart';

void main() {
  late Directory directory;
  late SessionSettingsStore store;

  File file() => File(
    '${directory.path}${Platform.pathSeparator}${SessionSettingsStore.fileName}',
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_settings_');
    store = SessionSettingsStore(directoryProvider: () async => directory);
  });

  tearDown(() async => directory.delete(recursive: true));

  test('sem arquivo devolve nulo para quem decide o padrão', () async {
    expect(await store.load(), isNull);
  });

  test('grava e relê cada valor permitido', () async {
    for (final minutes in SessionSettingsStore.allowedMinutes) {
      await store.save(Duration(minutes: minutes));
      expect(await store.load(), Duration(minutes: minutes));
    }
  });

  test('valor fora da lista não é gravado', () async {
    await store.save(const Duration(minutes: 15));
    await store.save(const Duration(minutes: 7));
    expect(
      await store.load(),
      const Duration(minutes: 15),
      reason: 'a preferência anterior não deveria ser sobrescrita',
    );
  });

  test('conteúdo ilegível não impede o cofre de abrir', () async {
    for (final junk in const ['', '   ', 'quinze', '99', '-5', '1.5']) {
      await file().writeAsString(junk);
      expect(await store.load(), isNull, reason: 'conteúdo "$junk"');
    }
  });

  test('diretório inexistente é criado ao gravar', () async {
    final nested = Directory('${directory.path}${Platform.pathSeparator}novo');
    final other = SessionSettingsStore(directoryProvider: () async => nested);
    await other.save(const Duration(minutes: 30));
    expect(await other.load(), const Duration(minutes: 30));
  });
}
