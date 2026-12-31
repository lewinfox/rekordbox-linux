# rekordbox 7.2.x under patched wine-staging 11.16, via github.com/MrNorm/rekordbox-wine.
# Build:  ./build.sh      Run:  ./run.sh

# ============================================================================
# NTSync-capable Wine staging 11.16
#
# WineHQ's Ubuntu 24.04 ("noble") packages are built against the original
# 6.8 kernel headers, which predate <linux/ntsync.h>. Their wineserver has no
# NTSync support at all, regardless of /dev/ntsync being passed into the
# container. Build the full Wine staging tree against a current UAPI header
# here, then install it over WineHQ's packages in the final image.
#
# WINE_VERSION pins the Wine source, Wine Staging patchset and WineHQ package
# version together; update both checksums when changing it.
# ============================================================================
ARG WINE_VERSION=11.16
ARG WINE_SRC_SHA256=c66e2090343dcd727f7f7fd2f87ee0bfb0b118790c1d745ab7b8a4c3a4197f2f
ARG WINE_STAGING_SHA256=28eb4f177bd6aaeacd23439b5acb973a368fd6a8f94783716da1d9345834ef70

FROM ubuntu:24.04 AS wine-ntsync

ARG WINE_VERSION
ARG WINE_SRC_SHA256
ARG WINE_STAGING_SHA256
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    autoconf automake bsdextrautils build-essential ca-certificates curl file flex bison gawk git gettext \
    libasound2-dev libavcodec-dev libavformat-dev libavutil-dev \
    libdbus-1-dev libegl-dev libfontconfig-dev libfreetype-dev libgl-dev \
    libgnutls28-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
    libpulse-dev libudev-dev \
    libusb-1.0-0-dev libvulkan-dev libwayland-dev \
    libx11-dev libxcomposite-dev libxcursor-dev libxext-dev libxfixes-dev \
    libxi-dev libxinerama-dev libxkbcommon-dev libxkbregistry-dev libxrandr-dev \
    libxrender-dev libxshmfence-dev libxxf86vm-dev patch perl pkg-config \
    python3 xz-utils \
    gcc-mingw-w64-x86-64 g++-mingw-w64-x86-64 gcc-mingw-w64-i686 g++-mingw-w64-i686 \
 && rm -rf /var/lib/apt/lists/*

# Wine's configure only checks whether <linux/ntsync.h> exists. Ship the
# Linux 6.14+ UAPI header instead of relying on Ubuntu 24.04's 6.8 headers.
COPY files/linux-ntsync.h /usr/include/linux/ntsync.h

RUN set -eux; \
    mkdir -p /src; cd /src; \
    curl -fsSL -o wine-$WINE_VERSION.tar.xz \
      "https://dl.winehq.org/wine/source/${WINE_VERSION%%.*}.x/wine-$WINE_VERSION.tar.xz"; \
    echo "$WINE_SRC_SHA256  wine-$WINE_VERSION.tar.xz" | sha256sum -c -; \
    tar -xf wine-$WINE_VERSION.tar.xz; \
    curl -fsSL -o wine-staging-$WINE_VERSION.tar.gz \
      "https://gitlab.winehq.org/wine/wine-staging/-/archive/v$WINE_VERSION/wine-staging-v$WINE_VERSION.tar.gz"; \
    echo "$WINE_STAGING_SHA256  wine-staging-$WINE_VERSION.tar.gz" | sha256sum -c -; \
    tar -xf wine-staging-$WINE_VERSION.tar.gz; \
    cd /src/wine-$WINE_VERSION; \
    python3 /src/wine-staging-v$WINE_VERSION/staging/patchinstall.py --all; \
    ./configure --enable-archs=i386,x86_64 --disable-tests \
      --prefix=/opt/wine-staging --libdir=/opt/wine-staging/lib; \
    make -j"$(nproc)"; \
    make install; \
    test "$(/opt/wine-staging/bin/wine --version)" = "wine-$WINE_VERSION (Staging)"; \
    strings /opt/wine-staging/bin/wineserver | grep -q '/dev/ntsync'; \
    strings /opt/wine-staging/lib/wine/x86_64-unix/ntdll.so | grep -qi ntsync; \
    test -f /opt/wine-staging/lib/wine/x86_64-unix/winealsa.so; \
    test -f /opt/wine-staging/lib/wine/x86_64-unix/winex11.so; \
    test -f /opt/wine-staging/lib/wine/x86_64-unix/winegstreamer.so; \
    test -f /opt/wine-staging/lib/wine/x86_64-unix/winepulse.so; \
    test -f /opt/wine-staging/lib/wine/x86_64-unix/winewayland.so; \
    test -f /opt/wine-staging/lib/wine/x86_64-unix/winevulkan.so; \
    test -f /opt/wine-staging/lib/wine/x86_64-windows/ntdll.dll; \
    test -f /opt/wine-staging/lib/wine/i386-windows/ntdll.dll; \
    find /opt/wine-staging/bin /opt/wine-staging/lib/wine/x86_64-unix -type f \
      -exec sh -c 'for f; do case "$(file -b "$f")" in *ELF*) strip --strip-unneeded "$f";; esac; done' _ {} +; \
    find /opt/wine-staging/lib/wine/x86_64-windows -type f \
      \( -name '*.dll' -o -name '*.exe' -o -name '*.drv' -o -name '*.sys' -o -name '*.ocx' -o -name '*.cpl' -o -name '*.acm' \) \
      -exec x86_64-w64-mingw32-strip --strip-debug {} +; \
    find /opt/wine-staging/lib/wine/i386-windows -type f \
      \( -name '*.dll' -o -name '*.exe' -o -name '*.drv' -o -name '*.sys' -o -name '*.ocx' -o -name '*.cpl' -o -name '*.acm' \) \
      -exec i686-w64-mingw32-strip --strip-debug {} +; \
    test "$(/opt/wine-staging/bin/wine --version)" = "wine-$WINE_VERSION (Staging)"; \
    rm -rf /src

FROM ubuntu:24.04

ARG WINE_VERSION
ARG RBW_COMMIT=74dd927
ARG UID=1000
ARG GID=1000

ENV DEBIAN_FRONTEND=noninteractive

# WineHQ repo, wine-staging pinned to the one version the patch series fits.
RUN dpkg --add-architecture i386 \
 && PKG_VER="${WINE_VERSION}~noble-1" \
 && apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl gnupg \
 && mkdir -p /etc/apt/keyrings \
 && curl -fsSL https://dl.winehq.org/wine-builds/winehq.key \
    | gpg --dearmor -o /etc/apt/keyrings/winehq-archive.key \
 && curl -fsSL -o /etc/apt/sources.list.d/winehq-noble.sources \
    https://dl.winehq.org/wine-builds/ubuntu/dists/noble/winehq-noble.sources \
 && apt-get update \
 && apt-get install -y --install-recommends \
    "winehq-staging=$PKG_VER" "wine-staging=$PKG_VER" \
    "wine-staging-amd64=$PKG_VER" "wine-staging-i386:i386=$PKG_VER" \
 && apt-mark hold winehq-staging wine-staging wine-staging-amd64 wine-staging-i386:i386 \
 && rm -rf /opt/wine-staging \
 && rm -rf /var/lib/apt/lists/*

# Build tools (from packaging/debian/control) plus runtime helpers.
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential git make gcc clang lld python3 flex bison binutils xz-utils patch file \
    devscripts debhelper \
    libx11-dev libxext-dev libxrandr-dev libxcomposite-dev libxfixes-dev \
    libxi-dev libxcursor-dev libxrender-dev libxinerama-dev \
    libasound2-dev libdbus-1-dev libfreetype-dev libgnutls28-dev \
    libusb-1.0-0-dev libudev-dev libfontconfig-dev \
    libgl-dev libegl-dev libvulkan-dev libxxf86vm-dev libxkbcommon-dev libxshmfence-dev \
    alsa-utils pipewire-alsa pulseaudio-utils usbutils kmod \
    fonts-noto-core fonts-liberation2 xdg-utils \
 && rm -rf /var/lib/apt/lists/*

# Use our full source build (NTSync compiled in) instead of WineHQ's noble
# binaries. The WineHQ packages stay installed to provide /usr/bin symlinks and
# runtime dependencies; their /opt/wine-staging tree was deleted in the install
# layer above so no stock i386/amd64 files are mixed with the new build.
COPY --from=wine-ntsync /opt/wine-staging /opt/wine-staging

# Build and install the rekordbox-wine package (20-30 min: compiles patched Wine parts).
RUN git clone https://github.com/MrNorm/rekordbox-wine.git /src/rekordbox-wine \
 && cd /src/rekordbox-wine && git checkout $RBW_COMMIT \
 && packaging/build-deb.sh /src/dist \
 && apt-get update && apt-get install -y /src/dist/rekordbox-wine_*.deb \
 && strings /usr/share/rekordbox-wine/winedll/winex11.so | grep -q eglGetProcAddress \
    || { echo "patched winex11.so has no OpenGL support (missing GL/EGL -dev headers)"; exit 1; } \
 && rm -rf /var/lib/apt/lists/*

# Wine's .NET (Mono) and browser (Gecko) add-ons, in the shared folder Wine checks
# first, so new prefixes don't prompt to download them. Versions must match Wine.
ARG MONO_VER=11.3.0
ARG GECKO_VER=2.47.4
RUN d=/opt/wine-staging/share/wine \
 && mkdir -p $d/mono $d/gecko \
 && curl -fsSL https://dl.winehq.org/wine/wine-mono/$MONO_VER/wine-mono-$MONO_VER-x86.tar.xz | tar -xJ -C $d/mono \
 && for a in x86 x86_64; do \
      curl -fsSL https://dl.winehq.org/wine/wine-gecko/$GECKO_VER/wine-gecko-$GECKO_VER-$a.tar.xz | tar -xJ -C $d/gecko; \
    done

# Mesa OpenGL/Vulkan drivers: wined3d (Direct3D) renders through these.
RUN apt-get update && apt-get install -y --no-install-recommends unzip mesa-utils vulkan-tools \
    libgl1 libglx-mesa0 libegl1 libegl-mesa0 libgl1-mesa-dri mesa-vulkan-drivers libvulkan1 \
    libgl1:i386 libglx-mesa0:i386 libegl1:i386 libegl-mesa0:i386 libgl1-mesa-dri:i386 mesa-vulkan-drivers:i386 libvulkan1:i386 && rm -rf /var/lib/apt/lists/*

# GStreamer decoders: Wine decodes MP3/AAC through these (plugins-base alone reads no MP3).
# icoutils: pulls the app icon out of rekordbox.exe for the desktop launcher.
RUN apt-get update && apt-get install -y --no-install-recommends \
    gstreamer1.0-plugins-good gstreamer1.0-plugins-ugly gstreamer1.0-libav gstreamer1.0-tools \
    icoutils \
 && rm -rf /var/lib/apt/lists/*

# Microsoft core fonts (real Arial, Verdana...). rekordbox's UI is Arial and draws
# through DirectWrite, which ignores Wine's font replacements; without Arial, text
# (BPM values etc.) is set in a wider fallback and truncated with ellipses.
# Installing means accepting Microsoft's core fonts EULA.
RUN echo "ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true" | debconf-set-selections \
 && apt-get update && apt-get install -y --no-install-recommends ttf-mscorefonts-installer \
 && fc-list | grep -qi "Arial.ttf" \
 && rm -rf /var/lib/apt/lists/*

# Patched dwrite.dll (Wine's text drawing). Stock Wine reads a NULL pointer on some
# track names (emoji etc.) and rekordbox's window freezes, and it has no fallback font
# for emoji, so they draw as empty boxes; see the patches. Symbola supplies the emoji
# glyphs. Builds only that DLL from the matching Wine source, borrowing import
# libraries from the package.
RUN apt-get update && apt-get install -y --no-install-recommends fonts-symbola \
 && fc-list | grep -qi "Symbola" \
 && rm -rf /var/lib/apt/lists/*
COPY files/dwrite-null-text.patch files/dwrite-emoji-fallback.patch /tmp/
RUN v="${WINE_VERSION}" && pe=/opt/wine-staging/lib/wine/x86_64-windows \
 && mkdir /tmp/wb && cd /tmp/wb \
 && curl -fsSL "https://dl.winehq.org/wine/source/${v%%.*}.x/wine-$v.tar.xz" | tar -xJ \
 && cd "wine-$v" && for p in /tmp/dwrite-*.patch; do patch -p1 < "$p" || exit 1; done \
 && ./configure --enable-win64 --disable-tests >/dev/null \
 && make -j"$(nproc)" tools/winebuild/winebuild >/dev/null \
 && for t in $(grep -oE '^dlls/[^ :]+/x86_64-windows/lib[^ :]+\.a:' Makefile | tr -d ':' | sort -u); do \
      if [ -f "$pe/$(basename "$t")" ] && [ ! -e "$t" ]; then mkdir -p "$(dirname "$t")" && cp "$pe/$(basename "$t")" "$t"; fi; \
    done \
 && touch -d '+1 day' dlls/*/x86_64-windows/lib*.a \
 && make -j"$(nproc)" dlls/dwrite/x86_64-windows/dwrite.dll >/dev/null \
 && [ "$(strings -a dlls/dwrite/x86_64-windows/dwrite.dll | grep -c RBW-DWRITE)" -gt 0 ] \
 && [ "$(strings -a -el dlls/dwrite/x86_64-windows/dwrite.dll | grep -c Symbola)" -gt 0 ] \
 && install -m644 dlls/dwrite/x86_64-windows/dwrite.dll "$pe/dwrite.dll" \
 && cd / && rm -rf /tmp/wb /tmp/dwrite-*.patch

# Non-root user matching the host uid, in the host's audio group (gid 29).
RUN (userdel -r ubuntu 2>/dev/null || true) \
 && groupadd -g $GID dj && useradd -m -u $UID -g $GID -G audio -s /bin/bash dj
RUN install -d -o dj -g dj -m 700 /run/user/$UID
COPY files/xdg-open /usr/local/bin/xdg-open
COPY files/devmirror /usr/local/bin/devmirror
USER dj
WORKDIR /home/dj
ENV WINEDEBUG=-all XDG_RUNTIME_DIR=/run/user/1000

CMD ["rekordbox-wine"]
