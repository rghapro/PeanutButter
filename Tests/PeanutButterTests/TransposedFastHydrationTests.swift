import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Transposed Disk-Cache Fast Hydration", .serialized)
@MainActor
struct TransposedFastHydrationTests {

    private func makeTestBuffer(
        amplitude: Float,
        frequency: Float = 440.0,
        frameCount: AVAudioFrameCount = 24_000,
        sampleRate: Double = 48_000.0
    ) throws -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buf.frameLength = frameCount
        let ch0 = try #require(buf.floatChannelData?[0])
        let ch1 = try #require(buf.floatChannelData?[1])
        let inc = 2.0 * Float.pi * frequency / Float(sampleRate)
        for i in 0..<Int(frameCount) {
            ch0[i] = amplitude * sin(inc * Float(i))
            ch1[i] = amplitude * cos(inc * Float(i))
        }
        return buf
    }

    private func writeWav(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let file = try AVAudioFile(
            forWriting: url,
            settings: buffer.format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try file.write(from: buffer)
    }

    private func peakAmplitude(of buffer: AVAudioPCMBuffer) -> Float {
        guard buffer.frameLength > 0 else { return 0 }
        var peak: Float = 0
        if let ch0 = buffer.floatChannelData?[0] {
            for i in 0..<Int(buffer.frameLength) {
                peak = max(peak, abs(ch0[i]))
            }
        } else if let ch0 = buffer.int16ChannelData?[0] {
            let scale = CompactPCMBuffer.peakScale(for: buffer) / 32767.0
            for i in 0..<Int(buffer.frameLength) {
                peak = max(peak, abs(Float(ch0[i])) * scale)
            }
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

    private func withPreservedLastSessionPath(_ body: () async throws -> Void) async throws {
        let key = "Playback_LastSessionPath"
        let savedPath = UserDefaults.standard.string(forKey: key)
        defer {
            if let savedPath {
                UserDefaults.standard.set(savedPath, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        try await body()
    }

    private func makeFastHydrationFixture(tempDir: URL) throws -> (
        engine: MultitrackAudioEngine,
        songId: UUID,
        stemTrack: StemTrack,
        clickTrack: StemTrack,
        transCacheDir: URL,
        cachedStemURL: URL
    ) {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        let canonicalFormat = engine.getCanonicalProcessingFormat()
        let songId = UUID()

        let clickURL = tempDir.appendingPathComponent("click_uploaded.wav")
        let pristineStemBuf = try makeTestBuffer(amplitude: 0.80, frequency: 440.0, frameCount: 24_000, sampleRate: canonicalFormat.sampleRate)
        let uploadedClickBuf = try makeTestBuffer(amplitude: 0.50, frequency: 880.0, frameCount: 24_000, sampleRate: canonicalFormat.sampleRate)
        try writeWav(uploadedClickBuf, to: clickURL)

        let stemTrack = StemTrack(name: "Electric Guitar", role: .stem, fileURL: nil, volume: 1.0, routing: .mainOut)
        let cachedStemURL = PlaybackFileManager.shared.cachedStemURL(for: stemTrack.id)
        try FileManager.default.createDirectory(at: cachedStemURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PlaybackFileManager.shared.writeCompressedStem(pristineStemBuf, to: cachedStemURL)
        stemTrack.fileURL = cachedStemURL

        let clickTrack = StemTrack(name: "Click", role: .click, fileURL: clickURL, volume: 0.8, routing: .clickOut)

        let transStemBuf = try makeTestBuffer(amplitude: 0.25, frequency: 415.3, frameCount: 24_000, sampleRate: canonicalFormat.sampleRate)
        let transCacheDir = PlaybackFileManager.shared.transposedStemCacheDirectory(
            songId: songId,
            semitones: -1,
            preserveVocalFormants: true,
            bpm: 120.0,
            originalBPM: 120.0
        )
        try writeWav(transStemBuf, to: transCacheDir.appendingPathComponent("\(stemTrack.id.uuidString).wav"))

        let stub1 = try #require(AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: 1))
        stub1.frameLength = 1
        let stub2 = try #require(AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: 1))
        stub2.frameLength = 1

        let song = Song(
            id: songId,
            title: "Fast Hydrate Test",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            musicalKey: "D",
            transposeSemitones: -1,
            preserveVocalFormants: true,
            sections: [SongSection(name: "Chorus", startTime: 0, duration: 0.5)],
            stemURLs: [cachedStemURL, clickURL],
            announceSongEnabled: false,
            clickSource: .uploaded,
            guideSource: .generated
        )
        let setlist = Setlist(name: "Test Set", songs: [song])
        engine.currentSetlist = setlist
        engine.songBuffersCache[songId] = [(stemTrack, stub1), (clickTrack, stub2)]
        engine.recordTrackMetadataBackup(for: songId, tracks: [stemTrack, clickTrack])
        engine.memoryEvictedSongIds.insert(songId)
        engine.selectSongInSetlist(at: 0)

        return (engine, songId, stemTrack, clickTrack, transCacheDir, cachedStemURL)
    }

    @Test
    func fastPathHydratesTransposedWavAndUploadedClickWithoutDecodingOriginalStem() async throws {
        try await withPreservedLastSessionPath {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pb_fast_hydrate_\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            var cleanupCacheDir: URL? = nil
            var cleanupStemURL: URL? = nil
            defer {
                try? FileManager.default.removeItem(at: tempDir)
                if let dir = cleanupCacheDir { try? FileManager.default.removeItem(at: dir) }
                if let u = cleanupStemURL { try? FileManager.default.removeItem(at: u) }
            }

            let (engine, songId, stemTrack, clickTrack, transCacheDir, cachedStemURL) = try makeFastHydrationFixture(tempDir: tempDir)
            cleanupCacheDir = transCacheDir
            cleanupStemURL = cachedStemURL
            defer {
                engine.stop()
                engine.cancelAllSessionBackgroundTasks()
            }

            engine.play(skipSongAnnouncement: true)
            #expect(engine.pendingPlayAfterHydration == true)

            let finished = await waitUntil {
                !engine.isCurrentSongHydrating && !engine.pendingPlayAfterHydration
            }
            #expect(finished == true)
            #expect(engine.memoryEvictedSongIds.contains(songId) == true)

            let activeStemBuf = try #require(engine.channels[stemTrack.id]?.buffer)
            let activeClickBuf = try #require(engine.channels[clickTrack.id]?.buffer)
            #expect(activeStemBuf.frameLength > 100)
            #expect(abs(peakAmplitude(of: activeStemBuf) - 0.25) < 0.05)
            #expect(activeClickBuf.frameLength > 100)
            #expect(abs(peakAmplitude(of: activeClickBuf) - 0.50) < 0.05)

            let pristineStemBuf = try #require(engine.pristineMasterBuffers[stemTrack.id])
            #expect(pristineStemBuf.frameLength <= 100)
        }
    }

    @Test
    func revertingFastHydratedSongToOriginalKeyRehydratesPristineBuffers() async throws {
        try await withPreservedLastSessionPath {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pb_fast_revert_\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            var cleanupCacheDir: URL? = nil
            var cleanupStemURL: URL? = nil
            defer {
                try? FileManager.default.removeItem(at: tempDir)
                if let dir = cleanupCacheDir { try? FileManager.default.removeItem(at: dir) }
                if let u = cleanupStemURL { try? FileManager.default.removeItem(at: u) }
            }

            let (engine, songId, stemTrack, _, transCacheDir, cachedStemURL) = try makeFastHydrationFixture(tempDir: tempDir)
            cleanupCacheDir = transCacheDir
            cleanupStemURL = cachedStemURL
            defer { engine.cancelAllSessionBackgroundTasks() }

            let hydrated = await waitUntil { !engine.isCurrentSongHydrating }
            #expect(hydrated == true)
            #expect((engine.pristineMasterBuffers[stemTrack.id]?.frameLength ?? 0) <= 100)

            engine.setKeyAndTempo(semitones: 0, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 0)

            #expect(engine.memoryEvictedSongIds.contains(songId) == false)
            let pristineAfterRevert = try #require(engine.pristineMasterBuffers[stemTrack.id])
            let channelAfterRevert = try #require(engine.channels[stemTrack.id]?.buffer)
            #expect(pristineAfterRevert.frameLength > 100)
            #expect(abs(peakAmplitude(of: pristineAfterRevert) - 0.80) < 0.08)
            #expect(abs(peakAmplitude(of: channelAfterRevert) - 0.80) < 0.08)
        }
    }

    @Test
    func changingFastHydratedSongToUncachedKeyRehydratesPristineBeforeRendering() async throws {
        try await withPreservedLastSessionPath {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pb_fast_retranspose_\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            var cleanupCacheDir: URL? = nil
            var cleanupNewCacheDir: URL? = nil
            var cleanupStemURL: URL? = nil
            defer {
                try? FileManager.default.removeItem(at: tempDir)
                if let dir = cleanupCacheDir { try? FileManager.default.removeItem(at: dir) }
                if let dir = cleanupNewCacheDir { try? FileManager.default.removeItem(at: dir) }
                if let u = cleanupStemURL { try? FileManager.default.removeItem(at: u) }
            }

            let (engine, songId, stemTrack, _, transCacheDir, cachedStemURL) = try makeFastHydrationFixture(tempDir: tempDir)
            cleanupCacheDir = transCacheDir
            cleanupStemURL = cachedStemURL
            cleanupNewCacheDir = PlaybackFileManager.shared.transposedStemCacheDirectory(
                songId: songId,
                semitones: 2,
                preserveVocalFormants: true,
                bpm: 120.0,
                originalBPM: 120.0
            )
            defer { engine.cancelAllSessionBackgroundTasks() }

            let hydrated = await waitUntil { !engine.isCurrentSongHydrating }
            #expect(hydrated == true)

            engine.setKeyAndTempo(semitones: 2, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 0)

            let doneTransposing = await waitUntil(timeoutSeconds: 10.0) { !engine.isCurrentSongTransposing }
            #expect(doneTransposing == true)

            let pristineAfter = try #require(engine.pristineMasterBuffers[stemTrack.id])
            #expect(pristineAfter.frameLength > 100)
            #expect(abs(peakAmplitude(of: pristineAfter) - 0.80) < 0.08)

            let channelAfter = try #require(engine.channels[stemTrack.id]?.buffer)
            #expect(channelAfter.frameLength > 100)
            #expect(peakAmplitude(of: channelAfter) > 0.45)
        }
    }

    @Test
    func savingSessionWhilePristineBuffersAreUnhydratedPreservesOriginalStemAudio() async throws {
        try await withPreservedLastSessionPath {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pb_fast_save_\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            var cleanupCacheDir: URL? = nil
            var cleanupStemURL: URL? = nil
            defer {
                try? FileManager.default.removeItem(at: tempDir)
                if let dir = cleanupCacheDir { try? FileManager.default.removeItem(at: dir) }
                if let u = cleanupStemURL { try? FileManager.default.removeItem(at: u) }
            }

            let (engine, songId, stemTrack, _, transCacheDir, cachedStemURL) = try makeFastHydrationFixture(tempDir: tempDir)
            cleanupCacheDir = transCacheDir
            cleanupStemURL = cachedStemURL
            defer { engine.cancelAllSessionBackgroundTasks() }

            let hydrated = await waitUntil { !engine.isCurrentSongHydrating }
            #expect(hydrated == true)
            #expect((engine.pristineMasterBuffers[stemTrack.id]?.frameLength ?? 0) <= 100)

            let savedSessionURL = tempDir.appendingPathComponent("SavedFastSession.pbsession")
            try engine.saveSession(to: savedSessionURL, recordAsLastSession: false)

            let sessionJsonURL = savedSessionURL.appendingPathComponent("session.json")
            let data = try Data(contentsOf: sessionJsonURL)
            let meta = try JSONDecoder().decode(SessionPackageMetadata.self, from: data)
            let savedSong = try #require(meta.songEntries.first(where: { $0.id == songId }))
            let savedStemMeta = try #require(savedSong.tracks.first(where: { $0.id == stemTrack.id }))
            #expect(!savedStemMeta.relativeAudioPath.isEmpty)

            let savedStemFile = savedSessionURL.appendingPathComponent(savedStemMeta.relativeAudioPath)
            #expect(FileManager.default.fileExists(atPath: savedStemFile.path) == true)
        }
    }

    @Test
    func decodeSongEntryAudioBoundedConcurrencyDoesNotDropTracksAfterGeneratedOrCachedTracks() async throws {
        let pfm = PlaybackFileManager.shared
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pb_bounded_decode_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let stemIds = (0..<4).map { _ in UUID() }
        var cleanupURLs: [URL] = [tempDir]
        defer {
            for url in cleanupURLs {
                try? FileManager.default.removeItem(at: url)
            }
        }

        let buf = try makeTestBuffer(amplitude: 0.4, frameCount: 4_800, sampleRate: 48_000.0)
        for sid in stemIds {
            let cachedURL = pfm.cachedStemURL(for: sid)
            cleanupURLs.append(cachedURL)
            try FileManager.default.createDirectory(at: cachedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try pfm.writeCompressedStem(buf, to: cachedURL)
        }

        let clickMeta = TrackFileMetadata(
            id: UUID(),
            name: "Click",
            role: .click,
            relativeAudioPath: "",
            routing: .clickOut,
            assignedBusName: "Click",
            includeInWaveform: false
        )
        let guideMeta = TrackFileMetadata(
            id: UUID(),
            name: "Guide",
            role: .guide,
            relativeAudioPath: "",
            routing: .guideOut,
            assignedBusName: "Guide",
            includeInWaveform: false
        )
        let stemMetas = stemIds.enumerated().map { idx, sid in
            TrackFileMetadata(
                id: sid,
                name: "Stem \(idx + 1)",
                role: .stem,
                relativeAudioPath: "cloudstems/test/\(sid.uuidString).m4a",
                duration: 0.1
            )
        }

        let songMeta = SongPackageMetadata(
            id: UUID(),
            title: "Bounded Decode Regression",
            artist: "Test",
            bpm: 120.0,
            tracks: [clickMeta, guideMeta] + stemMetas
        )
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!

        // 1. keepPCMInMemory: true with workerCount = 2 (previously both workers exited on clickMeta & guideMeta)
        let resInMem = pfm.decodeSongEntryAudio(
            songEntry: songMeta,
            songIndex: 0,
            rootFolder: tempDir,
            canonicalFormat: fmt,
            keepPCMInMemory: true,
            maxTrackConcurrency: 2
        )
        #expect(resInMem.tracks.count == 6)
        for sid in stemIds {
            let pair = try #require(resInMem.tracks.first(where: { $0.0.id == sid }))
            #expect(pair.1.frameLength > 100)
        }

        // 2. keepPCMInMemory: false with workerCount = 2 (previously exited on cacheReady return)
        let resMetadataOnly = pfm.decodeSongEntryAudio(
            songEntry: songMeta,
            songIndex: 0,
            rootFolder: tempDir,
            canonicalFormat: fmt,
            keepPCMInMemory: false,
            maxTrackConcurrency: 2
        )
        #expect(resMetadataOnly.tracks.count == 6)
    }
}
