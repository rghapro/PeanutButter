import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Mid-Song Key Changes")
struct KeyChangeTests {

    @Test
    func semitoneOffsetComputesShortestSignedDistance() {
        #expect(MusicalKeyHelper.semitoneOffset(from: "C", to: "D") == 2)
        #expect(MusicalKeyHelper.semitoneOffset(from: "C", to: "B") == -1)
        #expect(MusicalKeyHelper.semitoneOffset(from: "F#", to: "Gb") == 0)
        #expect(MusicalKeyHelper.semitoneOffset(from: "Am", to: "Bm") == 2)
        #expect(MusicalKeyHelper.semitoneOffset(from: "G", to: "Db") == 6)
        #expect(MusicalKeyHelper.semitoneOffset(from: "—", to: "D") == 0)
    }

    @Test
    func effectiveKeyAppliesKeyChangesAndGlobalTranspose() {
        let song = Song(
            title: "Modulation",
            artist: "Test",
            bpm: 120.0,
            musicalKey: "C",
            transposeSemitones: 2,
            keyChanges: [
                KeyChangeEvent(audioTime: 60.0, targetKey: "D", pitchShiftAudio: false),
                KeyChangeEvent(audioTime: 120.0, targetKey: "Eb", pitchShiftAudio: true)
            ]
        )

        #expect(song.effectiveKey(atSourceTime: 0.0) == "D")
        #expect(song.effectiveKey(atSourceTime: 59.0) == "D")
        #expect(song.effectiveKey(atSourceTime: 60.0) == "E")
        #expect(song.effectiveKey(atSourceTime: 120.0) == "F")
    }

    @Test
    func pitchShiftSemitoneSegmentsCombinesGlobalAndLocalDeltas() {
        let song = Song(
            title: "Modulation",
            artist: "Test",
            bpm: 120.0,
            musicalKey: "C",
            transposeSemitones: 1,
            keyChanges: [
                KeyChangeEvent(audioTime: 20.0, targetKey: "D", pitchShiftAudio: false),
                KeyChangeEvent(audioTime: 40.0, targetKey: "D", pitchShiftAudio: true)
            ]
        )

        #expect(song.hasPitchShiftedKeyChanges == true)
        #expect(song.needsAudioTransform == true)

        let segments = song.pitchShiftSemitoneSegments(totalSourceDuration: 60.0)
        #expect(segments.count == 2)
        #expect(abs(segments[0].startTime - 0.0) < 1e-6)
        #expect(abs(segments[0].endTime - 40.0) < 1e-6)
        #expect(segments[0].semitones == 1)
        #expect(abs(segments[1].startTime - 40.0) < 1e-6)
        #expect(abs(segments[1].endTime - 60.0) < 1e-6)
        #expect(segments[1].semitones == 3)
    }

    @Test
    func keyChangeEventDecodesWithoutPitchShiftAudioField() throws {
        let json = """
        {"audioTime": 32.0, "targetKey": "Eb"}
        """
        let decoded = try JSONDecoder().decode(KeyChangeEvent.self, from: Data(json.utf8))
        #expect(abs(decoded.audioTime - 32.0) < 1e-6)
        #expect(decoded.targetKey == "Eb")
        #expect(decoded.pitchShiftAudio == false)
    }

    @Test
    func piecewisePitchShiftedBufferPreservesDurationAndChannelCount() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100.0, channels: 2)!
        let frameCount = AVAudioFrameCount(44_100) // 1.0 second
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        for ch in 0..<2 {
            let ptr = try #require(buffer.floatChannelData?[ch])
            for i in 0..<Int(frameCount) {
                ptr[i] = 0.25 * sin(2.0 * Float.pi * 440.0 * Float(i) / 44_100.0)
            }
        }

        let rendered = try AudioPitchRenderer.renderPiecewisePitchShiftedBuffer(
            sourceBuffer: buffer,
            segments: [
                (startTime: 0.0, endTime: 0.5, semitones: 0),
                (startTime: 0.5, endTime: 1.0, semitones: 2)
            ]
        )

        #expect(rendered.frameLength == frameCount)
        #expect(rendered.format.channelCount == 2)
    }

    @Test
    func audioPitchRendererSilenceTrimmingAndMonoFastPath() throws {
        let sr = 48_000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let totalFrames = AVAudioFrameCount(sr * 3.0) // 3.0s

        // 1. Completely silent buffer returns exact-length all-zero output
        let silentBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames))
        silentBuf.frameLength = totalFrames
        let silentOut = try AudioPitchRenderer.renderPitchShiftedBuffer(sourceBuffer: silentBuf, semitones: 2)
        #expect(silentOut.frameLength == totalFrames)
        let sL = try #require(silentOut.floatChannelData?[0])
        for i in 0..<Int(totalFrames) {
            if sL[i] != 0.0 {
                Issue.record("Expected 0.0 at silent frame \(i)")
                break
            }
        }

        // 2. Mono (L == R) buffer with 1.0s silence -> 0.5s tone -> 1.5s silence
        let monoBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames))
        monoBuf.frameLength = totalFrames
        let mL = try #require(monoBuf.floatChannelData?[0])
        let mR = try #require(monoBuf.floatChannelData?[1])
        let activeStart = Int(sr * 1.0)
        let activeEnd = Int(sr * 1.5)
        for i in activeStart..<activeEnd {
            let v = 0.4 * sin(2.0 * Float.pi * 440.0 * Float(i) / Float(sr))
            mL[i] = v
            mR[i] = v
        }

        let monoOut = try AudioPitchRenderer.renderPitchShiftedBuffer(sourceBuffer: monoBuf, semitones: 3)
        #expect(monoOut.frameLength == totalFrames)
        let outL = try #require(monoOut.floatChannelData?[0])
        let outR = try #require(monoOut.floatChannelData?[1])

        // Leading silence (0.0s .. 0.5s, well before 0.25s lead pad) remains exact 0.0
        for i in 0..<Int(sr * 0.5) {
            if outL[i] != 0.0 || outR[i] != 0.0 {
                Issue.record("Expected 0.0 in leading silence at frame \(i)")
                break
            }
        }
        // Active region is bit-identical across L and R and has real audio energy
        var maxActive: Float = 0.0
        for i in activeStart..<activeEnd {
            if outL[i] != outR[i] {
                Issue.record("Expected mono L == R at frame \(i)")
                break
            }
            maxActive = max(maxActive, abs(outL[i]))
        }
        #expect(maxActive > 0.1)

        // 3. True stereo (L != R) preserves distinct channels
        let stereoBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames))
        stereoBuf.frameLength = totalFrames
        let stL = try #require(stereoBuf.floatChannelData?[0])
        let stR = try #require(stereoBuf.floatChannelData?[1])
        for i in activeStart..<activeEnd {
            stL[i] = 0.4 * sin(2.0 * Float.pi * 440.0 * Float(i) / Float(sr))
            stR[i] = 0.2 * sin(2.0 * Float.pi * 660.0 * Float(i) / Float(sr))
        }
        let stereoOut = try AudioPitchRenderer.renderPitchShiftedBuffer(sourceBuffer: stereoBuf, semitones: 2)
        let stoL = try #require(stereoOut.floatChannelData?[0])
        let stoR = try #require(stereoOut.floatChannelData?[1])
        var diffCount = 0
        for i in activeStart..<activeEnd where abs(stoL[i] - stoR[i]) > 0.01 {
            diffCount += 1
        }
        #expect(diffCount > 100)
    }
}
