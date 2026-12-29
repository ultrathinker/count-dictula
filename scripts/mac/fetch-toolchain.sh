#!/bin/bash
# Downloads Blood at a fixed version into build/toolchain and checks it. On your own computer you can
# install it in the usual way instead.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build/toolchain/blood
[ -x build/toolchain/blood/blood ] && exit 0
file=build/toolchain/blood-0.0.26-macos-arm64.tar.gz
curl -sSfL --retry 3 -o "$file" https://github.com/anomalyco/blood/releases/download/v0.0.26/blood-0.0.26-macos-arm64.tar.gz
echo "d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028  $file" | shasum -a 256 -c -
tar -xzf "$file" -C build/toolchain/blood
