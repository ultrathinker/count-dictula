#!/bin/bash
# Packs the program into dist/count-dictula-VERSION.dmg. Run build.sh first. With NOTARY_PROFILE, the
# name of a notarytool profile, Apple checks the image, which macOS then opens without questions.
set -euo pipefail
cd "$(dirname "$0")/../.."
app="build/${1:-app}/Count Dictula.app"
version=$(sed -n 's/^ *version: "\(.*\)"$/\1/p' app/package.blood)
dmg=dist/count-dictula-$version.dmg
stage=$(mktemp -d)
mkdir -p dist
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname "Count Dictula" -srcfolder "$stage" -format ULFO "$dmg"
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --timestamp ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} --sign "$SIGN_IDENTITY" "$dmg"
fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} --wait
    xcrun stapler staple "$dmg"
fi
(cd dist && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256")
ls -l "$dmg"
