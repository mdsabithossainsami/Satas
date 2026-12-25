# Credits

Satas is built on the work of many people who share it for free. Thank you!

## Inside the app

| Project | Used for | Licence |
|:--|:--|:--|
| [Flutter](https://github.com/flutter/flutter) and its packages | The app itself | BSD-3-Clause |
| [fl_chart](https://github.com/imaNNeo/fl_chart) | Charts | MIT |
| [Mozilla's list of trusted certificate authorities](https://wiki.mozilla.org/CA) | Secure connections on a brand-new PC (Windows) | MPL-2.0 |
| Microsoft Visual C++ runtime files | Lets Satas start on a clean Windows | Microsoft's own terms for these files |

The full licence texts are installed with the app, in `data\flutter_assets\NOTICES.Z`.

### Only in the Mac version

| Project | Used for | Licence |
|:--|:--|:--|
| [Roboto](https://github.com/googlefonts/roboto-2) | Letters | Apache-2.0 |
| [Noto Sans Bengali](https://github.com/notofonts/bengali) | Bangla letters | OFL-1.1 |

### Only in the Linux version

| Project | Used for | Licence |
|:--|:--|:--|
| [GTK](https://www.gtk.org) and the libraries it needs | The window. Unchanged files of Ubuntu 22.04, used only when your Linux does not have them | mostly LGPL-2.1, others next to each |
| [AppImage runtime](https://github.com/AppImage/type2-runtime) | Puts everything in one file | MIT and others |
| [Roboto](https://github.com/googlefonts/roboto-2) | Letters | Apache-2.0 |
| [Noto Sans Bengali](https://github.com/notofonts/bengali) | Bangla letters | OFL-1.1 |

Their licence texts, and the exact version of every library, are in the folder `usr/share/doc/satas` of the `.tar.gz`. The source code of the libraries is at [packages.ubuntu.com](https://packages.ubuntu.com).

## Fetched only when you need them

These are **not** in the installer. Satas gets each one from its makers' own page when you use the part that needs it.

| Project | Used for | Licence |
|:--|:--|:--|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Video and music downloads | Unlicense |
| [FFmpeg](https://ffmpeg.org) (on Windows [these builds](https://github.com/GyanD/codexffmpeg), on Linux [these](https://github.com/yt-dlp/FFmpeg-Builds), on a Mac [these](https://github.com/eugeneware/ffmpeg-static)) | Joining and converting video and sound | GPL |
| [Deno](https://github.com/denoland/deno) | Needed for some video sites | MIT |
| [aria2](https://github.com/aria2/aria2) | Torrents and big files | GPL-2.0 |
| [tdl](https://github.com/iyear/tdl) | Telegram downloads with your own account | AGPL-3.0 |
| [wormhole-william](https://github.com/psanford/wormhole-william) | Sending files with a code | MIT |
| [7-Zip](https://github.com/ip7z/7zip) | ZIP and 7z with a password | LGPL-2.1 and others |
| [smartmontools](https://github.com/smartmontools/smartmontools) | Health of drives behind USB | GPL-2.0 |

### Only in the Android version

These come **inside** the APK. The programs are separate from Satas: Satas starts them, and they were not changed.

| Project | Used for | Licence |
|:--|:--|:--|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Video and music downloads | Unlicense |
| [Python](https://www.python.org) | Runs yt-dlp | PSF-2.0 |
| [QuickJS](https://bellard.org/quickjs/) | Needed for some video sites | MIT |
| [FFmpeg](https://ffmpeg.org) with x264, Xvid and others | Joining and converting video and sound | GPL |
| [WireGuard for Android](https://github.com/WireGuard/wireguard-android) | VPN | Apache-2.0 |
| [AndroidX and Media3](https://github.com/androidx/media) | The player and other parts | Apache-2.0 |
| [Commons Compress](https://commons.apache.org/proper/commons-compress/) | Unpacking | Apache-2.0 |
| [Google's code scanner](https://developers.google.com/ml-kit/vision/barcode-scanning/code-scanner) | Reading QR codes. It is a part of Google Play services on the phone, not of the APK | Google's own terms |

The programs were built by [Termux](https://github.com/termux/termux-packages), where the source code and the build steps of each one are, and packed for Android apps by [youtubedl-android](https://github.com/yausername/youtubedl-android) 0.18.1. All licence texts are in the app: **Settings → Thanks and licences**.

## Works together with

| Project | Used for | Licence |
|:--|:--|:--|
| [LocalSend](https://github.com/localsend/localsend) | Satas speaks the same language, so both can send files to each other | Apache-2.0 |
| [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) | Processor heat, if you install it | MPL-2.0 |
| [Nmap](https://nmap.org) and [Wireshark](https://www.wireshark.org) | Network lessons and scans, if you install them | their own licences |
| [Homebrew](https://brew.sh) | On a Mac: gets aria2, smartmontools, Nmap and Wireshark, if you have it | BSD-2-Clause |
| [FMHY](https://fmhy.net) | The lists of free websites. Torrent, pirate and crack sites are left out | none stated for the lists |

Satas is not connected to, or approved by, any of these projects.

## Satas itself

Satas is free to use and share, but not for sale: [PolyForm Noncommercial License 1.0.0](LICENSE.md). That covers only Satas, not the projects above.

## Made with AI

The code of Satas was written with the help of AI.
