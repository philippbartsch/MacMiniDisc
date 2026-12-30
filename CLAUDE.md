# MacMiniDisc – notes for coding agents

Native macOS app (Swift 6, SwiftUI, macOS 26) for NetMD MiniDisc players over USB. The NetMD protocol is a Swift port of [netmd-js](https://github.com/cybercase/netmd-js); the functional model is [Web MiniDisc Pro](https://github.com/asivery/webminidisc). License GPL-2.0. Overview for humans: `README.md`.

## Layout

- `MacMiniDisc/`: the SwiftUI app. `AppModel` holds device, disc and session, `UploadQueue` the queue (encoding and transfer), `AudioCDModel` the inserted audio CD. State lives in `@Observable` models; concurrency uses async/await and actors.
- `Packages/NetMDKit/`: Swift package with four libraries.
  - `NetMDKit`: USB via IOUSBHost, commands and replies (port of `netmd-interface`, `netmd-commands`, `query-utils`), crypto (EKB, DES/3DES via CommonCrypto), device list.
  - `AudioPipeline`: decoding with AVFoundation to 44.1 kHz / 16 bit, loudness, LP2/LP4 encoding.
  - `CAtracDEnc`: unmodified excerpt of [atracdenc](https://github.com/dcherednik/atracdenc) (LGPL-2.1) behind a C interface. Source and commit are in `atracdenc/HERKUNFT.md`; do not edit the excerpt by hand.
  - `AudioCD`: CD detection (DiskArbitration), table of contents, CD-Text, MusicBrainz, Cover Art Archive.
- `MacMiniDiscTests/`: app tests. `Packages/NetMDKit/Tests/`: package tests (Swift Testing), with recorded replies of a Sony MZ-N707 as test data.
- `Tools/`: scripts for building, the string catalogs and the app icons.

No third-party libraries besides atracdenc: Apple frameworks only.

## Build and test

- The build cache lives in `build/DerivedData.noindex`. Every `xcodebuild` call gets `-derivedDataPath build/DerivedData.noindex`, otherwise it lands in `~/Library/Developer/Xcode/DerivedData`. Spotlight skips folders ending in `.noindex`, so it only finds the apps in `build/`.
- `Tools/build-app.sh [Release|Debug]` builds the checked-out branch: on main to `build/MacMiniDisc.app`, otherwise to `build/<last part of the branch name>/MacMiniDisc.app`, same app name in a subfolder per branch. Do not make further copies of the app.
- `Tools/build-dmg.sh` builds Release and packs the app into `build/MacMiniDisc-<version>.dmg` for a GitHub release.
- Package tests: `cd Packages/NetMDKit && swift test`. App tests: `xcodebuild -project MacMiniDisc.xcodeproj -scheme MacMiniDisc -derivedDataPath build/DerivedData.noindex -only-testing:MacMiniDiscTests test`. Neither needs a player.
- Run long builds and tests with a time limit (`timeout`); a hanging test otherwise blocks the rest silently. After a `timeout` around `swift test`, `swiftpm-testing-helper` may keep running.
- Debug builds are ad-hoc signed, so macOS treats every rebuild as a new app and asks again for access, e.g. to removable volumes (audio CD) or to the project folder. The test “Katalog vollständig und aktuell” (`LocalizationTests`) reads the catalogs from the project folder and waits on that prompt if nobody answers; skip it with `-skip-testing:MacMiniDiscTests/LocalizationTests/complete(_:)`.
- Release strips the debug symbols from the binary (`DEPLOYMENT_POSTPROCESSING`, `STRIP_STYLE = debugging` in the MacMiniDisc target). Without that, the binary contains hundreds of paths to the project folder, including the Mac's user name. Keep it.
- Signing is ad hoc (“Sign to Run Locally”): no team, no App Sandbox, no hardened runtime, no notarization.
- `Config/Info.plist` is the complete Info.plist (`GENERATE_INFOPLIST_FILE = NO`). The build phase “Build-Nummer setzen” writes the UTC timestamp of the build as `CFBundleVersion`, so macOS always treats a new build as newer.

## Text and languages

- The interface's development language is German, with an English translation. Strings live in string catalogs: `MacMiniDisc/Localizable.xcstrings`, `MacMiniDisc/InfoPlist.xcstrings` and one `Localizable.xcstrings` per package target.
- Every new string needs an English translation. `xcodebuild` does not sync the catalogs: run `Tools/sync-strings.sh` after a Debug build.
- Code comments are in German. Commit messages and branch names are in English, as are `README.md` and `CHANGELOG.md`.

## Branches and versions

- `main` always holds the current stable release. New work happens on `feature/<name>` and reaches main only after review, via `git merge --no-ff`.
- A feature branch notes its user-visible changes under “Unreleased” at the top of `CHANGELOG.md`.
- Every merge of a feature branch into main raises the minor version (0.4.0 → 0.5.0) in its own commit right after the merge (“Version x.y.0: <feature>”). That commit changes `MARKETING_VERSION` in `Config/Version.xcconfig` and turns “Unreleased” in `CHANGELOG.md` into “x.y.0 – <date>”. Then rebuild the app from main and delete the branch's app.
- The version is set only in `Config/Version.xcconfig`, the base configuration of the project; app and tests inherit it. Never set `MARKETING_VERSION` in the build settings of the project or a target: that would override the file. The build sets the build number itself.

## NetMD pitfalls

- A player can be used by only one program at a time. If a second instance runs or Web MiniDisc is connected in a browser, the app says who holds it.
- All device access goes through the session's queue (`NetMDSession`), one call after another, never in parallel.
- Never abort a transfer in the middle of a track. After a track is announced, NetMD has no abort; the player expects every byte. An MZ-N707 stopped answering and only came back after unplugging. Cancelling therefore takes effect after the current track.
- Writing tests on a real device (transfer, delete, rename) only with a test disc. No firmware, factory-mode or TOC commands.
- After an edit, the MZ-N707 writes the table of contents only after about three minutes or after Stop on the device, and keeps the disc until then (“Finalize”).
- SP transfers at about 340 KB/s, roughly 32 s per minute of audio plus 7–9 s per track, because the player still writes its buffer after the last byte. LP2 runs at about 17 times playing speed plus 11 s per track, LP4 at about 45 times plus 16 s (MZ-N707).
- With a weak battery the MZ-N707 stops taking data in the middle of an LP2 track and drops off USB about 12 s later, while SP still works. The disc stays intact.
- Track lengths: the frame byte counts sound groups of 512 samples (1/86.13 s). NetMDKit, like netmd-js, uses 1/512 s, so sums can be 1–2 s short.
- The device reports “used” as playing time but “total” and “free” in SP time, so the usage bar is too full with LP tracks (open issue).
- USB hubs and adapters are a common source of errors.
- To watch the protocol: `/usr/bin/log stream --level debug --predicate 'subsystem == "MacMiniDisc.NetMDKit"'` (in zsh, `log` is a builtin).

## Audio CD and MusicBrainz

- Query MusicBrainz at most once per second, with the user agent “MacMiniDisc ( address )”. The address comes from the settings and is empty at first; then the user agent is just “MacMiniDisc”. Results are cached in “Application Support/MacMiniDisc”.
- Tests run without network (fixtures, a `URLProtocol` stub).

## A second instance for testing

- Start it from the cache (`build/DerivedData.noindex/Build/Products/Debug/MacMiniDisc.app`), not from another copy.
- All instances share the work folders in the temporary folder (`MacMiniDisc-CD`, `MacMiniDisc-Upload`), and launch and quit clean them up. Debug builds accept `-temporaryFolder <path>` for separate folders; `-ignoreDevices YES` leaves the player to the other instance.
- The test notifications `MacMiniDisc.debug.*` reach every running instance.
- All instances share the settings (same bundle ID). Back up the settings before tests and restore them afterwards.
