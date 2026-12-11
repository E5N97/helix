#!/bin/bash
# Builds SideStore's em_proxy (AGPL-3.0) for iOS into Dependencies/em_proxy: the WireGuard loopback that
# built-in JIT uses when WireGuard stands in for LocalDevVPN. Paths are remapped so no machine's home folder
# ends up in Helix.
set -euo pipefail
EM_PROXY_REF=v0.9.3
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$EM_PROXY_REF" https://github.com/SideStore/em_proxy.git "$WORK/em_proxy"
cd "$WORK/em_proxy"
# Helix: answer a stale session with a fresh handshake, so JIT doesn't wait 10-15 s after the proxy restarts.
git apply "$ROOT/.github/em_proxy-fast-handshake.patch"
rustup target add aarch64-apple-ios >/dev/null
export IPHONEOS_DEPLOYMENT_TARGET=15.0
export RUSTFLAGS="--remap-path-prefix=$PWD=em_proxy --remap-path-prefix=$HOME/.cargo=cargo --remap-path-prefix=$HOME/.rustup=rustup"
export CFLAGS="-ffile-prefix-map=$HOME/.cargo=cargo -fdebug-prefix-map=$HOME/.cargo=cargo"
export ASMFLAGS="-fdebug-prefix-map=$HOME/.cargo=cargo"
cargo build -q --release --target aarch64-apple-ios
mkdir -p "$ROOT/Dependencies/em_proxy"
cp target/aarch64-apple-ios/release/libem_proxy.a include/EMProxy/em_proxy.h "$ROOT/Dependencies/em_proxy/"
printf 'module em_proxy [system] {\n  header "em_proxy.h"\n  export *\n}\n' > "$ROOT/Dependencies/em_proxy/module.modulemap"
rm -rf "$WORK"
