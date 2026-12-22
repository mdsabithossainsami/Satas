# Source code of Satas for Windows

The whole app, written in **Dart** with **Flutter**. The Windows window, the slim top bar and the key counter are **C++**.

| Folder | What is in it |
|:--|:--|
| `lib/pages` | What you see: one file for each page |
| `lib/win` | Reading the PC: disks, battery, network, processor, updates, safety |
| `lib/services` | Sending files, speed test and other work in the background |
| `lib/core` | Settings, bookmarks, tab order |
| `lib/ui`, `shaders` | The glass look and the moving background |
| `lib/bar` | The slim bar at the top of the screen |
| `windows` | The C++ part |
| `assets/fmhy` | The list of free websites |
| `installer` | Makes the setup file |
| `test` | Automatic tests |

## Build it yourself

You need Windows 10 or 11, [Flutter](https://docs.flutter.dev/get-started/install/windows/desktop) and the Visual Studio C++ build tools.
Turn on **Developer Mode** in Windows Settings (Flutter needs it for its plug-ins).

```powershell
flutter pub get
```

```powershell
flutter build windows --release
```

The app is then in `build\windows\x64\runner\Release`. For a setup file, run `ISCC.exe installer\satas.iss` with [Inno Setup 6](https://jrsoftware.org/isinfo.php).

### Sign it

A digital signature tells Windows who made the file and that nobody changed it. It needs a code signing certificate from a company Windows trusts; one you make yourself does not count on other PCs. With the certificate in the Windows certificate store, this builds, signs and checks everything:

```powershell
powershell -ExecutionPolicy Bypass -File installer\release.ps1 -Thumbprint YOUR_CERTIFICATE_THUMBPRINT
```

Without `-Thumbprint` it lists the certificates it can find. Never put a certificate file or its password in this folder.

The tests write settings, so give them an empty data folder first:

```powershell
$env:LOCALAPPDATA = "$env:TEMP\satas-test"; New-Item -ItemType Directory -Force $env:LOCALAPPDATA | Out-Null; flutter test
```

## Licence

Free to read, change and share, but not to sell: [PolyForm Noncommercial License 1.0.0](../LICENSE.md). It does not cover the website lists in `assets/fmhy`, which come from [FMHY](https://fmhy.net), and the starter files in `windows`, which Flutter makes for every Windows app (BSD-3-Clause).
