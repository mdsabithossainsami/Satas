#!/bin/bash
# Builds Satas inside Linux. Use: tool/build.sh [release|tour]   (works in ~/satas, a copy on the Linux disk: much faster)
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
work=${SATAS_WORK:-$HOME/satas}${1:+_$1}
export PATH=/opt/flutter/bin:$PATH CI=true
flutter --disable-analytics >/dev/null 2>&1 || true
mkdir -p "$work"
rm -rf "$work"/lib "$work"/bin "$work"/test "$work"/tool "$work"/assets # so nothing old stays
tar -C "$src" --exclude=./build --exclude=./.dart_tool --exclude=./linux/flutter/ephemeral -cf - . | tar -C "$work" -xf -
cd "$work"
flutter pub get >/dev/null
if [ "${1:-release}" = tour ]; then
  flutter build linux --debug -t tool/tour.dart
else
  flutter build linux --release
  b=build/linux/x64/release/bundle
  dart compile exe bin/recorder.dart -o "$b/satas-recorder"
  chmod 755 "$b/satas-recorder"
  ls -la "$b" "$b/lib"
fi
