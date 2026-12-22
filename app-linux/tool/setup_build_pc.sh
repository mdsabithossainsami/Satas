#!/bin/sh
# Prepares a fresh Ubuntu 22.04 (WSL) to build Satas. Run as root.
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends ca-certificates curl git xz-utils unzip zip file \
  clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev binutils \
  desktop-file-utils zsync xvfb xauth dbus-x11 mesa-utils libgl1-mesa-dri imagemagick
