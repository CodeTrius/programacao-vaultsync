import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/controller/vault_controller.dart';
import 'package:vaultsync/src/security/vault_crypto.dart';
import 'package:vaultsync/src/session/browser_session_host.dart';
import 'package:vaultsync/src/session/browser_session_service.dart';
import 'package:vaultsync/src/storage/vault_repository.dart';

const _master = 'frase-mestra-de-teste';
const _origin = 'https://suap.ifsp.edu.br';
const _requestId = '12345678-1234-4234-a234-123456789012';

String _payload({
  String origin = _origin,
  bool username = true,
  bool password = true,
  Object? version = 1,
  Object? type = 'fill',
  Object? requestId = _requestId,
}) => jsonEncode({
  'version': version,
  'type': type,
  'requestId': requestId,
  'origin': origin,
  'username': username,
  'password': password,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late VaultController vault;
  late BrowserSessionService service;
  late BrowserSessionHost host;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaultsync_host_');
    vault = VaultController(
      VaultRepository(
        crypto: VaultCrypto(memory: 8 * 1024, iterations: 1),
        directoryProvider: () async => directory,
      ),
    );
    await vault.initialize();
    service = BrowserSessionService(vault);
    host = BrowserSessionHost(service);
    expect(await vault.createVault(_master), isTrue);
    expect(
      await vault.saveEntry(
        title: 'SUAP',
        username: 'kirlian',
        password: 'senha-do-suap',
        url: _origin,
        notes: '',
      ),
      isTrue,
    );
  });

  tearDown(() async {
    vault.dispose();
    await directory.delete(recursive: true);
  });

  Future<Object?> resolve(String payload) =>
      host.handle(MethodCall('resolve', payload));

  test('devolve o frame que a extensão espera, sem confirmação prévia', () async {
    final response = await resolve(_payload());
    expect(response, isA<String>());
    final decoded = jsonDecode(response! as String) as Map<String, dynamic>;
    expect(decoded['version'], 1);
    expect(decoded['type'], 'fill_result');
    expect(decoded['requestId'], _requestId);
    expect(decoded['origin'], _origin);
    expect(decoded['username'], 'kirlian');
    expect(decoded['password'], 'senha-do-suap');
  });

  test('campo não pedido nunca aparece na resposta', () async {
    final onlyUser = jsonDecode(
      (await resolve(_payload(password: false)))! as String,
    );
    expect(onlyUser, isNot(contains('password')));
    expect(onlyUser['username'], 'kirlian');

    final onlyPassword = jsonDecode(
      (await resolve(_payload(username: false)))! as String,
    );
    expect(onlyPassword, isNot(contains('username')));
    expect(onlyPassword['password'], 'senha-do-suap');
  });

  test('payload malformado devolve nulo', () async {
    for (final bad in <Object?>[
      null,
      42,
      'não é json',
      '{}',
      '[]',
      _payload(version: 2),
      _payload(type: 'outro'),
      _payload(requestId: 'curto'),
      _payload(requestId: 12345),
      _payload(origin: 'http://suap.ifsp.edu.br'),
      _payload(origin: 'https://suap.ifsp.edu.br/login'),
      _payload(username: false, password: false),
    ]) {
      expect(
        await host.handle(MethodCall('resolve', bad)),
        isNull,
        reason: 'payload $bad deveria ser recusado',
      );
    }
  });

  test('trancar o cofre volta a recusar', () async {
    expect(await resolve(_payload()), isNotNull);

    vault.lock();
    expect(await resolve(_payload()), isNull);
  });

  test('método desconhecido não é silenciosamente aceito', () async {
    for (final method in const ['qualquer', 'approve']) {
      expect(
        () => host.handle(MethodCall(method, _origin)),
        throwsA(isA<MissingPluginException>()),
        reason: 'método $method não existe mais',
      );
    }
  });
}
