import NetMDKit
import SwiftUI

/// Maße des Displays in Punkten (pt).
enum MatrixDisplayMetrics {
    /// Abstand von Punkt zu Punkt.
    static let pitch: CGFloat = 2
    static let padding: CGFloat = 7
    /// Höhe der Symbolzeile oben.
    static let lampRow: CGFloat = 9
    static let lineGap: CGFloat = 4
    static let barGap: CGFloat = 5
    static let barHeight: CGFloat = 3
    /// Eine Zeichenzelle: 5 Punkte und eine Lücke.
    static let cell: CGFloat = pitch * 6
    static let lineHeight: CGFloat = pitch * 7
    static let line1Y: CGFloat = padding + lampRow + lineGap
    static let line2Y: CGFloat = line1Y + lineHeight + lineGap
    static let barY: CGFloat = line2Y + lineHeight + barGap
    static let height: CGFloat = barY + barHeight + padding

    /// Zeichen pro Zeile bei dieser Breite; bei 180 pt sind es 14.
    static func columns(forWidth width: CGFloat) -> Int {
        max(1, Int(((width - 2 * padding + pitch) / cell).rounded(.down)))
    }

    /// Breite der Zeichen einer Zeile, ohne die Lücke hinter dem letzten.
    static func gridWidth(columns: Int) -> CGFloat {
        CGFloat(columns) * cell - pitch
    }

    /// Linker Rand der Zeichen: Sie stehen in der Mitte, auf ganzen Punkten, damit die Punkte
    /// scharf bleiben. Balken und Symbole reichen genau so weit wie die Zeichen.
    static func gridLeft(forWidth width: CGFloat) -> CGFloat {
        ((width - gridWidth(columns: columns(forWidth: width))) / 2).rounded(.down)
    }

    /// Segmente des Positionsbalkens, je 4 pt breit mit 2 pt Lücke: zwei je Zeichen, so breit
    /// wie die Zeichen.
    static func barSegments(columns: Int) -> Int {
        columns * 2
    }
}

/// Punktmatrix-Display im Stil der MiniDisc-Geräte der 90er: zwei Zeilen mit 5 × 7 Punkten je
/// Zeichen, darüber gedruckte Symbole (Disc-Ring, mit Audio-CD MD/CD, SP/LP2/LP4, TOC, REC),
/// darunter ein Balken für die Position im Titel. Unbeleuchtete Punkte schimmern durch wie bei echten Anzeigen.
///
/// Es animiert nur, solange etwas blinkt, sich dreht oder durchläuft. Während der Wiedergabe
/// zählt es die Zeit zwischen zwei Statusabfragen selbst weiter. Mit „Bewegung reduzieren“ steht
/// alles still.
struct MatrixDisplay: View {
    let input: MatrixDisplayContent.Input
    /// Wann die Statusabfrage kam, aus der `input.elapsed` stammt.
    var statusDate: Date = .now
    let look: MatrixDisplayLook
    /// Wie viele Sekunden die Zeit nach einer Abfrage höchstens weiterzählt.
    var tickLimit: TimeInterval = 3
    /// Was Klick und Rechtsklick tun, als Tooltip und für VoiceOver; leer heißt: kein Hinweis.
    var hint = ""
    /// Ein Klick schaltet die Anzeige weiter; ohne Aktion reagiert das Display nicht.
    var onTap: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var line2Start = Date()

    var body: some View {
        let content = MatrixDisplayContent.make(input)
        GeometryReader { geometry in
            let columns = MatrixDisplayMetrics.columns(forWidth: geometry.size.width)
            let animates = !reduceMotion && (content.hasMotion || content.line2.count > columns)
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animates)) { timeline in
                let elapsed = timeline.date.timeIntervalSince(statusDate)
                MatrixDisplayCanvas(content: MatrixDisplayContent.make(input.advanced(by: elapsed, limit: tickLimit)),
                                    look: look, columns: columns, date: timeline.date,
                                    line2Start: line2Start, reduceMotion: reduceMotion)
            }
        }
        .frame(height: MatrixDisplayMetrics.height)
        .onChange(of: content.line2) { line2Start = .now }
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
        .help(hint)
        .accessibilityElement()
        .accessibilityLabel(Text("Display"))
        .accessibilityValue(Text(verbatim: content.spoken))
        .accessibilityHint(Text(verbatim: hint))
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityAction { onTap?() }
    }
}

