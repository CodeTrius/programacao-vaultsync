#include "vault_session_server.h"

#include <sddl.h>

#include <algorithm>
#include <cwctype>

namespace vault_session {
namespace {

// Navegadores cujo processo pode ter lançado um host de mensagens nativas.
const wchar_t* const kBrowsers[] = {L"firefox.exe", L"chrome.exe", L"msedge.exe"};

std::wstring Lowercase(std::wstring value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
  return value;
}

std::wstring FileName(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? path : path.substr(slash + 1);
}

std::wstring OwnImagePath() {
  wchar_t path[MAX_PATH * 2];
  const DWORD length = GetModuleFileNameW(nullptr, path, static_cast<DWORD>(std::size(path)));
  return length == 0 ? std::wstring() : std::wstring(path, length);
}

}  // namespace

SessionServer::~SessionServer() { Stop(); }

bool SessionServer::Start(flutter::BinaryMessenger* messenger) {
  if (state_ != State::kStopped) return true;
  event_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (event_ == nullptr) return false;
  if (!Listen()) {
    CloseHandle(event_);
    event_ = nullptr;
    return false;
  }
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "vaultsync/session_host", &flutter::StandardMethodCodec::GetInstance());
  BeginConnect();
  return true;
}

bool SessionServer::Listen() {
  const std::wstring name = PipeName();
  const std::wstring sid = CurrentUserSid();
  if (name.empty() || sid.empty()) return false;

  // DACL protegida com uma única ACE: só esta conta abre o pipe. Sem herança,
  // para que nada mais amplie o acesso.
  const std::wstring sddl = L"D:P(A;;GA;;;" + sid + L")";
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
          sddl.c_str(), SDDL_REVISION_1, &descriptor, nullptr)) {
    return false;
  }
  SECURITY_ATTRIBUTES attributes{};
  attributes.nLength = sizeof(attributes);
  attributes.lpSecurityDescriptor = descriptor;
  attributes.bInheritHandle = FALSE;

  pipe_ = CreateNamedPipeW(
      name.c_str(), PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE,
      PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
      1, kMaxMessage, kMaxMessage, 0, &attributes);
  LocalFree(descriptor);
  return pipe_ != INVALID_HANDLE_VALUE;
}

void SessionServer::BeginConnect() {
  ResetEvent(event_);
  overlapped_ = {};
  overlapped_.hEvent = event_;
  state_ = State::kConnecting;
  if (ConnectNamedPipe(pipe_, &overlapped_)) return;
  const DWORD error = GetLastError();
  // Cliente que chegou antes do ConnectNamedPipe já está conectado.
  if (error == ERROR_PIPE_CONNECTED) SetEvent(event_);
  else if (error != ERROR_IO_PENDING) Recycle();
}

bool SessionServer::Pending() {
  return event_ != nullptr && WaitForSingleObject(event_, 0) == WAIT_OBJECT_0;
}

void SessionServer::Tick() {
  if (state_ == State::kStopped || state_ == State::kWaitingDart) return;
  if (!Pending()) return;

  DWORD transferred = 0;
  const bool ok = GetOverlappedResult(pipe_, &overlapped_, &transferred, FALSE) != 0;

  switch (state_) {
    case State::kConnecting: {
      if (!ok) {
        Recycle();
        return;
      }
      ResetEvent(event_);
      overlapped_ = {};
      overlapped_.hEvent = event_;
      state_ = State::kReading;
      if (!ReadFile(pipe_, buffer_, static_cast<DWORD>(sizeof(buffer_)), nullptr,
                    &overlapped_) &&
          GetLastError() != ERROR_IO_PENDING) {
        Recycle();
      }
      return;
    }
    case State::kReading: {
      if (!ok || transferred < 1) {
        Recycle();
        return;
      }
      OnMessage(buffer_, transferred);
      return;
    }
    case State::kWriting:
      Recycle();
      return;
    default:
      return;
  }
}

