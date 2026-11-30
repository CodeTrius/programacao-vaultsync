#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
// Distinto do timer do host do navegador (0x5653).
constexpr UINT_PTR kSessionTimer = 0x5654;
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project, BrowserNativeHost* browser_host)
    : project_(project), browser_host_(browser_host) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  if (browser_host_) {
    browser_host_->Attach(flutter_controller_->engine()->messenger(), GetHandle());
  } else {
    // Falhar aqui não impede o app de funcionar: sem servidor, todo
    // preenchimento volta a abrir janela e pedir confirmação.
    session_server_ = std::make_unique<vault_session::SessionServer>();
    if (session_server_->Start(flutter_controller_->engine()->messenger())) {
      SetTimer(GetHandle(), kSessionTimer, 50, nullptr);
    } else {
      session_server_ = nullptr;
    }
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (session_server_) {
    KillTimer(GetHandle(), kSessionTimer);
    session_server_->Stop();
    session_server_ = nullptr;
  }
  if (browser_host_ && flutter_controller_) browser_host_->Cancel();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (browser_host_ && message == WM_TIMER) browser_host_->Tick();
  if (session_server_ && message == WM_TIMER && wparam == kSessionTimer) {
    session_server_->Tick();
  }
  if (browser_host_ && message == WM_CLOSE) browser_host_->Cancel();
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
