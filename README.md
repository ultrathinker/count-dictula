<p align="center">
  <img src="branding/icon-1024.png" width="160" alt="The crest of Count Dictula: a pale profile against a golden moon">
</p>

<h1 align="center">Count Dictula</h1>

<p align="center"><b>Offline voice typing, written in Blood.</b></p>

<p align="center">
  <a href="https://github.com/ultrathinker/count-dictula/actions/workflows/ci.yml"><img src="https://github.com/ultrathinker/count-dictula/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-a80f23" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-a80f23" alt="Windows 10 and 11">
  <img src="https://img.shields.io/badge/macOS-15%2B-a80f23" alt="macOS 15 or later">
  <a href="https://github.com/anomalyco/blood"><img src="https://img.shields.io/badge/written%20in-Blood-a80f23" alt="Written in Blood"></a>
</p>

Press a key, speak, and your words appear in whatever window you are typing in. You see them while
you are still talking. Everything runs on your own processor: no cloud, no account, no graphics card.

<p align="center">
  <img src="docs/screenshots/overlay.webp" width="700" alt="The overlay: words appear and cool down while the voice moves behind them">
</p>

## What the Count can do

- **Live text.** Words appear while you speak, and the last three lines stay in view.
- **Three ways to wake him.** Press a shortcut and press it again, hold a key, or use a side button of the mouse.
- **Easy to finish.** Press the shortcut again, press Enter or click the paper plane, and the text is written where your cursor is. Esc throws it away.
- **A mouse button for Enter.** Talk with one side button and send with the other: it writes the text and presses Enter.
- **80 languages and scripts.** English, Russian and Ukrainian come with the program. The others are one click and 30 to 40 MB away, and then work offline too.
- **More than one at a time.** Choose all the languages you speak, and the Count hears which one it is.
- **Quiet, please.** Music fades to a whisper while you talk, or to silence, and comes back as loud as it was. Calls are left alone.
- **Your own words.** Give him names and terms he should expect.
- **Two looks.** The crypt, or a plain window like the settings of your own system, light or dark. A button at the top of the settings changes between them at once.
- **Out of the way.** He lives in the tray, or in the menu bar of a Mac. The overlay can show the words, only your voice, or nothing.

<h2 align="center">Normal View</h2>

<p align="center">
  <img src="docs/screenshots/settings.webp" width="600" alt="The settings window in the crypt of the Count">
</p>

<h2 align="center">Boring View</h2>

<p align="center">
  <img src="docs/screenshots/settings-plain.webp" width="600" alt="The same settings in the plain look">
</p>

## Install on Windows

1. Download `count-dictula-…-setup.exe` from [Releases](https://github.com/ultrathinker/count-dictula/releases).
2. Run it. It installs for you only and does not ask for administrator rights.
3. Click into any text field, press <kbd>Ctrl</kbd>+<kbd>Alt</kbd>+<kbd>Space</kbd>, talk, and press it again.

You need 64-bit Windows 10 (version 1809) or Windows 11, and a processor with AVX2, which nearly all
have had since about 2015.

The installer is not signed yet, so Windows may say that it does not know the publisher. Choose *More
info*, then *Run anyway*. `SHA256SUMS.txt` in the release lets you check the file first.

## Install on a Mac

1. Download `count-dictula-….dmg` from [Releases](https://github.com/ultrathinker/count-dictula/releases), open it and drag the Count into *Applications*.
2. Open him. His settings have a button that asks macOS for what he needs: the microphone, to hear you, and *Accessibility*, to notice his keys and to type into other programs.
3. Click into any text field, press <kbd>Control</kbd>+<kbd>Shift</kbd>+<kbd>Space</kbd>, talk, and press it again.

You need macOS 15 or later and a Mac with Apple silicon. The disk image is signed, and Apple has
checked it.

## Keys

| | At first | Can be changed |
|---|---|---|
| Press, talk, press again | <kbd>Ctrl</kbd>+<kbd>Alt</kbd>+<kbd>Space</kbd>, on a Mac <kbd>Control</kbd>+<kbd>Shift</kbd>+<kbd>Space</kbd> | yes |
| Hold and talk | right <kbd>Ctrl</kbd>, on a Mac right <kbd>Option</kbd> | another key, or off |
| Mouse button to talk: click twice, or hold | off | back, forward, middle |
| Mouse button for Enter | off | back, forward, middle |
| Write it, while talking | <kbd>Enter</kbd> or the paper plane | |
| Forget it, while talking | <kbd>Esc</kbd> | |

## Privacy

Your voice never leaves the computer. The program keeps no recordings and no history, and the
microphone is open only while you talk. It goes online for one thing only: when you press *Download*
for another language, it gets that file from the TinyASR project on GitHub and checks it. Your settings are one file,
`%APPDATA%\Count Dictula\settings.json` or `~/Library/Application Support/Count Dictula/settings.json`.

To type into other programs, the Count puts the text on the clipboard and presses
<kbd>Ctrl</kbd>+<kbd>V</kbd>, or <kbd>Command</kbd>+<kbd>V</kbd> on a Mac. By default the text stays on the clipboard; you can have the previous
contents put back instead.

## Good to know

- Windows does not let ordinary programs press keys in programs that run as administrator. There, paste the text yourself.
- One recording is in one language. When you have chosen several, the Count decides within the first second or two of speech; close relatives such as Russian and Ukrainian may take him a little longer.

## Build it yourself

See [CONTRIBUTING.md](CONTRIBUTING.md). In short, with the compilers in place:

```powershell
scripts\fetch-deps.ps1     # TinyASR and the model, each file checked
scripts\build-speech.ps1   # the recognizer, as a static library
scripts\build.ps1          # build\app\count-dictula.exe
```

On a Mac the scripts of the same names are in `scripts/mac`.

## How it is made

| Folder | What is in it |
|---|---|
| [`core`](core) | The rules, the same on every system: keys, settings, transcript, line breaking, sounds. Tested |
| [`app`](app) | The program: the listening loop, the windows and everything that is drawn |
| [`app/native`](app/native) | A thin layer for keyboard, mouse, microphone, clipboard and tray: C for Windows, Objective-C for macOS |

## License

[MIT](LICENSE). Speech recognition by [TinyASR](https://github.com/dkaraush/tinyasr) (Apache-2.0) and
[Silero VAD](https://github.com/snakers4/silero-vad) (MIT); see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

Count Dictula is an independent project. It is not affiliated with Telegram, Anomaly, Silero or the
authors of TinyASR.
