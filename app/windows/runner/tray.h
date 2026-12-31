#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <windows.h>

// The recorder's icon near the clock, and word from Windows that it is about to
// turn off, so that nothing counted in the last seconds is lost.

enum SatasTrayWord : int {
  kTrayHide = 1,       // "Hide this icon" was chosen
  kSessionEnding = 2,  // sign-out, restart or shut down: save and quit now
};

extern "C" {
// Call once, on the thread that runs the message loop. |tell| may be called on
// that thread at any time and must return at once.
__declspec(dllexport) int SatasTrayStart(void (*tell)(int));
// Shows the icon with this text, or takes it away (null). Calling it again with
// the same text costs nothing, and brings back an icon that Windows refused.
__declspec(dllexport) void SatasTrayShow(const wchar_t* tip);
// Whether a mutex with this name exists (see SatasOnly).
__declspec(dllexport) int SatasExists(const wchar_t* name);
}

#endif  // RUNNER_TRAY_H_
