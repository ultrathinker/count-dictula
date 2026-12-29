#!/bin/bash
# Builds TinyASR as a static library for the app to link. Needs Rust.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
export MACOSX_DEPLOYMENT_TARGET=15.0
# Keep the paths of the machine that builds a release out of the program.
export RUSTFLAGS="--remap-path-prefix=$root/build/tinyasr=tinyasr --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=cargo --remap-path-prefix=$(rustc --print sysroot)=rust"
mkdir -p app/native/lib
(cd build/tinyasr && cargo rustc --release --lib --features c-api --crate-type staticlib --target-dir "$root/build/cargo")
cp build/cargo/release/libtinyasr.a app/native/lib/
echo "built app/native/lib/libtinyasr.a"
