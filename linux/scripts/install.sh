#!/usr/bin/env sh
# Install Planchette for Linux from an unpacked release.
#   ./install.sh            → ~/.local (no root needed)
#   sudo ./install.sh       → /usr/local (as root, the default is system-wide)
# Needs GTK 4, VTE for GTK 4 and libcurl (Debian/Ubuntu: libgtk-4-1 libvte-2.91-gtk4-0 libcurl4;
# Fedora: gtk4 vte291-gtk4 libcurl; Arch: gtk4 vte4 curl). tmux is optional (durable terminals).
set -eu
if [ -n "${1:-}" ]; then prefix="$1"
elif [ "$(id -u)" = 0 ]; then prefix=/usr/local
else prefix="$HOME/.local"; fi
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$prefix/bin" "$prefix/libexec/planchette" "$prefix/share"
install -m 755 "$here/bin/planchette-app" "$prefix/bin/planchette-app"
install -m 755 "$here/libexec/planchette/planchette-hook" "$prefix/libexec/planchette/planchette-hook"
rm -rf "$prefix/share/planchette"
cp -R "$here/share/planchette" "$prefix/share/planchette"
mkdir -p "$prefix/share/applications" "$prefix/share/icons/hicolor/512x512/apps"
# The launcher gets the full path: a desktop's PATH often lacks ~/.local/bin.
sed "s|^Exec=planchette-app|Exec=$prefix/bin/planchette-app|" "$here/share/applications/app.planchette.Planchette.desktop" \
  > "$prefix/share/applications/app.planchette.Planchette.desktop"
cp "$here/share/icons/hicolor/512x512/apps/app.planchette.Planchette.png" "$prefix/share/icons/hicolor/512x512/apps/"
command -v update-desktop-database >/dev/null && update-desktop-database "$prefix/share/applications" 2>/dev/null || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q "$prefix/share/icons/hicolor" 2>/dev/null || true
missing=""
for lib in libgtk-4.so.1 libvte-2.91-gtk4.so.0 libcurl.so.4; do
  ldconfig -p 2>/dev/null | grep -q "$lib" || missing="$missing $lib"
done
echo "Installed Planchette to $prefix (run: planchette-app [folder])"
[ -z "$missing" ] || echo "Missing libraries:$missing — install GTK 4, VTE for GTK 4 and libcurl (see the comment at the top of this script)."
case ":$PATH:" in *":$prefix/bin:"*) ;; *) echo "Note: $prefix/bin is not on your PATH." ;; esac
