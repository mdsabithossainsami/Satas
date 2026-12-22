#include "menubar.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <shellapi.h>

#include <string>

bool g_satas_bar_mode = false;

namespace {

HWND g_bar = nullptr;
UINT g_callback = 0;
RECT g_rect = {};          // the screen strip the bar owns
int g_logical_height = kSatasBarHeight;
bool g_full_screen = false;
std::wstring g_last_front;  // the app last seen in front (kept while you click the bar)
const UINT kResizeMessage = WM_APP + 0x51;

int Dpi() {
  UINT dpi = g_bar ? GetDpiForWindow(g_bar) : 96;
  return dpi ? static_cast<int>(dpi) : 96;
}

int Px(int logical) { return MulDiv(logical, Dpi(), 96); }

// Asks Windows for the top strip of the main screen and keeps it for the bar.
void PlaceAppBar() {
  if (!g_bar) return;
  HMONITOR mon = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO mi = {sizeof(mi)};
  GetMonitorInfo(mon, &mi);
  APPBARDATA abd = {sizeof(abd)};
  abd.hWnd = g_bar;
  abd.uEdge = ABE_TOP;
  abd.rc = mi.rcMonitor;
  abd.rc.bottom = abd.rc.top + Px(kSatasBarHeight);
  SHAppBarMessage(ABM_QUERYPOS, &abd);
  abd.rc.bottom = abd.rc.top + Px(kSatasBarHeight);
  SHAppBarMessage(ABM_SETPOS, &abd);
  g_rect = abd.rc;
}

void Move() {
  if (!g_bar) return;
  SetWindowPos(g_bar, g_full_screen ? HWND_BOTTOM : HWND_TOPMOST, g_rect.left,
               g_rect.top, g_rect.right - g_rect.left, Px(g_logical_height),
               SWP_NOACTIVATE);
}

LRESULT CALLBACK BarProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
                         UINT_PTR, DWORD_PTR) {
  if (msg == g_callback && g_callback != 0) {
    if (wp == ABN_POSCHANGED) {
      PlaceAppBar();
      Move();
    } else if (wp == ABN_FULLSCREENAPP) {
      g_full_screen = lp != 0;
      ShowWindow(hwnd, g_full_screen ? SW_HIDE : SW_SHOWNOACTIVATE);
      Move();
    }
    return 0;
  }
  switch (msg) {
    case kResizeMessage: {
      int h = static_cast<int>(wp);
      g_logical_height = h < kSatasBarHeight ? kSatasBarHeight : h;
      Move();
      return 0;
    }
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_DPICHANGED:
    case WM_DISPLAYCHANGE:
    case WM_SETTINGCHANGE:
      if (msg != WM_SETTINGCHANGE || wp == SPI_SETWORKAREA) {
        PlaceAppBar();
        Move();
        if (msg == WM_DPICHANGED) return 0;
      }
      break;
    case WM_DESTROY: {
      APPBARDATA abd = {sizeof(abd)};
      abd.hWnd = hwnd;
      SHAppBarMessage(ABM_REMOVE, &abd);
      g_bar = nullptr;
      break;
    }
  }
  return DefSubclassProc(hwnd, msg, wp, lp);
}

