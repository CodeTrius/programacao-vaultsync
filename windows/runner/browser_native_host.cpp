#include "browser_native_host.h"

#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <cstdint>
#include <cstdio>

#include "vault_session_client.h"
#include "vault_session_protocol.h"

namespace {
constexpr char kChromiumOrigin[] = "chrome-extension://hpbedlmfjlacnebchlbdfkeldmnoiamd/";
constexpr char kFirefoxId[] = "vaultsync-browser@local";
constexpr DWORD kMaxRequest = 16 * 1024;
constexpr size_t kMaxResponse = 256 * 1024;
constexpr UINT_PTR kHostTimer = 0x5653;
}

BrowserNativeHost::Invocation BrowserNativeHost::Classify(const std::vector<std::string>& args) {
  if (args.empty()) return Invocation::kDesktop;
  if (args[0].rfind("chrome-extension://", 0) == 0) {
    return args[0] == kChromiumOrigin ? Invocation::kAllowed : Invocation::kRejected;
  }
  // Firefox passes the manifest path followed by the exact add-on ID.
  if (args.size() >= 2 && (args[1] == kFirefoxId ||
      (args[0].size() >= 5 && args[0].substr(args[0].size() - 5) == ".json"))) {
    return args[1] == kFirefoxId ? Invocation::kAllowed : Invocation::kRejected;
  }
  return Invocation::kDesktop;
}

bool BrowserNativeHost::Initialize(const std::vector<std::string>& args) {
  const HANDLE process = GetCurrentProcess();
  if (GetFileType(GetStdHandle(STD_INPUT_HANDLE)) != FILE_TYPE_PIPE ||
      GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) != FILE_TYPE_PIPE ||
      !DuplicateHandle(process, GetStdHandle(STD_INPUT_HANDLE), process, &input_, 0, FALSE, DUPLICATE_SAME_ACCESS) ||
      !DuplicateHandle(process, GetStdHandle(STD_OUTPUT_HANDLE), process, &output_, 0, FALSE, DUPLICATE_SAME_ACCESS)) {
    return false;
  }
  // Flutter/plugin logs must never corrupt the browser protocol or enter its response.
  FILE* discarded = nullptr;
  freopen_s(&discarded, "NUL", "w", stdout);
  const HANDLE null_output = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                                       nullptr, OPEN_EXISTING, 0, nullptr);
  SetStdHandle(STD_OUTPUT_HANDLE, null_output);
  if (Classify(args) != Invocation::kAllowed) {
    WriteFrame(R"({"version":1,"type":"error","code":"unauthorized_extension"})");
    replied_ = true;
    return false;
  }
  caller_ = args[0] == kChromiumOrigin ? "chromium" : "firefox";
  uint32_t length = 0;
  const ULONGLONG read_deadline = GetTickCount64() + 10000;
  if (!ReadExact(&length, sizeof(length), read_deadline) || length == 0 || length > kMaxRequest) {
    Cancel(); return false;
  }
  request_.resize(length);
  if (!ReadExact(request_.data(), length, read_deadline)) { Cancel(); return false; }
  deadline_ = GetTickCount64() + 120000;
  return true;
}

bool BrowserNativeHost::ReadExact(void* data, DWORD size, ULONGLONG deadline) {
  auto* bytes = static_cast<unsigned char*>(data);
  DWORD offset = 0;
  while (offset < size && GetTickCount64() < deadline) {
    DWORD available = 0;
    if (!PeekNamedPipe(input_, nullptr, 0, nullptr, &available, nullptr)) return false;
    if (available == 0) { Sleep(10); continue; }
    DWORD read = 0;
    if (!ReadFile(input_, bytes + offset, std::min(size - offset, available), &read, nullptr) || read == 0) return false;
    offset += read;
  }
  return offset == size;
}

bool BrowserNativeHost::PeerAlive() const {
  DWORD extra = 0;
  // A second frame is not accepted: it cannot change the approved origin/fields.
  return PeekNamedPipe(input_, nullptr, 0, nullptr, &extra, nullptr) && extra == 0;
}

bool BrowserNativeHost::WriteFrame(const std::string& json) {
  if (json.empty() || json.size() > kMaxResponse || output_ == INVALID_HANDLE_VALUE) return false;
  const auto length = static_cast<uint32_t>(json.size());
  DWORD written = 0;
  if (!WriteFile(output_, &length, sizeof(length), &written, nullptr) || written != sizeof(length)) return false;
  DWORD offset = 0;
  while (offset < length) {
    if (!WriteFile(output_, json.data() + offset, length - offset, &written, nullptr) || written == 0) return false;
    offset += written;
  }
  return true;
}

