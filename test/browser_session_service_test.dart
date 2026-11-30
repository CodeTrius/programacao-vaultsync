import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/session/browser_session_service.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';

const _password = 'frase-mestra-de-teste';
const _origin = 'https://suap.ifsp.edu.br';
const _other = 'https://github.com';

void main() {
  late Directory directory;
  late VaultController vault;
  late BrowserSessionService session;

  Future<void> addEntry({
    required String title,
    required String url,
    String username = 'aluno',
    String password = 'secret-test-only',
  }) async {
    expect(
      await vault.saveEntry(
        title: title,
        username: username,
        password: password,
        url: url,
        notes: '',
      ),
      isTrue,
    );
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_session_');
    vault = VaultController(
      VaultRepository(
        crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
        directoryProvider: () async => directory,
      ),
    );
    await vault.initialize();
    session = BrowserSessionService(vault);
    expect(await vault.createVault(_password), isTrue);
  });

  tearDown(() async {
    vault.dispose();
    await directory.delete(recursive: true);
  });

  BrowserSessionResult resolve({
    String origin = _origin,
    bool username = true,
    bool password = true,
  }) => session.resolve(origin: origin, username: username, password: password);

  group('o cadastro correto é o que habilita', () {
    test('entrega sem nenhuma confirmação prévia', () async {
      await addEntry(
        title: 'SUAP',
        url: _origin,
        username: 'kirlian',
        password: 'senha-do-suap',
      );

      final result = resolve();
      expect(result.granted, isTrue);
      expect(result.username, 'kirlian');
      expect(result.password, 'senha-do-suap');
    });

    test('pedido só de usuário nunca devolve a senha', () async {
      await addEntry(title: 'SUAP', url: _origin, username: 'kirlian');

      final result = resolve(password: false);
      expect(result.granted, isTrue);
      expect(result.username, 'kirlian');
      expect(result.password, isNull);
    });

    test('casa o host mesmo com caminho e maiúsculas no cadastro', () async {
      await addEntry(title: 'SUAP', url: 'HTTPS://SUAP.IFSP.EDU.BR/accounts/');
      expect(resolve().granted, isTrue);
    });

    test('credencial de outro site não vaza para esta origem', () async {
      await addEntry(title: 'GitHub', url: _other);
      expect(resolve().denial, BrowserSessionDenial.noMatch);
      expect(resolve(origin: _other).granted, isTrue);
    });

    test('preencher renova a contagem de ociosidade', () async {
      await addEntry(title: 'SUAP', url: _origin);
      vault.configureIdleTimeout(const Duration(milliseconds: 120));

      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(resolve().granted, isTrue);
      }
      expect(vault.isUnlocked, isTrue);
    });
  });

  group('o cofre trancado é o limite', () {
    test('trancado recusa', () async {
      await addEntry(title: 'SUAP', url: _origin);
      expect(resolve().granted, isTrue);

      vault.lock();
      expect(resolve().denial, BrowserSessionDenial.locked);
      expect(resolve().password, isNull);
    });

    test('bloqueio por inatividade recusa', () async {
      await addEntry(title: 'SUAP', url: _origin);
      vault.configureIdleTimeout(const Duration(milliseconds: 60));

      await Future<void>.delayed(const Duration(milliseconds: 220));

      expect(vault.isUnlocked, isFalse);
      expect(resolve().denial, BrowserSessionDenial.locked);
    });

    test('destravar de novo volta a entregar', () async {
      await addEntry(title: 'SUAP', url: _origin);
      vault.lock();
      expect(resolve().denial, BrowserSessionDenial.locked);

      expect(await vault.unlock(_password), isTrue);
      expect(resolve().granted, isTrue);
    });
  });

  group('ambiguidade e ausência nunca entregam', () {
    test('duas contas no mesmo site recusam', () async {
      await addEntry(title: 'SUAP 1', url: _origin, username: 'aluno1');
      await addEntry(title: 'SUAP 2', url: _origin, username: 'aluno2');

      final result = resolve();
      expect(result.granted, isFalse);
      expect(result.denial, BrowserSessionDenial.ambiguous);
      expect(result.password, isNull);
    });

    test('cofre vazio recusa', () async {
      expect(resolve().denial, BrowserSessionDenial.noMatch);
    });

    test('URL ausente no cadastro nunca casa', () async {
      await addEntry(title: 'Sem URL', url: '');
      expect(resolve().denial, BrowserSessionDenial.noMatch);
    });

    test('subdomínio, www e sósia não casam', () async {
      await addEntry(title: 'Pai', url: 'https://ifsp.edu.br');
      await addEntry(title: 'WWW', url: 'https://www.suap.ifsp.edu.br');
      await addEntry(title: 'Sósia', url: 'https://suap.ifsp.edu.br.mal.test');

      expect(resolve().denial, BrowserSessionDenial.noMatch);
    });
  });

  group('escolha entre contas do mesmo site', () {
    test('lista só as do site, sem expor senha no caminho', () async {
      await addEntry(title: 'SUAP 1', url: _origin, username: 'aluno1');
      await addEntry(title: 'SUAP 2', url: _origin, username: 'aluno2');
      await addEntry(title: 'GitHub', url: _other);

      final candidates = session.candidatesFor(
        origin: _origin,
        username: true,
        password: true,
      );
      expect(candidates.map((e) => e.username), ['aluno1', 'aluno2']);
    });

    test('cofre trancado não lista nada', () async {
      await addEntry(title: 'SUAP', url: _origin);
      vault.lock();
      expect(
        session.candidatesFor(origin: _origin, username: true, password: true),
        isEmpty,
      );
    });

    test('escolher entrega apenas a conta pedida', () async {
      await addEntry(
        title: 'SUAP 1',
        url: _origin,
        username: 'aluno1',
        password: 'senha1',
      );
      await addEntry(
        title: 'SUAP 2',
        url: _origin,
        username: 'aluno2',
        password: 'senha2',
      );
      final segunda = vault.entries.firstWhere((e) => e.username == 'aluno2');

      final result = session.pick(
        origin: _origin,
        username: true,
        password: true,
        entryId: segunda.id,
      );
      expect(result.granted, isTrue);
      expect(result.username, 'aluno2');
      expect(result.password, 'senha2');
    });

    test('id de credencial de outro site não entrega nada', () async {
      await addEntry(title: 'SUAP', url: _origin);
      await addEntry(title: 'GitHub', url: _other, password: 'senha-github');
      final github = vault.entries.firstWhere((e) => e.title == 'GitHub');

      // O identificador sozinho não pode bastar: sem casar a origem, isso
      // entregaria a senha do GitHub para o SUAP.
      final result = session.pick(
        origin: _origin,
        username: true,
        password: true,
        entryId: github.id,
      );
      expect(result.granted, isFalse);
      expect(result.denial, BrowserSessionDenial.noMatch);
      expect(result.password, isNull);
    });

    test('id inexistente e cofre trancado recusam', () async {
      await addEntry(title: 'SUAP', url: _origin);
      expect(
        session
            .pick(
              origin: _origin,
              username: true,
              password: true,
              entryId: 'nao-existe',
            )
            .denial,
        BrowserSessionDenial.noMatch,
      );

      final real = vault.entries.single.id;
      vault.lock();
      expect(
        session
            .pick(
              origin: _origin,
              username: true,
              password: true,
              entryId: real,
            )
            .denial,
        BrowserSessionDenial.locked,
      );
    });
  });

  group('origem inválida é recusada antes de tudo', () {
    test('http, caminho, credencial embutida, consulta e fragmento', () async {
      await addEntry(title: 'SUAP', url: _origin);
      for (final bad in const [
        'http://suap.ifsp.edu.br',
        'https://suap.ifsp.edu.br/accounts',
        'https://user:pass@suap.ifsp.edu.br',
        'https://suap.ifsp.edu.br?a=1',
        'https://suap.ifsp.edu.br#x',
        '',
      ]) {
        expect(
          resolve(origin: bad).denial,
          BrowserSessionDenial.invalidRequest,
          reason: 'origem $bad deveria ser recusada',
        );
      }
    });

    test('pedido sem nenhum campo é recusado', () async {
      await addEntry(title: 'SUAP', url: _origin);
      expect(
        resolve(username: false, password: false).denial,
        BrowserSessionDenial.invalidRequest,
      );
    });
  });
}
