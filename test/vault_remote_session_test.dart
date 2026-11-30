import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:vaultsync/src/sync/vault_remote.dart';

void main() {
  late HttpServer server;
  late SupabaseClient client;
  late List<HttpRequest> requests;
  Completer<void>? responseGate;
  Completer<void>? arrived;

  Future<void> session(String user, String token) =>
      client.auth.setInitialSession(
        jsonEncode({
          'access_token': token,
          'token_type': 'bearer',
          'refresh_token': 'fake-refresh',
          'user': {
            'id': user,
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'aud': 'authenticated',
            'created_at': '2026-01-01T00:00:00Z',
          },
        }),
      );

  setUp(() async {
    requests = [];
    responseGate = null;
    arrived = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = SupabaseClient(
      'http://127.0.0.1:${server.port}',
      'fake-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    server.listen((request) async {
      requests.add(request);
      arrived?.complete();
      if (responseGate != null) await responseGate!.future;
      request.response.headers.contentType = ContentType.json;
      if (request.method == 'POST') {
        await request.drain<void>();
        request.response.write(
          jsonEncode({
            'server_revision': 1,
            'client_revision': 0,
            'encrypted_payload': {'fake': 'ciphertext'},
            'updated_at': '2026-01-01T00:00:00Z',
            'last_device_id': 'test-device',
          }),
        );
      } else {
        request.response.write('[]');
      }
      await request.response.close();
    });
  });
  tearDown(() async {
    if (responseGate != null && !responseGate!.isCompleted) {
      responseGate!.complete();
    }
    await client.dispose();
    await server.close(force: true);
  });

  test('sem sessão nenhuma requisição é emitida', () async {
    await expectLater(
      SupabaseVaultRemote(client).fetch(),
      throwsA(isA<AuthException>()),
    );
    expect(requests, isEmpty);
  });
  test('consulta filtra o proprietário e fixa o token capturado', () async {
    await session('account-a', 'token-a');
    final remote = SupabaseVaultRemote(client);
    await session('account-a', 'token-renovado');
    expect(await remote.fetch(), isNull);
    expect(requests.single.uri.queryParameters['user_id'], 'eq.account-a');
    expect(requests.single.headers.value('authorization'), 'Bearer token-a');
    await remote.push(
      expectedServerRevision: 0,
      clientRevision: 0,
      encryptedEnvelope: {'fake': 'ciphertext'},
      deviceId: 'test-device',
    );
    expect(requests.last.headers.value('authorization'), 'Bearer token-a');
  });
  test('sessão capturada não lê nem envia usando a conta seguinte', () async {
    await session('account-a', 'token-a');
    final remote = SupabaseVaultRemote(client);
    await session('account-b', 'token-b');
    await expectLater(remote.fetch(), throwsA(isA<AuthException>()));
    await expectLater(
      remote.push(
        expectedServerRevision: 0,
        clientRevision: 0,
        encryptedEnvelope: {'fake': 'ciphertext'},
        deviceId: 'test-device',
      ),
      throwsA(isA<AuthException>()),
    );
    expect(requests, isEmpty);
  });
  test('resposta em voo é rejeitada depois de trocar de conta', () async {
    await session('account-a', 'token-a');
    responseGate = Completer<void>();
    arrived = Completer<void>();
    final result = expectLater(
      SupabaseVaultRemote(client).fetch(),
      throwsA(isA<AuthException>()),
    );
    await arrived!.future;
    await session('account-b', 'token-b');
    responseGate!.complete();
    await result;
    expect(requests.single.headers.value('authorization'), 'Bearer token-a');
  });
}
