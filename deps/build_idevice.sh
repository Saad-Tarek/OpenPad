#!/bin/bash
# Builds libidevice_ffi.a, the library ScreenControl uses to reach this iPad's own developer services.
# Source: jkcoxson/idevice + idevice-patch/ (from EliotAndres/iphone-use-app 193e111, AGPL-3.0).
# Needs rustup with the aarch64-apple-ios target. Device only: there is no simulator build.
set -euo pipefail
DEPS=$(cd "$(dirname "$0")" && pwd)
SRC=${IDEVICE_SRC:-$DEPS/build/idevice}
OUT=$DEPS/libs/idevice
if [ ! -d "$SRC" ]; then
  git clone https://github.com/jkcoxson/idevice.git "$SRC"
  git -C "$SRC" checkout -q 3854a5d
  git -C "$SRC" apply "$DEPS/idevice-patch/idevice.patch"
fi
cp "$DEPS/idevice-patch/probe.rs" "$SRC/ffi/src/core_device/probe.rs"
cd "$SRC"
export PATH="$(dirname "$(rustup which cargo)"):$PATH"
export BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(xcrun --sdk iphoneos --show-sdk-path)"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
# No LTO or bitcode: a much smaller library. Do not `strip -S` it, that breaks linking.
export CARGO_PROFILE_RELEASE_LTO=false RUSTFLAGS="-C embed-bitcode=no"
cargo build --release -p idevice-ffi --target aarch64-apple-ios --no-default-features \
  --features "ring,obfuscate,core_device,tunnel_tcp_stack,tcp,installation_proxy,mobile_image_mounter,cryptexd,tss,heartbeat,diagnostics_relay,springboardservices"
mkdir -p "$OUT"
cp target/aarch64-apple-ios/release/libidevice_ffi.a ffi/idevice.h "$OUT/"
printf 'module idevice [system] {\n  header "idevice.h"\n  export *\n}\n' > "$OUT/module.modulemap"
