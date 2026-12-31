#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

// The program file of a process, or an empty text.
std::wstring ProgramOf(DWORD pid) {
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return L"";
  wchar_t path[1024];
  DWORD size = 1024;
  const bool ok = QueryFullProcessImageNameW(process, 0, path, &size) != 0;
  CloseHandle(process);
  return ok ? std::wstring(path, size) : L"";
}

struct Search {
  std::wstring program;
  HWND found;
};

BOOL CALLBACK Look(HWND window, LPARAM param) {
  auto* search = reinterpret_cast<Search*>(param);
  // The recorder has a hidden window of the same kind; only the real one carries this mark.
  if (!GetPropW(window, kSatasMainWindow)) return TRUE;
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  if (pid == GetCurrentProcessId() ||
      _wcsicmp(ProgramOf(pid).c_str(), search->program.c_str()) != 0) {
    return TRUE;
  }
  search->found = window;
  return FALSE;
}

// Satas is open already: its window comes to the front instead of a second one.
bool ShowOpenWindow(const std::wstring& program) {
  Search search = {program, nullptr};
  EnumWindows(Look, reinterpret_cast<LPARAM>(&search));
  if (!search.found || IsHungAppWindow(search.found)) return false;
  DWORD pid = 0;
  GetWindowThreadProcessId(search.found, &pid);
  AllowSetForegroundWindow(pid);
  if (IsIconic(search.found)) ShowWindow(search.found, SW_RESTORE);
  BringToFront(search.found);
  return true;
}

// One window per copy of the program. False: another copy showed its window, this one can go.
bool FirstWindow() {
  const std::wstring program = ProgramOf(GetCurrentProcessId());
  if (program.empty()) return true;
  unsigned long long hash = 1469598103934665603ULL;
  for (wchar_t c : program) {
    hash = (hash ^ static_cast<unsigned long long>(towlower(c))) * 1099511628211ULL;
  }
  // Kept until this process ends.
  HANDLE mutex = CreateMutexW(
      nullptr, FALSE, (L"Local\\SatasWindow-" + std::to_wstring(hash)).c_str());
  if (!mutex) return true;
  // The other one may still be starting (a double click) or just closing, so look for up to six seconds.
  for (int i = 0; i < 60; i++) {
    const DWORD got = WaitForSingleObject(mutex, 100);
    if (got == WAIT_OBJECT_0 || got == WAIT_ABANDONED) return true;
    if (ShowOpenWindow(program)) return false;
  }
  return true;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // "--tracker", "--record" and the like work without a window.
  bool background = false;
  for (const auto& argument : command_line_arguments) {
    if (argument.rfind("--", 0) == 0) background = true;
  }
  if (!background && !FirstWindow()) return EXIT_SUCCESS;

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  window.SetShowAtOnce(!background);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1320, 860);
  if (!window.Create(L"Satas", origin, size)) {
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