void BrowserNativeHost::Attach(flutter::BinaryMessenger* messenger, HWND window) {
  window_ = window;
  // Best effort: this does not protect against malware in the same Windows account.
  SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE);
  SetTimer(window, kHostTimer, 250, nullptr);
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "vaultsync/browser_request", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "cancel") { result->Success(); Cancel(); return; }
    if (call.method_name() == "residentList") {
      result->Success(flutter::EncodableValue(ResidentCandidates()));
      return;
    }
    if (call.method_name() == "residentPick") {
      const auto* envelope = call.arguments()
          ? std::get_if<std::string>(call.arguments()) : nullptr;
      if (envelope == nullptr || !ResidentPick(*envelope)) {
        result->Error("denied", "Não foi possível preencher.");
      } else {
        result->Success();
        CloseWindow();
      }
      return;
    }
    if (call.method_name() == "focusMainApp") {
      // false quando não há janela principal: o Dart então abre o aplicativo.
      result->Success(flutter::EncodableValue(FocusMainApp()));
      return;
    }
    if (replied_ || GetTickCount64() >= deadline_ || !PeerAlive()) {
      result->Error("expired", "Solicitação encerrada."); Cancel(); return;
    }
    if (call.method_name() == "request" && !claimed_) {
      claimed_ = true;
      result->Success(flutter::EncodableValue(flutter::EncodableMap{
        {flutter::EncodableValue("payload"), flutter::EncodableValue(request_)},
        {flutter::EncodableValue("caller"), flutter::EncodableValue(caller_)},
        {flutter::EncodableValue("remainingMs"), flutter::EncodableValue(static_cast<int64_t>(deadline_ - GetTickCount64()))},
      }));
    } else if (call.method_name() == "complete" && claimed_) {
      const auto* json = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
      if (json == nullptr || json->size() > kMaxResponse || GetForegroundWindow() != window_ || IsIconic(window_)) {
        result->Error("invalid", "Preenchimento cancelado."); Cancel(); return;
      }
      replied_ = true; // Consume before writing; never resend on transport failure.
      if (WriteFrame(*json)) { filled_ = true; result->Success(); }
      else result->Error("disconnected", "O navegador desconectou.");
      CloseWindow();
    } else result->NotImplemented();
  });
}

namespace {
// A janela principal usa a classe padrão do runner Flutter, que qualquer app
// Flutter também usa — por isso o dono precisa ser conferido pelo caminho do
// executável antes de trazer a janela para a frente.
BOOL CALLBACK FindMainWindow(HWND window, LPARAM out) {
  wchar_t name[64];
  if (GetClassNameW(window, name, static_cast<int>(std::size(name))) == 0) return TRUE;
  if (wcscmp(name, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) return TRUE;
  DWORD owner = 0;
  GetWindowThreadProcessId(window, &owner);
  if (owner == 0 || owner == GetCurrentProcessId()) return TRUE;
  if (vault_session::ProcessImagePath(owner) != vault_session::ProcessImagePath(GetCurrentProcessId())) {
    return TRUE;
  }
  *reinterpret_cast<HWND*>(out) = window;
  return FALSE;
}
}  // namespace

bool BrowserNativeHost::FocusMainApp() {
  HWND main = nullptr;
  EnumWindows(FindMainWindow, reinterpret_cast<LPARAM>(&main));
  if (main == nullptr) return false;  // fechado: o Dart cuida de abrir
  DWORD owner = 0;
  GetWindowThreadProcessId(main, &owner);
  // Esta janela está em primeiro plano, então pode ceder o foco à outra.
  AllowSetForegroundWindow(owner);
  ShowWindow(main, IsIconic(main) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(main);
  return true;
}

bool BrowserNativeHost::LooksLikeSaveRequest() const {
  return request_.find("\"type\":\"save\"") != std::string::npos;
}

std::string BrowserNativeHost::ResidentCandidates() const {
  if (request_.empty() || replied_) return {};
  std::string response;
  if (!vault_session::SessionClient::List(request_, &response)) return {};
  return response;
}

bool BrowserNativeHost::ResidentPick(const std::string& envelope) {
  if (replied_) return false;
  std::string response;
  if (!vault_session::SessionClient::Pick(envelope, &response)) return false;
  if (response.empty() || response.size() > kMaxResponse) return false;
  // A credencial saiu do cofre: consumir aqui, como no caminho rápido.
  replied_ = true;
  filled_ = true;
  WriteFrame(response);
  return true;
}

bool BrowserNativeHost::TryResidentSession() {
  if (request_.empty() || replied_) return false;
  std::string response;
  if (!vault_session::SessionClient::Resolve(request_, &response)) return false;
  if (response.empty() || response.size() > kMaxResponse) return false;
  // A credencial já saiu do cofre: consumir aqui e nunca cair no caminho
  // interativo, que abriria uma segunda janela para a mesma solicitação.
  replied_ = true;
  filled_ = true;
  WriteFrame(response);
  request_.clear();
  return true;
}

void BrowserNativeHost::CloseWindow() {
  if (window_ != nullptr && IsWindow(window_)) PostMessage(window_, WM_CLOSE, 0, 0);
}

void BrowserNativeHost::Cancel() {
  if (!replied_) { replied_ = true; WriteFrame(R"({"version":1,"type":"cancelled"})"); }
  request_.clear();
  CloseWindow();
}

void BrowserNativeHost::Tick() {
  shown_ = shown_ || IsWindowVisible(window_);
  if (!replied_ && (GetTickCount64() >= deadline_ || !PeerAlive() ||
      IsIconic(window_) || (shown_ && !IsWindowVisible(window_)))) Cancel();
}

BrowserNativeHost::~BrowserNativeHost() {
  if (window_ != nullptr && IsWindow(window_)) KillTimer(window_, kHostTimer);
  if (input_ != INVALID_HANDLE_VALUE) CloseHandle(input_);
  if (output_ != INVALID_HANDLE_VALUE) CloseHandle(output_);
}
