import Foundation
import Testing
@testable import MacMiniDisc

/// Die String-Kataloge von App und Paket: Jeder Text hat eine englische Übersetzung, keiner ist
/// veraltet, und die Platzhalter passen zum deutschen Schlüssel.
@Suite("Übersetzungen")
struct LocalizationTests {
    /// Projektordner, ausgehend von dieser Datei.
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    static let catalogs = [
        "MacMiniDisc/Localizable.xcstrings",
        "MacMiniDisc/InfoPlist.xcstrings",
        "Packages/NetMDKit/Sources/NetMDKit/Localizable.xcstrings",
        "Packages/NetMDKit/Sources/AudioPipeline/Localizable.xcstrings",
        "Packages/NetMDKit/Sources/AudioCD/Localizable.xcstrings",
    ]

    @Test("Katalog vollständig und aktuell", arguments: catalogs)
    func complete(_ path: String) throws {
        let data = try Data(contentsOf: Self.root.appending(path: path))
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(catalog["sourceLanguage"] as? String == "de")
        let strings = try #require(catalog["strings"] as? [String: [String: Any]])
        #expect(!strings.isEmpty)

        for (key, entry) in strings {
            #expect(entry["extractionState"] as? String != "stale", "veraltet: \(key)")
            if entry["shouldTranslate"] as? Bool == false { continue }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            guard let english = localizations["en"] as? [String: Any] else {
                Issue.record("ohne Englisch: \(key)")
                continue
            }
            let units = Self.units(english)
            #expect(!units.isEmpty, "leer: \(key)")
            for unit in units {
                #expect(unit.state == "translated", "nicht übersetzt: \(key)")
                #expect(!unit.value.isEmpty, "leer: \(key)")
            }
            // Platzhalter: Das Englische nennt dieselben Argumente mit demselben Typ. Plural-
            // Varianten dürfen die Zahl weglassen („The track“), aber keine anderen erfinden.
            let expected = Self.placeholders(key)
            let whole = Self.placeholders(english)
            if !whole.isEmpty || !expected.isEmpty {
                for (position, type) in whole {
                    #expect(expected[position] == type, "Platzhalter %\(position) in \(key)")
                }
                if english["variations"] == nil {
                    #expect(whole == expected, "Platzhalter in \(key)")
                }
            }
            if let german = localizations["de"] as? [String: Any] {
                for (position, type) in Self.placeholders(german) {
                    #expect(expected[position] == type, "deutscher Platzhalter %\(position) in \(key)")
                }
            }
        }
    }

    /// Alle Textstücke einer Übersetzung, auch aus Plural-Varianten und Ersetzungen.
    static func units(_ localization: [String: Any]) -> [(state: String, value: String)] {
        var result: [(String, String)] = []
        if let unit = localization["stringUnit"] as? [String: Any] {
            result.append((unit["state"] as? String ?? "", unit["value"] as? String ?? ""))
        }
        if let variations = localization["variations"] as? [String: [String: [String: Any]]] {
            for variants in variations.values {
                for variant in variants.values { result += units(variant) }
            }
        }
        if let substitutions = localization["substitutions"] as? [String: [String: Any]] {
            for substitution in substitutions.values { result += units(substitution) }
        }
        return result
    }

    /// Platzhalter einer Übersetzung nach Argument (1, 2, …) und Typ, über alle Varianten.
    static func placeholders(_ localization: [String: Any]) -> [Int: String] {
        var result: [Int: String] = [:]
        if let unit = localization["stringUnit"] as? [String: Any], let value = unit["value"] as? String {
            result.merge(placeholders(value)) { first, _ in first }
        }
        if let variations = localization["variations"] as? [String: [String: [String: Any]]] {
            for variants in variations.values {
                for variant in variants.values { result.merge(placeholders(variant)) { first, _ in first } }
            }
        }
        if let substitutions = localization["substitutions"] as? [String: [String: Any]] {
            for substitution in substitutions.values {
                if let argument = substitution["argNum"] as? Int, let type = substitution["formatSpecifier"] as? String {
                    result[argument] = type
                }
            }
        }
        return result
    }

