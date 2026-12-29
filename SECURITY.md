# Security

## Reporting a problem

Please do not open a public issue. Use
[private vulnerability reporting](https://github.com/ultrathinker/count-dictula/security/advisories/new)
instead.

Only the latest release is supported.

## What the program can do, and what it does with it

Count Dictula needs things that deserve some care:

- **Keyboard and mouse.** It watches for its own shortcut, the hold key and the chosen mouse buttons,
  and for Enter and Esc while it listens. Other keys are passed on. Nothing is stored or logged.
- **Microphone.** It is open only while you dictate. Audio stays in memory and is dropped afterwards.
- **Clipboard.** Text is delivered through the clipboard. If you choose not to leave it there, the text
  is marked so that clipboard history and cloud sync skip it, and what was there before comes back.
- **Network.** Used only when you press *Download* for a language. The file comes from a fixed commit of
  TinyASR on GitHub over HTTPS and is used only if its SHA-256 is the one built into the program.

It runs without administrator rights and does not update itself. macOS asks you before it lets the program
hear the microphone, or see and press keys.
