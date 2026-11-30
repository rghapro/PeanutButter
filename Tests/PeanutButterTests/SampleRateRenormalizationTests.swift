import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Sample Rate Renormalization", .serialized)
@MainActor
struct SampleRateRenormalizationTests {

    private func makeFreshEngine() -> MultitrackAudioEngine {
        let savedLastSession = UserDefaults.standard.object(forKey: "Playback_LastSessionPath")
        UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            if let v = savedLastSession {
                UserDefaults.standard.set(v, forKey: "Playback_LastSessionPath")
            } else {
                UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.stop()
        engine.currentSessionURL = nil
        engine.songBuffersCache.removeAll()
        engine.memoryEvictedSongIds.removeAll()
        engine.songTrackMetadataBackup.removeAll()
        engine.songWaveformCache.removeAll()
        engine.songTransposedBuffersCache.removeAll()
        engine.generatedClickBuffers.removeAll()
        engine.generatedGuideBuffers.removeAll()
        engine.generatedGuideLoopStates.removeAll()
        engine.uploadedClickBuffers.removeAll()
        engine.uploadedGuideBuffers.removeAll()
        engine.pristineMasterBuffers.removeAll()
        engine.channels.removeAll()
        engine.tracks.removeAll()
        engine.currentSetlist = Setlist(name: "Test Setlist", songs: [])
        engine.currentSongIndex = 0
        return engine
    }

    private func makeTestPCMBuffer(
        frequency: Float = 440.0,
        amplitude: Float = 0.25,
        durationSeconds: TimeInterval = 0.25,
        sampleRate: Double = 44_100.0
    ) throws -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let frameCount = AVAudioFrameCount(max(256, Int(round(durationSeconds * sampleRate))))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let ch0 = try #require(buffer.floatChannelData?[0])
        let ch1 = try #require(buffer.floatChannelData?[1])
        let phaseInc = 2.0 * Float.pi * frequency / Float(sampleRate)
        for i in 0..<Int(frameCount) {
            let sample = amplitude * sin(phaseInc * Float(i))
            ch0[i] = sample
            ch1[i] = sample
        }
        return buffer
    }

