#!/bin/bash
# Tries dictation with real key presses: see test-dictation.m. For a Mac that nobody is using.
set -euo pipefail
cd "$(dirname "$0")/../.."
app="${1:-build/app/Count Dictula.app}"
trial=$PWD/build/trial
mkdir -p "$trial"
say -v Samantha -o "$trial/sentence.wav" --data-format=LEI16@16000 'Good evening. I will write down every word you say.'
xcrun clang -Wall -Wextra -fobjc-arc -framework AppKit -framework AudioToolbox -framework Carbon -framework CoreAudio -o "$trial/test-dictation" scripts/mac/test-dictation.m
"$trial/test-dictation" "$app/Contents/MacOS/count-dictula" "$trial" "$trial/sentence.wav"
