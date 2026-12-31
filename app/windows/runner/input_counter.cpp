#include "input_counter.h"

#include <hidsdi.h>

#include <cwchar>
#include <string>
#include <vector>

namespace {

constexpr DWORD kMagic = 0x53415432;  // "SAT2"
constexpr wchar_t kWindowClass[] = L"SATAS_INPUT_COUNTER";

// Windows says when these change.
constexpr GUID kBrightness = {
    0x8ffee2c6, 0x2d01, 0x46be, {0xad, 0xb9, 0x39, 0x8a, 0xdd, 0xc5, 0xb4, 0xff}};
constexpr GUID kDisplayState = {
    0x6fe69556, 0x704a, 0x47a0, {0x8f, 0x24, 0xc2, 0x8d, 0x93, 0x6f, 0xda, 0x47}};
constexpr GUID kAcDc = {
    0x5d3e9a59, 0xe9d5, 0x4b00, {0xa6, 0xbd, 0xff, 0x34, 0xff, 0x51, 0x65, 0x48}};
HPOWERNOTIFY g_notify[3] = {};

HANDLE g_map = nullptr;
SatasInputCounts* g_write = nullptr;
const SatasInputCounts* g_read = nullptr;
HWND g_window = nullptr;

// Keys held down right now, so a held key counts once instead of repeating.
// In memory only.
bool g_down[SATAS_MAX_DEVICES][SATAS_KEYS] = {};
// When it was last heard. A held key repeats all the time (the first time after
// at most a second); after a longer silence it was let go where nobody could
// see it, like Win+L on the lock screen, and this is a new press.
DWORD g_heard[SATAS_MAX_DEVICES][SATAS_KEYS] = {};
constexpr DWORD kStillHeld = 1200;

// Precision touchpads report fingers and the physical button themselves; the
// click that follows comes as a mouse event without a device. Putting the two
// together tells a real press from a tap.
struct Pad {
  HANDLE handle;
  USHORT page = 0, usage = 0;      // what kind of HID device it is
  int slot = -1;                   // special keys: the keyboard they sit on
  std::vector<USAGE> held;         // special keys down right now
  std::vector<BYTE> preparsed;
};
std::vector<Pad> g_pads;
bool g_pad_down = false;
ULONGLONG g_pad_changed = 0;

struct Known {
  HANDLE handle;
  DWORD type;
  int slot;
};
std::vector<Known> g_known;

std::wstring DeviceName(HANDLE device) {
  UINT size = 0;
  ::GetRawInputDeviceInfoW(device, RIDI_DEVICENAME, nullptr, &size);
  if (size == 0 || size > 2048) {
    return L"";
  }
  std::wstring name(size + 1, L'\0');
  if (::GetRawInputDeviceInfoW(device, RIDI_DEVICENAME, &name[0], &size) ==
      static_cast<UINT>(-1)) {
    return L"";
  }
  name.resize(std::wcslen(name.c_str()));
  return name;
}

// "\\?\HID#ELAN06FA&Col01#5&30..." -> "HID#ELAN06FA"
std::wstring HardwareId(const std::wstring& name) {
  size_t start = name.find(L"HID#");
  if (start == std::wstring::npos) {
    return L"";
  }
  size_t end = name.find_first_of(L"&#", start + 4);
  // Keep VID and PID of USB devices: "HID#VID_046D&PID_C52B".
  if (name.compare(start + 4, 4, L"VID_") == 0 && end != std::wstring::npos) {
    end = name.find_first_of(L"&#", end + 1);
  }
  return name.substr(start, end == std::wstring::npos ? end : end - start);
}

// True when the same hardware also reports itself as a precision touchpad.
bool IsTouchpad(const std::wstring& mouse_name) {
  std::wstring id = HardwareId(mouse_name);
  if (id.empty()) {
    return false;
  }
  UINT count = 0;
  ::GetRawInputDeviceList(nullptr, &count, sizeof(RAWINPUTDEVICELIST));
  std::vector<RAWINPUTDEVICELIST> list(count);
  UINT got = ::GetRawInputDeviceList(list.data(), &count,
                                     sizeof(RAWINPUTDEVICELIST));
  if (got == static_cast<UINT>(-1)) {
    return false;
  }
  for (UINT i = 0; i < got; i++) {
    if (list[i].dwType != RIM_TYPEHID) {
      continue;
    }
    RID_DEVICE_INFO info = {};
    info.cbSize = sizeof(info);
    UINT size = sizeof(info);
    if (::GetRawInputDeviceInfoW(list[i].hDevice, RIDI_DEVICEINFO, &info,
                                 &size) == static_cast<UINT>(-1)) {
      continue;
    }
    if (info.hid.usUsagePage == 0x0D && info.hid.usUsage == 0x05 &&
        HardwareId(DeviceName(list[i].hDevice)) == id) {
      return true;
    }
  }
  return false;
}

int SlotFor(HANDLE device, DWORD type) {
  for (const Known& k : g_known) {
    if (k.handle == device && k.type == type) {
      return k.slot;
    }
  }
  std::wstring name;
  DWORD kind;
  if (device == nullptr) {
    // Windows gives no device for precision touchpads, and none for keys that
    // a program or the on-screen keyboard types.
    name = type == RIM_TYPEMOUSE ? L"touchpad" : L"software";
    kind = type == RIM_TYPEMOUSE ? kTouchpad : kSoftwareKeyboard;
  } else {
    name = DeviceName(device);
    if (name.empty()) {
      name = type == RIM_TYPEMOUSE ? L"mouse" : L"keyboard";
    }
    if (type == RIM_TYPEMOUSE) {
      kind = IsTouchpad(name) ? kTouchpad : kMouse;
      if (kind == kTouchpad) {
        name = L"touchpad";
      }
    } else {
      kind = name.find(L"ACPI#") != std::wstring::npos ? kLaptopKeyboard
                                                       : kExternalKeyboard;
    }
  }
  name = name.substr(0, 127);
  int slot = -1;
  for (DWORD i = 0; i < g_write->device_count; i++) {
    if (name == g_write->devices[i].name && kind == g_write->devices[i].kind) {
      slot = static_cast<int>(i);
    }
  }
  if (slot < 0 && g_write->device_count < SATAS_MAX_DEVICES) {
    slot = static_cast<int>(g_write->device_count);
    SatasDevice& d = g_write->devices[slot];
    wcsncpy_s(d.name, name.c_str(), _TRUNCATE);
    d.kind = kind;
    g_write->device_count++;
  }
  g_known.push_back({device, type, slot});
  return slot;
}

void Add(int slot, int index, LONG64 by = 1) {
  ::InterlockedExchangeAdd64(&g_write->devices[slot].counts[index], by);
}

// The keyboard built into the laptop, or the one with this hardware id.
int KeyboardSlot(const std::wstring& id) {
  UINT count = 0;
  ::GetRawInputDeviceList(nullptr, &count, sizeof(RAWINPUTDEVICELIST));
  std::vector<RAWINPUTDEVICELIST> list(count);
  UINT got = ::GetRawInputDeviceList(list.data(), &count,
                                     sizeof(RAWINPUTDEVICELIST));
  if (got == static_cast<UINT>(-1)) {
    return -1;
  }
  for (UINT i = 0; i < got; i++) {
    if (list[i].dwType != RIM_TYPEKEYBOARD) {
      continue;
    }
    std::wstring name = DeviceName(list[i].hDevice);
    if (id.empty() ? name.find(L"ACPI#") != std::wstring::npos
                   : HardwareId(name) == id) {
      return SlotFor(list[i].hDevice, RIM_TYPEKEYBOARD);
    }
  }
  return -1;
}

// Brightness, volume, play and the like: keys that are no ordinary keys. They
// get the scan code the same key has on keyboards that do send one; the ones
// that never have one get 0xF0 and up.
int SpecialCode(USHORT page, USAGE usage) {
  if (page == 0x01) {
    if (usage == 0xC6) return 0xF2;                   // airplane mode
    if (usage == 0x81 || usage == 0x82) return 0xDF;  // sleep, power
    return 0;
  }
  switch (usage) {
    case 0x70: return 0xF0;   // brightness down
    case 0x6F: return 0xF1;   // brightness up
    case 0x79: case 0x7A: case 0x7C: return 0xF4;  // keyboard light
    case 0xE2: return 0xA0;   // mute
    case 0xEA: return 0xAE;   // volume down
    case 0xE9: return 0xB0;   // volume up
    case 0xCD: case 0xB0: case 0xB1: return 0xA2;  // play / pause
    case 0xB5: return 0x99;   // next
    case 0xB6: return 0x90;   // previous
    case 0xB7: return 0xA4;   // stop
    case 0x183: return 0xED;  // media player
    case 0x18A: return 0xEC;  // mail
    case 0x192: return 0xA1;  // calculator
    case 0x194: return 0xEB;  // my PC
    case 0x221: return 0xE5;  // search
    case 0x223: return 0xB2;  // browser home
    case 0x224: return 0xEA;  // back
    case 0x225: return 0xE9;  // forward
    case 0x227: return 0xE7;  // refresh
    case 0x22A: return 0xE6;  // favourites
    case 0x29D: return 0xF5;  // language / globe
    default: return usage == 0 ? 0 : 0xF6;
  }
}

ULONGLONG g_special_at[SATAS_KEYS] = {};

void CountKey(int slot, int code) {
  if (slot < 0) {
    return;
  }
  Add(slot, 0);
  ::InterlockedIncrement(&g_write->devices[slot].keys[code]);
}

void OnSpecialKeys(Pad* pad, const RAWHID& hid) {
  if (pad->slot < 0) {
    return;
  }
  for (DWORD i = 0; i < hid.dwCount; i++) {
    const BYTE* report = hid.bRawData + hid.dwSizeHid * i;
    USAGE usages[32];
    ULONG count = 32;
    NTSTATUS r = ::HidP_GetUsages(
        HidP_Input, pad->page == 0x0C ? 0x0C : 0x01, 0, usages, &count,
        reinterpret_cast<PHIDP_PREPARSED_DATA>(pad->preparsed.data()),
        reinterpret_cast<PCHAR>(const_cast<BYTE*>(report)), hid.dwSizeHid);
    if (r != HIDP_STATUS_SUCCESS) {
      continue;  // a report about something else
    }
    std::vector<USAGE> now(usages, usages + count);
    for (USAGE u : now) {
      bool held = false;
      for (USAGE h : pad->held) {
        held = held || h == u;
      }
      int code = held ? 0 : SpecialCode(pad->page, u);
      if (code != 0) {
        g_special_at[code] = ::GetTickCount64();
        CountKey(pad->slot, code);
      }
    }
    pad->held = now;
  }
}

// Brightness keys of most laptops never reach Windows as keys: only the
// brightness changes. A change counts as a key press unless something else
// explains it: the mouse, the charger, or the screen going dim.
int g_bright = -1;
int g_display = 1;
ULONGLONG g_mouse_at = 0, g_bright_quiet = 0;

void OnPowerSetting(const POWERBROADCAST_SETTING* s) {
  if (s->DataLength < sizeof(DWORD)) {
    return;
  }
  const DWORD value = *reinterpret_cast<const DWORD*>(s->Data);
  const ULONGLONG now = ::GetTickCount64();
  if (s->PowerSetting == kAcDc) {
    g_bright_quiet = now + 4000;
  } else if (s->PowerSetting == kDisplayState) {
    g_display = static_cast<int>(value);
    g_bright_quiet = now + 4000;
  } else if (s->PowerSetting == kBrightness) {
    const int before = g_bright;
    g_bright = static_cast<int>(value);
    if (before < 0 || before == g_bright || g_display != 1 ||
        now < g_bright_quiet || now - g_mouse_at < 1500 ||
        (::GetAsyncKeyState(VK_LBUTTON) & 0x8000) ||
        (::GetAsyncKeyState(VK_RBUTTON) & 0x8000)) {
      return;
    }
    const int code = g_bright < before ? 0xF0 : 0xF1;
    if (now - g_special_at[code] < 700) {
      return;  // the key itself was counted already
    }
    CountKey(KeyboardSlot(L""), code);
  }
}

// Touchpads: true while the pad itself is pressed down (not just touched).
// Keyboards: their special keys.
void OnHid(const RAWINPUT* in) {
  const RAWHID& hid = in->data.hid;
  if (hid.dwSizeHid == 0 || hid.dwCount == 0) {
    return;
  }
  Pad* pad = nullptr;
  for (Pad& p : g_pads) {
    if (p.handle == in->header.hDevice) {
      pad = &p;
    }
  }
  if (pad == nullptr) {
    UINT size = 0;
    ::GetRawInputDeviceInfoW(in->header.hDevice, RIDI_PREPARSEDDATA, nullptr,
                             &size);
    Pad fresh;
    fresh.handle = in->header.hDevice;
    fresh.preparsed.resize(size);
    if (size > 0 &&
        ::GetRawInputDeviceInfoW(in->header.hDevice, RIDI_PREPARSEDDATA,
                                 fresh.preparsed.data(),
                                 &size) == static_cast<UINT>(-1)) {
      fresh.preparsed.clear();
    }
    RID_DEVICE_INFO info = {};
    info.cbSize = sizeof(info);
    size = sizeof(info);
    if (::GetRawInputDeviceInfoW(in->header.hDevice, RIDI_DEVICEINFO, &info,
                                 &size) != static_cast<UINT>(-1)) {
      fresh.page = info.hid.usUsagePage;
      fresh.usage = info.hid.usUsage;
    }
    if (fresh.page != 0x0D) {
      const std::wstring id = HardwareId(DeviceName(in->header.hDevice));
      // A headset's volume buttons are no keyboard: they find no slot.
      fresh.slot = KeyboardSlot(
          id.find(L"VID_") == std::wstring::npos ? std::wstring() : id);
    }
    g_pads.push_back(fresh);
    pad = &g_pads.back();
  }
  if (pad->preparsed.empty()) {
    return;
  }
  if (pad->page != 0x0D) {
    OnSpecialKeys(pad, hid);
    return;
  }
  // The newest report of the group.
  const BYTE* report = hid.bRawData + hid.dwSizeHid * (hid.dwCount - 1);
  USAGE usages[16];
  ULONG count = 16;
  NTSTATUS r = ::HidP_GetUsages(
      HidP_Input, HID_USAGE_PAGE_BUTTON, 0, usages, &count,
      reinterpret_cast<PHIDP_PREPARSED_DATA>(pad->preparsed.data()),
      reinterpret_cast<PCHAR>(const_cast<BYTE*>(report)), hid.dwSizeHid);
  bool down = r == HIDP_STATUS_SUCCESS && count > 0;
  if (down != g_pad_down) {
    g_pad_down = down;
    g_pad_changed = ::GetTickCount64();
  }
}

void OnInput(HRAWINPUT handle) {
  alignas(8) BYTE buffer[1024];
  UINT size = sizeof(buffer);
  if (::GetRawInputData(handle, RID_INPUT, buffer, &size,
                        sizeof(RAWINPUTHEADER)) == static_cast<UINT>(-1)) {
    return;
  }
  const RAWINPUT* in = reinterpret_cast<const RAWINPUT*>(buffer);
  if (in->header.dwType == RIM_TYPEHID) {
    OnHid(in);
  } else if (in->header.dwType == RIM_TYPEKEYBOARD) {
    const RAWKEYBOARD& k = in->data.keyboard;
    // 255 is filler that keyboards send around Print screen and Pause, but
    // laptops also use it for special keys Windows has no name for.
    if (k.VKey == 0 || k.VKey > 255 ||
        (k.VKey == 255 &&
         (!(k.Flags & RI_KEY_E0) || (k.MakeCode & 0x7F) == 0x2A ||
          (k.MakeCode & 0x7F) == 0x36 || (k.MakeCode & 0x7F) == 0))) {
      return;
    }
    int slot = SlotFor(in->header.hDevice, RIM_TYPEKEYBOARD);
    if (slot < 0) {
      return;
    }
    UINT code = k.MakeCode & 0x7F;
    if (code == 0) {  // typed by a program: look up the place of the key
      UINT full = ::MapVirtualKeyW(k.VKey, MAPVK_VK_TO_VSC_EX);
      code = (full & 0x7F) | ((full & 0xFF00) ? 0x80 : 0);
      // Docks and shortcut tools send a key that no keyboard has (0xE8, 0x0E...)
      // to come to the front or to keep Start closed. Nobody pressed that. Whole
      // letters (VK_PACKET: an on-screen keyboard, an emoji) do count.
      if (code == 0 && in->header.hDevice == nullptr) {
        if (k.VKey != VK_PACKET) {
          return;
        }
        code = 0xF7;
      }
    } else if (k.Flags & RI_KEY_E0) {
      code |= 0x80;
    } else if (k.Flags & RI_KEY_E1) {
      code = 0x7F;  // Pause
    }
    // Windows types the volume and play keys of USB keyboards once more itself.
    if (in->header.hDevice == nullptr &&
        ::GetTickCount64() - g_special_at[code] < 500) {
      return;
    }
    bool& down = g_down[slot][code];
    // When it was pressed, not when this program got round to it.
    const DWORD at = static_cast<DWORD>(::GetMessageTime());
    const bool held = down && at - g_heard[slot][code] < kStillHeld;
    g_heard[slot][code] = at;

    if (k.Flags & RI_KEY_BREAK) {
      down = false;
    } else if (!held) {
      down = true;
      Add(slot, 0);
      ::InterlockedIncrement(&g_write->devices[slot].keys[code]);
    }
  } else if (in->header.dwType == RIM_TYPEMOUSE) {
    const USHORT b = in->data.mouse.usButtonFlags;
    if (b == 0) {
      return;  // only moved
    }
    g_mouse_at = ::GetTickCount64();
    int slot = SlotFor(in->header.hDevice, RIM_TYPEMOUSE);
    if (slot < 0) {
      return;
    }
    const bool pad = g_write->devices[slot].kind == kTouchpad;
    // Pressed now, or let go a moment ago (a very short press).
    const bool pressed =
        g_pad_down || ::GetTickCount64() - g_pad_changed < 60;
    if (b & RI_MOUSE_LEFT_BUTTON_DOWN) {
      Add(slot, 0);
      if (pad) Add(slot, pressed ? 6 : 7);
    }
    if (b & RI_MOUSE_RIGHT_BUTTON_DOWN) {
      Add(slot, 1);
      if (pad) Add(slot, pressed ? 8 : 9);
    }
    if (b & RI_MOUSE_MIDDLE_BUTTON_DOWN) Add(slot, 2);
    if (b & RI_MOUSE_BUTTON_4_DOWN) Add(slot, 3);
    if (b & RI_MOUSE_BUTTON_5_DOWN) Add(slot, 5);
    if (b & RI_MOUSE_WHEEL) Add(slot, 4);
  }
}

LRESULT CALLBACK CounterProc(HWND hwnd, UINT message, WPARAM wparam,
                             LPARAM lparam) {
  if (message == WM_INPUT) {
    OnInput(reinterpret_cast<HRAWINPUT>(lparam));
  } else if (message == WM_POWERBROADCAST && wparam == PBT_POWERSETTINGCHANGE &&
             lparam != 0) {
    OnPowerSetting(reinterpret_cast<const POWERBROADCAST_SETTING*>(lparam));
    return TRUE;
  } else if (message == WM_INPUT_DEVICE_CHANGE) {
    g_known.clear();  // a device came or went: look the names up again
    g_pads.clear();
    g_pad_down = false;
    return 0;
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

}  // namespace

int SatasOnly(const wchar_t* name) {
  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, name);  // kept until the end
  if (mutex == nullptr) {
    return 0;
  }
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(mutex);
    return 0;
  }
  return 1;
}