/// Zeichnet das Display: Grund, alle Punkte, Symbole und Balken.
private struct MatrixDisplayCanvas: View {
    let content: MatrixDisplayContent
    let look: MatrixDisplayLook
    let columns: Int
    let date: Date
    let line2Start: Date
    let reduceMotion: Bool
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let palette = look.palette
        let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius, style: .continuous)
        Canvas { context, size in
            draw(&context, size: size, palette: palette)
        }
        .background { MatrixDisplayBackground(palette: palette) }
        .clipShape(shape)
        .overlay { MatrixDisplayFrame() }
        .background {
            // Lichtkante unter der Blende: Das Display sitzt im beigen Gehäuse.
            RetroOnly { shape.fill(.white.opacity(0.7)).offset(y: 1) }
        }
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, palette: MatrixDisplayPalette) {
        typealias M = MatrixDisplayMetrics
        // Auf Retina 1,5 pt große Punkte; ohne Retina ganze Pixel, sonst werden sie unscharf.
        let dot: CGFloat = displayScale >= 2 ? 1.5 : 1
        let time = date.timeIntervalSinceReferenceDate
        let blinkOn = reduceMotion || Int(time * 2) % 2 == 0
        let left = M.gridLeft(forWidth: size.width)
        let right = left + M.gridWidth(columns: columns)

        var lit = Path()
        var ghost = Path()

        func cell(_ character: Character, x: CGFloat, y: CGFloat, on: Bool) {
            let glyph = DotMatrixFont.glyph(for: character)
            for row in 0..<DotMatrixFont.rows {
                for column in 0..<DotMatrixFont.columns {
                    let rect = CGRect(x: x + CGFloat(column) * M.pitch, y: y + CGFloat(row) * M.pitch,
                                      width: dot, height: dot)
                    let isLit = on && (glyph[row] >> (DotMatrixFont.columns - 1 - column)) & 1 == 1
                    if palette.roundDots {
                        if isLit { lit.addEllipse(in: rect) } else { ghost.addEllipse(in: rect) }
                    } else {
                        if isLit { lit.addRect(rect) } else { ghost.addRect(rect) }
                    }
                }
            }
        }

        // Zeile 1: links bündig, rechts bündig; in Pause blinkt die Zeit.
        let line1 = Array(MatrixDisplayContent.composeLine1(content, columns: columns))
        let rightStart = columns - content.line1Right.count
        for index in 0..<columns {
            var on = !(content.line1Blinks && !blinkOn)
            if content.line1RightBlinks && !blinkOn && index >= rightStart { on = false }
            cell(index < line1.count ? line1[index] : " ", x: left + CGFloat(index) * M.cell, y: M.line1Y, on: on)
        }

        // Zeile 2: läuft durch, wenn sie länger ist als das Display.
        let line2 = Array(content.line2)
        let offset = reduceMotion ? 0 : Marquee.offset(length: line2.count, columns: columns,
                                                        elapsed: date.timeIntervalSince(line2Start))
        for index in 0..<columns {
            let position = index + offset
            cell(position < line2.count ? line2[position] : " ", x: left + CGFloat(index) * M.cell, y: M.line2Y, on: true)
        }

        // Positionsbalken.
        let segments = M.barSegments(columns: columns)
        let litSegments = content.progress.map { Int(($0 * Double(segments)).rounded(.down)) } ?? 0
        for index in 0..<segments {
            let rect = CGRect(x: left + CGFloat(index) * 6, y: M.barY, width: 4, height: M.barHeight)
            if index < litSegments { lit.addRect(rect) } else { ghost.addRect(rect) }
        }

        // Disc-Symbol (`DiscRing`): sechs Tortenstücke, an oder aus wie die Punkte.
        let center = CGPoint(x: left + 4.4, y: M.padding + 4.5)
        for slice in 0..<DiscRing.slices {
            let path = discSlice(slice, center: center)
            if DiscRing.isLit(slice, ring: content.ring, time: time, blinkOn: blinkOn, reduceMotion: reduceMotion) {
                lit.addPath(path)
            } else {
                ghost.addPath(path)
            }
        }

        let litColor = palette.lit.color
        context.fill(ghost, with: .color(litColor.opacity(palette.ghostOpacity)))
        if palette.shadowOpacity > 0 {
            // Der Flüssigkristall wirft einen Schatten auf den Reflektor dahinter.
            context.fill(lit.offsetBy(dx: 0.75, dy: 0.75), with: .color(.black.opacity(palette.shadowOpacity)))
        }
        if palette.glows {
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 2.5))
                layer.fill(lit, with: .color(litColor.opacity(0.75)))
            }
        }
        context.fill(lit, with: .color(litColor))

        // Gedruckte Symbole: an, aus (nur angedeutet) oder blinkend.
        func isOn(_ lamp: MatrixDisplayContent.Lamp) -> Bool {
            lamp == .on || (lamp == .blinking && blinkOn)
        }
        let lampFont = Font.system(size: 7.5, weight: .heavy)
        let offColor = litColor.opacity(min(1, palette.ghostOpacity * 1.8))
        func lamp(_ label: String, on: Bool, x: CGFloat, anchor: UnitPoint) -> CGFloat {
            let text = context.resolve(Text(verbatim: label).font(lampFont).foregroundStyle(on ? litColor : offColor))
            context.draw(text, at: CGPoint(x: x, y: M.padding + 4.5), anchor: anchor)
            return text.measure(in: size).width
        }
        var x = left + 13
        // Mit Audio-CD: welche Quelle das Display zeigt, wie die Funktionsanzeige einer Hi-Fi-Anlage.
        if let source = content.source {
            x += lamp("MD", on: source == .minidisc, x: x, anchor: .leading) + 4
            x += lamp("CD", on: source == .cd, x: x, anchor: .leading) + 9
        }
        let formats: [(String, MatrixDisplayContent.Format)] = [("SP", .sp), ("LP2", .lp2), ("LP4", .lp4)]
        for (label, format) in formats {
            x += lamp(label, on: content.format == format, x: x, anchor: .leading) + 5
        }
        var trailing = right
        trailing -= lamp("REC", on: isOn(content.rec), x: trailing, anchor: .trailing) + 6
        _ = lamp("TOC", on: isOn(content.toc), x: trailing, anchor: .trailing)
    }

    /// Ein Tortenstück des Disc-Symbols: Scheibe mit 4,4 pt Radius und einem Loch von 1,3 pt in
    /// der Mitte, die Fugen zwischen den Stücken überall 0,7 pt breit. Stück 0 beginnt bei 12 Uhr,
    /// gezählt wird im Uhrzeigersinn.
    private func discSlice(_ slice: Int, center: CGPoint) -> Path {
        let outer: CGFloat = 4.4, inner: CGFloat = 1.3, halfGap: CGFloat = 0.35
        let sweep = 2 * Double.pi / Double(DiscRing.slices)
        // Winkel ab 12 Uhr; SwiftUI zählt ab 3 Uhr.
        let start = Double(slice) * sweep - .pi / 2, end = start + sweep
        // Die Kanten sind um die halbe Fuge parallel verschoben, deshalb je Radius ein anderer Winkel.
        let outerInset = asin(halfGap / outer), innerInset = asin(halfGap / inner)
        var path = Path()
        path.addArc(center: center, radius: outer, startAngle: .radians(start + outerInset),
                    endAngle: .radians(end - outerInset), clockwise: false)
        path.addArc(center: center, radius: inner, startAngle: .radians(end - innerInset),
                    endAngle: .radians(start + innerInset), clockwise: true)
        path.closeSubpath()
        return path
    }
}

