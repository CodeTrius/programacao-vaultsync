import 'dart:async';

import 'package:flutter/services.dart';

abstract interface class ClipboardAccess {
  Future<void> write(String value);
  Future<String?> read();
}

class PlatformClipboardAccess implements ClipboardAccess {
  @override
  Future<void> write(String value) =>
      Clipboard.setData(ClipboardData(text: value));

  @override
  Future<String?> read() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text;
}

/// Vive com o controlador, não com a tela. A limpeza é sempre condicional:
/// nunca apaga um conteúdo diferente que o usuário copiou em outro aplicativo.
class SensitiveClipboard {
  SensitiveClipboard({
    ClipboardAccess? access,
    this.clearAfter = const Duration(seconds: 30),
  }) : _access = access ?? PlatformClipboardAccess();

  final ClipboardAccess _access;
  final Duration clearAfter;
  Future<void> _tail = Future<void>.value();
  Timer? _timer;
  String? _ownedValue;
  bool _clearRequested = false;
  bool _disposed = false;
  int _generation = 0;

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<bool> copy(
    String value, {
    required bool sensitive,
    required bool Function() isAllowed,
  }) {
    final generation = ++_generation;
    _timer?.cancel();
    return _serial(() async {
      if (_disposed || generation != _generation) return false;
      if (!isAllowed()) {
        _clearRequested = true;
        await _clearOwned();
        return false;
      }
      try {
        await _access.write(value);
        _ownedValue = sensitive ? value : null;
        _clearRequested = false;
        if (_disposed || generation != _generation || !isAllowed()) {
          _clearRequested = true;
          await _clearOwned();
          return false;
        }
        if (sensitive) {
          _timer = Timer(clearAfter, () => unawaited(clear()));
        }
        return true;
      } catch (_) {
        // Se uma cópia falhar, ainda tentamos remover a senha anterior.
        _clearRequested = true;
        await _clearOwned();
        return false;
      }
    });
  }

  Future<void> clear() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _clearRequested = true;
    return _serial(_clearOwned);
  }

  Future<void> retryClear() =>
      _clearRequested ? _serial(_clearOwned) : Future<void>.value();

  Future<void> _clearOwned() async {
    final value = _ownedValue;
    if (value == null) {
      _clearRequested = false;
      return;
    }
    try {
      final current = await _access.read();
      // Android pode negar leitura em segundo plano. Tenta novamente ao voltar.
      if (current == null) return;
      if (current == value) await _access.write('');
      _ownedValue = null;
      _clearRequested = false;
    } catch (_) {
      // Mantém a limpeza pendente quando a plataforma estiver indisponível.
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(clear());
  }
}