int SatasInputStart(const wchar_t* map_name) {
  if (g_window != nullptr) {
    return 1;
  }
  // Switched off and on again: the numbers of before are saved already.
  if (g_write != nullptr) {
    ::UnmapViewOfFile(g_write);
    g_write = nullptr;
  }
  if (g_map != nullptr) {
    ::CloseHandle(g_map);
    g_map = nullptr;
  }
  g_known.clear();  // places in the old list
  g_pads.clear();
  g_map = ::CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE, 0,
                               sizeof(SatasInputCounts), map_name);
  if (g_map == nullptr) {
    return 0;
  }
  g_write = static_cast<SatasInputCounts*>(
      ::MapViewOfFile(g_map, FILE_MAP_ALL_ACCESS, 0, 0, 0));
  if (g_write == nullptr) {
    ::CloseHandle(g_map);
    g_map = nullptr;
    return 0;
  }
  ::ZeroMemory(g_write, sizeof(SatasInputCounts));
  FILETIME now;
  ::GetSystemTimeAsFileTime(&now);
  g_write->session =
      (static_cast<LONG64>(now.dwHighDateTime) << 32) | now.dwLowDateTime;
  g_write->magic = kMagic;

  WNDCLASSW wc = {};
  wc.lpfnWndProc = CounterProc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.lpszClassName = kWindowClass;
  ::RegisterClassW(&wc);
  g_window = ::CreateWindowExW(0, kWindowClass, L"", 0, 0, 0, 0, 0,
                               HWND_MESSAGE, nullptr, wc.hInstance, nullptr);
  if (g_window == nullptr) {
    return 0;
  }
  // INPUTSINK: also while another app is in front. DEVNOTIFY: plug / unplug.
  RAWINPUTDEVICE rid[3] = {
      {0x01, 0x06, RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, g_window},  // keyboards
      {0x01, 0x02, RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, g_window},  // mice
      {0x0D, 0x05, RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, g_window},  // touchpads
  };
  if (!::RegisterRawInputDevices(rid, 3, sizeof(RAWINPUTDEVICE))) {
    ::DestroyWindow(g_window);
    g_window = nullptr;
    return 0;
  }
  // Special keys. Separate, so that nothing above depends on them.
  RAWINPUTDEVICE special[3] = {
      {0x0C, 0x01, RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, g_window},  // volume...
      {0x01, 0x80, RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, g_window},  // sleep
      {0x01, 0x0C, RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, g_window},  // airplane
  };
  for (RAWINPUTDEVICE& d : special) {
    ::RegisterRawInputDevices(&d, 1, sizeof(RAWINPUTDEVICE));
  }
  const GUID* guids[3] = {&kBrightness, &kDisplayState, &kAcDc};
  g_bright = -1;
  g_bright_quiet = 0;
  for (int i = 0; i < 3; i++) {
    g_notify[i] = ::RegisterPowerSettingNotification(
        g_window, guids[i], DEVICE_NOTIFY_WINDOW_HANDLE);
  }
  g_write->running = 1;
  return 1;
}

