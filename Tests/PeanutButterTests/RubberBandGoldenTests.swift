import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Rubber Band R3 Golden Null-Tests & Benchmarks", .serialized)
struct RubberBandGoldenTests {

    private static let fixtureDirURL: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/RubberBandGolden", isDirectory: true)

    private static let maxAllowedAbsDiff: Float = 1e-6 // -120 dBFS

    // MARK: - Deterministic Signal Generators

    /// Synthesizes a deterministic stereo signal containing rich harmonic tones,
    /// sharp drum-like percussive transients, and a low-level deterministic noise floor.
    private static func makeStereoHarmonicTransientBuffer(
        sampleRate: Double = 48_000.0,
        frameCount: Int = 60_000,
        dualMono: Bool = false
    ) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)))
        buf.frameLength = AVAudioFrameCount(frameCount)
        let ch0 = try #require(buf.floatChannelData?[0])
        let ch1 = try #require(buf.floatChannelData?[1])

        // Deterministic xorshift32 noise floor
        var rngL: UInt32 = 0x51A7_1234
        var rngR: UInt32 = 0x9E37_79B9
        @inline(__always)
        func nextNoise(_ state: inout UInt32) -> Double {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            return (Double(state & 0x00FF_FFFF) / 16_777_216.0) * 2.0 - 1.0
        }

        let twoPi = 2.0 * Double.pi
        let hitInterval = Int(sampleRate * 0.25) // Sharp transient every 250ms

        for i in 0..<frameCount {
            let t = Double(i) / sampleRate
            // Multi-tone harmonic chord (A2 + E3 + A3 + C#4 + high overtone)
            let harmL = 0.22 * sin(twoPi * 110.0 * t)
                + 0.16 * sin(twoPi * 164.81 * t + 0.3)
                + 0.12 * sin(twoPi * 220.0 * t + 0.7)
                + 0.08 * sin(twoPi * 277.18 * t + 1.1)
                + 0.05 * sin(twoPi * 880.0 * t + 0.2)
                + 0.03 * sin(twoPi * 2640.0 * t)

            // Percussive drum-like attack every 250ms (sharp 1ms impulse + fast decaying body)
            let localIdx = i % hitInterval
            let hitT = Double(localIdx) / sampleRate
            let transientL = (localIdx < 2400)
                ? (0.38 * exp(-hitT * 85.0) * sin(twoPi * (140.0 + 320.0 * exp(-hitT * 120.0)) * hitT)
                   + (localIdx < 64 ? 0.28 * exp(-hitT * 900.0) : 0.0))
                : 0.0

            let noiseL = 0.008 * nextNoise(&rngL)
            let sampleL = Float(max(-0.95, min(0.95, harmL + transientL + noiseL)))
            ch0[i] = sampleL

            if dualMono {
                ch1[i] = sampleL
            } else {
                let harmR = 0.20 * sin(twoPi * 110.0 * t + 0.45)
                    + 0.15 * sin(twoPi * 164.81 * t + 1.05)
                    + 0.13 * sin(twoPi * 329.63 * t + 0.2)
                    + 0.07 * sin(twoPi * 440.0 * t + 1.7)
                    + 0.04 * sin(twoPi * 1760.0 * t + 0.9)
                let transientR = (localIdx < 2400)
                    ? (0.32 * exp(-hitT * 75.0) * sin(twoPi * (125.0 + 280.0 * exp(-hitT * 110.0)) * hitT + 0.4)
                       + (localIdx < 48 ? 0.24 * exp(-hitT * 850.0) : 0.0))
                    : 0.0
                let noiseR = 0.008 * nextNoise(&rngR)
                ch1[i] = Float(max(-0.95, min(0.95, harmR + transientR + noiseR)))
            }
        }
        return buf
    }

    // MARK: - Binary Fixture Codec ("PBG1")

    private static func writeGoldenFixture(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let channels = UInt32(buffer.format.channelCount)
        let frameLength = UInt32(buffer.frameLength)
        let srBits = buffer.format.sampleRate.bitPattern
        let chData = try #require(buffer.floatChannelData)

        var data = Data(capacity: 24 + Int(channels) * Int(frameLength) * 4)
        data.append(contentsOf: [0x50, 0x42, 0x47, 0x31]) // "PBG1"
        var chLE = channels.littleEndian
        var lenLE = frameLength.littleEndian
        var srLE = srBits.littleEndian
        var reservedLE: UInt32 = 0
        withUnsafeBytes(of: &chLE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &lenLE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &srLE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &reservedLE) { data.append(contentsOf: $0) }

        for ch in 0..<Int(channels) {
            let ptr = chData[ch]
            for i in 0..<Int(frameLength) {
                var bits = ptr[i].bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
            }
        }
        try data.write(to: url, options: .atomic)
    }

    private static func readGoldenFixture(from url: URL) throws -> AVAudioPCMBuffer {
        let data = try Data(contentsOf: url)
        #expect(data.count >= 24)
        let magic = [UInt8](data.prefix(4))
        #expect(magic == [0x50, 0x42, 0x47, 0x31], "Invalid golden fixture header for \(url.lastPathComponent)")

        func readU32(_ offset: Int) -> UInt32 {
            UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }
        func readU64(_ offset: Int) -> UInt64 {
            UInt64(readU32(offset)) | (UInt64(readU32(offset + 4)) << 32)
        }

        let channels = Int(readU32(4))
        let frameLength = Int(readU32(8))
        let sampleRate = Double(bitPattern: readU64(12))
        let expectedBytes = 24 + channels * frameLength * 4
        #expect(data.count == expectedBytes, "Unexpected fixture size for \(url.lastPathComponent)")

        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels)))
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameLength)))
        buf.frameLength = AVAudioFrameCount(frameLength)
        let chData = try #require(buf.floatChannelData)

        var cursor = 24
        for ch in 0..<channels {
            let dst = chData[ch]
            for i in 0..<frameLength {
                let bits = readU32(cursor)
                dst[i] = Float(bitPattern: bits)
                cursor += 4
            }
        }
        return buf
    }

    private struct DiffReport {
        let maxAbsDiffAll: Float
        let maxAbsDiffHead4096: Float
        let maxAbsDiffTail4096: Float
        let worstFrame: Int
    }

    private static func compareBuffers(
        reference: AVAudioPCMBuffer,
        candidate: AVAudioPCMBuffer,
        label: String
    ) throws -> DiffReport {
        #expect(candidate.frameLength == reference.frameLength, "\(label): frameLength mismatch (got \(candidate.frameLength), expected \(reference.frameLength))")
        #expect(candidate.format.channelCount == reference.format.channelCount, "\(label): channelCount mismatch")
        #expect(abs(candidate.format.sampleRate - reference.format.sampleRate) < 1e-6, "\(label): sampleRate mismatch")

        let refData = try #require(reference.floatChannelData)
        let candData = try #require(candidate.floatChannelData)
        let channels = Int(reference.format.channelCount)
        let frames = Int(reference.frameLength)
        let headEnd = min(frames, 4096)
        let tailStart = max(0, frames - 4096)

        var maxAll: Float = 0
        var maxHead: Float = 0
        var maxTail: Float = 0
        var worstFrame = 0

        for ch in 0..<channels {
            let r = refData[ch]
            let c = candData[ch]
            for i in 0..<frames {
                let d = abs(r[i] - c[i])
                if d.isNaN || d > maxAll {
                    maxAll = d
                    worstFrame = i
                }
                if i < headEnd && (d.isNaN || d > maxHead) {
                    maxHead = d
                }
                if i >= tailStart && (d.isNaN || d > maxTail) {
                    maxTail = d
                }
            }
        }

        return DiffReport(
            maxAbsDiffAll: maxAll,
            maxAbsDiffHead4096: maxHead,
            maxAbsDiffTail4096: maxTail,
            worstFrame: worstFrame
        )
    }

    // MARK: - Golden Case Definitions

    private struct GoldenCase {
        let name: String
        let render: () throws -> AVAudioPCMBuffer
    }

    private static func allGoldenCases() -> [GoldenCase] {
        [
            GoldenCase(name: "stereo_48k_pitch_m5") {
                let src = try makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 60_000, dualMono: false)
                return try AudioPitchRenderer.renderPitchShiftedBuffer(
                    sourceBuffer: src,
                    semitones: -5.0,
                    tonalityLimitHz: 0.0,
                    formantSemitones: 0.0,
                    compensateFormants: false,
                    tempoScale: 1.0
                )
            },
            GoldenCase(name: "stereo_48k_pitch_m2") {
                let src = try makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 60_000, dualMono: false)
                return try AudioPitchRenderer.renderPitchShiftedBuffer(
                    sourceBuffer: src,
                    semitones: -2.0,
                    tonalityLimitHz: 0.0,
                    formantSemitones: 0.0,
                    compensateFormants: false,
                    tempoScale: 1.0
                )
            },
            GoldenCase(name: "stereo_44k1_pitch_p3") {
                let src = try makeStereoHarmonicTransientBuffer(sampleRate: 44_100.0, frameCount: 55_125, dualMono: false)
                return try AudioPitchRenderer.renderPitchShiftedBuffer(
                    sourceBuffer: src,
                    semitones: 3.0,
                    tonalityLimitHz: 0.0,
                    formantSemitones: 0.0,
                    compensateFormants: false,
                    tempoScale: 1.0
                )
            },
            GoldenCase(name: "stereo_48k_tempo_092") {
                let src = try makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 60_000, dualMono: false)
                return try AudioPitchRenderer.renderPitchShiftedBuffer(
                    sourceBuffer: src,
                    semitones: 0.0,
                    tonalityLimitHz: 0.0,
                    formantSemitones: 0.0,
                    compensateFormants: false,
                    tempoScale: 0.92
                )
            },
            GoldenCase(name: "stereo_48k_tempo_108") {
                let src = try makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 60_000, dualMono: false)
                return try AudioPitchRenderer.renderPitchShiftedBuffer(
                    sourceBuffer: src,
                    semitones: 0.0,
                    tonalityLimitHz: 0.0,
                    formantSemitones: 0.0,
                    compensateFormants: false,
                    tempoScale: 1.08
                )
            },
            GoldenCase(name: "stereo_48k_combined_formant") {
                let src = try makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 60_000, dualMono: false)
                return try AudioPitchRenderer.renderPitchShiftedBuffer(
                    sourceBuffer: src,
                    semitones: -3.0,
                    tonalityLimitHz: 10_000.0,
                    formantSemitones: 0.0,
                    compensateFormants: true,
                    tempoScale: 0.95
                )
            },
            GoldenCase(name: "dual_mono_48k_pitch_p2") {
                let src = try makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 60_000, dualMono: true)
                return try AudioPitchRenderer.renderPitchShiftedBuffer(
                    sourceBuffer: src,
                    semitones: 2.0,
                    tonalityLimitHz: 0.0,
                    formantSemitones: 0.0,
                    compensateFormants: false,
                    tempoScale: 1.0
                )
            },
            GoldenCase(name: "piecewise_48k_key_changes") {
                let src = try makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 60_000, dualMono: false)
                let segments: [(startTime: TimeInterval, endTime: TimeInterval, semitones: Int)] = [
                    (0.0, 0.40, 0),
                    (0.40, 0.85, 2),
                    (0.85, 1.25, -1)
                ]
                return try AudioPitchRenderer.renderPiecewisePitchShiftedBuffer(
                    sourceBuffer: src,
                    segments: segments,
                    tonalityLimitHz: 10_000.0,
                    compensateFormants: true,
                    tempoScale: 0.96
                )
            }
        ]
    }

    // MARK: - Golden Null-Test Verification (and One-Time Baseline Recording)

    @Test("Rubber Band R3 golden null-test matches frozen baseline within -120 dBFS")
    func goldenNullTestsMatchFrozenBaseline() throws {
        let shouldRecord = ProcessInfo.processInfo.environment["PB_RECORD_RB3_GOLDEN"] == "1"
        let cases = Self.allGoldenCases()

        let suiteStart = CFAbsoluteTimeGetCurrent()
        for testCase in cases {
            let fixtureURL = Self.fixtureDirURL.appendingPathComponent("\(testCase.name).pbg1")
            let t0 = CFAbsoluteTimeGetCurrent()
            let rendered = try testCase.render()
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

            if shouldRecord {
                try Self.writeGoldenFixture(rendered, to: fixtureURL)
                print(String(format: "[RB3 Golden RECORD] %-28s frames=%d time=%.1fms", (testCase.name as NSString).utf8String!, rendered.frameLength, elapsedMs))
                continue
            }

            #expect(
                FileManager.default.fileExists(atPath: fixtureURL.path),
                "Missing frozen golden fixture at \(fixtureURL.path). Record baseline before modifying CRubberBand."
            )
            let reference = try Self.readGoldenFixture(from: fixtureURL)
            let report = try Self.compareBuffers(reference: reference, candidate: rendered, label: testCase.name)

            print(String(
                format: "[RB3 Golden VERIFY] %-28s frames=%d time=%.1fms maxDiff=%.2e (head=%.2e tail=%.2e @%d)",
                (testCase.name as NSString).utf8String!,
                rendered.frameLength,
                elapsedMs,
                report.maxAbsDiffAll,
                report.maxAbsDiffHead4096,
                report.maxAbsDiffTail4096,
                report.worstFrame
            ))

            #expect(!report.maxAbsDiffAll.isNaN, "\(testCase.name): NaN in rendered output")
            #expect(report.maxAbsDiffAll < Self.maxAllowedAbsDiff, "\(testCase.name): maxAbsDiff \(report.maxAbsDiffAll) exceeded 1e-6 at frame \(report.worstFrame)")
            #expect(report.maxAbsDiffHead4096 < Self.maxAllowedAbsDiff, "\(testCase.name): head 4096 maxAbsDiff \(report.maxAbsDiffHead4096) exceeded 1e-6")
            #expect(report.maxAbsDiffTail4096 < Self.maxAllowedAbsDiff, "\(testCase.name): tail 4096 maxAbsDiff \(report.maxAbsDiffTail4096) exceeded 1e-6")
        }
        let totalMs = (CFAbsoluteTimeGetCurrent() - suiteStart) * 1000.0
        print(String(format: "[RB3 Golden TOTAL] %.1fms across %d cases", totalMs, cases.count))
    }

    // MARK: - 12-Way Multi-Threaded Stress Test (TSan-Safe)

    @Test("12 concurrent Rubber Band R3 renders across shared and mixed ratios match deterministic references")
    func concurrentMultiStemStressTest() async throws {
        let srcStereo = try Self.makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 36_000, dualMono: false)
        let srcDualMono = try Self.makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: 36_000, dualMono: true)

        struct JobSpec: Sendable {
            let id: Int
            let semitones: Double
            let tempoScale: Double
            let compensateFormants: Bool
            let dualMono: Bool
        }

        let jobs: [JobSpec] = [
            JobSpec(id: 0, semitones: -5.0, tempoScale: 1.0, compensateFormants: false, dualMono: false),
            JobSpec(id: 1, semitones: -2.0, tempoScale: 1.0, compensateFormants: false, dualMono: false),
            JobSpec(id: 2, semitones: -2.0, tempoScale: 1.0, compensateFormants: true, dualMono: false),
            JobSpec(id: 3, semitones: 3.0, tempoScale: 1.0, compensateFormants: false, dualMono: false),
            JobSpec(id: 4, semitones: 3.0, tempoScale: 1.0, compensateFormants: false, dualMono: true),
            JobSpec(id: 5, semitones: 0.0, tempoScale: 0.92, compensateFormants: false, dualMono: false),
            JobSpec(id: 6, semitones: -5.0, tempoScale: 1.0, compensateFormants: false, dualMono: false),
            JobSpec(id: 7, semitones: 2.0, tempoScale: 1.05, compensateFormants: false, dualMono: true),
            JobSpec(id: 8, semitones: -2.0, tempoScale: 0.95, compensateFormants: true, dualMono: false),
            JobSpec(id: 9, semitones: 3.0, tempoScale: 1.0, compensateFormants: false, dualMono: false),
            JobSpec(id: 10, semitones: -1.0, tempoScale: 1.08, compensateFormants: false, dualMono: false),
            JobSpec(id: 11, semitones: 2.0, tempoScale: 1.0, compensateFormants: false, dualMono: true)
        ]

        // Wrap buffers in @unchecked Sendable reference for read-only concurrent use
        final class ReadOnlyBufRef: @unchecked Sendable {
            let buffer: AVAudioPCMBuffer
            init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }

        let stereoRef = ReadOnlyBufRef(srcStereo)
        let monoRef = ReadOnlyBufRef(srcDualMono)

        let t0 = CFAbsoluteTimeGetCurrent()
        let results: [(Int, ReadOnlyBufRef)] = try await withThrowingTaskGroup(of: (Int, ReadOnlyBufRef).self) { group in
            for job in jobs {
                group.addTask {
                    let src = job.dualMono ? monoRef.buffer : stereoRef.buffer
                    let out = try AudioPitchRenderer.renderPitchShiftedBuffer(
                        sourceBuffer: src,
                        semitones: job.semitones,
                        tonalityLimitHz: job.compensateFormants ? 10_000.0 : 0.0,
                        formantSemitones: 0.0,
                        compensateFormants: job.compensateFormants,
                        tempoScale: job.tempoScale
                    )
                    return (job.id, ReadOnlyBufRef(out))
                }
            }
            var collected: [(Int, ReadOnlyBufRef)] = []
            collected.reserveCapacity(jobs.count)
            for try await item in group {
                collected.append(item)
            }
            return collected
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        print(String(format: "[RB3 Concurrent 12-Way] %.1fms", elapsedMs))

        let byId = Dictionary(uniqueKeysWithValues: results)
        #expect(byId.count == 12)

        // Identical job pairs (0 vs 6, 3 vs 9) must be bit-identical
        let r0 = try Self.compareBuffers(reference: try #require(byId[0]?.buffer), candidate: try #require(byId[6]?.buffer), label: "concurrent_0_vs_6")
        #expect(r0.maxAbsDiffAll == 0.0)
        let r3 = try Self.compareBuffers(reference: try #require(byId[3]?.buffer), candidate: try #require(byId[9]?.buffer), label: "concurrent_3_vs_9")
        #expect(r3.maxAbsDiffAll == 0.0)

        // Spot-check a non-trivial combined job against a clean serial render
        let serial8 = try AudioPitchRenderer.renderPitchShiftedBuffer(
            sourceBuffer: srcStereo,
            semitones: -2.0,
            tonalityLimitHz: 10_000.0,
            formantSemitones: 0.0,
            compensateFormants: true,
            tempoScale: 0.95
        )
        let r8 = try Self.compareBuffers(reference: serial8, candidate: try #require(byId[8]?.buffer), label: "concurrent_8_vs_serial")
        #expect(r8.maxAbsDiffAll == 0.0)
    }

    // MARK: - Optional Cold 18-Stem Stereo Song Benchmark (run with PB_BENCH_RB3=1)

    @Test("Cold 18-stem stereo song benchmark (opt-in via PB_BENCH_RB3=1)")
    func cold18StemStereoSongBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["PB_BENCH_RB3"] == "1" else { return }

        // 18 stereo stems x 20 seconds @ 48 kHz (16 instrumentals + 2 vocal formant stems), -2 semitones
        let stemCount = 18
        let seconds = 20.0
        let frameCount = Int(48_000.0 * seconds)
        let srcStereo = try Self.makeStereoHarmonicTransientBuffer(sampleRate: 48_000.0, frameCount: frameCount, dualMono: false)

        final class ReadOnlyBufRef: @unchecked Sendable {
            let buffer: AVAudioPCMBuffer
            init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }
        let bufRef = ReadOnlyBufRef(srcStereo)

        let physicalRAMGB = ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024)
        let coreBudget = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        let ramCap = physicalRAMGB <= 8 ? 4 : (physicalRAMGB <= 16 ? 8 : 12)
        let maxConcurrency = max(2, min(ramCap, coreBudget))

        let t0 = CFAbsoluteTimeGetCurrent()
        try await withThrowingTaskGroup(of: Int.self) { group in
            var nextIdx = 0
            func enqueue(_ idx: Int) {
                let isVocal = (idx >= stemCount - 2)
                group.addTask {
                    let out = try AudioPitchRenderer.renderPitchShiftedBuffer(
                        sourceBuffer: bufRef.buffer,
                        semitones: -2.0,
                        tonalityLimitHz: isVocal ? 10_000.0 : 0.0,
                        formantSemitones: 0.0,
                        compensateFormants: isVocal,
                        tempoScale: 1.0
                    )
                    return Int(out.frameLength)
                }
            }
            while nextIdx < min(maxConcurrency, stemCount) {
                enqueue(nextIdx)
                nextIdx += 1
            }
            while let frames = try await group.next() {
                #expect(frames == frameCount)
                if nextIdx < stemCount {
                    enqueue(nextIdx)
                    nextIdx += 1
                }
            }
        }
        let elapsedSec = CFAbsoluteTimeGetCurrent() - t0
        print(String(
            format: "[RB3 BENCH 18-Stem x %.0fs Stereo @48kHz, conc=%d] wall=%.3fs",
            seconds, maxConcurrency, elapsedSec
        ))
    }
}

