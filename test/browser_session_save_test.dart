import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/session/browser_session_service.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';

const _master = 'frase-mestra-de-teste';
const _origin = 'https://suap.ifsp.edu.br';

void main() {
  late Directory directory;
  late VaultController vault;
  late BrowserSessionService session;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_save_');
    vault = VaultController(
      VaultRepository(
        crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
        directoryProvider: () async => directory,
      ),
    );
    await vault.initialize();
    session = BrowserSessionService(vault);
    expect(await vault.createVault(_master), isTrue);
  });

  tearDown(() async {
    session.dispose();
    vault.dispose();
    await directory.delete(recursive: true);
  });

  BrowserSaveOutcome request({
    String origin = _origin,
    String username = 'kirlian',
    String password = 'senha-nova',
  }) => session.requestSave(
    origin: origin,
    username: username,
    password: password,
  );

  test('pedido fica pendente e não grava nada sozinho', () async {
    expect(request(), BrowserSaveOutcome.pending);
    expect(session.pendingSave?.origin, _origin);
    expect(session.pendingSave?.isUpdate, isFalse);
    expect(vault.entries, isEmpty, reason: 'gravar exige confirmação');
  });

  test('confirmar grava a credencial com o host como título', () async {
    expect(request(), BrowserSaveOutcome.pending);
    expect(await session.confirmSave(), isTrue);

    final entry = vault.entries.single;
    expect(entry.username, 'kirlian');
    expect(entry.password, 'senha-nova');
    expect(entry.url, _origin);
    expect(entry.title, 'suap.ifsp.edu.br');
    expect(session.pendingSave, isNull);
  });

  test('descartar não grava', () async {
    expect(request(), BrowserSaveOutcome.pending);
    session.discardSave();
    expect(session.pendingSave, isNull);
    expect(vault.entries, isEmpty);
  });

  test('credencial idêntica não vira pendência', () async {
    expect(request(), BrowserSaveOutcome.pending);
    expect(await session.confirmSave(), isTrue);
    expect(request(), BrowserSaveOutcome.unchanged);
    expect(session.pendingSave, isNull);
  });

  test('senha diferente para a mesma conta é atualização', () async {
    expect(request(), BrowserSaveOutcome.pending);
    expect(await session.confirmSave(), isTrue);

    expect(request(password: 'senha-trocada'), BrowserSaveOutcome.pending);
    expect(session.pendingSave?.isUpdate, isTrue);
    expect(session.pendingSave?.existing?.password, 'senha-nova');

    expect(await session.confirmSave(), isTrue);
    expect(vault.entries, hasLength(1), reason: 'atualiza, não duplica');
    expect(vault.entries.single.password, 'senha-trocada');
  });

  test('outra conta no mesmo site cria uma segunda credencial', () async {
    expect(request(username: 'aluno1'), BrowserSaveOutcome.pending);
    expect(await session.confirmSave(), isTrue);
    expect(request(username: 'aluno2'), BrowserSaveOutcome.pending);
    expect(session.pendingSave?.isUpdate, isFalse);
    expect(await session.confirmSave(), isTrue);

    expect(vault.entries.map((e) => e.username), ['aluno1', 'aluno2']);
  });

  test('cofre trancado recusa e confirmar não grava', () async {
    vault.lock();
    expect(request(), BrowserSaveOutcome.rejected);
    expect(session.pendingSave, isNull);
    expect(await session.confirmSave(), isFalse);
  });

  test('trancar descarta o que estava pendente', () async {
    expect(request(), BrowserSaveOutcome.pending);
    vault.lock();
    expect(session.pendingSave, isNull);
    expect(await session.confirmSave(), isFalse);
  });

  test('um pedido por vez', () async {
    expect(request(), BrowserSaveOutcome.pending);
    expect(request(username: 'outro'), BrowserSaveOutcome.rejected);
    expect(session.pendingSave?.username, 'kirlian');
  });

  test('origem inválida e senha vazia são recusadas', () async {
    for (final bad in const [
      'http://suap.ifsp.edu.br',
      'https://suap.ifsp.edu.br/login',
      '',
    ]) {
      expect(request(origin: bad), BrowserSaveOutcome.rejected);
    }
    expect(request(password: ''), BrowserSaveOutcome.rejected);
    expect(session.pendingSave, isNull);
  });
}
