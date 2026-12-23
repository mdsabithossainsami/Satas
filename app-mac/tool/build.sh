#!/bin/bash
# Builds Satas.app for Apple chips and Intel, puts the recorder in it and packs it as .dmg and .zip.
# Use: tool/build.sh OUT_FOLDER [RECORDER_OF_THE_OTHER_CHIP]
# The recorder can only be made on a Mac with the same chip, so the one for the other chip is made there:
#   dart compile exe bin/recorder.dart -o satas-recorder-x64
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1"; out=$(cd "$1" && pwd); other=${2:-}
[ -z "$other" ] || other=$(cd "$(dirname "$other")" && pwd)/$(basename "$other")
cd "$root"
version=$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)
case $(uname -m) in arm64) mine=arm64 ;; *) mine=x64 ;; esac

flutter pub get > /dev/null
flutter build macos --release
app=$(mktemp -d)/Satas.app
ditto build/macos/Build/Products/Release/Satas.app "$app"
dart compile exe bin/recorder.dart -o "$app/Contents/MacOS/satas-recorder-$mine"
if [ -n "$other" ]; then cp "$other" "$app/Contents/MacOS/$(basename "$other")"; fi
chmod 755 "$app"/Contents/MacOS/*
for l in LICENSE.md ../LICENSE.md; do [ ! -f "$l" ] || { cp "$l" "$app/Contents/Resources/LICENSE.md"; break; }; done

# Signed "ad hoc": enough for the Mac to start it, but without a name, because that needs a paid Apple account.
for r in "$app"/Contents/MacOS/satas-recorder-*; do codesign --force --sign - "$r"; done
codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict "$app"

ditto -c -k --keepParent "$app" "$out/Satas-$version-mac.zip"
box=$(mktemp -d)
ditto "$app" "$box/Satas.app"
ln -s /Applications "$box/Applications"
cat > "$box/Read me first.txt" <<X
1. Drag Satas onto the Applications folder.
2. Open Satas from there. The first time macOS says that it does not know who made it.
3. Open System Settings > Privacy & Security, scroll down and click "Open Anyway". This is asked only once.

Satas is free. It is signed without a name, because a name costs a yearly fee at Apple.
X
for i in 1 2 3 4; do
  hdiutil create -quiet -volname "Satas $version" -srcfolder "$box" -ov -format UDZO "$out/Satas-$version-mac.dmg" && break
  sleep 5
done
[ -f "$out/Satas-$version-mac.dmg" ]
lipo -archs "$app/Contents/MacOS/Satas"
ls -l "$app/Contents/MacOS" "$out"