/// Grund des Displays: leichter Verlauf, beim beleuchteten LCD hell in der Mitte, oben ein
/// schmaler Schatten, als säße die Anzeige hinter einem Fenster.
private struct MatrixDisplayBackground: View {
    let palette: MatrixDisplayPalette

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [palette.top.color, palette.bottom.color], startPoint: .top, endPoint: .bottom)
            if let light = palette.backlight {
                RadialGradient(colors: [light.color.opacity(0.5), light.color.opacity(0)],
                               center: .center, startRadius: 0, endRadius: 110)
            }
            LinearGradient(colors: [.black.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 4)
        }
    }
}

/// Rahmen des Displays: eine feine Linie, in Retro eine dunkle Blende wie an einem
/// Kassettendeck, die oben einen Schatten auf die Anzeige wirft. Sie liegt im Innenabstand des
/// Displays (`MatrixDisplayMetrics.padding`), Maße und Zeichen bleiben gleich.
private struct MatrixDisplayFrame: View {
    private static let bezelWidth: CGFloat = 2.5
    @Environment(\.themeVariant) private var variant

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ToolbarStyle.cornerRadius, style: .continuous)
        if variant == .retro {
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 4)
                .padding(.top, Self.bezelWidth)
                .frame(maxHeight: .infinity, alignment: .top)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Theme.bezel.color, lineWidth: Self.bezelWidth) }
                .allowsHitTesting(false)
        } else {
            shape.strokeBorder(Color.black.opacity(0.45), lineWidth: 1)
        }
    }
}

