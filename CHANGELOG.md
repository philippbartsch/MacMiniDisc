# Changelog

Notable changes to MacMiniDisc, newest first. Every merge of a feature branch into `main` raises the minor version. Versions 0.3.0 and later are on the [Releases](../../releases) page as a DMG; earlier versions were not published.

## Unreleased

### Changed

- The disc symbol in the Mini Player display now spins with two opposite slices dark, instead of one.
- The sidebar can be at most 360 pt wide, and the window at least 840 pt (was 760 pt), so the content always has room next to the widest sidebar.
- The window is at least 760 pt tall (was 512 pt), so the sidebar fits without scrolling even when the CD, a full queue and a disc with four groups are shown.
- The CD cover shows a loading animation while it comes from MusicBrainz.

### Fixed

- The volume slider's knob now reaches both ends of the track at 0 and at full volume.
- Dragging the sidebar very wide no longer pushes the sidebar out of the window on the left and the content out on the right.

## 0.5.0 – 2026-12-20

### Added

- Volume slider in the Mini Player for audio CD playback, in the same row as the buttons. MacMiniDisc remembers the setting. The slider only appears for the audio CD: the MiniDisc plays through the player's own output, and NetMD has no volume command, so its volume is set with the VOL buttons on the player.
- The queue can be filled without a connected player or an inserted disc: drag files into the window, choose Add Tracks (⌘O), or add tracks from an audio CD. Transfer stays unavailable until a recordable disc is ready, and the queue says what is missing.

### Changed

- “No Device” is now “No MD Device” when no MiniDisc player is connected.
- The Mini Player's buttons are left-aligned and keep their place when switching between MiniDisc and CD, so neither the buttons nor the display move.
- The sidebar heading “In the CD Drive” shows a CD instead of a drive.
- The version number is set in one place, `Config/Version.xcconfig`, instead of four times in the Xcode project.
- Added this changelog.

## 0.4.0 – 2026-12-20

### Added

- New setting “Open MacMiniDisc when an audio CD is inserted” in Settings › Audio CD. It makes MacMiniDisc the macOS action for music CDs and restores the previous action when switched off.
- Click the CD cover to see it enlarged, loaded at 1200 px from the Cover Art Archive.
- A CD item next to the player in the toolbar shows the state of the inserted CD. Its popover lists album, artist, content, where the names come from, release, disc ID and drive, with Show CD, Eject and Search Again.

### Changed

- In a narrow window, Transfer shows only its icon so the toolbar stays complete.
- The CD page says “Names from MusicBrainz” again instead of “Source: MusicBrainz” (likewise for CD-Text and macOS).

## 0.3.0 – 2026-12-20

First public release.

### Added

- Play an audio CD through the Mac. The Mini Player and its display show either the MiniDisc or the CD, and every track row has a play button. A notice explains that the MiniDisc can only be heard at the player's own audio output.
- Cover art for audio CDs from the Cover Art Archive.
- Optional email address for MusicBrainz requests in Settings. It is empty at first.
- Display styles Blue LCD and Red LED. Right-click the display to choose a style.

### Changed

- The menu bar has six menus instead of nine: tracks, disc and playback share the “Disc” menu.
- Release builds contain no debug symbols, and with them no paths from the build machine.

## 0.2.0 – 2026-12-19

Not published.

### Added

- Copy audio CDs from a drive on the Mac to the MiniDisc, with track names from CD-Text or MusicBrainz, gapless track boundaries and de-emphasis for CDs with pre-emphasis.
- Tracks read from a CD stay cached while the CD is inserted. File › Clear Cache… removes them and other leftover files.

## 0.1.0 – 2026-12-14

First version, not published.

### Added

- NetMD over USB (IOUSBHost), a Swift port of netmd-js. Recognizes the players from the netmd-js device list; tested with a Sony MZ-N707.
- Transfer audio files in SP, LP2 or LP4 (ATRAC3, LP encoded with atracdenc). Drag them in from the Finder or the Music app, folders included. The queue can be edited, encodes LP tracks ahead of time, checks the free space and can even out the loudness (EBU R128).
- Edit the disc: rename the disc and tracks (also full-width), move several tracks at once, edit groups, delete tracks or the whole disc, undo. Control playback. Finalize writes the table of contents right away.
- Free time per recording mode, progress in the Dock, notifications, error hints and Help › Copy Error Report.
- Sidebar with disc, groups and queue, and a Mini Player with a dot-matrix display (LCD, backlit LCD, VFD or off).
- German and English interface with a language setting, light, dark or system appearance, light or dark app icon, settings in four tabs.
