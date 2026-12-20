// Tests der C-Schnittstelle zum ATRAC3-Encoder.

import CAtracDEnc
import Foundation
import Testing

@Suite("C-Schnittstelle atracdenc")
struct CAtracDEncTests {
    @Test("Frame-Größe und Bitrate je Modus")
    func frameSizes() {
        #expect(catracdenc_frame_size(CATRACDENC_LP2) == 384)
        #expect(catracdenc_frame_size(CATRACDENC_LP4) == 192)
        #expect(catracdenc_bitrate(CATRACDENC_LP2) == 132_300)
        #expect(catracdenc_bitrate(CATRACDENC_LP4) == 66_150)
        #expect(catracdenc_frame_size(catracdenc_mode(rawValue: 7)) == 0)
        #expect(catracdenc_create(catracdenc_mode(rawValue: 7)) == nil)
    }

    @Test("n Blöcke plus Abschluss ergeben n Frames", arguments: [CATRACDENC_LP2, CATRACDENC_LP4])
    func frameCount(mode: catracdenc_mode) throws {
        let encoder = try #require(catracdenc_create(mode))
        defer { catracdenc_destroy(encoder) }
        var frame = [UInt8](repeating: 0, count: catracdenc_frame_size(mode))
        let blocks = 10
        var results: [catracdenc_result] = []
        for index in 0..<blocks {
            let block = sineBlock(index: index)
            results.append(catracdenc_encode(encoder, block, &frame))
        }
        results.append(catracdenc_finish(encoder, &frame))
        #expect(results.first == CATRACDENC_NO_FRAME)
        #expect(results.dropFirst().allSatisfy { $0 == CATRACDENC_FRAME })
        #expect(results.filter { $0 == CATRACDENC_FRAME }.count == blocks)
        #expect(frame.contains { $0 != 0 })
    }

    @Test("Ungültige Argumente melden einen Fehler")
    func invalidArguments() throws {
        let encoder = try #require(catracdenc_create(CATRACDENC_LP2))
        defer { catracdenc_destroy(encoder) }
        var frame = [UInt8](repeating: 0, count: 384)
        #expect(catracdenc_encode(nil, sineBlock(index: 0), &frame) == CATRACDENC_ERROR)
        #expect(catracdenc_encode(encoder, nil, &frame) == CATRACDENC_ERROR)
        #expect(catracdenc_finish(nil, &frame) == CATRACDENC_ERROR)
        catracdenc_destroy(nil)
    }

    /// Mehrere Encoder gleichzeitig anlegen und benutzen. Beim ersten Encoder füllt atracdenc
    /// gemeinsame Tabellen; ohne Sperre stürzte das ab (doppelt freigegebener Speicher).
    @Test("Encoder parallel anlegen und benutzen")
    func parallelEncoders() async throws {
        func encode() -> [UInt8] {
            guard let encoder = catracdenc_create(CATRACDENC_LP4) else { return [] }
            defer { catracdenc_destroy(encoder) }
            var frame = [UInt8](repeating: 0, count: 192)
            var all: [UInt8] = []
            for index in 0..<8 where catracdenc_encode(encoder, sineBlock(index: index), &frame) == CATRACDENC_FRAME {
                all += frame
            }
            if catracdenc_finish(encoder, &frame) == CATRACDENC_FRAME { all += frame }
            return all
        }
        let results = await withTaskGroup(of: [UInt8].self) { group in
            for _ in 0..<16 { group.addTask { encode() } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results.count == 16)
        #expect(results.allSatisfy { $0.count == 8 * 192 && $0 == results[0] })
    }
}

/// 1024 Stereo-Samples eines 440-Hz-Tons, links und rechts gleich.
func sineBlock(index: Int) -> [Float] {
    (0..<1024).flatMap { offset -> [Float] in
        let sample = Float(0.3 * sin(2 * Double.pi * 440 * Double(index * 1024 + offset) / 44_100))
        return [sample, sample]
    }
}
