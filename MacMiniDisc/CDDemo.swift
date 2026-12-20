import AudioCD
import Foundation

/// Testhilfe für Bildschirmfotos ohne CD-Laufwerk: `-cdDemo YES` zeigt eine erfundene Audio-CD mit
/// Namen von MusicBrainz (drei Ausgaben zur Wahl), `reading` dieselbe, während die Namen noch
/// gesucht werden, `importing` während des Einlesens, `offline` mit MusicBrainz nicht erreichbar,
/// `emphasis` mit Pre-Emphasis.
/// `-cdDemoCover <MBID>` gibt der ersten Ausgabe diese MBID; die CD-Seite lädt dann deren echtes
/// Cover aus dem Cover Art Archive (mit `-temporaryFolder` in einen eigenen Ordner).
/// `-cdDemoFolder <Pfad>` legt die Titel in diesen Ordner („1 Abfahrt.aiff“ …), damit sich die
/// Demo-CD abspielen lässt; `-cdPlayerMuted YES` spielt dabei stumm.
/// Gut zusammen mit `-sidebarDemo waiting` (erfundene MiniDisc). Nur im Debug-Build.
enum CDDemo {
    enum Scenario: String {
        case names, reading, importing, offline, emphasis
    }

    #if DEBUG
    static let scenario: Scenario? = UserDefaults.standard.string(forKey: "cdDemo").flatMap { value in
        value == "YES" ? .names : Scenario(rawValue: value)
    }
    #else
    static let scenario: Scenario? = nil
    #endif

    static var isOn: Bool { scenario != nil }

    #if DEBUG
    static let coverRelease = UserDefaults.standard.string(forKey: "cdDemoCover")

    static let titles: [(String, Int)] = [
        ("Abfahrt", 251), ("Tunnelblick", 284), ("Rastplatz", 197), ("Gegenverkehr", 312), ("Nebelscheinwerfer", 268),
        ("Kilometer 412", 236), ("Funkloch", 205), ("Grenzübergang", 341), ("Morgengrauen", 289), ("Ankunft", 402),
    ]

    /// Drei Ausgaben derselben CD, wie MusicBrainz sie liefern könnte.
    static func releases(_ names: CDNames) -> [MusicBrainzRelease] {
        var musicBrainz = names
        musicBrainz.source = .musicBrainz
        var remaster = musicBrainz
        remaster.album = "Nachtfahrt (Remastered)"
        return [
            MusicBrainzRelease(id: coverRelease ?? "demo-1", title: "Nachtfahrt", artist: "Die Lichter", date: "2019-03-08",
                               country: "DE", names: musicBrainz, hasFrontCover: coverRelease != nil),
            MusicBrainzRelease(id: "demo-2", title: "Nachtfahrt", artist: "Die Lichter", date: "2019", country: "XE", names: musicBrainz),
            MusicBrainzRelease(id: "demo-3", title: "Nachtfahrt (Remastered)", artist: "Die Lichter", date: "2024-11-15",
                               country: "DE", names: remaster),
        ]
    }

    static func cd(for scenario: Scenario) -> (volume: CDVolume, content: CDVolumeContent, names: CDNames,
                                               tracks: [AudioCDModel.Track]) {
        var start = 150
        var tocTracks: [CDTOC.Track] = []
        for (index, entry) in titles.enumerated() {
            tocTracks.append(CDTOC.Track(number: index + 1, start: start))
            start += entry.1 * cdSectorsPerSecond
        }
        let toc = CDTOC(tracks: tocTracks, leadouts: [1: start])
        let folder = URL(filePath: UserDefaults.standard.string(forKey: "cdDemoFolder") ?? "/Volumes/Nachtfahrt",
                         directoryHint: .isDirectory)
        let files = Dictionary(uniqueKeysWithValues: titles.indices.map { index in
            (index + 1, folder.appending(path: "\(index + 1) \(titles[index].0).aiff"))
        })
        let names = CDNames(album: "Nachtfahrt", artist: "Die Lichter",
                            tracks: Dictionary(uniqueKeysWithValues: titles.indices.map { ($0 + 1, CDNames.Track(title: titles[$0].0)) }),
                            source: .volume)
        let content = CDVolumeContent(toc: toc, files: files, names: names)
        let tracks = titles.enumerated().map { index, entry in
            var track = AudioCDModel.Track(number: index + 1, title: scenario == .reading ? "" : entry.0,
                                           sectors: entry.1 * cdSectorsPerSecond, hasPreEmphasis: scenario == .emphasis)
            if scenario == .importing {
                track.isSelected = index != 6
                track.progress = switch index {
                case 0, 1: .done
                case 2: .reading(0.45)
                case 6: .idle
                default: .waiting
                }
            }
            return track
        }
        return (CDVolume(bsdName: "disk9", url: folder, name: "Nachtfahrt"), content, names, tracks)
    }
    #endif
}