void SatasInputStop() {
  if (g_window == nullptr) {
    return;
  }
  for (HPOWERNOTIFY& n : g_notify) {
    if (n != nullptr) {
      ::UnregisterPowerSettingNotification(n);
      n = nullptr;
    }
  }
  RAWINPUTDEVICE special[3] = {
      {0x0C, 0x01, RIDEV_REMOVE, nullptr},
      {0x01, 0x80, RIDEV_REMOVE, nullptr},
      {0x01, 0x0C, RIDEV_REMOVE, nullptr},
  };
  for (RAWINPUTDEVICE& d : special) {
    ::RegisterRawInputDevices(&d, 1, sizeof(RAWINPUTDEVICE));
  }
  RAWINPUTDEVICE rid[3] = {
      {0x01, 0x06, RIDEV_REMOVE, nullptr},
      {0x01, 0x02, RIDEV_REMOVE, nullptr},
      {0x0D, 0x05, RIDEV_REMOVE, nullptr},
  };
  ::RegisterRawInputDevices(rid, 3, sizeof(RAWINPUTDEVICE));
  ::DestroyWindow(g_window);
  g_window = nullptr;
  g_write->running = 0;
  ::ZeroMemory(g_down, sizeof(g_down));
}

const SatasInputCounts* SatasInputView(const wchar_t* map_name) {
  if (g_write != nullptr) {
    return g_write;
  }
  // Looked up every time: a recorder that started anew (an update) has new
  // numbers, and the old ones would stand still here for ever.
  if (g_read != nullptr) {
    ::UnmapViewOfFile(g_read);
    g_read = nullptr;
  }
  HANDLE map = ::OpenFileMappingW(FILE_MAP_READ, FALSE, map_name);
  if (map == nullptr) {
    return nullptr;
  }
  g_read = static_cast<const SatasInputCounts*>(
      ::MapViewOfFile(map, FILE_MAP_READ, 0, 0, 0));
  ::CloseHandle(map);
  return g_read != nullptr && g_read->magic == kMagic ? g_read : nullptr;
}
