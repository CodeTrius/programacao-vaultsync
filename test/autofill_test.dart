import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/autofill/autofill_app.dart';
import 'package:vaultsync/src/autofill/autofill_bridge.dart';
import 'package:vaultsync/src/autofill/autofill_flow.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/model/vault_entry.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';

const _request = AutofillRequest(
  token: 'synthetic-token',
  packageName: 'app.test.login',
  appLabel: 'App de teste',
  domain: 'example.com',
  username: true,
  password: true,
  remaining: Duration(minutes: 2),
);

class _Vault extends VaultController {
  _Vault() : super(VaultRepository());
  @override
  Future<void> initialize() async {
    status = VaultStatus.locked;
    notifyListeners();
  }

  @override
  Future<bool> unlock(String password) async {
    status = password == 'master-test'
        ? VaultStatus.unlocked
        : VaultStatus.locked;
    notifyListeners();
    return isUnlocked;
  }

  @override
  List<VaultEntry> get entries => isUnlocked
      ? [
          VaultEntry(
            id: 'one',
            title: 'Conta fictícia',
            username: 'teste@example.com',
            password: 'secret-test-only',
            url: 'https://example.com',
            notes: '',
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
        ]
      : [];
}

class _Bridge extends AutofillBridge {
  AutofillRequest target = _request;
  final List<Map<String, String?>> sent = [];
  int cancellations = 0;
  bool fail = false;
  Completer<AutofillRequest>? delayed;
  @override
  Future<AutofillRequest> request() async =>
      delayed == null ? target : delayed!.future;
  @override
  Future<void> complete(
    AutofillRequest request, {
    String? username,
    String? password,
  }) async {
    if (fail) throw PlatformException(code: 'expired');
    sent.add({'username': username, 'password': password});
  }

