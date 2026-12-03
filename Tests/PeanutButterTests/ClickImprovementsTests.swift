import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Click Improvements", .serialized)
@MainActor
struct ClickImprovementsTests {

    private func peakAmplitude(in buffer: AVAudioPCMBuffer, startFrame: Int, endFrame: Int) -> Float {
        guard let ch0 = buffer.floatChannelData?[0] else { return 0 }
        let lo = max(0, startFrame)
        let hi = min(Int(buffer.frameLength), endFrame)
        guard lo < hi else { return 0 }
        var peak: Float = 0
        for i in lo..<hi {
            peak = max(peak, abs(ch0[i]))
        }
        return peak
    }

    private func waitUntil(timeoutSeconds: TimeInterval = 5.0, _ condition: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    @Test
    func subdivisionGainFollowsConsoleTaper() {
        #expect(ClickGenerator.subdivisionGain(forSliderValue: -0.2) == 0.0)
        #expect(ClickGenerator.subdivisionGain(forSliderValue: 0.0) == 0.0)
        #expect(abs(ClickGenerator.subdivisionGain(forSliderValue: 0.5) - 0.25) < 1e-6)
        #expect(abs(ClickGenerator.subdivisionGain(forSliderValue: 1.0) - 1.0) < 1e-6)
        #expect(ClickGenerator.subdivisionGain(forSliderValue: 0.75) > ClickGenerator.subdivisionGain(forSliderValue: 0.5))
    }

    @Test
    func generateClickBufferReflectsTaperDivisionTogglesAndClamping() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!
        let gen = ClickGenerator()

        // 120 BPM => 0.5s per beat = 24,000 frames; 1/8th off-beat at 0.25s = 12,000 frames
        // Use `.synthClassic` at non-clipping volumes (0.4 vs 0.2) so quadratic taper (0.25x)
        // is deterministic both locally and on CI without bundled studio `.m4a` click samples.
        let highAccent = try #require(gen.generateClickBuffer(
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            duration: 2.0,
            soundType: .synthClassic,
            accentEnabled: true,
            quarterEnabled: false,
            eighthEnabled: false,
            sixteenthEnabled: false,
            accentVolume: 0.4,
            format: format
        ))
        let lowAccent = try #require(gen.generateClickBuffer(
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            duration: 2.0,
            soundType: .synthClassic,
            accentEnabled: true,
            quarterEnabled: false,
            eighthEnabled: false,
            sixteenthEnabled: false,
            accentVolume: 0.2,
            format: format
        ))

        let highPeak = peakAmplitude(in: highAccent, startFrame: 0, endFrame: 2_000)
        let lowPeak = peakAmplitude(in: lowAccent, startFrame: 0, endFrame: 2_000)
        #expect(highPeak > 0.2)
        #expect(lowPeak > 0.03)
        #expect(lowPeak < highPeak * 0.4)

        // Check clamping across full buffer at max volume
        let fullAccent = try #require(gen.generateClickBuffer(
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            duration: 2.0,
            soundType: .synthClassic,
            accentEnabled: true,
            quarterEnabled: false,
            eighthEnabled: false,
            sixteenthEnabled: false,
            accentVolume: 1.0,
            format: format
        ))
        let maxFull = peakAmplitude(in: fullAccent, startFrame: 0, endFrame: Int(fullAccent.frameLength))
        #expect(maxFull <= 1.0001)

        // Check 1/8th division toggle at off-beat midpoint (0.25s = frame 12_000)
        let offBeatWithoutEighth = peakAmplitude(in: fullAccent, startFrame: 11_900, endFrame: 13_000)
        #expect(offBeatWithoutEighth < 0.01)

        let withEighth = try #require(gen.generateClickBuffer(
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            duration: 2.0,
            soundType: .classic,
            accentEnabled: true,
            quarterEnabled: false,
            eighthEnabled: true,
            sixteenthEnabled: false,
            accentVolume: 1.0,
            eighthVolume: 0.8,
            format: format
        ))
        let offBeatWithEighth = peakAmplitude(in: withEighth, startFrame: 11_900, endFrame: 13_000)
        #expect(offBeatWithEighth > 0.1)
    }

    @Test
    func isWaitingForGeneratedClickGuardsFirstPlayOnlyAndFiresWhenReady() async throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer {
            engine.stop()
            engine.cancelAllSessionBackgroundTasks()
        }

        let format = engine.getCanonicalProcessingFormat()
        let song = Song(
            title: "Click Readiness Test",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            musicalKey: "C",
            sections: [SongSection(name: "Intro", startTime: 0, duration: 2.0)],
            announceSongEnabled: false,
            clickSource: .generated,
            guideSource: .generated
        )
        let clickTrack = StemTrack(name: "Click", role: .click, volume: 0.8, routing: .clickOut)
        let stub = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
        stub.frameLength = 1

        engine.currentSetlist = Setlist(name: "Click Set", songs: [song])
        engine.songBuffersCache[song.id] = [(clickTrack, stub)]
        engine.generatedClickBuffers.removeValue(forKey: song.id)
        engine.selectSongInSetlist(at: 0)

        // Regenerate click while no generated click buffer exists yet -> isWaitingForGeneratedClick is true
        engine.regenerateClickTrack()
        #expect(engine.isWaitingForGeneratedClick == true)

        engine.play(skipSongAnnouncement: true)
        #expect(engine.pendingPlayAfterHydration == true)

        let ready = await waitUntil {
            !engine.isGeneratingClick && !engine.pendingPlayAfterHydration
        }
        #expect(ready == true)
        #expect(engine.isWaitingForGeneratedClick == false)
        #expect((engine.generatedClickBuffers[song.id]?.frameLength ?? 0) > 100)

        // Subsequent regeneration (e.g. toggling a division) must NOT block play
        engine.stop()
        engine.currentSong.clickEighthEnabled.toggle()
        engine.regenerateClickTrack()
        #expect(engine.isWaitingForGeneratedClick == false)

        let doneSecond = await waitUntil { !engine.isGeneratingClick }
        #expect(doneSecond == true)
    }

    @Test
    func liveDragSubdivisionVolumeRegeneratesBeforeMouseRelease() async throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer {
            engine.stop()
            engine.cancelAllSessionBackgroundTasks()
        }

        let format = engine.getCanonicalProcessingFormat()
        var song = Song(
            title: "Live Drag Click Test",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            musicalKey: "C",
            sections: [SongSection(name: "Intro", startTime: 0, duration: 2.0)],
            announceSongEnabled: false,
            clickSource: .generated,
            guideSource: .generated
        )
        song.clickAccentEnabled = true
        song.clickQuarterEnabled = false
        song.clickEighthEnabled = false
        song.clickSixteenthEnabled = false
        song.clickAccentVolume = 1.0

        let clickTrack = StemTrack(name: "Click", role: .click, volume: 0.8, routing: .clickOut)
        let stub = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
        stub.frameLength = 1

        engine.currentSetlist = Setlist(name: "Drag Set", songs: [song])
        engine.songBuffersCache[song.id] = [(clickTrack, stub)]
        engine.selectSongInSetlist(at: 0)

        engine.regenerateClickTrack()
        let initialReady = await waitUntil {
            !engine.isGeneratingClick && (engine.generatedClickBuffers[song.id]?.frameLength ?? 0) > 100
        }
        #expect(initialReady == true)
        let initialBuf = try #require(engine.generatedClickBuffers[song.id])
        let initialPeak = peakAmplitude(in: initialBuf, startFrame: 0, endFrame: 2_000)
        #expect(initialPeak > 0.5)

        // Dragging fader with commit: false must regenerate click buffer before mouse release
        engine.setClickSubdivisionVolume(subdivision: .accent, volume: 0.3, commit: false)
        let dragUpdated = await waitUntil {
            guard !engine.isGeneratingClick,
                  let buf = engine.generatedClickBuffers[song.id],
                  buf !== initialBuf else { return false }
            return true
        }
        #expect(dragUpdated == true)
        let draggedBuf = try #require(engine.generatedClickBuffers[song.id])
        let draggedPeak = peakAmplitude(in: draggedBuf, startFrame: 0, endFrame: 2_000)
        #expect(draggedPeak < initialPeak * 0.25)
    }

    @Test
    func clickMetersFlashInstantlyWithoutDecayTail() {
        let meter = StereoMeterModel()
        #expect(meter.left == 0.0)

        // Attack jumps straight to target level in 1 frame (not clamped by 0.25 ballistic ascent)
        meter.setInstant(left: 0.82, right: 0.82)
        #expect(abs(meter.left - 0.82) < 1e-5)
        #expect(abs(meter.right - 0.82) < 1e-5)

        // Release drops straight to 0.0 in 1 frame (no 0.045 decay tail)
        meter.setInstant(left: 0.0, right: 0.0)
        #expect(meter.left == 0.0)
        #expect(meter.right == 0.0)
    }

    @Test
    func scaledPlaybackDefaultClickLevelsAcrossTempoAndMeter() {
        let slow44 = Song(title: "Slow 4/4", bpm: 72.0, timeSignatureNumerator: 4, timeSignatureDenominator: 4)
        #expect(slow44.clickAccentEnabled == false)
        #expect(abs(slow44.clickAccentVolume - 0.16) < 1e-5)
        #expect(slow44.clickQuarterEnabled == true)
        #expect(abs(slow44.clickQuarterVolume - 0.80) < 1e-5)
        #expect(slow44.clickEighthEnabled == true)
        #expect(abs(slow44.clickEighthVolume - 0.68) < 1e-5)
        #expect(slow44.clickSixteenthEnabled == false)
        #expect(slow44.clickSixteenthVolume == 0.0)

        let medSlow44 = Song(title: "Med Slow 4/4", bpm: 90.0, timeSignatureNumerator: 4, timeSignatureDenominator: 4)
        #expect(medSlow44.clickEighthEnabled == true)
        #expect(abs(medSlow44.clickEighthVolume - 0.60) < 1e-5)

        let medFast44 = Song(title: "Med Fast 4/4", bpm: 120.0, timeSignatureNumerator: 4, timeSignatureDenominator: 4)
        #expect(medFast44.clickEighthEnabled == true)
        #expect(abs(medFast44.clickEighthVolume - 0.40) < 1e-5)

        let fast44 = Song(title: "Fast 4/4", bpm: 170.0, timeSignatureNumerator: 4, timeSignatureDenominator: 4)
        #expect(fast44.clickEighthEnabled == false)
        #expect(fast44.clickEighthVolume == 0.0)

        let fast68 = Song(title: "Fast 6/8", bpm: 170.0, timeSignatureNumerator: 6, timeSignatureDenominator: 8)
        #expect(fast68.clickAccentEnabled == false)
        #expect(abs(fast68.clickAccentVolume - 0.16) < 1e-5)
        #expect(fast68.clickQuarterEnabled == true)
        #expect(abs(fast68.clickQuarterVolume - 0.80) < 1e-5)
        #expect(fast68.clickEighthEnabled == true)
        #expect(abs(fast68.clickEighthVolume - 0.40) < 1e-5)
        #expect(fast68.clickSixteenthEnabled == false)
        #expect(fast68.clickSixteenthVolume == 0.0)
    }
}
