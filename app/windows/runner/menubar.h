#ifndef RUNNER_MENUBAR_H_
#define RUNNER_MENUBAR_H_

#include <windows.h>

// Satas Bar: a slim menu bar across the top of the main screen (Satas.exe --bar).
// It is registered as an "app bar", like the taskbar, so maximized windows
// start below it. It never takes the keyboard focus, so the app you work in
// stays the active one.

// Height of the bar in logical pixels (at 100% scaling).
constexpr int kSatasBarHeight = 26;

// True when the command line asks for the bar.
bool SatasBarWanted(const wchar_t* command_line);

// Turns the Flutter window into the bar. Called once, right after it is made.
void SatasBarInit(HWND window);

extern "C" {
// Window height in logical pixels: the bar alone, or the bar plus an open menu.
__declspec(dllexport) void SatasBarSize(int logical_height);
// 1: blurred see-through background (bar only), 0: fully clear (menu open).
__declspec(dllexport) void SatasBarEffect(int blur, unsigned int abgr);
// The window you work in: "hwnd\tapp name\twindow title\texe path".
__declspec(dllexport) int SatasBarFront(wchar_t* out, int out_len);
// 1 minimize, 2 maximize or restore, 3 close, 4 bring to front.
__declspec(dllexport) void SatasBarWindow(long long hwnd, int command);
// Main speaker volume 0..1. A value below 0 only reads it.
__declspec(dllexport) float SatasBarVolume(float set);
// -1 reads, 0 / 1 sets. Returns 1 when muted.
__declspec(dllexport) int SatasBarMute(int set);
// Tells Windows and apps that light / dark mode changed.
__declspec(dllexport) int SatasBarMicMute(int set);
// The microphone: -1 only reads (-1 back: there is none), 0 on, 1 muted.
__declspec(dllexport) void SatasBarThemeChanged();
// 1 when a full-screen app (video, game) covers the bar's screen.
__declspec(dllexport) int SatasBarFullScreen();
}

#endif  // RUNNER_MENUBAR_H_
