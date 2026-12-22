# Source code of Satas for Linux

The same app as for Windows, written in **Dart** with **Flutter**. Everything that reads the PC or changes something on it is written again for Linux. The window around it is **C++** with GTK.

| Folder | What is in it |
|:--|:--|
| `lib/pages` | What you see: one file for each page |
| `lib/win` | Reading the PC: disks, battery, network, processor, updates, safety (the name comes from the Windows version) |
| `lib/services` | Sending files, speed test and other work in the background |
| `lib/core` | Settings, bookmarks, tab order |
| `lib/ui`, `shaders` | The glass look and the moving background |
| `bin` | The small recorder that runs in the background (screen time, data use) |
| `linux/runner` | The C++ part |
| `linux/gles` | A very small library for Linux PCs that have no `libGLESv2` |
| `linux/packaging` | How the AppImage starts, and `install.sh` for the `.tar.gz` |
| `assets` | The list of free websites, and the letters |
| `tool` | Building, packing, and a tour that opens every page for testing |
| `test` | Automatic tests |

## Build it yourself

Use **Ubuntu 22.04** (a virtual machine or WSL is fine): built there, the app also runs on older and newer Linux.

1. Get what is needed to build:

```bash
sudo sh tool/setup_build_pc.sh
```

2. Put [Flutter](https://docs.flutter.dev/get-started/install/linux/desktop) in `/opt/flutter`.
3. Build. The app is then in `~/satas_release/build/linux/x64/release/bundle`:

```bash
bash tool/build.sh release
```

4. For the AppImage and the `.tar.gz`, download [appimagetool](https://github.com/AppImage/appimagetool/releases) and the [runtime](https://github.com/AppImage/type2-runtime/releases) (`runtime-x86_64`), allow appimagetool to run, and:

```bash
bash tool/package.sh ~/satas_release/build/linux/x64/release/bundle ./appimagetool-x86_64.AppImage ./runtime-x86_64 ~/satas-out
```

The tests write settings, so give them an empty data folder:

```bash
XDG_DATA_HOME=$(mktemp -d) flutter test
```

## Licence

Free to read, change and share, but not to sell: [PolyForm Noncommercial License 1.0.0](../LICENSE.md). It does not cover the website lists in `assets/fmhy`, which come from [FMHY](https://fmhy.net), the letters in `assets/fonts` (Roboto: Apache-2.0, Noto Sans Bengali: OFL-1.1), and the starter files in `linux`, which Flutter makes for every Linux app (BSD-3-Clause).
