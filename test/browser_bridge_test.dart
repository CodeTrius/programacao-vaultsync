import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultsync/src/autofill/browser_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = '12345678-1234-4234-a234-123456789012';
  Map<String, Object?> payload() => {
    'version': 1,
    'type': 'fill',
    'requestId': id,
    'origin': 'https://example.test',
    'username': true,
    'password': true,
  };
  Map<Object?, Object?> message([Map<String, Object?>? data]) => {
    'payload': jsonEncode(data ?? payload()),
    'caller': 'firefox',
    'remainingMs': 30000,
  };

  test('aceita identidade nativa e origem HTTPS canônica', () {
    final target = BrowserBridge.decodeRequest(message());
    expect(target.browserOrigin, 'https://example.test');
    expect(target.appLabel, 'Firefox');
    expect(target.token, id);
    expect(target.password, isTrue);
    expect(target.domain, isNull);
    expect(
      BrowserBridge.decodeRequest({...message(), 'caller': 'chromium'})
          .appLabel,
      'Chrome / Edge',
    );
  });

  test('rejeita origem inválida ou com dados além da origem', () {
    for (final origin in [
      'http://example.test',
      'https://user:pass@example.test',
      'https://example.test/login',
      'https://example.test?token=secret',
      'https://example.test#fragment',
      'https://EXAMPLE.test',
      'https://example.test:0',
      'https://example.test:99999',
      'javascript:alert(1)',
      'https://example.test\n.evil',
      'https://exámple.test',
    ]) {
      expect(
        () => BrowserBridge.decodeRequest(
          message({...payload(), 'origin': origin}),
        ),
        throwsFormatException,
        reason: origin,
      );
    }
  });

  test('rejeita chamada sem identidade, prazo, campos ou versão válidos', () {
    for (final change in [
      {'caller': 'unknown'},
      {'remainingMs': 0},
      {'remainingMs': 120001},
      {'payload': 'not JSON'},
      {'payload': 'x' * 16385},
    ]) {
      expect(
        () => BrowserBridge.decodeRequest({...message(), ...change}),
        throwsFormatException,
      );
    }
    for (final change in [
      {'version': 2},
      {'type': 'dump'},
      {'requestId': 'bad'},
      {'username': false, 'password': false},
      {'password': 'true'},
    ]) {
      expect(
        () => BrowserBridge.decodeRequest(message({...payload(), ...change})),
        throwsFormatException,
      );
    }
  });

  test('canal envia um único resultado ligado ao pedido e somente campos autorizados', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(BrowserBridge.nativeChannel, (call) async {
          calls.add(call);
          if (call.method == 'request') {
            return message({...payload(), 'password': false});
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(BrowserBridge.nativeChannel, null),
    );
    final bridge = BrowserBridge();
    final target = await bridge.request();
    await bridge.complete(
      target,
      username: 'fictional-user',
      password: 'must-not-send',
    );
    final result =
        jsonDecode(calls.last.arguments as String) as Map<String, dynamic>;
    expect(result, {
      'version': 1,
      'type': 'fill_result',
      'requestId': id,
      'origin': 'https://example.test',
      'username': 'fictional-user',
    });
    await bridge.cancel();
    expect(calls.last.method, 'cancel');
  });
}
