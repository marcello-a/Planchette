#!/usr/bin/env bash
# Install the release tarball on a clean Ubuntu (no Swift) and start it.
#   docker run --rm -v "$PWD/linux:/w" ubuntu:24.04 bash /w/scripts/test-install.sh
set -uo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq && apt-get install -y -qq --no-install-recommends libgtk-4-1 libvte-2.91-gtk4-0 libcurl4 \
  xvfb dbus-x11 python3 netcat-openbsd tmux librsvg2-common adwaita-icon-theme imagemagick >/dev/null
tar -C /tmp -xzf /w/dist/planchette-*-linux-*.tar.gz
cd /tmp/planchette-*-linux-*/ && ./install.sh   # as root: /usr/local
trap 'kill $(jobs -p) 2>/dev/null' EXIT   # Xvfb and the app must not outlive the test
export SHELL=/bin/bash GTK_A11Y=none
fail=0
planchette-app --version || fail=1
mkdir -p ~/work/demo && Xvfb :98 -screen 0 1400x900x24 >/dev/null 2>&1 & sleep 1
DISPLAY=:98 GDK_BACKEND=x11 GSK_RENDERER=cairo dbus-run-session -- planchette-app ~/work/demo >/tmp/app.log 2>&1 &
sleep 5
test -x ~/.planchette/planchette-hook && echo "PASS hook forwarder deployed" || { echo "FAIL hook forwarder"; fail=1; }
file_type=$(head -c 4 ~/.planchette/planchette-hook | od -An -c | tr -d ' ')
[ "$file_type" = "177ELF" ] && echo "PASS native helper chosen" || echo "INFO forwarder is the script ($file_type)"
test -x ~/.planchette/planchette && echo "PASS CLI deployed" || { echo "FAIL CLI"; fail=1; }
grep -q planchette-hook ~/.claude/settings.json && echo "PASS Claude Code hooks installed" || { echo "FAIL settings.json"; fail=1; }
PLANCHETTE_SOCKET=$(cat ~/.planchette/socket) ~/.planchette/planchette session list | grep -q '"demo"' \
  && echo "PASS CLI reaches the app" || { echo "FAIL CLI reach"; fail=1; }
DISPLAY=:98 import -window root /w/.out/installed.png
grep -q "^Exec=/usr/local/bin/planchette-app" /usr/local/share/applications/app.planchette.Planchette.desktop \
  && echo "PASS desktop entry starts the installed app" || { echo "FAIL desktop entry"; fail=1; }
grep -v "a11y\|DRI3\|accelerated" /tmp/app.log | tail -5
exit $fail
