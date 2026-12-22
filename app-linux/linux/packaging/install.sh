#!/bin/sh
# Puts Satas in your home folder and in the app menu. No password needed. "./install.sh remove" takes it out again.
set -eu
here=$(dirname "$(readlink -f "$0")")
data="${XDG_DATA_HOME:-$HOME/.local/share}"
to="$data/satas-app"
menu="$data/applications/app.satas.satas.desktop"
icon="$data/icons/hicolor/256x256/apps/app.satas.satas.png"
if [ "${1:-}" = remove ]; then
  # the recorder in the background: it saves and ends within 5 seconds
  [ ! -d "$data/satas/usage" ] || printf update > "$data/satas/usage/.stop"
  conf="${XDG_CONFIG_HOME:-$HOME/.config}"
  rm -f "$conf/autostart/satas-recorder.desktop"
  if [ -f "$conf/systemd/user/satas-disks.timer" ]; then
    systemctl --user disable --now satas-disks.timer >/dev/null 2>&1 || true
    rm -f "$conf/systemd/user/satas-disks.timer" "$conf/systemd/user/satas-disks.service"
  fi
  rm -rf "$to"
  rm -f "$menu" "$icon"
  echo "Satas is removed. Your Satas data is still in $data/satas"
  exit 0
fi
rm -rf "$to"
mkdir -p "$to" "$(dirname "$menu")" "$(dirname "$icon")"
cp -a "$here/." "$to/"
cp "$here/app.satas.satas.png" "$icon"
sed "s|^Exec=.*|Exec=\"$to/AppRun\"|" "$here/app.satas.satas.desktop" > "$menu"
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$data/applications" || true
echo "Done. Satas is in your app menu. You can also start it with: $to/AppRun"
