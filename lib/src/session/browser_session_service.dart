import 'package:flutter/foundation.dart';

import '../autofill/origin_match.dart';
import '../controller/vault_controller.dart';
import '../model/vault_entry.dart';

/// Por que um preenchimento silencioso foi recusado.
///
/// Toda recusa devolve o pedido ao caminho interativo, que abre a janela como
/// sempre fez. Nenhuma recusa é um erro para o usuário.
enum BrowserSessionDenial {
  /// Origem malformada, não-HTTPS, ou nenhum campo pedido.
  invalidRequest,

  /// App trancado, nunca destravado, ou trancado por inatividade.
  locked,

  /// Nenhuma credencial cadastrada para o host exato.
  noMatch,

  /// Mais de uma conta no mesmo site: a escolha é do usuário.
  ambiguous,
}

class BrowserSessionResult {
  const BrowserSessionResult.granted({this.username, this.password})
    : denial = null;

  const BrowserSessionResult.denied(BrowserSessionDenial this.denial)
    : username = null,
      password = null;

  final String? username;
  final String? password;
  final BrowserSessionDenial? denial;

  bool get granted => denial == null;
}

/// Resultado de um pedido de salvamento vindo do navegador.
enum BrowserSaveOutcome {
  /// Aguardando a confirmação do usuário na janela principal.
  pending,

  /// Já existe credencial idêntica: nada a fazer, e nada a confirmar.
  unchanged,

  /// Cofre trancado, dados inválidos, ou já há outro salvamento pendente.
  rejected,
}

/// Um salvamento aguardando confirmação na janela principal.
///
/// Gravar no cofre a partir de uma mensagem do navegador é uma mutação, não uma
/// leitura: ela fica pendente até o usuário confirmar no aplicativo, que é onde
/// as decisões sobre o cofre moram.
class PendingBrowserSave {
  const PendingBrowserSave({
    required this.origin,
    required this.username,
    required this.password,
    this.existing,
  });

  final String origin;
  final String username;
  final String password;

  /// Preenchido quando a senha de uma credencial existente vai mudar. Trocar
  /// uma senha guardada por engano perde a antiga, então esse caso precisa
  /// ficar visível na confirmação.
  final VaultEntry? existing;

  bool get isUpdate => existing != null;
}

/// Decide se um pedido do navegador pode ser atendido sem abrir janela.
///
/// A política inteira mora aqui, em Dart puro e testável: o C++ só transporta.
/// O que autoriza a entrega é a combinação de cofre destravado, verificação do
/// processo chamador feita no runner, e **uma única** credencial cujo host
/// cadastrado é exatamente o da página. Não há aprovação por site: o cadastro
/// correto é o que habilita o preenchimento.
class BrowserSessionService extends ChangeNotifier {
  BrowserSessionService(this._vault) {
    _vault.addListener(_vaultChanged);
  }

  final VaultController _vault;
  PendingBrowserSave? _pendingSave;

  /// Salvamento aguardando confirmação, se houver.
  PendingBrowserSave? get pendingSave => _pendingSave;

  void _vaultChanged() {
    // Trancar descarta o que estava para ser gravado: a sessão que originou o
    // pedido acabou, e confirmar depois seria confirmar às cegas.
    if (!_vault.isUnlocked && _pendingSave != null) {
      _pendingSave = null;
      notifyListeners();
    }
  }

  /// Enfileira um salvamento pedido pelo navegador.
  ///
  /// Não grava nada: a gravação só acontece em [confirmSave], depois que o
  /// usuário vê a origem e a conta na janela principal.
  BrowserSaveOutcome requestSave({
    required String origin,
    required String username,
    required String password,
  }) {
    bool valid(String value) => value.isNotEmpty && value.length <= 16384;
    if (!isAllowedOrigin(origin) || !valid(password) ||
        username.length > 16384) {
      return BrowserSaveOutcome.rejected;
    }
    if (!_vault.isUnlocked) return BrowserSaveOutcome.rejected;
    // Um pedido por vez: uma fila permitiria empilhar confirmações que o
    // usuário não consegue mais relacionar à página que as originou.
    if (_pendingSave != null) return BrowserSaveOutcome.rejected;

    final sameAccount = _vault.entries
        .where(
          (entry) =>
              originMatches(origin, entry.url) && entry.username == username,
        )
        .toList();
    if (sameAccount.any((entry) => entry.password == password)) {
      return BrowserSaveOutcome.unchanged;
    }

    _pendingSave = PendingBrowserSave(
      origin: origin,
      username: username,
      password: password,
      existing: sameAccount.length == 1 ? sameAccount.single : null,
    );
    _vault.touchActivity();
    notifyListeners();
    return BrowserSaveOutcome.pending;
  }

