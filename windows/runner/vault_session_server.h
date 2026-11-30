#ifndef RUNNER_VAULT_SESSION_SERVER_H_
#define RUNNER_VAULT_SESSION_SERVER_H_

#include <flutter/binary_messenger.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <memory>
#include <string>

#include "vault_session_protocol.h"

namespace vault_session {

// Atende o processo curto do navegador enquanto o VaultSync principal está
// aberto. Roda inteiramente na platform thread: a I/O é sobreposta e avança por
// `Tick()`, chamado do WM_TIMER da janela. Sem thread de trabalho não há
// marshalling nem trava entre a leitura do pipe e a chamada ao Dart.
//
// Uma conexão por vez, por construção: preenchimentos são serializados pelo uso.
class SessionServer {
 public:
  SessionServer() = default;
  ~SessionServer();
  SessionServer(const SessionServer&) = delete;
  SessionServer& operator=(const SessionServer&) = delete;

  // Falhar aqui não é fatal: sem servidor, todo preenchimento usa a janela.
  bool Start(flutter::BinaryMessenger* messenger);
  void Tick();
  void Stop();

 private:
  enum class State { kStopped, kConnecting, kReading, kWaitingDart, kWriting };

  bool Listen();
  void BeginConnect();
  void OnMessage(const unsigned char* data, DWORD size);
  void Respond(bool granted, const std::string& body);
  void Recycle();
  bool Pending();

  // Só aceita o nosso próprio executável lançado por um navegador conhecido.
  bool CallerIsBrowserHost();

  HANDLE pipe_ = INVALID_HANDLE_VALUE;
  HANDLE event_ = nullptr;
  OVERLAPPED overlapped_{};
  State state_ = State::kStopped;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::string outgoing_;
  unsigned char buffer_[kMaxMessage]{};
  // Descarta resultado do Dart que chegue depois da conexão ter ido embora.
  uint64_t generation_ = 0;
};

}  // namespace vault_session

#endif  // RUNNER_VAULT_SESSION_SERVER_H_
