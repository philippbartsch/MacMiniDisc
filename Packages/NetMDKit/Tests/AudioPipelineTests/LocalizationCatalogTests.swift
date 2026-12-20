import Foundation
import Testing

/// Prüft den String-Katalog von AudioPipeline (Quelldatei, nicht das kompilierte Bundle). Welche
/// Schlüssel der Code benutzt, lässt sich zur Laufzeit nicht feststellen; geprüft wird, dass der
/// Katalog gültig ist und jede englische Übersetzung dieselben Platzhalter hat wie ihr Schlüssel.
@Suite("Übersetzungen AudioPipeline")
struct LocalizationCatalogTests {
    static let catalogURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Tests/AudioPipelineTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // Paket
        .appending(path: "Sources/AudioPipeline/Localizable.xcstrings")

    @Test("Katalog: Platzhalter stimmen")
    func placeholdersMatch() throws {
        // Die Prüfung selbst: Reihenfolge per Position, %% ist kein Platzhalter.
        #expect(Self.placeholders(in: "%2$lld von %1$@") == Self.placeholders(in: "%@ von %lld"))
        #expect(Self.placeholders(in: "100 %% von %d") == ["1:d"])

        let data = try Data(contentsOf: Self.catalogURL)
        let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(catalog["sourceLanguage"] as? String == "de")
        let strings = try #require(catalog["strings"] as? [String: Any])
        #expect(!strings.isEmpty)

        for (key, value) in strings {
            let entry = try #require(value as? [String: Any], "Eintrag \(key)")
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            guard let english = localizations["en"] as? [String: Any] else { continue }
            let expected = Self.placeholders(in: key)
            if let unit = english["stringUnit"] as? [String: Any] {
                let translation = try #require(unit["value"] as? String, "Übersetzung von \(key)")
                #expect(Self.placeholders(in: translation) == expected, "\(key) → \(translation)")
            }
            // Varianten (z. B. Plural) dürfen Platzhalter weglassen, aber keine anderen haben.
            for translation in Self.values(in: english["variations"]) {
                #expect(Set(Self.placeholders(in: translation)).isSubset(of: expected), "\(key) → \(translation)")
            }
        }
    }

    /// Platzhalter eines Formats als „Position:Typ“, sortiert, z. B. ["1:@", "2:lld"]. Ohne
    /// Positionsangabe wird von links gezählt. Verweise auf Ersetzungen (%#@name@) zählen nicht.
    static func placeholders(in format: String) -> [String] {
        let text = format.replacing(/%#@\w+@/, with: "")
        let specifier = /%(?:(\d+)\$)?[-+ #0']*\d*(?:\.\d+)?(hh|h|ll|l|q|L|z|t|j)?([@dDiuUxXoOfFeEgGcCsSpaA%])/
        var next = 1
        var result: [String] = []
        for match in text.matches(of: specifier) {
            let (_, position, length, conversion) = match.output
            if conversion == "%" { continue }
            let index = position.flatMap { Int($0) } ?? next
            next = index + 1
            result.append("\(index):\(length ?? "")\(conversion)")
        }
        return result.sorted()
    }

    /// Alle Texte ("stringUnit" → "value") in verschachtelten Varianten.
    static func values(in node: Any?) -> [String] {
        guard let dictionary = node as? [String: Any] else { return [] }
        var result: [String] = []
        if let unit = dictionary["stringUnit"] as? [String: Any], let value = unit["value"] as? String {
            result.append(value)
        }
        for (key, child) in dictionary where key != "stringUnit" {
            result += values(in: child)
        }
        return result
    }
}