  /// Grava o salvamento pendente. Só a janela principal chama isto.
  Future<bool> confirmSave() async {
    final pending = _pendingSave;
    if (pending == null || !_vault.isUnlocked) return false;
    final host = hostOf(pending.origin) ?? pending.origin;
    final saved = await _vault.saveEntry(
      existing: pending.existing,
      title: pending.existing?.title ?? host,
      username: pending.username,
      password: pending.password,
      url: pending.existing?.url ?? pending.origin,
      notes: pending.existing?.notes ?? '',
    );
    if (saved) {
      _pendingSave = null;
      notifyListeners();
    }
    return saved;
  }

  void discardSave() {
    if (_pendingSave == null) return;
    _pendingSave = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _vault.removeListener(_vaultChanged);
    _pendingSave = null;
    super.dispose();
  }

  BrowserSessionResult resolve({
    required String origin,
    required bool username,
    required bool password,
  }) {
    // A origem chega do processo curto sem passar pela decodificação da
    // solicitação, então é validada aqui com o mesmo rigor.
    if (!isAllowedOrigin(origin) || (!username && !password)) {
      return const BrowserSessionResult.denied(
        BrowserSessionDenial.invalidRequest,
      );
    }
    if (!_vault.isUnlocked) {
      return const BrowserSessionResult.denied(BrowserSessionDenial.locked);
    }

    final matches = _vault.entries
        .where(
          (entry) =>
              originMatches(origin, entry.url) &&
              _usable(entry, username: username, password: password),
        )
        .toList();
    if (matches.isEmpty) {
      return const BrowserSessionResult.denied(BrowserSessionDenial.noMatch);
    }
    if (matches.length > 1) {
      return const BrowserSessionResult.denied(BrowserSessionDenial.ambiguous);
    }

    final entry = matches.single;
    // Preencher conta como uso: renova a contagem de ociosidade.
    _vault.touchActivity();
    return BrowserSessionResult.granted(
      username: username ? entry.username : null,
      password: password ? entry.password : null,
    );
  }

  /// Credenciais do site, para a janela deixar o usuário escolher quando há
  /// mais de uma. Nunca inclui senha: só o suficiente para identificar a conta.
  List<VaultEntry> candidatesFor({
    required String origin,
    required bool username,
    required bool password,
  }) {
    if (!isAllowedOrigin(origin) ||
        (!username && !password) ||
        !_vault.isUnlocked) {
      return const [];
    }
    return _vault.entries
        .where(
          (entry) =>
              originMatches(origin, entry.url) &&
              _usable(entry, username: username, password: password),
        )
        .toList();
  }

  /// Entrega a credencial escolhida pelo usuário na lista.
  ///
  /// O identificador não basta: a entrada ainda precisa casar a origem, senão
  /// um id antigo ou trocado entregaria a credencial de outro site.
  BrowserSessionResult pick({
    required String origin,
    required bool username,
    required bool password,
    required String entryId,
  }) {
    if (!isAllowedOrigin(origin) || (!username && !password)) {
      return const BrowserSessionResult.denied(
        BrowserSessionDenial.invalidRequest,
      );
    }
    if (!_vault.isUnlocked) {
      return const BrowserSessionResult.denied(BrowserSessionDenial.locked);
    }
    final matches = candidatesFor(
      origin: origin,
      username: username,
      password: password,
    ).where((entry) => entry.id == entryId).toList();
    if (matches.length != 1) {
      return const BrowserSessionResult.denied(BrowserSessionDenial.noMatch);
    }

    final entry = matches.single;
    _vault.touchActivity();
    return BrowserSessionResult.granted(
      username: username ? entry.username : null,
      password: password ? entry.password : null,
    );
  }

  bool _usable(
    VaultEntry entry, {
    required bool username,
    required bool password,
  }) {
    bool valid(String value) => value.isNotEmpty && value.length <= 16384;
    return (!username || valid(entry.username)) &&
        (!password || valid(entry.password));
  }
}