void SetAccent(int state, DWORD color) {
  struct AccentPolicy {
    int state;
    DWORD flags;
    DWORD color;
    DWORD animation;
  };
  struct CompositionData {
    int attribute;
    PVOID data;
    SIZE_T size;
  };
  using Fn = BOOL(WINAPI*)(HWND, CompositionData*);
  static Fn fn = reinterpret_cast<Fn>(
      GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetWindowCompositionAttribute"));
  if (!fn || !g_bar) return;
  AccentPolicy accent = {state, 2, color, 0};
  CompositionData data = {19 /* WCA_ACCENT_POLICY */, &accent, sizeof(accent)};
  fn(g_bar, &data);
}

std::wstring Describe(const std::wstring& path) {
  DWORD ignored = 0;
  DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
  if (size) {
    std::wstring buf(size / sizeof(wchar_t) + 1, L'\0');
    if (GetFileVersionInfoW(path.c_str(), 0, size, buf.data())) {
      struct Lang {
        WORD lang;
        WORD page;
      }* langs = nullptr;
      UINT len = 0;
      if (VerQueryValueW(buf.data(), L"\\VarFileInfo\\Translation",
                         reinterpret_cast<LPVOID*>(&langs), &len) &&
          len >= sizeof(Lang)) {
        wchar_t key[64];
        swprintf_s(key, L"\\StringFileInfo\\%04x%04x\\FileDescription",
                   langs[0].lang, langs[0].page);
        wchar_t* text = nullptr;
        UINT tlen = 0;
        if (VerQueryValueW(buf.data(), key, reinterpret_cast<LPVOID*>(&text),
                           &tlen) &&
            tlen > 1 && text && text[0]) {
          return text;
        }
      }
    }
  }
  size_t slash = path.find_last_of(L"\\/");
  std::wstring name = slash == std::wstring::npos ? path : path.substr(slash + 1);
  if (name.size() > 4 && _wcsicmp(name.c_str() + name.size() - 4, L".exe") == 0) {
    name.resize(name.size() - 4);
  }
  if (!name.empty()) name[0] = towupper(name[0]);
  return name;
}

IAudioEndpointVolume* Speaker(EDataFlow flow = eRender) {
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  IMMDeviceEnumerator* e = nullptr;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              IID_PPV_ARGS(&e)))) {
    return nullptr;
  }
  IMMDevice* d = nullptr;
  IAudioEndpointVolume* v = nullptr;
  if (SUCCEEDED(e->GetDefaultAudioEndpoint(flow, eConsole, &d))) {
    d->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr,
                reinterpret_cast<void**>(&v));
    d->Release();
  }
  e->Release();
  return v;
}

}  // namespace

bool SatasBarWanted(const wchar_t* command_line) {
  return command_line && wcsstr(command_line, L"--bar") != nullptr;
}

void SatasBarInit(HWND window) {
  g_bar = window;
  g_satas_bar_mode = true;
  SetWindowLongPtr(window, GWL_STYLE, WS_POPUP | WS_CLIPCHILDREN);
  SetWindowLongPtr(window, GWL_EXSTYLE,
                   WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE);
  MARGINS margins = {-1, -1, -1, -1};
  DwmExtendFrameIntoClientArea(window, &margins);
  DWORD no_border = 0xFFFFFFFE;  // DWMWA_COLOR_NONE
  DwmSetWindowAttribute(window, 34 /* DWMWA_BORDER_COLOR */, &no_border, sizeof(no_border));
  int square = 1;  // DWMWCP_DONOTROUND
  DwmSetWindowAttribute(window, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, &square, sizeof(square));
  SetWindowSubclass(window, BarProc, 1, 0);
  g_callback = RegisterWindowMessageW(L"SatasBarAppBar");
  APPBARDATA abd = {sizeof(abd)};
  abd.hWnd = window;
  abd.uCallbackMessage = g_callback;
  SHAppBarMessage(ABM_NEW, &abd);
  PlaceAppBar();
  SetWindowPos(window, HWND_TOPMOST, g_rect.left, g_rect.top,
               g_rect.right - g_rect.left, Px(g_logical_height),
               SWP_NOACTIVATE | SWP_FRAMECHANGED);
  SetAccent(4, 0x52201C1C);
}

void SatasBarSize(int logical_height) {
  // Resizing straight away from Dart would make Flutter draw inside its own frame,
  // so the window is moved a moment later from the message loop.
  if (g_bar) PostMessage(g_bar, kResizeMessage, static_cast<WPARAM>(logical_height), 0);
}

void SatasBarEffect(int blur, unsigned int abgr) {
  // 4 = acrylic blur behind, 2 = plain colour (fully clear when abgr is 0).
  SetAccent(blur ? 4 : 2, abgr);
}

