# Changelog

Notable changes to MacMiniDisc, newest first. Every merge of a feature branch into `main` raises the minor version. Versions 0.3.0 and later are on the [Releases](../../releases) page as a DMG; earlier versions were not published.

## 0.7.2 – 2026-12-30

### Added

- During a transfer, the queue shows how long it still takes, such as “About 12 minutes left”, below “Transferring track 2 of 4”. The estimate follows the speed the player actually reaches and includes tracks that are still being read from an audio CD.
- Clicking the Mini Player's display during a transfer switches to the remaining time (“REMAIN 12 MIN”), then to the disc title, and back to the progress.

### Changed

- In a narrow window, the header of the queue page uses two rows during a transfer, so the heading and the remaining time stay readable.

## 0.7.1 – 2026-12-24

### Added

- A Retro app icon next to Light and Dark in Settings > Appearance: a MiniDisc in a beige housing, with a rainbow in the colors of the Retro appearance and an orange shutter. As with the light icon, it shows in the Dock while MacMiniDisc is running. The About window shows it in the Retro appearance.

### Changed

- The app icons in Settings > Appearance are in the same order as the appearances above them: Light, Retro, Dark. The dark icon is still the default.

## 0.7.0 – 2026-12-24

### Added

- Retro, a new choice next to System, Light and Dark in Settings > Appearance, inspired by beige hi-fi decks and computers of the 1980s. The sidebar, the toolbar and the bars at the bottom are a beige housing around cream-colored lists, with four color stripes below the toolbar. Buttons look like raised keys, and the Mini Player has cassette-deck keys below its display. Selections and controls are teal, everything on its way to the MiniDisc is orange, and warnings are dark red. System keeps switching between Light and Dark only.

### Changed

- The Mini Player's display no longer has a border in any appearance: the dark outline and the shadow along its top edge are gone, and its color reaches the rounded edge. Apart from that, Light and Dark look the same as before.

## 0.6.0 – 2026-12-21

### Added

- Playlist Composer, a notepad for planning MiniDisc playlists in its own fixed-width window. Open it with the clipboard icon above the queue in the sidebar or with Window › Playlist Composer (⌥⌘P). Drag in tracks from the CD page, files and folders from the Finder, or tracks from the Music app, reorder them, and add notes as placeholders with an estimated length. Several playlists, each with a target disc (MD 60, 74, 80 or the inserted MD) and a recording mode; the bar shows how much time is used and left. Everything saves itself.
- Tracks from an audio CD are saved losslessly (Apple Lossless) as soon as they go into a playlist, so the playlist no longer needs the CD. If the CD was ejected first, the composer saves the missing tracks the next time the CD is inserted. On the CD page, “Add to Playlist Composer” in the context menu does the same.
- “To the MiniDisc…” puts the playlist's tracks into the queue in their order, in the playlist's mode, and can transfer them right away. Notes are skipped, and a blank disc can take the playlist's name as its title. The playlist stays in the composer.

### Changed

- Tooltips appear after 0.3 s instead of 1.5 s, in a slightly larger font.
- The sidebar can be at most 360 pt wide, and the window at least 840 pt (was 760 pt), so the content always has room next to the widest sidebar.
- The window is at least 700 pt tall (was 512 pt), so the sidebar has room for the CD, the queue and the disc without scrolling in most cases.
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