@Suite("Transposition Phase 1 Swift & Hydration Fixes", .serialized)
struct TranspositionPhase1SwiftFixesTests {

    private static func makeBuffer(
        sampleRate: Double = 48_000.0,
        channels: AVAudioChannelCount = 2,
        frameCount: Int = 8192,
        dualMono: Bool = false
    ) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels))
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)))
        buf.frameLength = AVAudioFrameCount(frameCount)
        let ch0 = try #require(buf.floatChannelData?[0])
        for i in 0..<frameCount {
            let t = Float(i) / Float(sampleRate)
            ch0[i] = 0.45 * sin(2.0 * Float.pi * 440.0 * t) + 0.15 * sin(2.0 * Float.pi * 1100.0 * t)
        }
        if channels >= 2, let ch1 = buf.floatChannelData?[1] {
            if dualMono {
                memcpy(ch1, ch0, frameCount * MemoryLayout<Float>.size)
            } else {
                for i in 0..<frameCount {
                    let t = Float(i) / Float(sampleRate)
                    ch1[i] = 0.40 * cos(2.0 * Float.pi * 330.0 * t)
                }
            }
        }
        return buf
    }

    private static func writeWav(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let file = try AVAudioFile(
            forWriting: url,
            settings: buffer.format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try file.write(from: buffer)
    }

    @Test("Workstream 2A: CompactInt16 preserves bit-exact L==R dual-mono identity for mono fast-path")
    func compactInt16PreservesDualMonoIdentity() throws {
        let src = try Self.makeBuffer(sampleRate: 48_000.0, channels: 2, frameCount: 16_384, dualMono: true)
        let compact = CompactPCMBuffer.compressToCompactInt16(src)
        #expect(CompactPCMBuffer.isCompactInt16(compact))

        let expanded = CompactPCMBuffer.expandToFloat32(compact)
        let ch0 = try #require(expanded.floatChannelData?[0])
        let ch1 = try #require(expanded.floatChannelData?[1])
        let byteCount = Int(expanded.frameLength) * MemoryLayout<Float>.size
        #expect(memcmp(ch0, ch1, byteCount) == 0, "Dual-mono L==R channels must remain bit-identical after CompactInt16 dither roundtrip")

        // Also confirm Rubber Band output stays dual-mono bit-identical on the expanded buffer
        let shifted = try AudioPitchRenderer.renderPitchShiftedBuffer(
            sourceBuffer: expanded,
            semitones: 2.0,
            tempoScale: 1.0
        )
        let out0 = try #require(shifted.floatChannelData?[0])
        let out1 = try #require(shifted.floatChannelData?[1])
        let outBytes = Int(shifted.frameLength) * MemoryLayout<Float>.size
        #expect(memcmp(out0, out1, outBytes) == 0)
    }

    @Test("Workstream 2B: Lossless provenance skips WAV re-read only for verified uncompressed Float32")
    func losslessProvenanceFastPathAndSafetyGuards() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase1_lossless_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let canonical48k = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2))

        // 1. Lossless mono 44.1 kHz WAV decoded and normalized to stereo 48 kHz Float32 preserves provenance
        let wavURL = tempDir.appendingPathComponent("Guitar.wav")
        let mono44k = try Self.makeBuffer(sampleRate: 44_100.0, channels: 1, frameCount: 4096)
        try Self.writeWav(mono44k, to: wavURL)

        let rawWav = try PlaybackFileManager.shared.readPCMBuffer(from: wavURL)
        #expect(PlaybackFileManager.losslessProvenance(for: rawWav) != nil)

        let normFloat = PlaybackFileManager.normalizeBuffer(rawWav, to: canonical48k, compactInt16: false)
        #expect(PlaybackFileManager.canReuseInMemoryLosslessBuffer(normFloat, for: wavURL, canonicalFormat: canonical48k))

        // 2. Compressing to CompactInt16 clears lossless provenance
        let normCompact = PlaybackFileManager.normalizeBuffer(rawWav, to: canonical48k, compactInt16: true)
        #expect(PlaybackFileManager.losslessProvenance(for: normCompact) == nil)
        #expect(!PlaybackFileManager.canReuseInMemoryLosslessBuffer(normCompact, for: wavURL, canonicalFormat: canonical48k))

        // 3. Lossy .m4a decoded to Float32 must NEVER carry lossless provenance
        let m4aURL = tempDir.appendingPathComponent("Guitar.m4a")
        try PlaybackFileManager.shared.writeCompressedStem(normFloat, to: m4aURL)
        let rawM4a = try PlaybackFileManager.shared.readPCMBuffer(from: m4aURL)
        let normM4aFloat = PlaybackFileManager.normalizeBuffer(rawM4a, to: canonical48k, compactInt16: false)
        #expect(normM4aFloat.floatChannelData != nil)
        #expect(PlaybackFileManager.losslessProvenance(for: normM4aFloat) == nil)
        #expect(!PlaybackFileManager.canReuseInMemoryLosslessBuffer(normM4aFloat, for: wavURL, canonicalFormat: canonical48k))

        // 4. Modifying the on-disk WAV invalidates cached RAM provenance
        let updatedMono = try Self.makeBuffer(sampleRate: 44_100.0, channels: 1, frameCount: 6144)
        try Self.writeWav(updatedMono, to: wavURL)
        #expect(!PlaybackFileManager.canReuseInMemoryLosslessBuffer(normFloat, for: wavURL, canonicalFormat: canonical48k))
    }

    @Test("Workstream 4B: Session hydration hits disk cache for mid-song key changes and honors CompactInt16")
    func sessionHydrationKeyChangeSignatureAndCompactInt16() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase1_hydration_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let canonical48k = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2))
        let songId = UUID()
        let trackId = UUID()

        // Create a stem in package folder
        let stemRel = "songs/\(songId.uuidString)/stems/\(trackId.uuidString).m4a"
        let stemURL = tempDir.appendingPathComponent(stemRel)
        try FileManager.default.createDirectory(at: stemURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sourceBuf = try Self.makeBuffer(sampleRate: 48_000.0, channels: 2, frameCount: 8192)
        try PlaybackFileManager.shared.writeCompressedStem(sourceBuf, to: stemURL)

        let keyChanges = [
            KeyChangeEvent(audioTime: 2.5, targetKey: "D", pitchShiftAudio: true)
        ]
        let expectedSig = Song.computePitchKeyChangeSignature(musicalKey: "C", keyChanges: keyChanges)
        #expect(!expectedSig.isEmpty)

        // Seed disk-cached transposed WAV under the exact keyChangeSignature folder
        let cachedTransBuf = try Self.makeBuffer(sampleRate: 48_000.0, channels: 2, frameCount: 8192)
        let cacheDir = PlaybackFileManager.shared.transposedStemCacheDirectory(
            songId: songId,
            semitones: 0,
            preserveVocalFormants: true,
            bpm: 120.0,
            originalBPM: 120.0,
            keyChangeSignature: expectedSig
        )
        defer {
            try? FileManager.default.removeItem(at: cacheDir)
            try? FileManager.default.removeItem(at: PlaybackFileManager.shared.cachedStemURL(for: trackId))
        }
        try Self.writeWav(cachedTransBuf, to: cacheDir.appendingPathComponent("\(trackId.uuidString).wav"))

        let trackMeta = TrackFileMetadata(
            id: trackId,
            name: "Electric Guitar",
            role: .stem,
            relativeAudioPath: stemRel,
            volume: 1.0,
            pan: 0.0,
            isMuted: false,
            isSoloed: false,
            isIncluded: true,
            routing: .mainOut
        )
        let entry = SongPackageMetadata(
            id: songId,
            title: "Key Change Song",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            transposeSemitones: 0,
            preserveVocalFormants: true,
            sections: [],
            tracks: [trackMeta],
            keyChanges: keyChanges
        )
        #expect(entry.pitchKeyChangeSignature == expectedSig)

        let res = PlaybackFileManager.shared.decodeSongEntryAudioWithStatus(
            songEntry: entry,
            rootFolder: tempDir,
            canonicalFormat: canonical48k,
            keepPCMInMemory: true,
            compactInt16: true
        )

        let hydratedTrans = try #require(res.transposedBuffers[trackId], "Mid-song key change song must hit disk cache on hydration")
        #expect(hydratedTrans.frameLength == 8192)
        #expect(CompactPCMBuffer.isCompactInt16(hydratedTrans), "Hydrated transposed buffer must honor compactInt16 == true")

        let hydratedBase = try #require(res.tracks.first(where: { $0.0.id == trackId })?.1)
        #expect(CompactPCMBuffer.isCompactInt16(hydratedBase), "Hydrated base buffer must honor compactInt16 == true")
    }
}