    private func writeTempM4A(
        in directory: URL,
        name: String,
        sampleRate: Double,
        frequency: Float = 330.0
    ) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let buf = try makeTestPCMBuffer(frequency: frequency, durationSeconds: 0.25, sampleRate: sampleRate)
        try PlaybackFileManager.shared.writeCompressedStem(buf, to: url)
        return url
    }

    private func waitUntil(
        timeoutSeconds: TimeInterval = 10.0,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    @Test
    func activeSongResamplesOffMainAndDeduplicatesSharedBuffers() async throws {
        let engine = makeFreshEngine()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let keysBuf = try makeTestPCMBuffer(frequency: 440.0, sampleRate: 44_100.0)
        let clickBuf = try makeTestPCMBuffer(frequency: 880.0, sampleRate: 44_100.0)

        let keysTrack = StemTrack(name: "Keys", role: .stem)
        let clickTrack = StemTrack(name: "Click", role: .click)
        var song = Song(title: "Active Song", bpm: 120.0, musicalKey: "C")
        song.excludesClickAndGuide = true
        song.clickSource = .uploaded

        engine.currentSetlist = Setlist(name: "Test", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.tracks = [keysTrack, clickTrack]
        engine.pristineMasterBuffers = [
            keysTrack.id: keysBuf,
            clickTrack.id: clickBuf
        ]
        engine.channels = [
            keysTrack.id: TrackChannel(track: keysTrack, buffer: keysBuf),
            clickTrack.id: TrackChannel(track: clickTrack, buffer: clickBuf)
        ]
        engine.songBuffersCache[song.id] = [
            (keysTrack, keysBuf),
            (clickTrack, clickBuf)
        ]
        engine.uploadedClickBuffers[song.id] = clickBuf

        let targetFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!
        engine.renormalizeLoadedBuffersForNewCanonicalFormat(
            targetFormat: targetFormat,
            resumePlaybackAt: nil,
            completionBanner: nil,
            forceShowResamplingBanner: false
        )

        #expect(engine.isCurrentSongResampling)

        let finished = await waitUntil {
            !engine.isResamplingAudio
        }
        #expect(finished)

        let newKeysPristine = try #require(engine.pristineMasterBuffers[keysTrack.id])
        let newClickPristine = try #require(engine.pristineMasterBuffers[clickTrack.id])
        let newClickUploaded = try #require(engine.uploadedClickBuffers[song.id])
        let newClickChannel = try #require(engine.channels[clickTrack.id]?.buffer)
        let cachedClick = engine.songBuffersCache[song.id]?.first(where: { $0.track.id == clickTrack.id })?.buffer

        #expect(abs(newKeysPristine.format.sampleRate - 48_000.0) < 1.0)
        #expect(abs(newClickPristine.format.sampleRate - 48_000.0) < 1.0)
        #expect(newClickPristine === newClickUploaded)
        #expect(newClickPristine === newClickChannel)
        #expect(newClickPristine === cachedClick)
    }

    @Test
    func nonActiveDiskBackedSongIsEvictedWhileUnsavedInMemorySongResamplesInBackground() async throws {
        let engine = makeFreshEngine()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_sr_renorm_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let activeBuf = try makeTestPCMBuffer(frequency: 440.0, sampleRate: 44_100.0)
        let activeTrack = StemTrack(name: "Drums", role: .stem)
        var activeSong = Song(title: "Active", bpm: 120.0, musicalKey: "C")
        activeSong.excludesClickAndGuide = true

        let diskURL = try writeTempM4A(in: tempDir, name: "bass.m4a", sampleRate: 44_100.0)
        let diskBuf = try makeTestPCMBuffer(frequency: 220.0, sampleRate: 44_100.0)
        let diskTrack = StemTrack(name: "Bass", role: .stem, fileURL: diskURL)
        var diskSong = Song(title: "Disk Backed", bpm: 120.0, musicalKey: "D", stemURLs: [diskURL])
        diskSong.excludesClickAndGuide = true

        let inMemBuf = try makeTestPCMBuffer(frequency: 550.0, sampleRate: 44_100.0)
        let inMemTrack = StemTrack(name: "Synth", role: .stem, fileURL: nil)
        var inMemSong = Song(title: "Unsaved In Memory", bpm: 120.0, musicalKey: "E")
        inMemSong.excludesClickAndGuide = true

        engine.currentSetlist = Setlist(name: "Test", songs: [activeSong, diskSong, inMemSong])
        engine.currentSongIndex = 0
        engine.currentSong = activeSong
        engine.tracks = [activeTrack]
        engine.pristineMasterBuffers = [activeTrack.id: activeBuf]
        engine.channels = [activeTrack.id: TrackChannel(track: activeTrack, buffer: activeBuf)]
        engine.songBuffersCache[activeSong.id] = [(activeTrack, activeBuf)]
        engine.songBuffersCache[diskSong.id] = [(diskTrack, diskBuf)]
        engine.songBuffersCache[inMemSong.id] = [(inMemTrack, inMemBuf)]
        engine.songTransposedBuffersCache[diskSong.id] = (2, true, 12000, "", [diskTrack.id: diskBuf])

        let targetFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!
        engine.renormalizeLoadedBuffersForNewCanonicalFormat(
            targetFormat: targetFormat,
            resumePlaybackAt: nil,
            completionBanner: nil,
            forceShowResamplingBanner: false
        )

        #expect(engine.memoryEvictedSongIds.contains(diskSong.id))
        #expect(engine.songTransposedBuffersCache[diskSong.id] == nil)

        let finished = await waitUntil {
            !engine.isResamplingAudio
        }
        #expect(finished)

        let resampledInMem = try #require(engine.songBuffersCache[inMemSong.id]?.first?.buffer)
        #expect(resampledInMem.frameLength > 100)
        #expect(abs(resampledInMem.format.sampleRate - 48_000.0) < 1.0)
    }

    @Test
    func rapidSampleRateChangesCancelStaleGenerationAndConvergeToLatestRate() async throws {
        let engine = makeFreshEngine()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let stemBuf = try makeTestPCMBuffer(frequency: 440.0, durationSeconds: 0.4, sampleRate: 44_100.0)
        let track = StemTrack(name: "Pad", role: .stem)
        var song = Song(title: "Rapid Switch", bpm: 120.0, musicalKey: "G")
        song.excludesClickAndGuide = true

        engine.currentSetlist = Setlist(name: "Test", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.tracks = [track]
        engine.pristineMasterBuffers = [track.id: stemBuf]
        engine.channels = [track.id: TrackChannel(track: track, buffer: stemBuf)]
        engine.songBuffersCache[song.id] = [(track, stemBuf)]

        let genBefore = engine.sampleRateRenormalizationGeneration
        let format48 = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!
        let format96 = AVAudioFormat(standardFormatWithSampleRate: 96_000.0, channels: 2)!

        engine.renormalizeLoadedBuffersForNewCanonicalFormat(
            targetFormat: format48,
            resumePlaybackAt: nil,
            completionBanner: nil,
            forceShowResamplingBanner: false
        )
        engine.renormalizeLoadedBuffersForNewCanonicalFormat(
            targetFormat: format96,
            resumePlaybackAt: nil,
            completionBanner: nil,
            forceShowResamplingBanner: false
        )

        #expect(engine.sampleRateRenormalizationGeneration == genBefore &+ 2)

        let finished = await waitUntil {
            !engine.isResamplingAudio
        }
        #expect(finished)

        let finalBuf = try #require(engine.pristineMasterBuffers[track.id])
        #expect(abs(finalBuf.format.sampleRate - 96_000.0) < 1.0)
        #expect(abs((engine.channels[track.id]?.buffer?.format.sampleRate ?? 0.0) - 96_000.0) < 1.0)
    }

    @Test
    func playDefersWhileCurrentSongIsResampling() throws {
        let engine = makeFreshEngine()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let stemBuf = try makeTestPCMBuffer(frequency: 440.0, sampleRate: 44_100.0)
        let track = StemTrack(name: "Guitars", role: .stem)
        var song = Song(title: "Deferred Play", bpm: 120.0, musicalKey: "A")
        song.excludesClickAndGuide = true

        engine.currentSetlist = Setlist(name: "Test", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.tracks = [track]
        engine.pristineMasterBuffers = [track.id: stemBuf]
        engine.channels = [track.id: TrackChannel(track: track, buffer: stemBuf)]
        engine.resamplingSongIds.insert(song.id)

        engine.play(skipSongAnnouncement: true)

        #expect(engine.pendingPlayAfterHydration)
        #expect(engine.playbackState == .stopped)
    }
}
