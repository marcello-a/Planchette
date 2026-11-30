# Build and test image for the Linux frontend.
#   docker build -t planchette-linux-dev linux
#   docker run --rm -v "$PWD:/src" -w /src/linux planchette-linux-dev swift build
FROM swift:6.2-noble
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      libgtk-4-dev libvte-2.91-gtk4-dev pkg-config \
      xvfb xauth x11-apps imagemagick dbus-x11 libnotify-bin \
      tmux zsh git lsof procps fonts-dejavu-core adwaita-icon-theme librsvg2-common python3 netcat-openbsd xdotool x11-xkb-utils \
 && rm -rf /var/lib/apt/lists/*
