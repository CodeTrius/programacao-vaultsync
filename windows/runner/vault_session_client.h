#ifndef RUNNER_VAULT_SESSION_CLIENT_H_
#define RUNNER_VAULT_SESSION_CLIENT_H_

#include <string>

namespace vault_session {

// Usado pelo processo curto lançado pelo navegador, antes de subir o engine
// Flutter. Toda falha é silenciosa e devolve o pedido ao caminho interativo:
// app fechado, cofre trancado, origem não aprovada ou qualquer erro de
// transporte resultam no fluxo com janela e confirmação, exatamente como antes.
class SessionClient {
 public:
  // `payload` é o frame bruto recebido do navegador. Em caso de sucesso,
  // `response` recebe o JSON pronto para ir ao stdout, sem inspeção aqui.
  static bool Resolve(const std::string& payload, std::string* response);

  // Candidatas do site, sem senha, para a janela deixar o usuário escolher
  // quando há mais de uma conta cadastrada.
  static bool List(const std::string& payload, std::string* response);

  // Entrega a credencial escolhida. `envelope` é JSON montado pelo Dart; este
  // lado não o interpreta.
  static bool Pick(const std::string& envelope, std::string* response);
};

}  // namespace vault_session

#endif  // RUNNER_VAULT_SESSION_CLIENT_H_
