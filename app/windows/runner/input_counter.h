#ifndef RUNNER_INPUT_COUNTER_H_
#define RUNNER_INPUT_COUNTER_H_

#include <windows.h>

// Counts key presses and mouse clicks per device (laptop keyboard, external
// keyboard, mouse, touchpad), and how often each key was pressed. Only totals
// are kept: never the order, the time of a press, or what was typed.
//
// The background recorder (Satas.exe --tracker) counts; the window reads the
// same numbers through shared memory.

#define SATAS_MAX_DEVICES 24
#define SATAS_KEYS 256

enum SatasDeviceKind : DWORD {
  kLaptopKeyboard = 1,
  kExternalKeyboard = 2,
  kMouse = 3,
  kTouchpad = 4,
  kSoftwareKeyboard = 5,
};

// Mirrored by lib/win/clicks.dart: keep the sizes in step.
struct SatasDevice {
  wchar_t name[128];  // 0
  DWORD kind;         // 256
  DWORD reserved;     // 260
  // keyboards: [0] keys.
  // mice: left, right, middle, 4th button, wheel steps, 5th button,
  //   then touchpads only: left pressed, left tapped, right pressed, right
  //   tapped.
  LONG64 counts[12];  // 264
  // By place on the keyboard: scan code, +128 for the extended keys.
  LONG keys[SATAS_KEYS];  // 360
};                        // 1384

struct SatasInputCounts {
  DWORD magic;         // 0
  DWORD running;       // 4
  LONG64 session;      // 8, when counting started
  DWORD device_count;  // 16
  DWORD reserved;      // 20
  SatasDevice devices[SATAS_MAX_DEVICES];  // 24
};

static_assert(sizeof(SatasDevice) == 1384, "clicks.dart reads these offsets");

extern "C" {
// Returns 1 when this process is the only one with that name (and stays so
// until it ends), 0 when another one runs.
__declspec(dllexport) int SatasOnly(const wchar_t* name);
// Starts counting in this process. Call once, on the thread that runs the
// message loop. Returns 1 when it worked.
__declspec(dllexport) int SatasInputStart(const wchar_t* map_name);
__declspec(dllexport) void SatasInputStop();
// The shared numbers, or null when no recorder runs. Good until the next call.
__declspec(dllexport) const SatasInputCounts* SatasInputView(
    const wchar_t* map_name);
}

#endif  // RUNNER_INPUT_COUNTER_H_
