# HyperLED-hyperhdr

Reproducible **100% headless** build of [HyperHDR `v22.0.0.0`](https://github.com/awawa-dev/HyperHDR/tree/v22.0.0.0) packaged as both a portable `.AppImage` and a pre-extracted `.tar.zst` AppDir for [**HyperLED**](https://github.com/wholee/HyperLED).

> [!IMPORTANT]
> Report issues with this headless HyperHDR build to [**HyperLED Issues**](https://github.com/wholee/HyperLED/issues), **not** to upstream HyperHDR.

## Architectural Design

- **Zero WebUI & External Port Surface:**
  - Built with `-DUSE_EMBEDDED_WEB_RESOURCES=OFF` and `-DENABLE_PROTOBUF=OFF` (no `www/` HTML/JS/CSS/SVG assets compiled into the binary; `LedDeviceSchemas.qrc` remains compiled into `led-drivers` so `config/getschema` returns full controller JSON Schemas).
  - Skips instantiating `WebServer` (`:8090` HTTP / `:8092` HTTPS) and `SSDPHandler` (`:1900`), while keeping `BonjourBrowserWrapper` active for mDNS LED device discovery (WLED, Hue, Nanoleaf).
- **Loopback-Only JSON-RPC & Ephemeral `HYPERLED_RPC_SECRET`:**
  - `JsonServer` (`:19444`) binds strictly to `127.0.0.1` (`QHostAddress::LocalHost`) unless `HYPERLED_ALLOW_REMOTE_RPC=1` is explicitly set.
  - When `HYPERLED_RPC_SECRET` (37+ characters, e.g. a 256-bit hex secret) is passed in the environment by HyperLED, unauthenticated connections receive zero access and `authorize/login` grants full `_authorized` + `_adminAuthorized` over loopback on a constant-time match—eliminating user passwords, SQLite `auth` table SHA-512 bootstrapping, and brute-force lockout counters.
- **Private `0600` FlatBuffers UNIX Socket:**
  - Disables TCP `:19400` by default (`HYPERLED_ENABLE_FLATBUF_TCP=1` re-enables it when needed) and binds the local FlatBuffers UNIX socket to `HYPERLED_FLATBUF_UNIX_SOCKET` (default `/tmp/hyperhdr-domain`) with `QLocalServer::UserAccessOption` (`0600` user-only permissions).
- **Pre-Generated 3D HDR LUT & Live HDR Toggling:**
  - Generates HyperHDR's 144 MiB BT.2020 PQ → sRGB 3D LUT at build time (`--export-lut`), compresses it with `zstd -19` (`usr/bin/lut_lin_tables.3d.zst`, ~15.5 MiB), and enables live `videomodehdr` / `COMP_HDR` tone-mapping activation without grabbers or daemon restarts.
- **Universal Debian 12 (`glibc 2.36`) Baseline:**
  - Compiled in `debian:bookworm` with headless `QT_QPA_PLATFORM=offscreen` so one binary runs across SteamOS, Arch/CachyOS, Fedora/Bazzite, Ubuntu 22.04+/24.04+, Debian 12+, and Batocera v37–v43+.

## Patches (`patches/`)

1. **`0000-lut-export-and-fallback.patch`** — Adds `--export-lut` for build-time 3D LUT generation and keeps runtime `FlatBuffersServer::requestLUT()` working in grabber-less builds.
2. **`0001-headless-loopback-rpc.patch`** — Skips `WebServer`/`:8090` and `SSDPHandler`, binds `JsonServer` to `127.0.0.1`, adds `HYPERLED_RPC_SECRET` constant-time loopback admin auth, disables TCP `:19400` by default, and adds `HYPERLED_FLATBUF_UNIX_SOCKET` with `0600` socket permissions.
3. **`0002-flatbuffers-live-hdr-toggle.patch`** — Allows `videomodehdr` / `COMP_HDR` RPC calls to load and toggle 3D LUT HDR tone-mapping live even when booted in SDR mode.

## Building Locally

```bash
mkdir -p dist
docker build -t hyperled-hyperhdr-builder .
docker run --rm -u "$(id -u):$(id -g)" -v "$PWD/dist:/export" hyperled-hyperhdr-builder
```