int SatasBarFront(wchar_t* out, int out_len) {
  HWND h = GetForegroundWindow();
  wchar_t cls[96] = {};
  if (h) GetClassNameW(h, cls, 95);
  std::wstring text;
  if (!h || h == g_bar || GetAncestor(h, GA_ROOT) == g_bar) {
    text = g_last_front;
  } else if (!wcscmp(cls, L"Progman") || !wcscmp(cls, L"WorkerW")) {
    text = L"0\tDesktop\t\t";
  } else if (!wcscmp(cls, L"Shell_TrayWnd") || !wcscmp(cls, L"Shell_SecondaryTrayWnd") ||
             !wcscmp(cls, L"Windows.UI.Core.CoreWindow") || !wcscmp(cls, L"XamlExplorerHostIslandWindow")) {
    text = g_last_front;  // taskbar, Start or a flyout: keep the app that was in front
  } else {
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    std::wstring path;
    HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (p) {
      wchar_t buf[MAX_PATH * 2];
      DWORD n = MAX_PATH * 2;
      if (QueryFullProcessImageNameW(p, 0, buf, &n)) path.assign(buf, n);
      CloseHandle(p);
    }
    wchar_t title[256] = {};
    GetWindowTextW(h, title, 255);
    std::wstring name = path.empty() ? L"" : Describe(path);
    if (path.find(L"ApplicationFrameHost") != std::wstring::npos && title[0]) name = title;
    if (path.find(L"explorer.exe") != std::wstring::npos) name = L"File Explorer";
    for (auto& c : name) if (c == L'\t') c = L' ';
    for (auto& c : title) if (c == L'\t') c = L' ';
    text = std::to_wstring(reinterpret_cast<long long>(h)) + L"\t" + name + L"\t" + title + L"\t" + path;
    g_last_front = text;
  }
  if (text.empty()) text = L"0\tDesktop\t\t";
  wcsncpy_s(out, out_len, text.c_str(), _TRUNCATE);
  return static_cast<int>(text.size());
}

void SatasBarWindow(long long hwnd, int command) {
  HWND h = reinterpret_cast<HWND>(hwnd);
  if (!IsWindow(h)) return;
  switch (command) {
    case 1:
      ShowWindowAsync(h, SW_MINIMIZE);
      break;
    case 2:
      ShowWindowAsync(h, IsZoomed(h) ? SW_RESTORE : SW_MAXIMIZE);
      break;
    case 3:
      PostMessageW(h, WM_CLOSE, 0, 0);
      break;
    case 4:
      if (IsIconic(h)) ShowWindowAsync(h, SW_RESTORE);
      SetForegroundWindow(h);
      break;
  }
}

float SatasBarVolume(float set) {
  IAudioEndpointVolume* v = Speaker();
  if (!v) return -1;
  if (set >= 0) v->SetMasterVolumeLevelScalar(set > 1 ? 1 : set, nullptr);
  float level = -1;
  v->GetMasterVolumeLevelScalar(&level);
  v->Release();
  return level;
}

int SatasBarMute(int set) {
  IAudioEndpointVolume* v = Speaker();
  if (!v) return -1;
  if (set == 0 || set == 1) v->SetMute(set, nullptr);
  BOOL muted = FALSE;
  v->GetMute(&muted);
  v->Release();
  return muted ? 1 : 0;
}

int SatasBarMicMute(int set) {
  IAudioEndpointVolume* v = Speaker(eCapture);
  if (!v) return -1;
  if (set == 0 || set == 1) v->SetMute(set, nullptr);
  BOOL muted = FALSE;
  v->GetMute(&muted);
  v->Release();
  return muted ? 1 : 0;
}

void SatasBarThemeChanged() {

  SendMessageTimeoutW(HWND_BROADCAST, WM_SETTINGCHANGE, 0,
                      reinterpret_cast<LPARAM>(L"ImmersiveColorSet"),
                      SMTO_ABORTIFHUNG, 300, nullptr);
}

int SatasBarFullScreen() { return g_full_screen ? 1 : 0; }
