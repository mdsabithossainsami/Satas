#include "tray.h"

#include <shellapi.h>
#include <windowsx.h>

#include <string>

#include "resource.h"

namespace {

constexpr wchar_t kWindowClass[] = L"SATAS_TRAY";
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kOpen = 1, kHide = 2;

HWND g_window = nullptr;
void (*g_tell)(int) = nullptr;
UINT g_taskbar_created = 0;
bool g_shown = false;
std::wstring g_tip;
HICON g_icon = nullptr;

NOTIFYICONDATAW Data() {
  NOTIFYICONDATAW d = {};
  d.cbSize = sizeof(d);
  d.hWnd = g_window;
  d.uID = 1;
  return d;
}

void Put() {
  if (g_icon == nullptr) {
    g_icon = static_cast<HICON>(::LoadImageW(
        ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON), 0));
  }
  NOTIFYICONDATAW d = Data();
  d.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  d.uCallbackMessage = kTrayMessage;
  d.hIcon = g_icon;
  wcsncpy_s(d.szTip, g_tip.c_str(), _TRUNCATE);
  const bool added = ::Shell_NotifyIconW(NIM_ADD, &d) != 0;
  // "Add" also says no when the icon is there already (a slow taskbar).
  g_shown = added || ::Shell_NotifyIconW(NIM_MODIFY, &d) != 0;
  if (added) {
    d.uVersion = NOTIFYICON_VERSION_4;
    ::Shell_NotifyIconW(NIM_SETVERSION, &d);
  }
}

void Remove() {
  if (!g_shown) {
    return;
  }
  NOTIFYICONDATAW d = Data();
  ::Shell_NotifyIconW(NIM_DELETE, &d);
  g_shown = false;
}

// Satas shows the window that is open already, or opens one.
void OpenSatas() {
  wchar_t path[1024];
  const DWORD n = ::GetModuleFileNameW(nullptr, path, 1024);
  if (n > 0 && n < 1024) {
    ::ShellExecuteW(nullptr, L"open", path, nullptr, nullptr, SW_SHOWNORMAL);
  }
}

void Menu(int x, int y) {
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  ::AppendMenuW(menu, MF_STRING, kOpen, L"Open Satas");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kHide, L"Hide this icon (Satas goes on)");
  ::SetMenuDefaultItem(menu, kOpen, FALSE);
  ::SetForegroundWindow(g_window);  // or the menu would not close by itself
  const int picked = static_cast<int>(::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, x, y, g_window,
      nullptr));
  ::PostMessageW(g_window, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  if (picked == kOpen) {
    OpenSatas();
  } else if (picked == kHide && g_tell != nullptr) {
    g_tell(kTrayHide);
  }
}

LRESULT CALLBACK TrayProc(HWND hwnd, UINT message, WPARAM wparam,
                          LPARAM lparam) {
  if (message == kTrayMessage) {
    switch (LOWORD(lparam)) {
      case NIN_SELECT:
      case NIN_KEYSELECT:
        OpenSatas();
        break;
      case WM_CONTEXTMENU:
        Menu(GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam));
        break;
    }
    return 0;
  }
  if (message == g_taskbar_created && g_taskbar_created != 0) {
    // Explorer started again: it forgot all icons.
    if (g_shown || !g_tip.empty()) {
      g_shown = false;
      Put();
    }
    return 0;
  }
  if (message == WM_ENDSESSION && wparam && g_tell != nullptr) {
    // Windows may end this process as soon as this returns. Saving needs a
    // moment on this very thread, so the messages go on until the recorder
    // quits by itself; Windows would wait 5 seconds.
    static bool ending = false;
    if (ending) {
      return 0;
    }
    ending = true;
    g_tell(kSessionEnding);
    const ULONGLONG until = ::GetTickCount64() + 3500;
    while (::GetTickCount64() < until) {
      ::MsgWaitForMultipleObjects(0, nullptr, FALSE, 100, QS_ALLINPUT);
      MSG msg;
      while (::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        ::TranslateMessage(&msg);
        ::DispatchMessageW(&msg);
      }
    }
    return 0;
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

}  // namespace

int SatasTrayStart(void (*tell)(int)) {
  if (g_window != nullptr) {
    return 1;
  }
  g_tell = tell;
  WNDCLASSW wc = {};
  wc.lpfnWndProc = TrayProc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.lpszClassName = kWindowClass;
  ::RegisterClassW(&wc);
  // A real (never shown) window: message-only ones hear neither of the two
  // broadcasts above.
  g_window = ::CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kWindowClass,
                               L"Satas", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr,
                               wc.hInstance, nullptr);
  g_taskbar_created = ::RegisterWindowMessageW(L"TaskbarCreated");
  return g_window != nullptr ? 1 : 0;
}

void SatasTrayShow(const wchar_t* tip) {
  if (g_window == nullptr) {
    return;
  }
  if (tip == nullptr) {
    g_tip.clear();
    Remove();
  } else if (!g_shown || g_tip != tip) {
    g_tip = tip;
    if (g_shown) {
      NOTIFYICONDATAW d = Data();
      d.uFlags = NIF_TIP | NIF_SHOWTIP;
      wcsncpy_s(d.szTip, tip, _TRUNCATE);
      if (::Shell_NotifyIconW(NIM_MODIFY, &d)) {
        return;
      }
      g_shown = false;
    }
    Put();
  }
}

int SatasExists(const wchar_t* name) {
  HANDLE mutex = ::OpenMutexW(SYNCHRONIZE, FALSE, name);
  if (mutex == nullptr) {
    return ::GetLastError() == ERROR_ACCESS_DENIED ? 1 : 0;
  }
  ::CloseHandle(mutex);
  return 1;
}
