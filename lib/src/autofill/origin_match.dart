/// Regra única de correspondência entre a origem da página e o URL cadastrado.
///
/// Compartilhada pela tela de preenchimento e pelo serviço de sessão do
/// navegador. Duas implementações divergentes desta comparação abririam
/// exatamente a brecha que ela existe para fechar: entregar credencial em um
/// domínio sósia. Qualquer mudança aqui vale para os dois caminhos.
library;

/// Origem aceitável para um preenchimento: HTTPS, sem credencial embutida, sem
/// caminho, consulta ou fragmento, e idêntica à forma canônica do `Uri`.
///
/// O caminho rápido entrega credencial sem passar pela decodificação da
/// solicitação, então precisa validar a origem com o mesmo rigor — daí a regra
/// morar aqui e não dentro de um dos dois consumidores.
bool isAllowedOrigin(String origin) {
  final uri = Uri.tryParse(origin);
  return origin.length <= 2048 &&
      uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.path.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.port >= 1 &&
      uri.port <= 65535 &&
      uri.origin == origin &&
      RegExp(r'^https://[a-z0-9.-]+(?::[0-9]+)?$').hasMatch(origin);
}

/// Extrai o host de uma origem ou de um URL cadastrado pelo usuário.
///
/// Tolera as formas reais de cadastro — sem esquema, com caminho, em maiúsculas
/// e com ponto final — porque o campo é livre. Devolve nulo quando não há host
/// utilizável; nulo nunca casa com nada.
String? hostOf(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  // Sem esquema, Uri leria o host como path.
  final uri = Uri.tryParse(
    trimmed.contains('://') ? trimmed : 'https://$trimmed',
  );
  final host = uri?.host.toLowerCase();
  if (host == null || host.isEmpty) return null;
  return host.endsWith('.') ? host.substring(0, host.length - 1) : host;
}

/// Host exato, sem subdomínio e sem `www`.
///
/// Casar frouxo sugeriria a credencial de um site para outro: `ifsp.edu.br` não
/// casa com `suap.ifsp.edu.br`, e `suap.ifsp.edu.br.exemplo.test` não casa com
/// `suap.ifsp.edu.br`.
bool originMatches(String? origin, String url) {
  if (origin == null) return false;
  final target = hostOf(origin);
  final candidate = hostOf(url);
  return target != null && candidate != null && target == candidate;
}
