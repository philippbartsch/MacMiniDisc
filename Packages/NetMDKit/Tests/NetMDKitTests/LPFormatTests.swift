// LP2 und LP4 auf dem Weg zum Gerät: Frame-Größen, Spielzeit und Platz auf der Disc.

import Foundation
import Testing
@testable import NetMDKit

@Suite("LP-Formate")
struct LPFormatTests {
    @Test("Wireformat und DiscFormat wie in netmd-js")
    func formats() {
        #expect(Wireformat.lp2.rawValue == 0x94)
        #expect(Wireformat.lp4.rawValue == 0xa8)
        #expect(Wireformat.lp2.discFormat == .lp2)
        #expect(Wireformat.lp4.discFormat == .lp4)
        #expect(DiscFormat.lp2.rawValue == 2)
        #expect(DiscFormat.lp4.rawValue == 0)
        #expect(Wireformat.lp2.frameSize == 192)
        #expect(Wireformat.lp4.frameSize == 96)
    }

    /// Ein ATRAC3-Frame (1024 Samples) sind zwei NetMD-Frames: LP2 2 × 192, LP4 2 × 96 Bytes.
    @Test("Spielzeit aus ATRAC3-Frames", arguments: [(Wireformat.lp2, 384), (Wireformat.lp4, 192)])
    func duration(format: Wireformat, atrac3FrameSize: Int) {
        // 1 Sekunde: ⌈44 100 / 1024⌉ = 44 ATRAC3-Frames.
        let track = MDTrack(title: "", format: format, data: Data(count: 44 * atrac3FrameSize))
        #expect(track.frameCount == 88)
        #expect(track.totalSize == 44 * atrac3FrameSize)
        #expect(abs(track.duration - 44 * 1024.0 / 44_100) < 1e-9)
    }

    @Test("Spielzeit bei PCM unverändert")
    func pcmDuration() {
        let track = MDTrack(title: "", format: .pcm, data: Data(count: 176_400))
        #expect(abs(track.duration - 87 * 512.0 / 44_100) < 1e-9)
        #expect(track.discSeconds == track.duration)
    }

    @Test("LP2 braucht die Hälfte, LP4 ein Viertel des Platzes")
    func discSpace() {
        let minute = 60.0
        let sp = Wireformat.pcm.discSeconds(forDuration: minute)
        let lp2 = Wireformat.lp2.discSeconds(forDuration: minute)
        let lp4 = Wireformat.lp4.discSeconds(forDuration: minute)
        #expect(abs(sp - minute) < 0.02)
        #expect(abs(lp2 - minute / 2) < 0.02)
        #expect(abs(lp4 - minute / 4) < 0.03)
        #expect(Wireformat.l105kbps.discSeconds(forDuration: minute) == lp2)

        // Auf ganze Sound Groups gerundet: Ein einzelner LP4-Frame belegt eine ganze Sound Group.
        #expect(Wireformat.lp4.discSeconds(frames: 1) == 512.0 / 44_100)
        #expect(Wireformat.lp4.discSeconds(frames: 4) == 512.0 / 44_100)
        #expect(Wireformat.lp4.discSeconds(frames: 5) == 2 * 512.0 / 44_100)

        let track = MDTrack(title: "", format: .lp2, data: Data(count: 44 * 384))
        #expect(track.discSeconds == 44 * 512.0 / 44_100)
        #expect(track.discSeconds * 2 == track.duration)
    }
}
