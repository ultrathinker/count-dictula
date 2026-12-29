#!/bin/bash
# Builds "build/app/Count Dictula.app", or in another folder of build, ready to run.
# Run fetch-deps.sh and build-speech.sh first. SIGN_IDENTITY names a certificate to sign with.
set -euo pipefail
cd "$(dirname "$0")/../.."
app="build/${1:-app}/Count Dictula.app"
version=$(sed -n 's/^ *version: "\(.*\)"$/\1/p' app/package.blood)
export MACOSX_DEPLOYMENT_TARGET=15.0
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/models"
blood build dictula.main -o "$app/Contents/MacOS/count-dictula"
sed "s/@VERSION@/$version/" macos/Info.plist > "$app/Contents/Info.plist"
cp macos/count-dictula.icns "$app/Contents/Resources/"

# The same texts as in the installer for Windows. Those of Blood come with its release.
licenses="$app/Contents/Resources/licenses"
blood=$(dirname "$(realpath "$(command -v blood)")")
mkdir -p "$licenses"
cp LICENSE "$licenses/Count Dictula.txt"
cp THIRD-PARTY-NOTICES.md "$licenses/Third-party notices.txt"
cp build/tinyasr/LICENSE "$licenses/TinyASR.txt"
cp third_party/silero-vad.LICENSE "$licenses/Silero VAD.txt"
cp third_party/rust.LICENSE "$licenses/Rust.txt"
[ -f "$blood/LICENSE" ] && cp "$blood/LICENSE" "$licenses/Blood.txt"
[ -f "$blood/THIRD-PARTY-NOTICES.md" ] && cp "$blood/THIRD-PARTY-NOTICES.md" "$licenses/Blood notices.txt"
[ -f "$blood/UNICODE-LICENSE.txt" ] && cp "$blood/UNICODE-LICENSE.txt" "$licenses/Unicode.txt"

for name in en-ru-uk.tzf silero_vad.onnx tinylid.bin; do cp "build/models/$name" "$app/Contents/Resources/models/"; done

# macOS remembers permissions by signature, so an unsigned build asks again after every change.
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} --entitlements macos/entitlements.plist --sign "$SIGN_IDENTITY" "$app"
else
    codesign --force --options runtime --entitlements macos/entitlements.plist --sign - "$app"
fi
codesign --verify --strict "$app"
echo "built $app $version: $(du -sh "$app" | cut -f1)"
