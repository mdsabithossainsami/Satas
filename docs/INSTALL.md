# Install, check, update and remove

[Windows](#windows) · [Linux](#linux) · [Android](#android) · [Is my download the real one?](#check-that-your-download-is-the-real-one)

# Windows

## What you need

- Windows 10 or 11, 64-bit
- About 50 MB of space, and more for the optional tools and your own downloads
- No administrator account

## Install

1. Open [Releases](../../../releases/latest) and download `Satas-Setup-1.26.23.exe`.
2. Run it and follow the steps. Satas is installed for your own Windows account.
3. If Windows shows **"Windows protected your PC"**: the file is not signed with a paid certificate, so Windows does not know who made it. If you trust this page, press **More info → Run anyway**. If you are not sure, don't install it.

## Update

Download the new installer and run it over the old version. Your settings, history and notes stay.

## Remove

1. If you want your data gone too, first open Satas and press **Settings → Delete all Satas data**.
2. Remove **Satas** in Windows **Settings → Apps**.

Without step 1 your data stays in `%LOCALAPPDATA%\Satas`, so a later install finds it again.

# Linux

## What you need

- A 64-bit PC with an Intel or AMD processor (not ARM)
- A Linux with a desktop. Tried: Ubuntu 22.04, Debian 13, Fedora 44, Arch, openSUSE Tumbleweed and AlmaLinux 8. Others of about the same age or newer should work too
- It does not work on Alpine Linux and others with musl. On NixOS it needs `appimage-run`, which I have not tried

## Start it (AppImage)

1. Open [Releases](../../../releases/latest) and download `Satas-1.26.23-x86_64.AppImage`. Put it where it can stay, like your home folder.
2. Allow it to run: right-click → **Properties** → **Executable as program** (the words differ a little from desktop to desktop). Or in a terminal:

```bash
chmod +x Satas-1.26.23-x86_64.AppImage
```

3. Double-click it, or:

```bash
./Satas-1.26.23-x86_64.AppImage
```

4. If you want it in your list of apps: **Settings → Show Satas in the app menu**.

## If the AppImage does not start (tar.gz)

Some Linux PCs have no FUSE, which an AppImage needs. Then download `Satas-1.26.23-linux-x64.tar.gz`, and:

```bash
tar xzf Satas-1.26.23-linux-x64.tar.gz
```

```bash
./Satas-1.26.23/install.sh
```

It is installed for your own account only, without administrator rights.

## Update on Linux

- **AppImage:** close Satas and put the new file in the place of the old one, or open the new file once.
- **tar.gz:** run `./install.sh` of the new version.

Your settings, history and notes stay.

## Remove from Linux

1. If you want your data gone too, first press **Settings → Delete all Satas data**.
2. **AppImage:** turn off **Show Satas in the app menu** in Settings, then delete the file. **tar.gz:** run `./install.sh remove`.

Without step 1 your data stays in `~/.local/share/satas`.

# Android

## What you need

- Android 7 or newer, on a phone with a 64-bit ARM processor (almost every phone since about 2017)
- About 250 MB of space

## Install on Android

1. On the phone, open [Releases](../../../releases/latest) and download `Satas-Android-1.0.0.apk`.
2. Open the file from the notification or from your Files app. If Android asks, allow that app to **install unknown apps**. You can turn this off again afterwards.
3. If Play Protect offers to **scan the app**, let it. You don't have to turn Play Protect off, and I ask you not to.
4. Satas asks for a permission only when you open the part that needs it. You can say no; then only that part does not work. What each one is for: [PRIVACY](../PRIVACY.md#android).

## Update on Android

Download the new APK and open it. It is installed over the old one, and your data stays. **Don't remove the old one first**: Android deletes the data of an app that is removed.

## Remove from Android

Hold the Satas icon → **Uninstall**. This also deletes what Satas saved, also the Secure Folder. Take your files out first, or make a backup in **Backup & restore**.

# Check that your download is the real one

Every file has a fingerprint (SHA-256). If yours is the same as the one on this page, you have exactly the file that I published.

**Windows:** open PowerShell in the download folder and run:

```powershell
Get-FileHash .\Satas-Setup-1.26.23.exe -Algorithm SHA256
```

It must show this (capital letters do not matter):

```
3b77f446b16e549a45cba80268f9b858cd7faeea6bec650907b52e24ac0abf1e
```

**Linux:** open a terminal in the download folder and run the line of the file you have:

```bash
sha256sum Satas-1.26.23-x86_64.AppImage
```

```bash
sha256sum Satas-1.26.23-linux-x64.tar.gz
```

They must show:

| File | SHA-256 |
|:--|:--|
| AppImage | `f9b165741e8c3e53292e69c6f552fdbe7c7f7754b09588b2322461b88d4922b6` |
| Android APK | `badf832b951aae10ae871ef2b9a43e9240b332cea0c3054261e2360069296ef5` |
| tar.gz | `13db023c4e52925356c7dbff9113fe38fc6035b7c5e74746d030de05c2a8c4cc` |

The same lines are in [checksums.txt](../checksums.txt).
