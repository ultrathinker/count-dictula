# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org).

## [Unreleased]

## [0.4.0] - 2027-01-01

### Added

- Music fades while you talk and comes back afterwards. A tenth of it stays in the background, or nothing, or
  all of it if you choose *Normal* in the new line *Music while I talk*. On Windows this is done to each
  program that makes sound, on a Mac to the volume of the loudspeakers. Programs in a call are left alone

## [0.3.1] - 2026-12-31

### Fixed

- The settings are no longer cut off when you go over to a screen with another scale, such as a projector,
  while they are minimized. They also become lower on a low screen and have their usual size again afterwards
- The settings cannot be made so narrow that the controls are cut off
- A click on the icon in the tray or the menu bar brings back the settings if they are minimized or behind
  other windows

## [0.3.0] - 2026-12-30

### Added

- A second look for the settings and the overlay, like the settings of Windows 11 or macOS, light or dark
  as the system is. A button at the top of the settings changes between it and the crypt

### Fixed

- The recording ends when the screen is locked or the computer goes to sleep, instead of listening on
- Command + Q, logging out and shutting down close the program on a Mac with a window open
- Right Alt works as the hold key on keyboards with AltGr, and Enter writes the text while it is held
- The keys keep working if Windows is slow to answer, and after sleep
- The overlay goes as soon as the words are written
- Your words stay on the clipboard if they could not be typed
- Large pictures survive on the clipboard while the text is written
- The mouse button for Enter presses it even if nothing was said
- A shortcut works at once after recording a new one was given up with Esc
- The settings no longer open at every login if nothing was ever changed in them
- A language can be downloaded again if there was no room for it on the disk
- Enter on the keypad of a Mac
- The disk image has all license texts

## [0.2.0] - 2026-12-29

- Count Dictula for macOS 15 and later on Apple silicon

## [0.1.0] - 2026-12-29

The first release.

- Offline voice typing into any window, with the words shown while you speak
- Start with a shortcut, a held key or a mouse button; Enter writes, Esc forgets
- A mouse button that presses Enter
- 80 languages and scripts: English, Russian and Ukrainian included, others to download
- Several languages at once, told apart by the first words
- Your own names and terms
- An overlay with the words, only the voice, or none
- An installer that needs no administrator rights

[Unreleased]: https://github.com/ultrathinker/count-dictula/compare/v0.4.0...HEAD
[0.4.0]: https://github.com/ultrathinker/count-dictula/compare/v0.3.1...v0.4.0
[0.3.1]: https://github.com/ultrathinker/count-dictula/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/ultrathinker/count-dictula/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/ultrathinker/count-dictula/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/ultrathinker/count-dictula/releases/tag/v0.1.0
