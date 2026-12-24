# MacMiniDisc

A native macOS app (Swift, SwiftUI) for NetMD MiniDisc players over USB. It is built mainly for one job: getting music onto a MiniDisc via NetMD. Hi-MD support may follow in a later release.

![MacMiniDisc copying an audio CD to a Sony MZ-N707](.github/screenshot.png)

## Download

Get the DMG from [Releases](../../releases/latest), open it and drag MacMiniDisc onto Applications. You need macOS 26 and a NetMD player with USB. For audio CDs you also need a CD drive connected to the Mac. What changed in each version is in [CHANGELOG.md](CHANGELOG.md).

The app is ad-hoc signed and **not notarized** by Apple, so macOS blocks it the first time. To open it anyway, try to open it once, then click “Open Anyway” in System Settings › Privacy & Security. Or run this in Terminal:

```sh
xattr -dr com.apple.quarantine /Applications/MacMiniDisc.app
```

## Features

- Transfer audio files in SP, LP2 or LP4 (ATRAC3). Drag them in from the Finder or the Music app. The queue fills even without a player connected, encodes LP tracks ahead of time, checks the free space and can even out the loudness.
- Copy audio CDs from a drive on the Mac, with track names from CD-Text or [MusicBrainz](https://musicbrainz.org) and cover art from the Cover Art Archive. Play them through the Mac with their own volume slider.
- Edit the disc: rename the disc and tracks (also full-width), move, group and delete tracks, control playback, undo.
- Plan playlists in the Playlist Composer: drag in tracks from CDs and files, reorder them, see how they fit on a 60, 74 or 80 minute disc, then send them to the queue in that order. CD tracks are saved losslessly right away, so the CD is not needed later.
- German and English interface. Light and dark appearance, plus a retro look in the beige of 1980s hi-fi decks.

## Limitations

- NetMD only: no Hi-MD discs, and no copying of tracks from the player back to the Mac.
- Tested with a Sony MZ-N707. The app recognizes the other NetMD players from the netmd-js device list, but they are untested.
- A player can only be used by one program at a time, so close Web MiniDisc in the browser first.
- With LP tracks on the disc, the usage bar shows more than is actually used.
- NetMD has no volume command: the MiniDisc plays through the player, and its volume is set there.
- If something goes wrong, Help › Copy Error Report puts the details on the clipboard.

## Building

Requires macOS 26 and Xcode 26 or later. Open `MacMiniDisc.xcodeproj` and run the **MacMiniDisc** scheme, or use the command line:

```sh
Tools/build-app.sh                         # Release build, build/MacMiniDisc.app
Tools/build-dmg.sh                         # DMG, build/MacMiniDisc-<version>.dmg
cd Packages/NetMDKit && swift test         # package tests, no player needed
```

`main` always holds the current stable release. New work happens on `feature/…` branches. Notes for coding agents are in [CLAUDE.md](CLAUDE.md).

## License and credits

GPL-2.0, see `LICENSE`. The NetMD protocol is a Swift port of [netmd-js](https://github.com/cybercase/netmd-js) by Stefano Brilli and contributors, based on [linux-minidisc](https://github.com/linux-minidisc/linux-minidisc). The functional model is [Web MiniDisc Pro](https://github.com/asivery/webminidisc) by asivery and contributors.

LP2 and LP4 are encoded with [atracdenc](https://github.com/dcherednik/atracdenc) by Daniil Cherednik and contributors (LGPL-2.1 or later). An unmodified excerpt, including [KISS FFT](https://github.com/mborgerding/kissfft) (BSD-3-Clause) and tables from [FFmpeg](https://ffmpeg.org) (LGPL-2.1), lives in `Packages/NetMDKit/Sources/CAtracDEnc/atracdenc` with its own `LICENSE`.
