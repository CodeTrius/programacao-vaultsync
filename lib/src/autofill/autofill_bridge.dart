import 'package:flutter/services.dart';

/// Uma credencial oferecida pelo aplicativo residente para escolha.
///
/// Sem senha: a janela de preenchimento só precisa identificar a conta, e o
/// segredo só sai do cofre depois da escolha.
class AutofillCandidate {
  const AutofillCandidate({
    required this.id,
    required this.title,
    required this.username,
  });

  final String id;
  final String title;
  final String username;
}

class AutofillRequest {
  const AutofillRequest({
    required this.token,
    required this.packageName,
    required this.appLabel,
    this.domain,
    this.browserOrigin,
    required this.username,
    required this.password,
    required this.remaining,
  });

  factory AutofillRequest.fromMap(Map<Object?, Object?> value) {
    final token = value['token'];
    final packageName = value['packageName'];
    final appLabel = value['appLabel'];
    final domain = value['domain'];
    final username = value['username'];
    final password = value['password'];
    final remaining = value['remainingMs'];
    if (token is! String ||
        token.isEmpty ||
        packageName is! String ||
        packageName.isEmpty ||
        appLabel is! String ||
        (domain != null && domain is! String) ||
        username is! bool ||
        password is! bool ||
        (!username && !password) ||
        remaining is! int ||
        remaining <= 0 ||
        remaining > 120000) {
      throw const FormatException('Solicitação de preenchimento inválida.');
    }
    return AutofillRequest(
      token: token,
      packageName: packageName,
      appLabel: appLabel,
      domain: domain as String?,
      username: username,
      password: password,
      remaining: Duration(milliseconds: remaining),
    );
  }

  final String token;
  final String packageName;
  final String appLabel;
  final String? domain;
  final String? browserOrigin;
  final bool username;
  final bool password;
  final Duration remaining;

  String get fieldsLabel => username && password
      ? 'usuário e senha'
      : username
      ? 'usuário'
      : 'senha';
}

class AutofillBridge {
  const AutofillBridge();
  static const channel = MethodChannel('vaultsync/autofill_request');

  Future<AutofillRequest> request() async {
    final value = await channel.invokeMapMethod<Object?, Object?>('request');
    if (value == null) throw const FormatException('Solicitação ausente.');
    return AutofillRequest.fromMap(value);
  }

  Future<void> complete(
    AutofillRequest request, {
    String? username,
    String? password,
  }) => channel.invokeMethod<void>('complete', <String, Object?>{
    'token': request.token,
    if (request.username) 'username': username,
    if (request.password) 'password': password,
  });

  Future<void> cancel() => channel.invokeMethod<void>('cancel');

  /// Traz a janela principal do VaultSync para a frente.
  ///
  /// Devolve false quando não há uma aberta, para quem chama decidir se abre.
  Future<bool> focusMainApp() async => false;

  /// Credenciais deste site mantidas pelo aplicativo residente destravado.
  Future<List<AutofillCandidate>> residentCandidates() async => const [];

  /// Pede ao aplicativo residente a credencial escolhida e a entrega ao
  /// navegador. A senha nunca passa por esta janela antes da escolha.
  Future<bool> residentPick(String entryId) async => false;
}
