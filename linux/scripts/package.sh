#!/usr/bin/env bash
# Build the Linux release tarball. Runs on Linux (or in the dev image:
# linux/scripts/build.sh bash scripts/package.sh). Output: linux/dist/.
#
# The tree is relocatable — install.sh copies it under a prefix (default ~/.local):
#   bin/planchette-app                 the app (Swift runtime linked in statically)
#   libexec/planchette/planchette-hook the native hook forwarder
#   share/planchette/                  hook script, CLI, screen rules, skills, hints
#   share/applications/, share/icons/  the desktop entry and its icon
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
root="$(cd "$here/.." && pwd)"
version="$(cat "$root/VERSION" | tr -d '[:space:]')"
arch="$(uname -m)"
name="planchette-$version-linux-$arch"
dist="$here/dist"
stage="$dist/$name"

cd "$here"
./scripts/link-shared.sh
swift build -c release --static-swift-stdlib
bin="$(swift build -c release --show-bin-path)/Planchette"

rm -rf "$stage" && mkdir -p "$stage/bin" "$stage/libexec/planchette" "$stage/share/planchette" \
  "$stage/share/applications" "$stage/share/icons/hicolor/512x512/apps"
install -m 755 "$bin" "$stage/bin/planchette-app"
strip "$stage/bin/planchette-app" 2>/dev/null || true
# --no-werror: a release must not stop on a warning a newer compiler adds (as package.sh on macOS).
sh "$root/hook/build-hook-helper.sh" --no-werror "$stage/libexec/planchette/planchette-hook"

res="$stage/share/planchette"
touch "$res/.bundle"
echo "$version" > "$res/VERSION"
install -m 755 "$root/hook/planchette-hook" "$res/planchette-hook"
install -m 755 "$root/hook/planchette" "$res/planchette"
cp "$root/rules/screen-rules.json" "$res/screen-rules.json"
mkdir -p "$res/skills" && cp -R "$root/skills/review-pr" "$res/skills/review-pr"
find "$res/skills" -name __pycache__ -prune -exec rm -rf {} +
[ -d "$root/hints" ] && cp -R "$root/hints" "$res/hints"

icon="$stage/share/icons/hicolor/512x512/apps/app.planchette.Planchette.png"
if command -v convert >/dev/null; then
  convert "$root/macos/Planchette/Resources/icon-1024.png" -resize 512x512 "$icon"
else
  cp "$root/macos/Planchette/Resources/icon-1024.png" "$icon"
fi
cat > "$stage/share/applications/app.planchette.Planchette.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Planchette
GenericName=Terminal for AI coding agents
Comment=Run many AI coding agents at once and see which one needs you
Exec=planchette-app %F
Icon=app.planchette.Planchette
Terminal=false
Categories=Development;System;TerminalEmulator;
MimeType=inode/directory;
StartupWMClass=app.planchette.Planchette
StartupNotify=true
DESKTOP
install -m 755 "$here/scripts/install.sh" "$stage/install.sh"
cp "$here/README.md" "$stage/README.md"

tar -C "$dist" -czf "$dist/$name.tar.gz" "$name"
( cd "$dist" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256" )
echo "$dist/$name.tar.gz"
