#include "vault_session_client.h"

#include <windows.h>

#include <vector>

#include "vault_session_protocol.h"

namespace vault_session {
namespace {

constexpr DWORD kConnectTimeoutMs = 300;
// Folga para o ciclo de mensagens do app residente; o trabalho em si é local.
constexpr DWORD kExchangeTimeoutMs = 2000;

// RAII mínimo: os caminhos de erro abaixo são muitos para fechar à mão.
class Handle {
 public:
  explicit Handle(HANDLE value) : value_(value) {}
  ~Handle() {
    if (value_ != nullptr && value_ != INVALID_HANDLE_VALUE) {
      CloseHandle(value_);
    }
  }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  HANDLE get() const { return value_; }
  bool valid() const { return value_ != nullptr && value_ != INVALID_HANDLE_VALUE; }

 private:
  HANDLE value_;
};

// Espera uma operação sobreposta com orçamento fixo; cancela ao estourar para
// não deixar o buffer sob escrita do kernel depois do retorno.
bool Await(HANDLE pipe, OVERLAPPED* overlapped, HANDLE event, DWORD* transferred) {
  if (WaitForSingleObject(event, kExchangeTimeoutMs) != WAIT_OBJECT_0) {
    CancelIo(pipe);
    WaitForSingleObject(event, INFINITE);
    return false;
  }
  return GetOverlappedResult(pipe, overlapped, transferred, FALSE) != 0;
}

// Uma única retentativa, e só para pipe ocupado: o servidor atende um
// preenchimento por vez.
HANDLE OpenPipe(const std::wstring& name) {
  HANDLE pipe = CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                            OPEN_EXISTING, FILE_FLAG_OVERLAPPED, nullptr);
  if (pipe != INVALID_HANDLE_VALUE) return pipe;
  if (GetLastError() != ERROR_PIPE_BUSY ||
      !WaitNamedPipeW(name.c_str(), kConnectTimeoutMs)) {
    return INVALID_HANDLE_VALUE;
  }
  return CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                     OPEN_EXISTING, FILE_FLAG_OVERLAPPED, nullptr);
}

bool Exchange(unsigned char op, const std::string& body, std::string* response) {
  if (body.size() + 1 > kMaxMessage) return false;
  const std::wstring name = PipeName();
  if (name.empty()) return false;

  Handle pipe(OpenPipe(name));
  if (!pipe.valid()) {
    Trace("cliente: pipe indisponivel (app fechado?)");
    return false;
  }

  DWORD mode = PIPE_READMODE_MESSAGE;
  if (!SetNamedPipeHandleState(pipe.get(), &mode, nullptr, nullptr)) return false;

  Handle event(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  if (!event.valid()) return false;

  std::vector<unsigned char> request;
  request.reserve(body.size() + 1);
  request.push_back(op);
  request.insert(request.end(), body.begin(), body.end());

  OVERLAPPED write_state{};
  write_state.hEvent = event.get();
  DWORD written = 0;
  if (!WriteFile(pipe.get(), request.data(), static_cast<DWORD>(request.size()),
                 nullptr, &write_state) &&
      GetLastError() != ERROR_IO_PENDING) {
    return false;
  }
  if (!Await(pipe.get(), &write_state, event.get(), &written) ||
      written != request.size()) {
    return false;
  }

  std::vector<unsigned char> buffer(kMaxMessage);
  ResetEvent(event.get());
  OVERLAPPED read_state{};
  read_state.hEvent = event.get();
  DWORD read = 0;
  if (!ReadFile(pipe.get(), buffer.data(), static_cast<DWORD>(buffer.size()), nullptr,
                &read_state) &&
      GetLastError() != ERROR_IO_PENDING) {
    return false;
  }
  if (!Await(pipe.get(), &read_state, event.get(), &read) || read < 1) {
    Trace("cliente: sem resposta do servidor");
    return false;
  }
  if (buffer[0] != kStatusGranted || read < 2) return false;

  response->assign(reinterpret_cast<const char*>(buffer.data() + 1), read - 1);
  return true;
}

}  // namespace

bool SessionClient::Resolve(const std::string& payload, std::string* response) {
  if (response == nullptr) return false;
  Trace("cliente: tentando o app residente");
  const bool granted = Exchange(kOpResolve, payload, response);
  Trace(granted ? "cliente: concedido" : "cliente: recusado ou indisponivel");
  return granted;
}

bool SessionClient::List(const std::string& payload, std::string* response) {
  if (response == nullptr) return false;
  const bool ok = Exchange(kOpList, payload, response);
  Trace(ok ? "cliente: lista recebida" : "cliente: sem lista");
  return ok;
}

bool SessionClient::Pick(const std::string& envelope, std::string* response) {
  if (response == nullptr) return false;
  const bool ok = Exchange(kOpPick, envelope, response);
  Trace(ok ? "cliente: escolha concedida" : "cliente: escolha recusada");
  return ok;
}

}  // namespace vault_session
