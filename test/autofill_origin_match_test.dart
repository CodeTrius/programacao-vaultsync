import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/autofill/autofill_bridge.dart';
import 'package:vaultsync/src/autofill/autofill_flow.dart';
import 'package:vaultsync/src/autofill/origin_match.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/model/vault_entry.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';

const _origin = 'https://suap.ifsp.edu.br';

const _request = AutofillRequest(
  token: 'synthetic-token',
  packageName: 'vaultsync-browser@local',
  appLabel: 'Firefox',
  browserOrigin: _origin,
  username: true,
  password: true,
  remaining: Duration(minutes: 2),
);

VaultEntry _entry(String id, String url, {String username = 'aluno'}) {
  return VaultEntry(
    id: id,
    title: 'Conta $id',
    username: username,
    password: 'secret-test-only',
    url: url,
    notes: '',
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
}

class _Vault extends VaultController {
  _Vault(this._entries) : super(VaultRepository());

  final List<VaultEntry> _entries;

  @override
  Future<void> initialize() async {
    status = VaultStatus.locked;
    notifyListeners();
  }

  @override
  Future<bool> unlock(String password) async {
    status = VaultStatus.unlocked;
    notifyListeners();
    return true;
  }

  @override
  List<VaultEntry> get entries => isUnlocked ? _entries : const [];
}

class _Bridge extends AutofillBridge {
  _Bridge();

  final List<String?> sent = [];

  @override
  Future<AutofillRequest> request() async => _request;

  @override
  Future<void> complete(
    AutofillRequest request, {
    String? username,
    String? password,
  }) async {
    sent.add(username);
  }

  @override
  Future<void> cancel() async {}
}

Future<(AutofillFlow, _Bridge)> _flowWith(List<VaultEntry> entries) async {
  final bridge = _Bridge();
  final flow = AutofillFlow(_Vault(entries), bridge: bridge);
  await flow.initialize();
  return (flow, bridge);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('hostOf', () {
    test('aceita url sem esquema, com caminho, maiúsculas e ponto final', () {
      expect(hostOf('suap.ifsp.edu.br'), 'suap.ifsp.edu.br');
      expect(
        hostOf('https://suap.ifsp.edu.br/accounts/login/'),
        'suap.ifsp.edu.br',
      );
      expect(hostOf('HTTPS://SUAP.IFSP.EDU.BR'), 'suap.ifsp.edu.br');
      expect(hostOf('suap.ifsp.edu.br.'), 'suap.ifsp.edu.br');
    });

    test('devolve nulo quando não há host utilizável', () {
      expect(hostOf(''), isNull);
      expect(hostOf('   '), isNull);
    });
  });

  group('originMatches', () {
    test('origem nula nunca casa', () {
      expect(originMatches(null, 'https://suap.ifsp.edu.br'), isFalse);
    });

    test('url vazio ou sem host nunca casa', () {
      expect(originMatches(_origin, ''), isFalse);
      expect(originMatches(_origin, '   '), isFalse);
    });

    test('a regra da UI e a do serviço de sessão são a mesma função', () async {
      final (flow, _) = await _flowWith([_entry('suap', 'https://suap.ifsp.edu.br')]);
      addTearDown(flow.dispose);
      await flow.vault.unlock('qualquer');
      final entry = flow.vault.entries.single;
      expect(flow.matchesOrigin(entry), originMatches(_origin, entry.url));
    });
  });

  group('matchesOrigin', () {
    test('casa somente o host exato da origem', () async {
      final (flow, _) = await _flowWith([
        _entry('a', 'https://suap.ifsp.edu.br/accounts/login/'),
        _entry('b', 'suap.ifsp.edu.br'),
      ]);
      addTearDown(flow.dispose);
      expect(
        flow.vault.entries,
        isEmpty,
        reason: 'cofre bloqueado não lista credencial alguma',
      );
      await flow.vault.unlock('qualquer');
      expect(flow.vault.entries, hasLength(2));
      for (final entry in flow.vault.entries) {
        expect(flow.matchesOrigin(entry), isTrue);
      }
    });

    test('recusa host diferente, subdomínio e www', () async {
      final (flow, _) = await _flowWith([
        _entry('outro', 'https://ifsp.edu.br'),
        _entry('www', 'https://www.suap.ifsp.edu.br'),
        _entry('sosia', 'https://suap.ifsp.edu.br.exemplo.test'),
        _entry('vazio', ''),
      ]);
      addTearDown(flow.dispose);
      await flow.vault.unlock('qualquer');
      for (final entry in flow.vault.entries) {
        expect(
          flow.matchesOrigin(entry),
          isFalse,
          reason: 'url ${entry.url} não deveria casar com $_origin',
        );
      }
    });
  });

  group('pré-seleção', () {
    test('escolhe sozinha quando há exatamente uma do site', () async {
      final (flow, bridge) = await _flowWith([
        _entry('fora', 'https://github.com'),
        _entry('suap', 'https://suap.ifsp.edu.br'),
      ]);
      addTearDown(flow.dispose);
      expect(flow.selected, isNull);
      await flow.vault.unlock('qualquer');
      expect(flow.selected?.id, 'suap');
      // Pré-selecionar não envia: o disparo continua sendo do usuário.
      expect(bridge.sent, isEmpty);
    });

    test('não escolhe com duas contas no mesmo site', () async {
      final (flow, _) = await _flowWith([
        _entry('um', 'https://suap.ifsp.edu.br', username: 'aluno1'),
        _entry('dois', 'https://suap.ifsp.edu.br', username: 'aluno2'),
      ]);
      addTearDown(flow.dispose);
      await flow.vault.unlock('qualquer');
      expect(flow.selected, isNull);
    });

    test('não escolhe quando nenhuma credencial é do site', () async {
      final (flow, _) = await _flowWith([_entry('fora', 'https://github.com')]);
      addTearDown(flow.dispose);
      await flow.vault.unlock('qualquer');
      expect(flow.selected, isNull);
    });

    test('fill() envia num gesto só', () async {
      final (flow, bridge) = await _flowWith([
        _entry('suap', 'https://suap.ifsp.edu.br', username: 'kirlian'),
      ]);
      addTearDown(flow.dispose);
      await flow.vault.unlock('qualquer');
      expect(bridge.sent, isEmpty);

      expect(await flow.fill(flow.vault.entries.single), isTrue);
      expect(bridge.sent, ['kirlian']);
    });

    test('fill() recusa credencial que select() barraria', () async {
      final (flow, bridge) = await _flowWith([
        _entry('suap', 'https://suap.ifsp.edu.br'),
      ]);
      addTearDown(flow.dispose);
      // Cofre trancado: select() não aceita, e fill() não pode enviar assim.
      final entry = _entry('fantasma', 'https://suap.ifsp.edu.br');
      expect(await flow.fill(entry), isFalse);
      expect(bridge.sent, isEmpty);
    });

    test('bloquear o cofre descarta a pré-seleção', () async {
      final (flow, _) = await _flowWith([_entry('suap', 'https://suap.ifsp.edu.br')]);
      addTearDown(flow.dispose);
      await flow.vault.unlock('qualquer');
      expect(flow.selected?.id, 'suap');
      flow.vault.lock(clearClipboard: false);
      expect(flow.selected, isNull);
    });
  });
}
