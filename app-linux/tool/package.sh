#!/bin/bash
# Makes Satas-VERSION-x86_64.AppImage and Satas-VERSION-linux-x64.tar.gz out of a finished build.
# Use: tool/package.sh BUILD_FOLDER(bundle) APPIMAGETOOL RUNTIME OUT_FOLDER
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
bundle=$1 tool=$2 runtime=$3 out=$4
version=$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$root/pubspec.yaml")
dir=$(mktemp -d)/Satas-$version
mkdir -p "$dir/usr/lib/spare" "$dir/usr/share/glib-2.0/schemas" "$dir/usr/bin" "$out"
cp -a "$bundle" "$dir/usr/lib/satas"
cp "$root/linux/packaging/app.satas.satas.desktop" "$dir/"
cp "$root/linux/packaging/satas_256.png" "$dir/app.satas.satas.png"
ln -s app.satas.satas.png "$dir/.DirIcon"
ln -s ../../AppRun "$dir/usr/bin/satas"

# The spare libraries: everything GTK needs, but never the C library, the graphics driver or what must fit to them.
never='^(ld-linux.*|libc|libm|libdl|libpthread|librt|libresolv|libnsl|libutil|libanl|libBrokenLocale|libGL|libEGL|libGLX|libGLdispatch|libOpenGL|libdrm.*|libgbm|libglapi|libflutter.*|lib.*_plugin)\.so'
lib=/usr/lib/x86_64-linux-gnu
declare -A done_
add() {
  local f name
  while read -r name f; do
    [[ -n $f && -e $f && ! $name =~ $never && -z ${done_[$name]:-} ]] || continue
    done_[$name]=1
    cp -L "$f" "$dir/usr/lib/spare/$name"
    strip --strip-unneeded "$dir/usr/lib/spare/$name" 2>/dev/null || true
  done < <(ldd "$1" | sed -n 's/^\s*\(\S*\) => \(\/\S*\).*/\1 \2/p')
}
add "$bundle/satas"
for p in "$bundle"/lib/*.so; do add "$p"; done
# opened later by name: only the vendor-neutral front doors, never a driver
for n in libEGL.so.1 libGLdispatch.so.0; do cp -L "$lib/$n" "$dir/usr/lib/spare/$n"; done
# and our own libGLESv2, which works with the libEGL of any PC
gles=$(mktemp -d)
sed -nE 's/^GL_APICALL .*GL_APIENTRY (gl[A-Za-z0-9]+) *\(.*/G(\1)/p' /usr/include/GLES3/gl32.h | sort -u > "$gles/names.inc"
[ "$(wc -l < "$gles/names.inc")" -gt 300 ] || { echo "too few functions in gl32.h"; exit 1; }
cc -shared -fPIC -O2 -Wall -s -I"$gles" -Wl,-soname,libGLESv2.so.2 -o "$dir/usr/lib/spare/libGLESv2.so.2" "$root/linux/gles/gles.c" -ldl
rm -rf "$gles"

# The licence texts of everything that is not mine (from the packages of the Ubuntu this is built on), and my own.
doc=$dir/usr/share/doc/satas
mkdir -p "$doc/libraries" "$doc/licence-texts"
for f in "$dir"/usr/lib/spare/*; do
  n=$(basename "$f")
  [ "$n" = libGLESv2.so.2 ] && continue
  pkg=$(dpkg -S "*/$n" 2>/dev/null | grep -v '^diversion' | head -1 | cut -d: -f1)
  [ -n "$pkg" ] && [ -f "/usr/share/doc/$pkg/copyright" ] || { echo "no licence text for $n"; exit 1; }
  cp -L "/usr/share/doc/$pkg/copyright" "$doc/libraries/$pkg.txt"
  echo "$n: package $pkg $(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null | head -1)" >> "$doc/libraries/LIST.txt"
done
for l in LGPL-2 LGPL-2.1 LGPL-3 GPL-2 GPL-3 Apache-2.0 MPL-1.1 MPL-2.0; do cp -L "/usr/share/common-licenses/$l" "$doc/licence-texts/"; done
cp "$root"/assets/fonts/*license.txt "$doc/licence-texts/"
for l in "$root/LICENSE.md" "$root/../LICENSE.md"; do [ ! -f "$l" ] || { cp "$l" "$doc/LICENSE.md"; break; }; done
cat > "$doc/README.txt" <<X
Satas $version is free to use and share, but not for sale: see LICENSE.md.

The files in usr/lib/spare are unchanged libraries of Ubuntu (only debug symbols are taken out). Satas uses one of them
only when your Linux does not have it. They keep their own licences: see "libraries" and "licence-texts". Their source
code is at https://packages.ubuntu.com, under the package names and versions in libraries/LIST.txt. You may put your own
version of a library in their place. libGLESv2.so.2 is a part of Satas.
X
cp /usr/share/glib-2.0/schemas/{org.gtk.Settings.*,org.gnome.desktop.interface*,org.gnome.desktop.enums*}.xml "$dir/usr/share/glib-2.0/schemas/"
glib-compile-schemas "$dir/usr/share/glib-2.0/schemas"

# which C library does it need?
wanted=$(find "$dir/usr/lib/satas" -type f \( -name '*.so*' -o -perm -u+x \) -exec objdump -T {} + 2>/dev/null | grep -oE 'GLIBC_2\.[0-9]+' | sort -uV | tail -1 | sed 's/GLIBC_//')
sed "s/GLIBC_WANTED/$wanted/" "$root/linux/packaging/AppRun" > "$dir/AppRun"
chmod 755 "$dir/AppRun" "$dir/usr/lib/satas/satas" "$dir/usr/lib/satas/satas-recorder"
desktop-file-validate "$dir/app.satas.satas.desktop"
echo "needs glibc $wanted; $(ls "$dir/usr/lib/spare" | wc -l) spare libraries, $(du -sh "$dir/usr/lib/spare" | cut -f1)"

ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$tool" --no-appstream --runtime-file "$runtime" "$dir" "$out/Satas-$version-x86_64.AppImage"
chmod 755 "$out/Satas-$version-x86_64.AppImage"
cp "$root/linux/packaging/install.sh" "$dir/"
chmod 755 "$dir/install.sh"
tar -C "$(dirname "$dir")" --owner=0 --group=0 -czf "$out/Satas-$version-linux-x64.tar.gz" "Satas-$version"
rm -rf "$(dirname "$dir")"
ls -la "$out"
