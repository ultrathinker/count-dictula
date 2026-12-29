# Contributing

Bug reports, ideas and pull requests are welcome.

## What you need

- 64-bit Windows 10 or 11
- [Blood](https://github.com/anomalyco/blood) 0.0.26
- [LLVM](https://github.com/llvm/llvm-project/releases) 23 with clang; set `BLOOD_CC` to its `clang.exe`
- [Rust](https://rustup.rs), for the speech recognizer
- Visual Studio 2022 Build Tools with the C++ workload
- [Inno Setup](https://jrsoftware.org/isinfo.php) 6.7 or newer, only for the installer

`scripts\fetch-toolchain.ps1` downloads the right Blood and LLVM into `build\toolchain`, if you would
rather not install them.

## Building

In the *x64 Native Tools Command Prompt*, start `powershell` and run:

```powershell
scripts\fetch-deps.ps1     # TinyASR and its models; every file is checked
scripts\build-speech.ps1   # the recognizer, as a static library
scripts\build.ps1          # build\app\count-dictula.exe
scripts\package.ps1        # dist\count-dictula-…-setup.exe
```

## Checking

```powershell
blood check --all-errors
blood test core
```

Try speech without a microphone:

```powershell
build\app\count-dictula.exe --transcribe recording.wav en      # 16 kHz, mono, 16 bits
build\app\count-dictula.exe --transcribe recording.wav en,de   # finds out which one it is
build\app\count-dictula.exe --settings trial.json --microphone recording.wav
```

The last one runs beside your own Count Dictula, with settings and downloaded models of its own.
`scripts\test-dictation.ps1` dictates into a window with real key presses, and
`scripts\test-installer.ps1` installs and removes the program. Both are meant for a machine that nobody
is using, and the CI runs them.

## Style

- Rules that do not need Windows go into `core`, with tests next to them.
- `app/native` stays thin: it hands over what Windows knows and decides nothing.
- Comments say why, in plain English. Names are whole words.
- One change per pull request, please, with a sentence on what the user will notice.

## Languages and models

[`core/languages.blood`](core/languages.blood) lists the languages, their model files and checksums. They
belong to the TinyASR commit in `scripts/fetch-deps.ps1`; change both together.