  @override
  Future<void> cancel() async {
    cancellations++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Vault vault;
  late _Bridge bridge;
  late AutofillFlow flow;
  setUp(() {
    vault = _Vault();
    bridge = _Bridge();
    flow = AutofillFlow(vault, bridge: bridge);
  });
  tearDown(() {
    flow.dispose();
    vault.dispose();
  });

  test('não envia nada bloqueado nem com senha errada', () async {
    await flow.initialize();
    expect(await flow.complete(), isFalse);
    await vault.unlock('wrong');
    expect(await flow.complete(), isFalse);
    expect(bridge.sent, isEmpty);
  });

  test('envia só a escolhida e encerra o cofre; não repete o envio', () async {
    await flow.initialize();
    await vault.unlock('master-test');
    flow.select(vault.entries.single);
    expect(await flow.complete(), isTrue);
    expect(bridge.sent.single, {
      'username': 'teste@example.com',
      'password': 'secret-test-only',
    });
    expect(vault.isUnlocked, isFalse);
    expect(await flow.complete(), isFalse);
    expect(bridge.sent, hasLength(1));
  });

  test('login só com usuário nunca transmite a senha', () async {
    bridge.target = const AutofillRequest(
      token: 'token',
      packageName: 'app.test',
      appLabel: 'Teste',
      username: true,
      password: false,
      remaining: Duration(minutes: 1),
    );
    await flow.initialize();
    await vault.unlock('master-test');
    flow.select(vault.entries.single);
    await flow.complete();
    expect(bridge.sent.single['password'], isNull);
  });

  test('bloqueio invalida a seleção anterior', () async {
    await flow.initialize();
    await vault.unlock('master-test');
    flow.select(vault.entries.single);
    vault.lock(clearClipboard: false);
    await vault.unlock('master-test');
    expect(flow.selected, isNull);
    expect(await flow.complete(), isFalse);
    expect(bridge.sent, isEmpty);
  });

  test('não libera a credencial com a janela sem foco', () async {
    await flow.initialize();
    await vault.unlock('master-test');
    flow.select(vault.entries.single);
    flow.foreground = false;
    expect(await flow.complete(), isFalse);
    expect(bridge.sent, isEmpty);
  });

  test('falha no Android fecha o cofre sem repetir o envio', () async {
    await flow.initialize();
    await vault.unlock('master-test');
    flow.select(vault.entries.single);
    bridge.fail = true;
    expect(await flow.complete(), isFalse);
    expect(vault.isUnlocked, isFalse);
    expect(flow.active, isFalse);
    expect(bridge.cancellations, 1);
  });

  test('resposta tardia não reabre uma solicitação cancelada', () async {
    bridge.delayed = Completer<AutofillRequest>();
    final pending = flow.initialize();
    await flow.cancel();
    bridge.delayed!.complete(_request);
    await pending;
    expect(flow.active, isFalse);
    expect(bridge.sent, isEmpty);
  });

  test('valida solicitações inválidas ou expiradas do canal', () {
    final values = <Object?, Object?>{
      'token': 'token',
      'packageName': 'app.test',
      'appLabel': 'Teste',
      'username': true,
      'password': true,
      'remainingMs': 1000,
    };
    expect(AutofillRequest.fromMap(values).password, isTrue);
    for (final change in [
      {'remainingMs': 0},
      {'remainingMs': 120001},
      {'token': ''},
      {'username': false, 'password': false},
      {'domain': 123},
    ]) {
      expect(
        () => AutofillRequest.fromMap({...values, ...change}),
        throwsFormatException,
      );
    }
  });

  test('canal não inclui campos não solicitados', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AutofillBridge.channel, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AutofillBridge.channel, null),
    );
    const target = AutofillRequest(
      token: 'token',
      packageName: 'test',
      appLabel: 'Teste',
      username: true,
      password: false,
      remaining: Duration(seconds: 30),
    );
    await const AutofillBridge().complete(
      target,
      username: 'test',
      password: 'must-not-send',
    );
    expect(calls.single.arguments, {'token': 'token', 'username': 'test'});
  });

  testWidgets('expiração limpa a seleção sem enviar', (tester) async {
    bridge.target = const AutofillRequest(
      token: 'token',
      packageName: 'test',
      appLabel: 'Teste',
      username: true,
      password: true,
      remaining: Duration(seconds: 2),
    );
    await flow.initialize();
    await vault.unlock('master-test');
    flow.select(vault.entries.single);
    await tester.pump(const Duration(seconds: 3));
    expect(flow.active, isFalse);
    expect(vault.isUnlocked, isFalse);
    expect(bridge.sent, isEmpty);
    expect(bridge.cancellations, 1);
  });

  testWidgets('trancado, manda desbloquear no app e não pede senha', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await flow.initialize();
    await tester.pumpWidget(MaterialApp(home: AutofillPage(flow: flow)));

    // A senha-mestra pertence à janela principal: desbloquear aqui daria uma
    // sessão que morre com este processo, pedindo a senha de novo depois.
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Desbloquear'), findsNothing);
    expect(find.textContaining('senha-mestra'), findsOneWidget);
    expect(find.text('Abrir o VaultSync'), findsOneWidget);
    expect(find.text('Conta fictícia'), findsNothing);
    expect(bridge.sent, isEmpty);

    // Encerra a solicitação: sem isso o timer de expiração fica pendente.
    await flow.cancel();
    await tester.pumpAndSettle();
  });

  testWidgets('destravado, mostra o destino e tocar preenche', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await flow.initialize();
    await vault.unlock('master-test');
    await tester.pumpWidget(MaterialApp(home: AutofillPage(flow: flow)));
    expect(find.text('app.test.login'), findsOneWidget);
    expect(find.textContaining('Não verificado'), findsOneWidget);

    // Nada sai antes do toque, e a senha nunca aparece na tela.
    expect(find.text('secret-test-only'), findsNothing);
    expect(bridge.sent, isEmpty);
    await tester.tap(find.text('Conta fictícia'));
    await tester.pumpAndSettle();
    expect(find.text('secret-test-only'), findsNothing);
    expect(bridge.sent, hasLength(1));
    expect(vault.isUnlocked, isFalse);
  });

  testWidgets('sair da tela cancela sem expor credencial', (tester) async {
    await flow.initialize();
    await vault.unlock('master-test');
    await tester.pumpWidget(MaterialApp(home: AutofillPage(flow: flow)));
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.paused,
    );
    await tester.pumpAndSettle();
    expect(flow.active, isFalse);
    expect(vault.isUnlocked, isFalse);
    expect(bridge.sent, isEmpty);
    expect(find.text('Conta fictícia'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
  });

  test('repositório do autofill não grava nem renomeia backup', () async {
    final directory = await Directory.systemTemp.createTemp(
      'vaultsync_autofill_test_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final backup = File('${directory.path}/vault.vlt.bak');
    await backup.writeAsString('synthetic encrypted envelope');
    final repository = VaultRepository(
      readOnly: true,
      directoryProvider: () async => directory,
    );
    expect(await repository.exists(), isFalse);
    expect(await backup.exists(), isTrue);
    await expectLater(repository.replaceEnvelope({}), throwsStateError);
    expect(await File('${directory.path}/vault.vlt').exists(), isFalse);
  });
}
