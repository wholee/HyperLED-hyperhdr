#!/bin/sh
#
# stage-appdir-deps.sh - Package a built headless HyperHDR AppDir into an AppImage & AppDir archive.
#
# Runs inside a Debian 12 (bookworm, glibc 2.36) build container after HyperHDR
# has been staged into $APPDIR/usr/bin. This script:
#   1. Copies HyperHDR licenses, icon, and headless Qt6 plugins (offscreen, tls, sqldrivers).
#   2. Resolves shared-library dependencies via ldd, excluding base glibc/C++ ABI
#      and host driver libraries so the bundle runs across Linux distributions.
#   3. Collects Debian package copyright files and metadata (PACKAGES.txt) for
#      every bundled shared library and Qt6 plugin.
#   4. Generates the headless AppRun launcher and packages both a pre-extracted
#      .tar.zst AppDir and a single-file .AppImage.
#
# Usage: stage-appdir-deps.sh <appdir> <output-appimage> [output-appdir-tar-zst]

set -eu
APPDIR="$1"
OUT_APPIMAGE="$2"
OUT_TAR_ZST="${3:-}"

mkdir -p \
    "$APPDIR/usr/lib" \
    "$APPDIR/usr/plugins/platforms" \
    "$APPDIR/usr/share/licenses/hyperhdr" \
    "$APPDIR/usr/share/licenses/system" \
    /workspace/out

cp LICENSE "$APPDIR/usr/share/licenses/hyperhdr/LICENSE"
cp 3RD_PARTY_LICENSES "$APPDIR/usr/share/licenses/hyperhdr/3RD_PARTY_LICENSES"
cp resources/icons/hyperhdr-icon-256px.png "$APPDIR/hyperhdr.png"

QT_PLUGINS_ROOT="$(qmake6 -query QT_INSTALL_PLUGINS 2>/dev/null || ls -d /usr/lib/*-linux-gnu/qt6/plugins 2>/dev/null | head -n 1 || echo /usr/lib/qt6/plugins)"

PLUGIN_FILES=""
if [ -f "$QT_PLUGINS_ROOT/platforms/libqoffscreen.so" ]; then
    cp -L "$QT_PLUGINS_ROOT/platforms/libqoffscreen.so" "$APPDIR/usr/plugins/platforms/"
    PLUGIN_FILES="$PLUGIN_FILES $QT_PLUGINS_ROOT/platforms/libqoffscreen.so"
fi

for d in tls sqldrivers; do
    if [ -d "$QT_PLUGINS_ROOT/$d" ]; then
        mkdir -p "$APPDIR/usr/plugins/$d"
        for pfile in "$QT_PLUGINS_ROOT/$d"/*.so; do
            [ -e "$pfile" ] || continue
            cp -L "$pfile" "$APPDIR/usr/plugins/$d/"
            PLUGIN_FILES="$PLUGIN_FILES $pfile"
        done
    fi
done

LIBS_LIST="$(mktemp)"
PKGS_LIST="$(mktemp)"
trap 'rm -f "$LIBS_LIST" "$PKGS_LIST"' EXIT

# Walk shared-library dependencies of hyperhdr and bundled Qt6 plugins,
# excluding base OS C/C++ runtime, GPU/display drivers, and D-Bus libraries.
ldd "$APPDIR/usr/bin/hyperhdr" "$APPDIR"/usr/plugins/*/*.so 2>/dev/null \
    | awk '/=> \// {print $3}' \
    | sort -u \
    | grep -vE '/(ld-linux|libc\.so|libm\.so|libdl\.so|librt\.so|libpthread\.so|libresolv\.so|libutil\.so|libnss_|libstdc\+\+\.so|libgcc_s\.so|libGL\.so|libEGL\.so|libGLX\.so|libGLdispatch\.so|libOpenGL\.so|libdrm\.so|libgbm\.so|libvulkan\.so|libX11\.so|libxcb\.so|libasound\.so|libdbus-1\.so)' \
    > "$LIBS_LIST" || true

