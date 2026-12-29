#!/bin/bash
# Downloads TinyASR (Apache-2.0) at a fixed commit: its source, the speech model and the voice
# detector. Every file is checked against third_party/tinyasr.sums before it is used.
set -euo pipefail
cd "$(dirname "$0")/../.."
commit=$(sed -n "s/^\$commit = '\([0-9a-f]*\)'.*/\1/p" scripts/fetch-deps.ps1)
mkdir -p build/tinyasr build/models

matches() { [ -f "$2" ] && echo "$1  $2" | shasum -a 256 -c --status; }

while read -r hash name; do
    [ -n "$name" ] || continue
    target=build/tinyasr/$name
    matches "$hash" "$target" && continue
    mkdir -p "$(dirname "$target")"
    curl -sSfL --retry 3 -o "$target.part" "https://raw.githubusercontent.com/dkaraush/tinyasr/$commit/$name"
    matches "$hash" "$target.part" || { echo "checksum mismatch: $name" >&2; exit 1; }
    mv -f "$target.part" "$target"
    echo "fetched $name"
done < <(tr -d '\r' < third_party/tinyasr.sums)

# The recognizer reads its models uncompressed.
for name in en-ru-uk.tzf silero_vad.onnx tinylid.bin; do
    [ -f "build/models/$name" ] || gunzip -c "build/tinyasr/models/$name.gz" > "build/models/$name"
done
