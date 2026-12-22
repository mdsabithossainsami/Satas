# Source code of Satas for Android

An app of its own, made for a phone. The screens are written in **Dart** with **Flutter**; everything that reads the phone or runs in the background is **Kotlin**.

| Folder | What is in it |
|:--|:--|
| `lib/pages` | What you see: one file for each page |
| `lib/services` | Sending files, speed test |
| `lib/core` | Settings, bookmarks, search |
| `lib/ui` | The glass look |
| `android/app/src/main/kotlin` | The Android part: downloads, music, battery, data, files, Wi-Fi, safety, Secure Folder |
| `android/app/src/family` | Takes out the parts that need Accessibility or Notification access |
| `assets/fmhy` | The list of free websites |
| `assets/licences` | Licences of the programs that come inside the app |
| `test` | Automatic tests |

`Engine.kt` starts yt-dlp, Python, FFmpeg and QuickJS. They are separate programs with their own licences, so they are not kept here.

The code of the reel counter and of locking other apps is still here, but switched off: Google Play Protect blocks apps with those permissions when they don't come from the Play Store.

## Build it yourself

You need [Flutter](https://docs.flutter.dev/get-started/install) and the Android SDK.

1. Get the programs. Download these two files from Maven Central; they are ZIP files with another name:
   - [library-0.18.1.aar](https://repo1.maven.org/maven2/io/github/junkfood02/youtubedl-android/library/0.18.1/library-0.18.1.aar)
   - [ffmpeg-0.18.1.aar](https://repo1.maven.org/maven2/io/github/junkfood02/youtubedl-android/ffmpeg/0.18.1/ffmpeg-0.18.1.aar)
2. Copy everything from `jni/arm64-v8a` of both files to `android/app/src/main/jniLibs/arm64-v8a`.
3. Copy `res/raw/ytdlp` of the first file to `android/app/src/main/res/raw/ytdlp`.
4. Build:

```bash
flutter pub get
```

```bash
flutter build apk --release
```

The app is then `build/app/outputs/flutter-apk/app-release.apk`. It is signed with the test key of your own PC, so Android will not install it over the one from this page: use another `applicationId` in `android/app/build.gradle.kts` if you want both.

To sign with a key of your own, put the path of your `key.properties` in the environment variable `SATAS_KEY_PROPERTIES`. Never share that file or the key.

The tests need no phone:

```bash
flutter test
```

## Licence

Free to read, change and share, but not to sell: [PolyForm Noncommercial License 1.0.0](../LICENSE.md). It does not cover the website lists in `assets/fmhy`, which come from [FMHY](https://fmhy.net), the licence texts in `assets/licences`, the programs named above, and the starter files in `android`, which Flutter makes for every Android app (BSD-3-Clause).