bool SessionServer::CallerIsBrowserHost() {
  ULONG caller = 0;
  if (!GetNamedPipeClientProcessId(pipe_, &caller)) return false;

  // 1) quem pede tem de ser este mesmo executável
  const std::wstring own = Lowercase(OwnImagePath());
  const std::wstring image = Lowercase(ProcessImagePath(caller));
  if (own.empty() || image.empty() || own != image) return false;

  // 2) e ter sido lançado por um navegador
  const std::wstring parent = Lowercase(FileName(ProcessImagePath(ParentProcessId(caller))));
  if (parent.empty()) return false;
  for (const wchar_t* browser : kBrowsers) {
    if (parent == browser) return true;
  }
  return false;
}

void SessionServer::OnMessage(const unsigned char* data, DWORD size) {
  const unsigned char op = data[0];
  const std::string body(reinterpret_cast<const char*>(data + 1), size - 1);

  // A verificação vem antes de qualquer consulta ao cofre.
  if (!CallerIsBrowserHost()) {
    Trace("servidor: chamador recusado");
    Respond(false, {});
    return;
  }
  const char* method = op == kOpResolve ? "resolve"
                     : op == kOpList    ? "list"
                     : op == kOpPick    ? "pick"
                                        : nullptr;
  if (channel_ == nullptr || method == nullptr) {
    Trace("servidor: operacao invalida");
    Respond(false, {});
    return;
  }
  Trace("servidor: chamador aceito, consultando o cofre");

  state_ = State::kWaitingDart;
  const uint64_t generation = generation_;
  auto handler = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [this, generation](const flutter::EncodableValue* value) {
        if (generation != generation_ || state_ != State::kWaitingDart) return;
        const auto* json = value ? std::get_if<std::string>(value) : nullptr;
        if (json == nullptr || json->empty()) {
          Trace("servidor: cofre recusou");
          Respond(false, {});
        } else {
          Trace("servidor: cofre concedeu");
          Respond(true, *json);
        }
      },
      [this, generation](const std::string&, const std::string&, const flutter::EncodableValue*) {
        if (generation == generation_ && state_ == State::kWaitingDart) Respond(false, {});
      },
      [this, generation]() {
        if (generation == generation_ && state_ == State::kWaitingDart) Respond(false, {});
      });
  channel_->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(body),
                         std::move(handler));
}

void SessionServer::Respond(bool granted, const std::string& body) {
  outgoing_.assign(1, static_cast<char>(granted ? kStatusGranted : kStatusDenied));
  if (granted) outgoing_.append(body);
  if (outgoing_.size() > kMaxMessage) {
    Recycle();
    return;
  }
  ResetEvent(event_);
  overlapped_ = {};
  overlapped_.hEvent = event_;
  state_ = State::kWriting;
  if (!WriteFile(pipe_, outgoing_.data(), static_cast<DWORD>(outgoing_.size()), nullptr,
                 &overlapped_) &&
      GetLastError() != ERROR_IO_PENDING) {
    Recycle();
  }
}

void SessionServer::Recycle() {
  // Invalida resultados tardios do Dart antes de reabrir para o próximo.
  generation_++;
  outgoing_.clear();
  SecureZeroMemory(buffer_, sizeof(buffer_));
  if (pipe_ != INVALID_HANDLE_VALUE) {
    CancelIo(pipe_);
    DisconnectNamedPipe(pipe_);
  }
  if (state_ != State::kStopped) BeginConnect();
}

void SessionServer::Stop() {
  generation_++;
  state_ = State::kStopped;
  channel_ = nullptr;
  outgoing_.clear();
  SecureZeroMemory(buffer_, sizeof(buffer_));
  if (pipe_ != INVALID_HANDLE_VALUE) {
    CancelIo(pipe_);
    DisconnectNamedPipe(pipe_);
    CloseHandle(pipe_);
    pipe_ = INVALID_HANDLE_VALUE;
  }
  if (event_ != nullptr) {
    CloseHandle(event_);
    event_ = nullptr;
  }
}

}  // namespace vault_session
