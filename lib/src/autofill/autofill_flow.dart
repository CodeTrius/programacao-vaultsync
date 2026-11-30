import 'dart:async';

import 'package:flutter/foundation.dart';

import '../controller/vault_controller.dart';
import '../model/vault_entry.dart';
import 'autofill_bridge.dart';
import 'origin_match.dart';

class AutofillFlow extends ChangeNotifier {
  AutofillFlow(this.vault, {this.bridge = const AutofillBridge()}) {
    vault.addListener(_vaultChanged);
  }

  final VaultController vault;
  final AutofillBridge bridge;
  AutofillRequest? request;
  String? errorMessage;
  bool loading = true;
  bool sending = false;
  bool active = false;
  bool foreground = true;
  String? _selectedId;
  int? _selectionSession;
  bool _disposed = false;
  bool _closed = false;
  Timer? _expiry;

  VaultEntry? get selected {
    if (!active || !vault.isUnlocked || _selectionSession != vault.sessionId) {
      return null;
    }
    return vault.entries.where((entry) => entry.id == _selectedId).firstOrNull;
  }

  bool accepts(VaultEntry entry) {
    final target = request;
    if (target == null) return false;
    bool valid(String value) => value.isNotEmpty && value.length <= 16384;
    return (!target.username || valid(entry.username)) &&
        (!target.password || valid(entry.password));
  }

  /// Decide o que a lista mostra. A entrega é habilitada pelo cadastro correto
  /// do host, não por uma confirmação repetida a cada preenchimento.
  bool matchesOrigin(VaultEntry entry) =>
      originMatches(request?.browserOrigin, entry.url);

  Future<void> initialize() async {
    try {
      final target = await bridge.request();
      if (_disposed || _closed) return;
      request = target;
      active = true;
      _expiry = Timer(target.remaining, () => cancel(expired: true));
      await vault.initialize();
      if (_disposed || !active) return;
      loading = false;
      notifyListeners();
    } catch (_) {
      if (_disposed) return;
      await cancel(expired: true);
    }
  }

  void _vaultChanged() {
    if (_disposed) return;
    if (!vault.isUnlocked || _selectionSession != vault.sessionId) {
      _selectedId = null;
      _selectionSession = null;
    }
    _autoSelect();
    notifyListeners();
  }

  /// Pré-seleção não envia nada por conta própria: o disparo continua sendo do
  /// usuário, no botão.
  void _autoSelect() {
    if (!active || sending || !vault.isUnlocked || _selectedId != null) return;
    final matches = vault.entries
        .where((entry) => accepts(entry) && matchesOrigin(entry))
        .toList();
    // Duas contas no mesmo site são uma escolha do usuário, não um palpite.
    if (matches.length != 1) return;
    _selectedId = matches.single.id;
    _selectionSession = vault.sessionId;
  }

  void select(VaultEntry entry) {
    if (!active ||
        sending ||
        !vault.isUnlocked ||
        !accepts(entry) ||
        !vault.entries.any((candidate) => candidate.id == entry.id)) {
      return;
    }
    _selectedId = entry.id;
    _selectionSession = vault.sessionId;
    notifyListeners();
  }

  /// Seleciona e envia num gesto só: é o clique na credencial que preenche.
  Future<bool> fill(VaultEntry entry) async {
    select(entry);
    // select() recusa em silêncio o que não serve; não envie o que ele barrou.
    if (selected?.id != entry.id) return false;
    return complete();
  }

  Future<bool> complete() async {
    final entry = selected;
    final target = request;
    if (_disposed ||
        !active ||
        !foreground ||
        sending ||
        vault.isBusy ||
        entry == null ||
        target == null ||
        !accepts(entry)) {
      return false;
    }
    sending = true;
    notifyListeners();
    // A synchronous listener may have locked/cancelled while the UI refreshed.
    if (!active || !foreground || selected?.id != entry.id) {
      sending = false;
      return false;
    }
    try {
      // No await between session validation and the single credential handoff.
      await bridge.complete(
        target,
        username: target.username ? entry.username : null,
        password: target.password ? entry.password : null,
      );
      if (!_disposed) _close();
      return true;
    } catch (_) {
      if (!_disposed) {
        errorMessage =
            'Não foi possível preencher. Volte ao login e tente novamente.';
        _close();
        try {
          await bridge.cancel();
        } catch (_) {}
      }
      return false;
    }
  }

  Future<void> cancel({bool expired = false}) async {
    if (_disposed) return;
    if (expired) {
      errorMessage =
          'Solicitação expirada. Volte ao login e toque no campo novamente.';
    }
    _close();
    try {
      await bridge.cancel();
    } catch (_) {}
  }

  void _close() {
    _closed = true;
    active = false;
    loading = false;
    sending = false;
    _expiry?.cancel();
    _selectedId = null;
    _selectionSession = null;
    vault.lock(clearClipboard: false);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    vault.removeListener(_vaultChanged);
    vault.lock(clearClipboard: false);
    super.dispose();
  }
}
