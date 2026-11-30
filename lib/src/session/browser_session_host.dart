import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'browser_session_service.dart';

/// Diagnóstico opcional, no mesmo arquivo que o runner usa.
///
/// Registra apenas a categoria da recusa — nunca origem, usuário ou senha —
/// porque saber que foi "cofre trancado" e não "nenhuma credencial" é o que
/// distingue um problema de uso de um problema de cadastro.
void _trace(String stage) {
  final path = Platform.environment['VAULTSYNC_SESSION_LOG'];
  if (path == null || path.isEmpty) return;
  try {
    File(path).writeAsStringSync('[dart] $stage\r\n', mode: FileMode.append);
  } catch (_) {
    // Diagnóstico nunca pode atrapalhar um preenchimento.
  }
}

/// Liga o canal nativo `vaultsync/session_host` à política em
/// [BrowserSessionService].
///
/// O runner só transporta bytes: toda a decisão está do lado Dart. Uma resposta
/// nula é sempre lida como recusa pelo C++, que devolve o pedido ao caminho
/// interativo com janela e confirmação.
class BrowserSessionHost {
  BrowserSessionHost(this._service, {MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('vaultsync/session_host');

  final BrowserSessionService _service;
  final MethodChannel _channel;

  void start() => _channel.setMethodCallHandler(handle);

  void stop() => _channel.setMethodCallHandler(null);

  /// Público por ser a superfície real da classe: o canal apenas entrega
  /// chamadas aqui.
  @visibleForTesting
  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'resolve':
        return _resolve(call.arguments);
      case 'list':
        return _list(call.arguments);
      case 'pick':
        return _pick(call.arguments);
      default:
        throw MissingPluginException('Método desconhecido: ${call.method}');
    }
  }

  /// Valida a forma do frame que o navegador enviou. Devolve nulo quando não
  /// serve.
  ///
  /// A checagem aqui é só de forma: o que decide a entrega — origem válida,
  /// cofre destravado, credencial casando o host — mora no serviço.
  Map<String, dynamic>? _decode(Object? arguments) {
    if (arguments is! String || utf8.encode(arguments).length > 16384) {
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(arguments);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic> ||
        decoded['version'] != 1 ||
        decoded['type'] != 'fill' ||
        decoded['requestId'] is! String ||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(decoded['requestId'] as String) ||
        decoded['origin'] is! String ||
        decoded['username'] is! bool ||
        decoded['password'] is! bool) {
      return null;
    }
    return decoded;
  }

  /// Candidatas do site: identificação apenas, nunca senha.
  String? _list(Object? arguments) {
    final decoded = _decode(arguments);
    if (decoded == null) return null;
    final candidates = _service.candidatesFor(
      origin: decoded['origin'] as String,
      username: decoded['username'] as bool,
      password: decoded['password'] as bool,
    );
    if (candidates.isEmpty) {
      _trace('lista: vazia');
      return null;
    }
    _trace('lista: ${candidates.length} candidata(s)');
    return jsonEncode([
      for (final entry in candidates)
        {'id': entry.id, 'title': entry.title, 'username': entry.username},
    ]);
  }

  /// Entrega a credencial escolhida. O envelope é montado pela janela de
  /// preenchimento; o runner apenas transporta os bytes.
  String? _pick(Object? arguments) {
    if (arguments is! String || utf8.encode(arguments).length > 32768) {
      return null;
    }
    Object? envelope;
    try {
      envelope = jsonDecode(arguments);
    } catch (_) {
      return null;
    }
    if (envelope is! Map<String, dynamic> ||
        envelope['payload'] is! String ||
        envelope['entryId'] is! String) {
      return null;
    }
    final decoded = _decode(envelope['payload']);
    if (decoded == null) return null;

    final username = decoded['username'] as bool;
    final password = decoded['password'] as bool;
    final origin = decoded['origin'] as String;
    final result = _service.pick(
      origin: origin,
      username: username,
      password: password,
      entryId: envelope['entryId'] as String,
    );
    if (!result.granted) {
      _trace('escolha recusada: ${result.denial?.name}');
      return null;
    }
    _trace('escolha entregue');
    return _frame(decoded, result, username: username, password: password);
  }

  String _frame(
    Map<String, dynamic> decoded,
    BrowserSessionResult result, {
    required bool username,
    required bool password,
  }) {
    // Mesmo formato que BrowserBridge.complete produz: a extensão recusa
    // campos que não pediu.
    return jsonEncode({
      'version': 1,
      'type': 'fill_result',
      'requestId': decoded['requestId'],
      'origin': decoded['origin'],
      if (username) 'username': result.username,
      if (password) 'password': result.password,
    });
  }

  /// Enfileira um salvamento. A resposta diz que o pedido chegou, não que o
  /// usuário confirmou — a confirmação acontece na janela principal.
  String? _save(Map<String, dynamic> decoded) {
    if (decoded['requestId'] is! String ||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(decoded['requestId'] as String) ||
        decoded['origin'] is! String ||
        decoded['username'] is! String ||
        decoded['password'] is! String) {
      return null;
    }

    final outcome = _service.requestSave(
      origin: decoded['origin'] as String,
      username: decoded['username'] as String,
      password: decoded['password'] as String,
    );
    _trace('salvar: ${outcome.name}');
    if (outcome == BrowserSaveOutcome.rejected) return null;
    return jsonEncode({
      'version': 1,
      'type': 'save_result',
      'requestId': decoded['requestId'],
      'origin': decoded['origin'],
      'pending': outcome == BrowserSaveOutcome.pending,
    });
  }

  String? _resolve(Object? arguments) {
    if (arguments is! String || utf8.encode(arguments).length > 65536) {
      return null;
    }
    Object? raw;
    try {
      raw = jsonDecode(arguments);
    } catch (_) {
      return null;
    }
    if (raw is! Map<String, dynamic> || raw['version'] != 1) return null;
    // Preencher e salvar chegam pelo mesmo caminho: o navegador manda um frame,
    // o runner transporta bytes, e o tipo decide aqui.
    if (raw['type'] == 'save') return _save(raw);

    final decoded = _decode(arguments);
    if (decoded == null) return null;

    final username = decoded['username'] as bool;
    final password = decoded['password'] as bool;
    final origin = decoded['origin'] as String;
    final result = _service.resolve(
      origin: origin,
      username: username,
      password: password,
    );
    if (!result.granted) {
      _trace('recusa: ${result.denial?.name}');
      return null;
    }
    _trace('entregue');
    return _frame(decoded, result, username: username, password: password);
  }
}
