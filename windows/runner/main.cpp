#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "app_links/app_links_plugin_c_api.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kVaultSyncProtocol[] = L"com.vaultsync.app";

void SetRegistryString(const std::wstring& key,
                       const wchar_t* value_name,
                       const std::wstring& value) {
  ::RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), value_name, REG_SZ,
                    value.c_str(),
                    static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
}

void RegisterVaultSyncProtocol() {
  wchar_t executable[MAX_PATH] = {};
  const DWORD length = ::GetModuleFileNameW(nullptr, executable, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return;
  }

  const std::wstring protocol_key =
      std::wstring(L"Software\\Classes\\") + kVaultSyncProtocol;
  SetRegistryString(protocol_key, nullptr, L"URL:VaultSync Protocol");
  SetRegistryString(protocol_key, L"URL Protocol", L"");
  SetRegistryString(protocol_key + L"\\shell\\open\\command", nullptr,
                    L"\"" + std::wstring(executable) + L"\" \"%1\"");
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  auto command_line_arguments = GetCommandLineArguments();
  const auto invocation = BrowserNativeHost::Classify(command_line_arguments);
  const bool browser_mode = invocation != BrowserNativeHost::Invocation::kDesktop;
  std::unique_ptr<BrowserNativeHost> browser_host;
  if (browser_mode) {
    browser_host = std::make_unique<BrowserNativeHost>();
    if (!browser_host->Initialize(command_line_arguments)) return EXIT_FAILURE;
    // Caminho rápido: com o VaultSync aberto, destravado e o site já aprovado
    // nesta sessão, a resposta sai aqui — sem engine Flutter e sem janela.
    if (browser_host->TryResidentSession()) {
      // Um salvamento aceito espera confirmação na janela principal; traga-a
      // para a frente, senão o pedido fica esquecido atrás do navegador.
      if (browser_host->LooksLikeSaveRequest()) browser_host->FocusMainApp();
      return EXIT_SUCCESS;
    }
    // Salvamento recusado não tem janela: sem cofre destravado não há o que
    // confirmar, e abrir a tela de preenchimento só confundiria.
    if (browser_host->LooksLikeSaveRequest()) {
      browser_host->Cancel();
      return EXIT_SUCCESS;
    }
    Win32Window::UseBrowserWindowClass();
  } else RegisterVaultSyncProtocol();

  // Encaminha o callback para o VaultSync já aberto e encerra esta instância.
  if (!browser_mode && SendAppLinkToInstance()) {
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!browser_mode && !::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  if (browser_mode) project.set_dart_entrypoint("browserAutofillMain");
  else project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, browser_host.get());
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(browser_mode ? 720 : 1280, browser_mode ? 860 : 720);
  if (!window.Create(browser_mode ? L"VaultSync - Preenchimento no navegador" : L"VaultSync", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
