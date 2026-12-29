#!/bin/bash
# Downloads TinyASR (Apache-2.0) at a fixed commit: its source, the speech model and the voice
# detector. Every file is checked against third_party/tinyasr.sums before it is used.
set -euo pipefail
cd "$(dirname "$0")/../.."
commit=$(sed -n "s/^\$commit = '\([0-9a-f]*\)'.*/\1/p" scripts/fetch-deps.ps1)
mkdir -p build/tinyasr build/models

matches() { [ -f "$2" ] && echo "$1  $2" | shasum -a 256 -c --status; }

# One request for all files: GitHub refuses many small ones from machines that share an address.
missing=()
while read -r hash name; do
    [ -n "$name" ] && ! matches "$hash" "build/tinyasr/$name" && missing+=("/$name")
done < <(tr -d '\r' < third_party/tinyasr.sums)
if [ ${#missing[@]} -gt 0 ]; then
    clone=$(mktemp -d)
    git -C "$clone" init -q
    git -C "$clone" remote add origin https://github.com/dkaraush/tinyasr
    git -C "$clone" sparse-checkout set --no-cone "${missing[@]}"
    git -C "$clone" fetch -q --depth 1 --filter=blob:none origin "$commit"
    git -C "$clone" checkout -q FETCH_HEAD
    while read -r hash name; do
        [ -n "$name" ] || continue
        target=build/tinyasr/$name
        matches "$hash" "$target" && continue
        matches "$hash" "$clone/$name" || { echo "checksum mismatch: $name" >&2; exit 1; }
        mkdir -p "$(dirname "$target")"
        cp "$clone/$name" "$target"
        echo "fetched $name"
    done < <(tr -d '\r' < third_party/tinyasr.sums)
fi

# The recognizer reads its models uncompressed.
for name in en-ru-uk.tzf silero_vad.onnx tinylid.bin; do
    [ -f "build/models/$name" ] || gunzip -c "build/tinyasr/models/$name.gz" > "build/models/$name"
done
