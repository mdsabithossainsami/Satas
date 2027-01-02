# Install, check, update and remove

[Windows](#windows) · [Mac](#mac) · [Linux](#linux) · [Android](#android) · [Is my download the real one?](#check-that-your-download-is-the-real-one)

# Windows

## What you need

- Windows 10 or 11, 64-bit
- About 50 MB of space, and more for the optional tools and your own downloads
- No administrator account

## Install

1. Open [Releases](../../../releases/latest) and download `Satas-Setup-1.33.0.exe`.
2. Your browser may say that the file is **not commonly downloaded**, because few people have it so far. If you trust this page, choose **Keep**. In Edge: **⋯ → Keep → Show more → Keep anyway**.
3. Run it and follow the steps. Satas is installed for your own Windows account. Nothing else is downloaded.
4. If Windows shows **"Windows protected your PC"**: the file is not signed with a paid certificate, so Windows does not know who made it. If you trust this page, press **More info → Run anyway**. If you are not sure, don't install it.

There is no **Run anyway**? Then **Smart App Control** is on, which some new Windows 11 PCs have. It lets no unsigned program run and has no exception for a single one. I don't ask you to turn it off: on such a PC Satas cannot be installed.

## The first download

Videos and music need a few free tools (about 100 MB). Satas asks the first time you use them, and gets them from their makers' own pages when you say yes. The icon beside each tool looks for a newer version.

## Update

**From 1.33.0 on, inside the app:** open **Settings → Update Satas** and press **Update**. Satas closes, the new one takes its place and opens again. Turn on **Update by itself** there, and it happens when you close Satas.

**From an older version, once by hand:** download the new installer and run it over the old version.

Your settings, history and notes stay.

## Remove

1. If you want your data gone too, first open Satas and press **Settings → Delete all Satas data**.
2. Remove **Satas** in Windows **Settings → Apps**.

Without step 1 your data stays in `%LOCALAPPDATA%\Satas`, so a later install finds it again.

# Mac

## What you need

- macOS 12 (Monterey) or newer
- A Mac with an Apple chip (M1 or later) or an Intel processor. It is one file for both
- About 100 MB of space

## Install on a Mac

1. Open [Releases](../../../releases/latest) and download `Satas-1.27.0-mac.dmg`.
2. Open it and drag **Satas** onto **Applications**.
3. Open Satas from Applications. macOS says that it cannot check who made it, because the app is not signed with a paid Apple account. If you trust this page: open **System Settings → Privacy & Security**, scroll down, and press **Open Anyway** next to Satas. If you are not sure, don't install it.
4. macOS tells you that Satas added a login item. That is the small recorder for screen time. You can turn it off in **Activity**.

There is also `Satas-1.27.0-mac.zip` with the same app, if you prefer that.

Some parts use small free helpers from [Homebrew](https://brew.sh) (torrents, details about drives, network scans). Satas works without them and says so when a part needs one.

## Update on a Mac

Close Satas, open the new `.dmg`, drag Satas onto **Applications** and choose **Replace**. Your settings, history and notes stay.

## Remove from a Mac

1. If you want your data gone too, first press **Settings → Delete all Satas data**. This also stops the recorder.
2. Drag **Satas** from Applications to the Trash.

Without step 1 your data stays in `~/Library/Application Support/Satas`. The recorder notices that Satas is gone and stops by itself.

# Linux

## What you need

- A 64-bit PC with an Intel or AMD processor (not ARM)
- A Linux with a desktop. Tried: Ubuntu 22.04, Debian 13, Fedora 44, Arch, openSUSE Tumbleweed and AlmaLinux 8. Others of about the same age or newer should work too
- It does not work on Alpine Linux and others with musl. On NixOS it needs `appimage-run`, which I have not tried

## Start it (AppImage)

1. Open [Releases](../../../releases/latest) and download `Satas-1.33.0-x86_64.AppImage`. Put it where it can stay, like your home folder.
2. Allow it to run: right-click → **Properties** → **Executable as program** (the words differ a little from desktop to desktop). Or in a terminal:

```bash
chmod +x Satas-1.33.0-x86_64.AppImage
```

3. Double-click it, or:

```bash
./Satas-1.33.0-x86_64.AppImage
```

4. If you want it in your list of apps: **Settings → Show Satas in the app menu**.

## If the AppImage does not start (tar.gz)

Some Linux PCs have no FUSE, which an AppImage needs. Then download `Satas-1.33.0-linux-x64.tar.gz`, and:

```bash
tar xzf Satas-1.33.0-linux-x64.tar.gz
```

```bash
./Satas-1.33.0/install.sh
```

It is installed for your own account only, without administrator rights.

## Update on Linux

**From 1.30.0 on, inside the app:** open **Updates** and press **Update** on the first card, then **Restart Satas**. Satas looks for a new version once a day. If that PC has no internet, copy the new file to its Downloads folder or bring it on a USB drive, and press **Update from a file**. From 1.33.0 on the same card is also in **Settings**, with a switch to **update by itself**.

**From an older version, once by hand:**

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

1. On the phone, open [Releases](../../../releases/latest) and download `Satas-Android-1.3.0.apk`.
2. Open the file from the notification or from your Files app. If Android asks, allow that app to **install unknown apps**. You can turn this off again afterwards.
3. If Play Protect offers to **scan the app**, let it. You don't have to turn Play Protect off, and I ask you not to. If it says that it does not know the developer, and you trust this page, tap **More details → Install anyway**.
4. Satas asks for a permission only when you open the part that needs it. You can say no; then only that part does not work. What each one is for: [PRIVACY](../PRIVACY.md#android).

## Update on Android

**From 1.3.0 on, inside the app:** open **Settings → Update Satas** and tap **Update**. The first time, Android asks you to allow installs from Satas. After that it asks only whether to install the new one.

**From an older version, once by hand:** download the new APK and open it. It is installed over the old one, and your data stays. **Don't remove the old one first**: Android deletes the data of an app that is removed.

## Remove from Android

Hold the Satas icon → **Uninstall**. This also deletes what Satas saved, also the Secure Folder. Take your files out first, or make a backup in **Backup & restore**.

# Check that your download is the real one

Every file has a fingerprint (SHA-256). If yours is the same as the one on this page, you have exactly the file that I published.

**Windows:** open PowerShell in the download folder and run:

```powershell
Get-FileHash .\Satas-Setup-1.33.0.exe -Algorithm SHA256
```

It must show this (capital letters do not matter):

```
9eae74e5c754989dfcb752c1183ce37eb996b07ffbc0209ffc44e9002dddea20
```

**Mac:** open Terminal in the download folder and run:

```bash
shasum -a 256 Satas-1.27.0-mac.dmg
```

**Linux:** open a terminal in the download folder and run the line of the file you have:

```bash
sha256sum Satas-1.33.0-x86_64.AppImage
```

```bash
sha256sum Satas-1.33.0-linux-x64.tar.gz
```

They must show:

| File | SHA-256 |
|:--|:--|
| Mac, `.dmg` | `20958eb1ca375155f656f09209a952a9f3056b7c22897720c87d388e997e5218` |
| Mac, `.zip` | `2c129a351fb087c9e98fce6ad36095784c94cc5c84afb5455d66b33f8b2403bc` |
| Linux, AppImage | `cf99c91f8e72fdf9deab5dfbaa03e469c06a43d6bcc34083712f21f121a6a6fe` |
| Linux, tar.gz | `d77e7501a29b7cdfa7d021e773331729e4ad0d82393fd4068ca072a6ef806bab` |
| Android APK | `389f16bc4d5f8ad7997ba111337cf3191655c1eb9a193c778b2d25becb62006e` |

The same lines are in [checksums.txt](../checksums.txt).
