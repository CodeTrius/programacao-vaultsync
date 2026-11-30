import 'dart:convert';

import 'package:flutter/services.dart';

import 'autofill_bridge.dart';
import 'origin_match.dart';

class BrowserBridge extends AutofillBridge {
  BrowserBridge();
  static const nativeChannel = MethodChannel('vaultsync/browser_request');

  // O frame bruto do navegador, guardado para montar o envelope da escolha.
  // Não contém credencial: apenas origem, campos pedidos e identificador.
  String? _payload;

  static AutofillRequest decodeRequest(Map<Object?, Object?> message) {
    final raw = message['payload'];
    final caller = message['caller'];
    final remaining = message['remainingMs'];
    if (raw is! String ||
        utf8.encode(raw).length > 16384 ||
        (caller != 'chromium' && caller != 'firefox') ||
        remaining is! int ||
        remaining <= 0 ||
        remaining > 120000) {
      throw const FormatException('Solicitação inválida.');
    }
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> ||
        data['version'] != 1 ||
        data['type'] != 'fill' ||
        data['requestId'] is! String ||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(data['requestId'] as String) ||
        data['origin'] is! String ||
        data['username'] is! bool ||
        data['password'] is! bool ||
        (data['username'] == false && data['password'] == false)) {
      throw const FormatException('Solicitação inválida.');
    }
    final origin = data['origin'] as String;
    if (!isAllowedOrigin(origin)) {
      throw const FormatException('Somente páginas HTTPS são aceitas.');
    }
    return AutofillRequest(
      token: data['requestId'] as String,
      packageName: caller == 'firefox'
          ? 'vaultsync-browser@local'
          : 'hpbedlmfjlacnebchlbdfkeldmnoiamd',
      appLabel: caller == 'firefox' ? 'Firefox' : 'Chrome / Edge',
      browserOrigin: origin,
      username: data['username'] as bool,
      password: data['password'] as bool,
      remaining: Duration(milliseconds: remaining),
    );
  }

  @override
  Future<AutofillRequest> request() async {
    final data = await nativeChannel.invokeMapMethod<Object?, Object?>(
      'request',
    );
    if (data == null) throw const FormatException('Solicitação ausente.');
    final raw = data['payload'];
    if (raw is String) _payload = raw;
    return decodeRequest(data);
  }

  @override
  Future<void> complete(
    AutofillRequest request, {
    String? username,
    String? password,
  }) {
    if (request.browserOrigin == null) {
      throw const FormatException('Destino ausente.');
    }
    return nativeChannel.invokeMethod<void>(
      'complete',
      jsonEncode({
        'version': 1,
        'type': 'fill_result',
        'requestId': request.token,
        'origin': request.browserOrigin,
        if (request.username) 'username': username,
        if (request.password) 'password': password,
      }),
    );
  }

  @override
  Future<void> cancel() => nativeChannel.invokeMethod<void>('cancel');

  @override
  Future<List<AutofillCandidate>> residentCandidates() async {
    try {
      final raw = await nativeChannel.invokeMethod<String>('residentList');
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map<String, dynamic> &&
              item['id'] is String &&
              item['title'] is String &&
              item['username'] is String)
            AutofillCandidate(
              id: item['id'] as String,
              title: item['title'] as String,
              username: item['username'] as String,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<bool> residentPick(String entryId) async {
    final payload = _payload;
    if (payload == null) return false;
    try {
      await nativeChannel.invokeMethod<void>(
        'residentPick',
        jsonEncode({'payload': payload, 'entryId': entryId}),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> focusMainApp() async {
    try {
      return await nativeChannel.invokeMethod<bool>('focusMainApp') ?? false;
    } catch (_) {
      return false;
    }
  }
}
