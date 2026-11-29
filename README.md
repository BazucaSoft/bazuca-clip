# Bazuca Clip

Clipboard history at the mouse cursor — a lightweight alternative to Maccy.

## Features

- **⌘⇧I** shows the last copies right at the mouse cursor.
- ↑↓ or the mouse to choose, Return or click to paste, Esc to close.
- Always pastes plain text.
- Private by design: the history lives in memory only and is gone when the app quits; contents are never logged.

## Requirements

macOS 12 or later, Apple silicon or Intel (one universal app).

## Install

1. Download `Bazuca-Clip.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move **Bazuca Clip.app** to **Applications** and open it.
3. macOS will say it can't verify the developer: Bazuca Soft apps are free and not notarized by Apple. Open
**System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to "Bazuca Clip" (only the first time).
4. Allow it in **System Settings › Privacy & Security › Accessibility** (it needs this to paste).

To start it automatically at login, run once in Terminal:

```sh
"/Applications/Bazuca Clip.app/Contents/MacOS/Bazuca Clip" install
```

(`uninstall` removes it again.)

Because the app isn't signed with a paid Apple certificate, macOS asks for the permissions again after each update.

## Build from source

Requires Xcode (the command line tools alone lack `actool`, used for the icon).

```sh
make            # builds and installs /Applications/Bazuca Clip.app
```

Optional `local.mk` (ignored by git) for your own settings, for example `SIGN = Apple Development` to sign with
your certificate so the permissions survive rebuilds.

## License

MIT — see [LICENSE](LICENSE). © 2026 Francisco Pedroso (Bazuca Soft).