resolve_pkg() {
    target_lib="$1"
    real_lib="$(readlink -f "$target_lib" 2>/dev/null || printf '%s' "$target_lib")"
    alt_usr="/usr${target_lib#/usr}"
    alt_root="${real_lib#/usr}"
    if command -v dpkg-query >/dev/null 2>&1; then
        for cand in "$target_lib" "$real_lib" "$alt_usr" "$alt_root"; do
            [ -n "$cand" ] || continue
            res="$(dpkg-query -S "$cand" 2>/dev/null | head -n 1 | cut -d: -f1 | tr -d ' ' || true)"
            if [ -n "$res" ]; then
                printf '%s\n' "$res"
                return 0
            fi
        done
    elif command -v pacman >/dev/null 2>&1; then
        pacman -Qoq "$target_lib" 2>/dev/null || pacman -Qoq "$real_lib" 2>/dev/null || true
    fi
}

while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    cp -L "$lib" "$APPDIR/usr/lib/"
    pkg="$(resolve_pkg "$lib")"
    if [ -n "$pkg" ]; then
        printf '%s\n' "$pkg" >> "$PKGS_LIST"
    fi
done < "$LIBS_LIST"

for pfile in $PLUGIN_FILES; do
    [ -e "$pfile" ] || continue
    pkg="$(resolve_pkg "$pfile")"
    if [ -n "$pkg" ]; then
        printf '%s\n' "$pkg" >> "$PKGS_LIST"
    fi
done

if [ -d "/usr/share/common-licenses" ]; then
    cp -r /usr/share/common-licenses "$APPDIR/usr/share/licenses/system/"
fi

sort -u "$PKGS_LIST" | while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    pkg_base="${pkg%%:*}"
    if [ -f "/usr/share/doc/$pkg_base/copyright" ]; then
        mkdir -p "$APPDIR/usr/share/licenses/system/$pkg_base"
        cp "/usr/share/doc/$pkg_base/copyright" "$APPDIR/usr/share/licenses/system/$pkg_base/copyright"
    elif [ -d "/usr/share/licenses/$pkg_base" ]; then
        cp -r "/usr/share/licenses/$pkg_base" "$APPDIR/usr/share/licenses/system/"
    fi
    if command -v dpkg-query >/dev/null 2>&1; then
        dpkg-query -W -f='Name: ${Package}\nVersion: ${Version}\nURL: ${Homepage}\n\n' "$pkg" \
            >> "$APPDIR/usr/share/licenses/system/PACKAGES.txt" 2>/dev/null || true
    elif command -v pacman >/dev/null 2>&1; then
        pacman -Qi "$pkg" 2>/dev/null | grep -E '^(Name|Version|Licenses|URL)[[:space:]]*:' \
            >> "$APPDIR/usr/share/licenses/system/PACKAGES.txt" || true
        printf '\n' >> "$APPDIR/usr/share/licenses/system/PACKAGES.txt"
    fi
done

# Headless AppRun entrypoint: unconditionally runs under Qt offscreen platform.
printf '%s\n' \
    '#!/bin/sh' \
    'HERE="$(dirname "$(readlink -f "$0")")"' \
    'export LD_LIBRARY_PATH="$HERE/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"' \
    'export QT_PLUGIN_PATH="$HERE/usr/plugins"' \
    'export QT_QPA_PLATFORM=offscreen' \
    'exec "$HERE/usr/bin/hyperhdr" "$@"' \
    > "$APPDIR/AppRun"
chmod +x "$APPDIR/AppRun"

printf '%s\n' \
    '[Desktop Entry]' \
    'Type=Application' \
    'Name=HyperHDR Headless' \
    'Exec=hyperhdr' \
    'Icon=hyperhdr' \
    'Terminal=true' \
    'Categories=Utility;AudioVideo;' \
    > "$APPDIR/hyperhdr.desktop"

if [ -n "$OUT_TAR_ZST" ]; then
    STAGE_PARENT="$(dirname "$APPDIR")"
    STAGE_BASE="$(basename "$APPDIR")"
    tar -C "$STAGE_PARENT" -cf - "$STAGE_BASE" | zstd -19 -T0 -o "$OUT_TAR_ZST"
fi

HOST_ARCH="$(uname -m)"
ARCH="$HOST_ARCH" /workspace/appimagetool/squashfs-root/AppRun "$APPDIR" "$OUT_APPIMAGE"
