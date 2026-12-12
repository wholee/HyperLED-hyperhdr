FROM debian:bookworm

ARG HYPERHDR_VERSION=v22.0.0.0

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    ca-certificates \
    cmake \
    desktop-file-utils \
    file \
    git \
    libdrm-dev \
    libegl-dev \
    libftdi1-dev \
    libgles-dev \
    libglvnd-dev \
    libjpeg62-turbo-dev \
    libqt6serialport6-dev \
    libqt6sql6-sqlite \
    libssl-dev \
    libsystemd-dev \
    libturbojpeg0-dev \
    libudev-dev \
    libusb-1.0-0-dev \
    libzstd-dev \
    pkg-config \
    qt6-base-dev \
    qt6-tools-dev \
    wget \
    xz-utils \
    zlib1g-dev \
    zstd && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /workspace/src
RUN git clone --recursive --shallow-submodules --depth 1 --branch "${HYPERHDR_VERSION}" \
    https://github.com/awawa-dev/HyperHDR.git hyperhdr

RUN set -eux && \
    mkdir -p /workspace/appimagetool /workspace/out && \
    ARCH="$(uname -m)" && \
    cd /workspace/appimagetool && \
    wget -qO /workspace/appimagetool/appimagetool \
        "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-${ARCH}.AppImage" && \
    chmod +x /workspace/appimagetool/appimagetool && \
    /workspace/appimagetool/appimagetool --appimage-extract && \
    rm -f /workspace/appimagetool/appimagetool

COPY stage-appdir-deps.sh /workspace/stage-appdir-deps.sh
RUN chmod +x /workspace/stage-appdir-deps.sh

WORKDIR /workspace/src/hyperhdr
COPY patches /workspace/patches
RUN set -eux && \
    for p in /workspace/patches/*.patch; do git apply --verbose "$p"; done

RUN set -eux && \
    ARCH="$(uname -m)" && \
    mkdir -p build-headless && cd build-headless && \
    cmake .. -DCMAKE_BUILD_TYPE=Release \
             -DUSE_SHARED_LIBS=OFF \
             -DENABLE_PIPEWIRE=OFF \
             -DENABLE_PIPEWIRE_EGL=OFF \
             -DENABLE_X11=OFF \
             -DENABLE_FRAMEBUFFER=OFF \
             -DENABLE_CEC=OFF \
             -DENABLE_MQTT=OFF \
             -DENABLE_SOUNDCAPLINUX=OFF \
             -DENABLE_V4L2=OFF \
             -DENABLE_PROTOBUF=OFF \
             -DENABLE_SYSTRAY=OFF \
             -DENABLE_POWER_MANAGEMENT=ON \
             -DUSE_SYSTEM_MQTT_LIBS=OFF \
             -DUSE_SYSTEM_FLATBUFFERS_LIBS=OFF \
             -DUSE_STATIC_QT_PLUGINS=OFF \
             -DUSE_EMBEDDED_WEB_RESOURCES=OFF && \
    make -j"$(nproc)" && \
    cd /workspace/src/hyperhdr && \
    STAGE=/workspace/appimage-stage && \
    APPDIR="$STAGE/HyperHDR-headless" && \
    mkdir -p "$APPDIR/usr/bin" "$STAGE/lut" /workspace/out && \
    cp build-headless/bin/hyperhdr "$APPDIR/usr/bin/" && \
    strip --strip-unneeded "$APPDIR/usr/bin/hyperhdr" && \
    cp LICENSE /workspace/out/LICENSE-HyperHDR && \
    cp 3RD_PARTY_LICENSES /workspace/out/3RD_PARTY_LICENSES-HyperHDR && \
    QT_QPA_PLATFORM=offscreen ./build-headless/bin/hyperhdr --export-lut -u "$STAGE/lut" && \
    zstd -19 -T0 --rm "$STAGE/lut/lut_lin_tables.3d" -o "$APPDIR/usr/bin/lut_lin_tables.3d.zst" && \
    zstd -t "$APPDIR/usr/bin/lut_lin_tables.3d.zst" && \
    test -s "$APPDIR/usr/bin/lut_lin_tables.3d.zst" && \
    /workspace/stage-appdir-deps.sh \
        "$APPDIR" \
        "/workspace/out/HyperHDR-headless-linux-${ARCH}.AppImage" \
        "/workspace/out/HyperHDR-headless-linux-${ARCH}.tar.zst" && \
    rm -rf "$STAGE" /workspace/appimagetool /workspace/src/hyperhdr /workspace/patches /workspace/stage-appdir-deps.sh && \
    cd /workspace/out && \
    sha256sum HyperHDR-headless-linux-* LICENSE-HyperHDR 3RD_PARTY_LICENSES-HyperHDR > SHA256SUMS

WORKDIR /workspace/out
CMD ["sh", "-c", "cp -a /workspace/out/* /export/"]