    /// Platzhalter eines Formats: `%@`, `%lld`, `%2$@` …; `%%`, `%arg` und `%#@name@` zählen nicht.
    static func placeholders(_ format: String) -> [Int: String] {
        let pattern = /%(?:(\d+)\$)?(#@\w+@|@|lld|ld|d|llu|lu|u|f|%|arg)/
        var result: [Int: String] = [:]
        var next = 1
        for match in format.matches(of: pattern) {
            let type = String(match.2)
            if type == "%" || type == "arg" { continue }
            let position = match.1.flatMap { Int($0) } ?? next
            if !type.hasPrefix("#@") { result[position] = type }
            next = position + 1
        }
        return result
    }

    @Test("Platzhalter erkennen")
    func parser() {
        #expect(Self.placeholders("%lld Titel, %@") == [1: "lld", 2: "@"])
        #expect(Self.placeholders("%#@tracks@ on “%2$@”") == [2: "@"])
        #expect(Self.placeholders("Decoding… %lld %%") == [1: "lld"])
        #expect(Self.placeholders("All %arg tracks") == [:])
    }
}

/// Stichproben: dieselben Texte auf Deutsch und Englisch, aus den Sprachordnern der App.
@Suite("Texte de/en")
struct LocalizedSampleTests {
    let german = Self.bundle("de")!
    let english = Self.bundle("en")!

    static func bundle(_ language: String) -> Bundle? {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    @Test("Freie Zeit")
    func freeTime() {
        #expect(String(localized: "\("1:09:08") frei in \("LP2")", bundle: german) == "1:09:08 frei in LP2")
        #expect(String(localized: "\("1:09:08") frei in \("LP2")", bundle: english) == "1:09:08 free in LP2")
    }

    @Test("Plural")
    func plural() {
        #expect(String(localized: "Verschiebe \(1) Titel …", bundle: english) == "Moving 1 track…")
        #expect(String(localized: "Verschiebe \(3) Titel …", bundle: english) == "Moving 3 tracks…")
        #expect(String(localized: "Verschiebe \(3) Titel …", bundle: german) == "Verschiebe 3 Titel …")

        let one = String(localized: "Alle \(1) Titel auf „\("Mix")“ werden gelöscht, dazu der Disc-Titel und die Gruppen.", bundle: english)
        let five = String(localized: "Alle \(5) Titel auf „\("Mix")“ werden gelöscht, dazu der Disc-Titel und die Gruppen.", bundle: english)
        #expect(one == "The track on “Mix” will be deleted, along with the disc title and the groups.")
        #expect(five == "All 5 tracks on “Mix” will be deleted, along with the disc title and the groups.")
        let eins = String(localized: "Alle \(1) Titel auf „\("Mix")“ werden gelöscht, dazu der Disc-Titel und die Gruppen.", bundle: german)
        #expect(eins == "Auf „Mix“ wird der Titel gelöscht, dazu der Disc-Titel und die Gruppen.")
        let alle = String(localized: "Alle \(1) Titel auf der Disc werden gelöscht, dazu der Disc-Titel und die Gruppen.", bundle: german)
        #expect(alle == "Der Titel auf der Disc wird gelöscht, dazu der Disc-Titel und die Gruppen.")
    }

    @Test("Eigene Schlüssel für gleiche deutsche Wörter")
    func sameWord() {
        #expect(String(localized: "Titel", bundle: english) == "Title")
        #expect(String(localized: "Gerätezustand: Pause", defaultValue: "Pause", bundle: english) == "Paused")
        #expect(String(localized: "Gerätezustand: Pause", defaultValue: "Pause", bundle: german) == "Pause")
    }

    @Test("Zwischenspeicher leeren")
    func cacheCleanup() {
        #expect(String(localized: "\("412 MB") Zwischenspeicher löschen?", bundle: german) == "412 MB Zwischenspeicher löschen?")
        #expect(String(localized: "\("412 MB") Zwischenspeicher löschen?", bundle: english) == "Delete 412 MB of cached files?")
        #expect(String(localized: "Zwischenspeicher leeren …", bundle: english) == "Clear Cache…")
        #expect(String(localized: "\(3) Titel in der Warteschlange behalten ihre Dateien (\("120 MB")) bis zur Übertragung.", bundle: english)
            == "3 tracks in the queue keep their files (120 MB) until they are transferred.")
    }

    @Test("Zahlen nach Locale")
    func numbers() {
        #expect(LoudnessLabel.number(-14.04, locale: Locale(identifier: "de_DE")) == "−14,0")
        #expect(LoudnessLabel.number(-14.04, locale: Locale(identifier: "en_US")) == "−14.0")
    }

    /// Der Standardname neuer Gruppen landet auf der Disc und muss ASCII bleiben.
    @Test("Neue Gruppe ist ASCII")
    func newGroupName() {
        for bundle in [german, english] {
            let name = String(localized: "Neue Gruppe", bundle: bundle)
            let ascii = name.allSatisfy { $0.isASCII }
            #expect(ascii, "\(name)")
        }
    }
}
