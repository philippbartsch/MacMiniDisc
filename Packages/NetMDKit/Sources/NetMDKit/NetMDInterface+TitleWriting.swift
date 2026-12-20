// Port von setDiscTitle und setTrackTitle aus netmd-interface.ts sowie renameDisc aus
// netmd-commands.ts (netmd-js, GPL-2.0) und renameTrack aus dem NetMD-Dienst von
// Web MiniDisc Pro. Diese Befehle schreiben auf die Disc.

import Foundation

extension NetMDInterface {
    /// Sharp-Geräte schreiben den Disc-Titel über einen anderen Deskriptor (Web MiniDisc, Issue #67).
    static let sharpVendorID: UInt16 = 0x04dd

    /// Entspricht `setDiscTitle`: schreibt den rohen Disc-Titel (samt Gruppen-Informationen).
    ///
    /// Abweichend von netmd-js wird zuerst bereinigt und dann die Länge aus den Bytes berechnet,
    /// die tatsächlich gesendet werden. netmd-js misst den unbereinigten Titel; ändert die
    /// Bereinigung die Länge, passt das Längenfeld nicht zu den Daten. Ebenso wird der
    /// bereinigte Titel mit dem aktuellen verglichen.
    public func setDiscTitle(_ title: String, fullWidth: Bool = false) async throws {
        let sanitized = fullWidth ? TitleSanitizer.fullWidth(title) : TitleSanitizer.halfWidth(title)
        let currentTitle = try await getRawDiscTitle(fullWidth: fullWidth)
        // Denselben Titel nochmal zu setzen macht beim LAM Probleme.
        if currentTitle == sanitized { return }

        let oldLength = NetMDText.encodeSJIS(currentTitle).count
        let encoded = NetMDText.encodeSJIS(sanitized)
        let isSharp = device.model?.vendorID == Self.sharpVendorID

        if isSharp {
            await changeDescriptorState(.audioUTOC1TD, .openWrite)
        } else {
            await changeDescriptorState(.discTitleTD, .close)
            await changeDescriptorState(.discTitleTD, .openWrite)
        }
        let reply = try await sendQuery(formatQuery(
            "1807 02201801 00%b 3000 0a00 5000 %w 0000 %w %*",
            .integer(fullWidth ? 1 : 0), .int(encoded.count), .int(oldLength), .bytes(encoded)
        ))
        _ = try scanQuery(reply, "1807 02201801 00%? 3000 0a00 5000 %?%? 0000 %?%?")
        if isSharp {
            await changeDescriptorState(.audioUTOC1TD, .close)
        } else {
            await changeDescriptorState(.discTitleTD, .close)
            await changeDescriptorState(.discTitleTD, .openRead)
            await changeDescriptorState(.discTitleTD, .close)
        }
    }

    /// Entspricht `setTrackTitle`: schreibt den Titel eines Tracks (Zählung ab 0).
    public func setTrackTitle(_ track: Int, _ title: String, fullWidth: Bool = false) async throws {
        let sanitized = fullWidth ? TitleSanitizer.fullWidth(title) : TitleSanitizer.halfWidth(title)
        let encoded = NetMDText.encodeSJIS(sanitized)

        let oldLength: Int
        do {
            let currentTitle = try await getTrackTitle(track, fullWidth: fullWidth)
            if currentTitle == sanitized { return }
            oldLength = NetMDText.encodeSJIS(currentTitle).count
        } catch NetMDError.rejected {
            // Track ohne Titel: manche Geräte lehnen die Abfrage dann ab.
            oldLength = 0
        }

        let descriptor: Descriptor = fullWidth ? .audioUTOC4TD : .audioUTOC1TD
        await changeDescriptorState(descriptor, .openWrite)
        let reply = try await sendQuery(formatQuery(
            "1807 022018%b %w 3000 0a00 5000 %w 0000 %w %*",
            .integer(fullWidth ? 3 : 2), .int(track), .int(encoded.count), .int(oldLength), .bytes(encoded)
        ))
        _ = try scanQuery(reply, "1807 022018%? %?%? 3000 0a00 5000 %?%? 0000 %?%?")
        await changeDescriptorState(descriptor, .close)
    }

    /// Benennt einen Track um (`renameTrack` in Web MiniDisc Pro). `fullWidthTitle == nil` lässt
    /// den vollbreiten Titel unverändert.
    public func renameTrack(_ track: Int, title: String, fullWidthTitle: String? = nil) async throws {
        try await setTrackTitle(track, TitleSanitizer.halfWidth(title))
        if let fullWidthTitle {
            try await setTrackTitle(track, TitleSanitizer.fullWidth(fullWidthTitle), fullWidth: true)
        }
    }

    /// Entspricht `renameDisc` aus netmd-commands.ts: setzt den Disc-Titel und lässt die
    /// Gruppen-Informationen im rohen Titel unverändert. `fullWidthTitle == nil` lässt den
    /// vollbreiten Titel unverändert.
    public func renameDisc(_ title: String, fullWidthTitle: String? = nil) async throws {
        // Wie in Web MiniDisc Pro: „//“ im Titel würde als Gruppen-Trenner gelesen.
        let newTitle = TitleSanitizer.halfWidth(title.replacingOccurrences(of: "//", with: " /"))
        let newFullWidthTitle = fullWidthTitle.map {
            TitleSanitizer.fullWidth($0.replacingOccurrences(of: "／／", with: "／"))
        }

        if let newFullWidthTitle {
            let oldRaw = try await getRawDiscTitle(fullWidth: true)
            if newFullWidthTitle != discTitle(fromRaw: oldRaw, fullWidth: true) {
                try await setDiscTitle(
                    rawDiscTitle(replacingTitleIn: oldRaw, with: newFullWidthTitle, fullWidth: true),
                    fullWidth: true
                )
            }
        }

        let oldRaw = try await getRawDiscTitle()
        if newTitle != discTitle(fromRaw: oldRaw, fullWidth: false) {
            try await setDiscTitle(rawDiscTitle(replacingTitleIn: oldRaw, with: newTitle, fullWidth: false))
        }
    }
}

/// Setzt den Disc-Titel in einen rohen Titel mit Gruppen ein (Teil von `renameDisc`).
///
/// - „0;Alt//1-2;A//“ + „Neu“ → „0;Neu//1-2;A//“, + „“ → „1-2;A//“
/// - „1-2;A//“ + „Neu“ → „0;Neu//1-2;A//“
/// - „Alt“ (ohne Gruppen) + „Neu“ → „Neu“
///
/// Abweichungen von netmd-js: Für den vollbreiten Titel prüft netmd-js versehentlich den
/// halbbreiten rohen Titel auf Gruppen und überschreibt so vollbreite Gruppennamen. Und ein
/// leerer neuer Titel fügt hier keinen leeren Eintrag „0;//“ hinzu.
public func rawDiscTitle(replacingTitleIn raw: String, with title: String, fullWidth: Bool) -> String {
    let delimiter = fullWidth ? "／／" : "//"
    let marker = fullWidth ? "０；" : "0;"
    guard raw.contains(delimiter) else { return title }

    let entry = title.isEmpty ? "" : marker + title + delimiter
    if raw.hasPrefix(marker), let end = raw.range(of: delimiter) {
        return entry + raw[end.upperBound...]
    }
    return entry + raw
}
