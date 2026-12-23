# Source code of Satas for Mac

The same app as for Windows, written in **Dart** with **Flutter**. Everything that reads the Mac or changes something on it is written again for macOS. The window around it is **Swift**.

| Folder | What is in it |
|:--|:--|
| `lib/pages` | What you see: one file for each page |
| `lib/win` | Reading the Mac: disks, battery, network, processor, updates, safety (the name comes from the Windows version) |
| `lib/services` | Sending files, speed test and other work in the background |
| `lib/core` | Settings, bookmarks, tab order |
| `lib/ui`, `shaders` | The glass look and the moving background |
| `bin` | The small recorder that runs in the background (screen time, data use) |
| `macos` | The Swift part, the icon and the project for Xcode |
| `assets` | The list of free websites, and the letters |
| `tool` | Building, packing, and a tour that opens every page for testing |
| `test` | Automatic tests |

## Build it yourself

You need a Mac with [Xcode](https://apps.apple.com/app/xcode/id497799835) and [Flutter](https://docs.flutter.dev/get-started/install/macos/desktop).

```bash
bash tool/build.sh ~/satas-out
```

The app is made for Apple chips and Intel. Only the recorder belongs to one kind of chip: the script makes the one for your Mac. The first lines of `tool/build.sh` say how to add the other one.

The tests write settings, so give them an empty data folder:

```bash
SATAS_DATA=$(mktemp -d) flutter test
```

## Licence

Free to read, change and share, but not to sell: [PolyForm Noncommercial License 1.0.0](../LICENSE.md). It does not cover the website lists in `assets/fmhy`, which come from [FMHY](https://fmhy.net), the letters in `assets/fonts` (Roboto: Apache-2.0, Noto Sans Bengali: OFL-1.1), and the starter files in `macos`, which Flutter makes for every Mac app (BSD-3-Clause).
