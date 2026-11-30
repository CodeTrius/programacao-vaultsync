#ifndef VAULTSYNC_BROWSER_NATIVE_HOST_H_
#define VAULTSYNC_BROWSER_NATIVE_HOST_H_

#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>
#include <memory>
#include <string>
#include <vector>

// One browser-owned stdio connection, one read-only vault window, one response.
// No TCP listener, plaintext cache, clipboard or shared main-app session.
class BrowserNativeHost {
 public:
  enum class Invocation { kDesktop, kAllowed, kRejected };
  static Invocation Classify(const std::vector<std::string>& args);
  bool Initialize(const std::vector<std::string>& args);
  // Caminho rápido: pergunta ao VaultSync já aberto e destravado. Devolve true
  // quando a credencial saiu por aqui — sem engine Flutter e sem janela. Em
  // qualquer recusa devolve false e o fluxo interativo assume, inalterado.
  bool TryResidentSession();
  // Só para decidir se vale abrir janela: um salvamento recusado não tem o que
  // mostrar. A decisão de verdade é do Dart, que interpreta o frame.
  bool LooksLikeSaveRequest() const;
  // Candidatas do site, vindas do aplicativo residente. Vazio se indisponível.
  std::string ResidentCandidates() const;
  // Entrega a credencial escolhida e encerra a solicitação.
  bool ResidentPick(const std::string& envelope);
  // Traz a janela principal para a frente. false quando não existe uma.
  bool FocusMainApp();
  void Attach(flutter::BinaryMessenger* messenger, HWND window);
  void Tick();
  void Cancel();
  ~BrowserNativeHost();

 private:
  bool ReadExact(void* data, DWORD size, ULONGLONG deadline);
  bool PeerAlive() const;
  bool WriteFrame(const std::string& json);
  void CloseWindow();
  HANDLE input_ = INVALID_HANDLE_VALUE;
  HANDLE output_ = INVALID_HANDLE_VALUE;
  HWND window_ = nullptr;
  ULONGLONG deadline_ = 0;
  bool replied_ = false;
  // Distinto de replied_: um cancelamento também marca replied_, e cancelar
  // nunca pode aprovar uma origem.
  bool filled_ = false;
  bool claimed_ = false;
  bool shown_ = false;
  std::string caller_;
  std::string request_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};
#endif
