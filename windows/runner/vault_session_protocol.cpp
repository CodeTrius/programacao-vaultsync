#include "vault_session_protocol.h"

#include <sddl.h>
#include <tlhelp32.h>

#include <vector>

namespace vault_session {

std::wstring CurrentUserSid() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return {};
  DWORD size = 0;
  GetTokenInformation(token, TokenUser, nullptr, 0, &size);
  if (size == 0) {
    CloseHandle(token);
    return {};
  }
  std::vector<unsigned char> buffer(size);
  std::wstring value;
  if (GetTokenInformation(token, TokenUser, buffer.data(), size, &size)) {
    auto* user = reinterpret_cast<TOKEN_USER*>(buffer.data());
    LPWSTR sid = nullptr;
    if (ConvertSidToStringSidW(user->User.Sid, &sid)) {
      value.assign(sid);
      LocalFree(sid);
    }
  }
  CloseHandle(token);
  return value;
}

std::wstring PipeName() {
  const std::wstring sid = CurrentUserSid();
  if (sid.empty()) return {};
  return std::wstring(L"\\\\.\\pipe\\vaultsync.session.") + sid;
}

std::wstring ProcessImagePath(DWORD process_id) {
  if (process_id == 0) return {};
  const HANDLE process =
      OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (process == nullptr) return {};
  wchar_t path[MAX_PATH * 2];
  DWORD length = static_cast<DWORD>(std::size(path));
  const bool ok = QueryFullProcessImageNameW(process, 0, path, &length) != 0;
  CloseHandle(process);
  return ok ? std::wstring(path, length) : std::wstring();
}

void Trace(const char* stage) {
  wchar_t path[MAX_PATH * 2];
  const DWORD length = GetEnvironmentVariableW(L"VAULTSYNC_SESSION_LOG", path,
                                               static_cast<DWORD>(std::size(path)));
  if (length == 0 || length >= std::size(path)) return;
  const HANDLE file = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                                  nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  char line[256];
  const int written = wsprintfA(line, "[%lu] %s\r\n", GetCurrentProcessId(), stage);
  if (written > 0) {
    DWORD ignored = 0;
    WriteFile(file, line, static_cast<DWORD>(written), &ignored, nullptr);
  }
  CloseHandle(file);
}

DWORD ParentProcessId(DWORD process_id) {
  const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return 0;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  DWORD parent = 0;
  if (Process32FirstW(snapshot, &entry)) {
    do {
      if (entry.th32ProcessID == process_id) {
        parent = entry.th32ParentProcessID;
        break;
      }
    } while (Process32NextW(snapshot, &entry));
  }
  CloseHandle(snapshot);
  return parent;
}

}  // namespace vault_session