extension MatrixDisplayContent.Input {
    /// Beispiel für die Vorschau in den Einstellungen: Titel 3 „Leuchtturm“ läuft.
    static var preview: Self {
        let entries = [("Morgenlicht", 232), ("Kustenstrasse", 228), ("Leuchtturm", 301)]
        let tracks = entries.enumerated().map { index, entry in
            DiscTrack(index: index, title: entry.0, fullWidthTitle: "", duration: entry.1 * framesPerSecond,
                      encoding: .sp, channels: .stereo, flags: .unprotected)
        }
        let used = tracks.reduce(0) { $0 + $1.duration }
        let total = (80 * 60 + 59) * framesPerSecond
        let disc = Disc(title: "Roadtrip 98", fullWidthTitle: "", writable: true, writeProtected: false,
                        usedFrames: used, totalFrames: total, leftFrames: total - used, trackCount: tracks.count,
                        groups: [DiscGroup(index: 0, title: nil, fullWidthTitle: nil, tracks: tracks)])
        return Self(player: .connected, discState: .loaded, disc: disc, state: .playing, track: 2, elapsed: 65)
    }
}

/// Testhilfe für Bildschirmfotos: `-displayDemo playing|paused|stopped|remaining|transfer|long|toc|reading|nodisc|noplayer`
/// zeigt das Display im Mini-Player in diesem Zustand, mit der erfundenen Disc aus `SidebarDemo`.
/// Nur im Debug-Build.
enum MatrixDisplayDemo {
    #if DEBUG
    static let scenario: String? = UserDefaults.standard.string(forKey: "displayDemo")

    static func input(for scenario: String, page: MatrixDisplayContent.Page) -> MatrixDisplayContent.Input {
        var input = MatrixDisplayContent.Input(player: .connected, discState: .loaded,
                                               disc: SidebarDemo.disc(for: .waiting),
                                               state: .playing, track: 2, elapsed: 65, page: page)
        switch scenario {
        case "paused":
            input.state = .paused
        case "stopped":
            input.state = .ready
            input.track = 0
            input.elapsed = 0
        case "remaining":
            input.page = .remaining
        case "transfer":
            input.transfer = .init(title: "Abendrot", number: 2, count: 4, fraction: 0.47)
        case "long":
            input.transfer = .init(title: "Leuchtturm am Ende der Welt", number: 1, count: 4, fraction: 0.12)
        case "toc":
            input.state = .writingTOC
            input.tocPending = true
        case "reading":
            input.discState = .loading(done: 4, total: 11)
            input.disc = nil
            input.state = .readingTOC
        case "nodisc":
            input.discState = .noDisc
            input.disc = nil
            input.state = .noDisc
            input.track = nil
        case "noplayer":
            input.player = .none
        default:
            break
        }
        return input
    }
    #endif
}
