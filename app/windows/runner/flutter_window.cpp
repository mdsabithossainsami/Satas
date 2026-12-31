#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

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
  HWND view = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(view);

  if (IsShownAtOnce()) {
    // Until the first picture is ready a cover with the icon of Satas lies on the empty view.
    // (Hiding the view instead does not work: a hidden view draws nothing, so the first picture never comes.)
    const HINSTANCE self = ::GetModuleHandle(nullptr);
    const int size = ::MulDiv(96, ::GetDpiForWindow(GetHandle()), 96);
    HWND cover = ::CreateWindowEx(0, L"STATIC", nullptr, WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS | SS_ICON | SS_CENTERIMAGE, 0, 0,
                                  frame.right - frame.left, frame.bottom - frame.top, GetHandle(), nullptr, self, nullptr);
    HANDLE icon = ::LoadImage(self, MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON, size, size, 0);
    ::SendMessage(cover, STM_SETICON, reinterpret_cast<WPARAM>(icon), 0);
    ::SetWindowLongPtr(view, GWL_STYLE, ::GetWindowLongPtr(view, GWL_STYLE) | WS_CLIPSIBLINGS);
    ::SetWindowPos(cover, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    ::UpdateWindow(cover);
    flutter_controller_->engine()->SetNextFrameCallback([cover, icon]() {
      ::DestroyWindow(cover);
      ::DestroyIcon(static_cast<HICON>(icon));
    });
    // In case that picture came before the line above.
    flutter_controller_->ForceRedraw();
  }

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
