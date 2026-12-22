import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Transposition Phase 3 Coordinator & Content-Addressed Cache", .serialized)
@MainActor
struct TranspositionPhase3CoordinatorAndCacheTests {

    private static func makeStereoBuffer(
        sampleRate: Double = 48_000.0,
        frameCount: Int = 24_000,
        frequency: Float = 440.0,
        amplitude: Float = 0.65
    ) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)))
        buf.frameLength = AVAudioFrameCount(frameCount)
        let ch0 = try #require(buf.floatChannelData?[0])
        let ch1 = try #require(buf.floatChannelData?[1])
        let inc = 2.0 * Float.pi * frequency / Float(sampleRate)
        for i in 0..<frameCount {
            ch0[i] = amplitude * sin(inc * Float(i))
            ch1[i] = amplitude * cos(inc * Float(i))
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

    private func waitUntil(timeoutSeconds: TimeInterval = 15.0, _ condition: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return condition()
    }

    // MARK: - 1. Content-Addressed Cache Directory, Sample Rate Key & Hit Ownership

    @Test("Workstream 4A: Content-addressed cache isolates sample rate, avoids transposed_ prefix, and records ownership on hits")
    func contentAddressedCacheIsolationAndHitOwnership() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_cac_\(UUID().uuidString)", isDirectory: true)
        let stemCacheDir = tempRoot.appendingPathComponent("StemCache", isDirectory: true)
        try FileManager.default.createDirectory(at: stemCacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let cache = ContentAddressedTransposedCache(stemCacheDirectory: stemCacheDir)
        #expect(cache.cacheDirectory.lastPathComponent == "content_transposed")
        #expect(!cache.cacheDirectory.lastPathComponent.hasPrefix("transposed_"))

        let srcURL = tempRoot.appendingPathComponent("Guitar.wav")
        let srcBuf = try Self.makeStereoBuffer(sampleRate: 48_000.0, frameCount: 16_000)
        try Self.writeWav(srcBuf, to: srcURL)

        let sha = try #require(cache.sha256Hex(forFileAt: srcURL))
        #expect(sha.count == 64)
        #expect(cache.memoizedSHA256HexIfPresent(forFileAt: srcURL) == sha)

        let desc48 = ContentAddressedTransposedCache.StemCacheDescriptor(
            stemSHA256: sha,
            canonicalSampleRate: 48_000,
            effectiveSemitones: -2,
            effectiveFormant: false,
            inputFrames: 16_000,
            outputFrames: 16_000,
            tempoScale: 1.0,
            keyChangeSignature: ""
        )
        let desc44 = ContentAddressedTransposedCache.StemCacheDescriptor(
            stemSHA256: sha,
            canonicalSampleRate: 44_100,
            effectiveSemitones: -2,
            effectiveFormant: false,
            inputFrames: 16_000,
            outputFrames: 16_000,
            tempoScale: 1.0,
            keyChangeSignature: ""
        )
        #expect(desc48.cacheKey != desc44.cacheKey, "Sample rate must isolate per-stem cache keys")

        let cloudSongId = UUID()
        let localSongId = UUID()
        let fmt48 = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2))

        // Cloud song writes stem
        cache.saveStem(buffer: srcBuf, forCacheKey: desc48.cacheKey, ownerSongIds: [cloudSongId], overwrite: true)
        #expect(cache.hasCachedStem(forCacheKey: desc48.cacheKey))
        #expect(cache.owners(forCacheKey: desc48.cacheKey) == [cloudSongId])

        // Local song gets a cache HIT -> must record localSongId into ownership index
        let hitBuf = cache.loadStem(
            forCacheKey: desc48.cacheKey,
            canonicalFormat: fmt48,
            compactInt16: false,
            ownerSongIds: [localSongId]
        )
        #expect(hitBuf != nil)
        #expect(cache.owners(forCacheKey: desc48.cacheKey) == [cloudSongId, localSongId])

        // Removing the cloud song from device must NOT delete the shared stem owned by localSongId
        let deleted = cache.detachOwners([cloudSongId], protectedOwners: [localSongId], deleteUnreferenced: true)
        #expect(deleted == 0)
        #expect(cache.hasCachedStem(forCacheKey: desc48.cacheKey))
        #expect(cache.owners(forCacheKey: desc48.cacheKey) == [localSongId])

        // Detaching the final owner removes the file cleanly
        let deletedFinal = cache.detachOwners([localSongId], deleteUnreferenced: true)
        #expect(deletedFinal == 1)
        #expect(!cache.hasCachedStem(forCacheKey: desc48.cacheKey))
    }

    // MARK: - 2. Unified 30-Day LRU & Disk Quota Priority (Active > Local > Cloud)

    @Test("Workstream 4C: Unified pruning protects active setlist and evicts cloud-only entries before local entries")
    func unifiedPruningEvictsCloudBeforeLocalAndProtectsActive() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_quota_\(UUID().uuidString)", isDirectory: true)
        let stemCacheDir = tempRoot.appendingPathComponent("StemCache", isDirectory: true)
        try FileManager.default.createDirectory(at: stemCacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let cache = ContentAddressedTransposedCache(stemCacheDirectory: stemCacheDir)
        let buf = try Self.makeStereoBuffer(sampleRate: 48_000.0, frameCount: 8_000)

        let activeSongId = UUID()
        let localSongId = UUID()
        let cloudOldSongId = UUID()
        let cloudRecentSongId = UUID()

        cache.saveStem(buffer: buf, forCacheKey: "rb3v4_active", ownerSongIds: [activeSongId], overwrite: true)
        cache.saveStem(buffer: buf, forCacheKey: "rb3v4_local", ownerSongIds: [localSongId], overwrite: true)
        cache.saveStem(buffer: buf, forCacheKey: "rb3v4_cloud_old", ownerSongIds: [cloudOldSongId], overwrite: true)
        cache.saveStem(buffer: buf, forCacheKey: "rb3v4_cloud_recent", ownerSongIds: [cloudRecentSongId], overwrite: true)

        let now = Date()
        let fortyDaysAgo = now.addingTimeInterval(-40.0 * 86_400.0)
        let twoDaysAgo = now.addingTimeInterval(-2.0 * 86_400.0)
        let fm = FileManager.default
        try fm.setAttributes([.modificationDate: fortyDaysAgo], ofItemAtPath: cache.wavURL(forCacheKey: "rb3v4_cloud_old").path)
        try fm.setAttributes([.modificationDate: fortyDaysAgo], ofItemAtPath: cache.wavURL(forCacheKey: "rb3v4_local").path)
        try fm.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: cache.wavURL(forCacheKey: "rb3v4_cloud_recent").path)
        try fm.setAttributes([.modificationDate: fortyDaysAgo], ofItemAtPath: cache.wavURL(forCacheKey: "rb3v4_active").path)

        let singleFileSize = Int64((try fm.attributesOfItem(atPath: cache.wavURL(forCacheKey: "rb3v4_active").path)[.size] as? NSNumber)?.int64Value ?? 0)
        #expect(singleFileSize > 10_000)

        // Cap at ~2.5 files so:
        // - Pass A (30-day cloud-only) deletes rb3v4_cloud_old (local & active are exempt even though 40 days old!)
        // - Pass B (quota) must evict 1 more file -> MUST evict rb3v4_cloud_recent BEFORE rb3v4_local!
        let removed = cache.pruneUnifiedTransposedCaches(
            localProtectedSongIds: [localSongId],
            activeSetlistSongIds: [activeSongId],
            maxAgeDays: 30.0,
            maxTotalBytes: singleFileSize * 2 + (singleFileSize / 2),
            now: now
        )

        #expect(removed == 2)
        #expect(cache.hasCachedStem(forCacheKey: "rb3v4_active"), "Active setlist stem must never be evicted")
        #expect(cache.hasCachedStem(forCacheKey: "rb3v4_local"), "Local library stem must outlive cloud-only stem under disk cap")
        #expect(!cache.hasCachedStem(forCacheKey: "rb3v4_cloud_old"), "Stale >30d cloud-only stem must be evicted")
        #expect(!cache.hasCachedStem(forCacheKey: "rb3v4_cloud_recent"), "Cloud-only stem must be evicted before local stem under disk cap")
    }

    // MARK: - 3. Toggling preserveVocalFormants Only Re-Renders Vocal Stems + Force Re-Render

    @Test("Workstream 4A: Toggling preserveVocalFormants reuses cached instrumentals and forceRerender bypasses cache")
    func togglingVocalFormantsOnlyRerendersVocalsAndForceRerenderWorks() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_vocals_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let fmt = engine.getCanonicalProcessingFormat()
        let songId = UUID()
        defer { PlaybackFileManager.shared.clearTransposedBuffersFromDisk(songId: songId) }

        let drumsURL = tempDir.appendingPathComponent("Drums.wav")
        let guitarURL = tempDir.appendingPathComponent("Electric Guitar.wav")
        let vocalURL = tempDir.appendingPathComponent("BGVs.wav")
        let drumsBuf = try Self.makeStereoBuffer(sampleRate: fmt.sampleRate, frameCount: 24_000, frequency: 110.0)
        let guitarBuf = try Self.makeStereoBuffer(sampleRate: fmt.sampleRate, frameCount: 24_000, frequency: 330.0)
        let vocalBuf = try Self.makeStereoBuffer(sampleRate: fmt.sampleRate, frameCount: 24_000, frequency: 520.0)
        try Self.writeWav(drumsBuf, to: drumsURL)
        try Self.writeWav(guitarBuf, to: guitarURL)
        try Self.writeWav(vocalBuf, to: vocalURL)

        let drumsTrack = StemTrack(name: "Drums", role: .stem, fileURL: drumsURL, sourceFileURL: drumsURL)
        let guitarTrack = StemTrack(name: "Electric Guitar", role: .stem, fileURL: guitarURL, sourceFileURL: guitarURL)
        let vocalTrack = StemTrack(name: "BGVs", role: .stem, fileURL: vocalURL, sourceFileURL: vocalURL)

        #expect(!MultitrackAudioEngine.isVocalTrack(drumsTrack))
        #expect(!MultitrackAudioEngine.isVocalTrack(guitarTrack))
        #expect(MultitrackAudioEngine.isVocalTrack(vocalTrack))

        let song = Song(
            id: songId,
            title: "Formant Cache Test",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            musicalKey: "C",
            transposeSemitones: 0,
            preserveVocalFormants: false,
            excludesClickAndGuide: true
        )
        engine.currentSetlist = Setlist(name: "Test Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.tracks = [drumsTrack, guitarTrack, vocalTrack]
        engine.songBuffersCache[songId] = [(drumsTrack, drumsBuf), (guitarTrack, guitarBuf), (vocalTrack, vocalBuf)]
        engine.pristineMasterBuffers = [drumsTrack.id: drumsBuf, guitarTrack.id: guitarBuf, vocalTrack.id: vocalBuf]
        engine.channels = [
            drumsTrack.id: TrackChannel(track: drumsTrack, buffer: drumsBuf),
            guitarTrack.id: TrackChannel(track: guitarTrack, buffer: guitarBuf),
            vocalTrack.id: TrackChannel(track: vocalTrack, buffer: vocalBuf)
        ]

        // 1. Cold render at -2 semitones, preserveVocalFormants = false -> all 3 tracks run Rubber Band
        engine.setKeyAndTempo(semitones: -2, preserveVocalFormants: false, tempoBPM: 120.0, forSongIndex: 0)
        if let task = engine.transposeTasksBySong[songId] {
            _ = await task.value
        }
        let firstRendered = engine.lastRenderedRubberBandTrackIdsBySong[songId] ?? []
        #expect(firstRendered == Set([drumsTrack.id, guitarTrack.id, vocalTrack.id]))

        // 2. Toggle preserveVocalFormants = true -> ONLY BGVs runs Rubber Band; Drums & Guitar hit cache!
        engine.setKeyAndTempo(semitones: -2, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 0)
        if let task = engine.transposeTasksBySong[songId] {
            _ = await task.value
        }
        let secondRendered = engine.lastRenderedRubberBandTrackIdsBySong[songId] ?? []
        #expect(secondRendered == Set([vocalTrack.id]), "Toggling vocal formants must only re-render vocal tracks (got \(secondRendered.count) tracks)")

        // 3. Force Re-render must bypass cache and re-render all 3 tracks fresh
        engine.forceRerenderKeyAndTempo(forSongIndex: 0)
        if let task = engine.transposeTasksBySong[songId] {
            _ = await task.value
        }
        let forcedRendered = engine.lastRenderedRubberBandTrackIdsBySong[songId] ?? []
        #expect(forcedRendered == Set([drumsTrack.id, guitarTrack.id, vocalTrack.id]), "forceRerender must bypass content cache and re-render all tracks")
    }

    // MARK: - 4. Preemption Safety for Offline Bounce & Transport-Aware Priority 2/3 Suspension

    @Test("Workstreams 3A-3C: Bounce awaits safely through preemption and playback suspends Priority 2/3")
    func preemptionSafeBounceAndTransportSuspension() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_coord_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let fmt = engine.getCanonicalProcessingFormat()
        var songs: [Song] = []
        var songIds: [UUID] = []

        for i in 0..<3 {
            let sid = UUID()
            songIds.append(sid)
            let wavURL = tempDir.appendingPathComponent("Song\(i)_Lead.wav")
            let buf = try Self.makeStereoBuffer(sampleRate: fmt.sampleRate, frameCount: 36_000, frequency: Float(220 + i * 110))
            try Self.writeWav(buf, to: wavURL)
            let track = StemTrack(name: "Electric Guitar", role: .stem, fileURL: wavURL, sourceFileURL: wavURL)
            let song = Song(
                id: sid,
                title: "Song \(i + 1)",
                artist: "Test",
                bpm: 120.0,
                originalBPM: 120.0,
                musicalKey: "C",
                transposeSemitones: 0,
                preserveVocalFormants: true,
                excludesClickAndGuide: true
            )
            songs.append(song)
            engine.songBuffersCache[sid] = [(track, buf)]
            if i == 0 {
                engine.tracks = [track]
                engine.pristineMasterBuffers = [track.id: buf]
                engine.channels = [track.id: TrackChannel(track: track, buffer: buf)]
            }
        }
        defer {
            for sid in songIds {
                PlaybackFileManager.shared.clearTransposedBuffersFromDisk(songId: sid)
            }
        }

        engine.currentSetlist = Setlist(name: "Multi-Song Set", songs: songs)
        engine.currentSongIndex = 0
        engine.currentSong = songs[0]

        // Enqueue Song 2 (Priority 2) first, immediately ask bounce resolver to await Song 2,
        // then enqueue Song 0 (Priority 0) to preempt Song 2.
        engine.setKeyAndTempo(semitones: -3, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 2)
        let bounceTask = Task { @MainActor in
            await engine.resolveTracksWithBuffersForBounce(song: engine.currentSetlist.songs[2])
        }
        engine.setKeyAndTempo(semitones: 2, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 0)

        // Wait for both Song 0 and Song 2 to complete
        let bouncedSong2 = await bounceTask.value
        #expect(!bouncedSong2.isEmpty)
        #expect(engine.cachedTransformedBuffers(for: engine.currentSetlist.songs[2]) != nil,
                "Bounce waiter must not return early on preemption before Song 2's transposed buffers are cached")

        let song0Done = await waitUntil(timeoutSeconds: 10.0) {
            engine.cachedTransformedBuffers(for: engine.currentSetlist.songs[0]) != nil
        }
        #expect(song0Done == true)

        // Verify transport-aware suspension: while playbackState == .playing, a Priority 2 job must stay paused
        engine.playbackState = .playing
        engine.setKeyAndTempo(semitones: 4, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 2)
        #expect(engine.pendingTransposeJobs[songIds[2]] != nil)
        #expect(engine.activeTransposeJobSongId != songIds[2], "Priority 2 job must stay suspended while playbackState == .playing")

        // Stopping playback must automatically resume and complete the queued Priority 2 job
        engine.playbackState = .stopped
        let resumedDone = await waitUntil(timeoutSeconds: 10.0) {
            engine.cachedTransformedBuffers(for: engine.currentSetlist.songs[2]) != nil &&
            engine.pendingTransposeJobs[songIds[2]] == nil
        }
        #expect(resumedDone == true, "Queued Priority 2 job must resume automatically when playback stops")
    }

    // MARK: - 5. Cloned Song Cross-Setlist Hit + Priority 3 Cloud Safety

    @Test("Workstreams 3C & 4A: Cloned song hits content cache with zero Rubber Band renders and Priority 3 skips cancelled cloud songs")
    func clonedSongCacheHitAndPriority3CloudSafety() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_clone_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let fmt = engine.getCanonicalProcessingFormat()
        let sharedWavURL = tempDir.appendingPathComponent("SharedPiano.wav")
        let buf = try Self.makeStereoBuffer(sampleRate: fmt.sampleRate, frameCount: 24_000, frequency: 330.0)
        try Self.writeWav(buf, to: sharedWavURL)

        let songAId = UUID()
        let songBId = UUID()
        defer {
            PlaybackFileManager.shared.clearTransposedBuffersFromDisk(songId: songAId)
            PlaybackFileManager.shared.clearTransposedBuffersFromDisk(songId: songBId)
        }

        let trackA = StemTrack(name: "Piano", role: .stem, fileURL: sharedWavURL, sourceFileURL: sharedWavURL)
        let trackB = StemTrack(name: "Piano", role: .stem, fileURL: sharedWavURL, sourceFileURL: sharedWavURL)
        #expect(trackA.id != trackB.id)

        let songA = Song(id: songAId, title: "Original", artist: "Test", bpm: 120.0, originalBPM: 120.0, musicalKey: "C", transposeSemitones: 0, excludesClickAndGuide: true)
        let songB = Song(id: songBId, title: "Reprise", artist: "Test", bpm: 120.0, originalBPM: 120.0, musicalKey: "C", transposeSemitones: 0, excludesClickAndGuide: true)

        engine.currentSetlist = Setlist(name: "Clone Test", songs: [songA, songB])
        engine.currentSongIndex = 0
        engine.currentSong = songA
        engine.tracks = [trackA]
        engine.pristineMasterBuffers = [trackA.id: buf]
        engine.channels = [trackA.id: TrackChannel(track: trackA, buffer: buf)]
        engine.songBuffersCache[songAId] = [(trackA, buf)]
        engine.songBuffersCache[songBId] = [(trackB, buf)]

        // Render Song A at +3 semitones (cold)
        engine.setKeyAndTempo(semitones: 3, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 0)
        if let t = engine.transposeTasksBySong[songAId] { _ = await t.value }
        #expect(engine.lastRenderedRubberBandTrackIdsBySong[songAId] == Set([trackA.id]))

        // Render Song B (different songId & trackId, same underlying audio file) at +3 semitones -> 0 Rubber Band renders!
        engine.setKeyAndTempo(semitones: 3, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 1)
        if let t = engine.transposeTasksBySong[songBId] { _ = await t.value }
        #expect((engine.lastRenderedRubberBandTrackIdsBySong[songBId] ?? []).isEmpty,
                "Cloned/reprise song sharing identical stem audio must hit content-addressed cache with zero Rubber Band renders")
        #expect(engine.cachedTransformedBuffers(for: engine.currentSetlist.songs[1])?[trackB.id] != nil)

        // Priority 3 cloud safety: cancelled cloud song out of RAM window must NEVER be scheduled for Priority 3 pre-bake
        var paddedSongs: [Song] = [songA, songB]
        for k in 0..<8 {
            paddedSongs.append(Song(title: "Filler \(k)", artist: "Test", bpm: 120.0, originalBPM: 120.0, musicalKey: "C", transposeSemitones: 0, excludesClickAndGuide: true))
        }
        let cancelledCloudId = UUID()
        let cancelledTrack = StemTrack(name: "Pads", role: .stem, fileURL: sharedWavURL, sourceFileURL: sharedWavURL)
        let cancelledSong = Song(id: cancelledCloudId, title: "Cancelled Cloud Song", artist: "Test", bpm: 120.0, originalBPM: 120.0, musicalKey: "C", transposeSemitones: -4, excludesClickAndGuide: true)
        paddedSongs.append(cancelledSong)
        engine.currentSetlist = Setlist(name: "Large Set", songs: paddedSongs)
        engine.songTrackMetadataBackup[cancelledCloudId] = [cancelledTrack]
        engine.songCloudTransferStates[cancelledCloudId] = .cancelled
        engine.pumpTransposeCoordinator()

        #expect(engine.pendingTransposeJobs[cancelledCloudId] == nil,
                "Priority 3 pre-bake must skip cancelled cloud songs")
    }

    // MARK: - 6. Sliding-Window Eviction of Coordinator-Rendered Transposed Buffers

    @Test("Manifest wiring: sliding window evicts coordinator-rendered songTransposedBuffersCache once outside RAM window")
    func slidingWindowEvictsCoordinatorRenderedTransposedBuffers() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_evict_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let fmt = engine.getCanonicalProcessingFormat()
        let srHz = Int(fmt.sampleRate.rounded())
        let maxResident = engine.effectiveMemoryWindowPolicy().maxResidentSongs
        let totalSongs = max(6, maxResident + 4)

        let wavURL = tempDir.appendingPathComponent("Song0_Keys.wav")
        let buf = try Self.makeStereoBuffer(sampleRate: fmt.sampleRate, frameCount: 24_000, frequency: 440.0)
        try Self.writeWav(buf, to: wavURL)
        let track0 = StemTrack(name: "Piano", role: .stem, fileURL: wavURL, sourceFileURL: wavURL)

        var songs: [Song] = []
        var createdIds: [UUID] = []
        for i in 0..<totalSongs {
            let sid = UUID()
            createdIds.append(sid)
            songs.append(Song(
                id: sid,
                title: "Window Song \(i + 1)",
                artist: "Test",
                bpm: 120.0,
                originalBPM: 120.0,
                musicalKey: "C",
                transposeSemitones: 0,
                preserveVocalFormants: true,
                excludesClickAndGuide: true
            ))
        }
        defer {
            for sid in createdIds {
                PlaybackFileManager.shared.clearTransposedBuffersFromDisk(songId: sid)
            }
        }

        engine.currentSetlist = Setlist(name: "Eviction Test Set", songs: songs)
        engine.currentSongIndex = 0
        engine.currentSong = songs[0]
        engine.tracks = [track0]
        engine.pristineMasterBuffers = [track0.id: buf]
        engine.channels = [track0.id: TrackChannel(track: track0, buffer: buf)]
        engine.songBuffersCache[songs[0].id] = [(track0, buf)]

        // Transpose Song 0 via the coordinator (persists asynchronously via BoundedTransposedDiskWriter)
        engine.setKeyAndTempo(semitones: -2, preserveVocalFormants: true, tempoBPM: 120.0, forSongIndex: 0)
        if let t = engine.transposeTasksBySong[songs[0].id] {
            _ = await t.value
        }
        // Deterministically wait for the bounded background WAV writer to flush + register songManifests
        await PlaybackFileManager.shared.flushPendingTransposedDiskWrites()
        // Wait for the brief 350ms visual 100% progress bar dismissal so evictSongFromMemory
        // does not treat Song 0 as still actively displaying a transposition banner.
        let dismissed = await waitUntil(timeoutSeconds: 2.0) {
            engine.transposingSongId != songs[0].id && engine.transposeTasksBySong[songs[0].id] == nil
        }
        #expect(dismissed == true)
        let song0 = engine.currentSetlist.songs[0]
        #expect(engine.songTransposedBuffersCache[song0.id] != nil)
        #expect(PlaybackFileManager.shared.hasTransposedBuffersOnDisk(
            songId: song0.id,
            semitones: -2,
            preserveVocalFormants: true,
            bpm: 120.0,
            originalBPM: 120.0,
            keyChangeSignature: "",
            trackIds: [track0.id],
            sampleRateHz: srHz
        ), "Content-addressed manifest must report Song 0 transposed buffers on disk in O(1)")

        // Move active song past maxResidentSongs so Song 0 leaves the protected RAM window
        let lastIdx = totalSongs - 1
        engine.currentSongIndex = lastIdx
        engine.currentSong = engine.currentSetlist.songs[lastIdx]
        engine.tracks = []
        engine.channels = [:]
        engine.pristineMasterBuffers = [:]

        engine.rebalanceSlidingWindowMemory()

        #expect(engine.songTransposedBuffersCache[song0.id] == nil,
                "evictSongFromMemory must release songTransposedBuffersCache[song0.id] once content-addressed manifest confirms disk backup")
    }

    // MARK: - 7. Priority-3 Pre-Baked Song Takes Fast-Hydration Path

    @Test("Manifest wiring: selecting Priority-3 pre-baked song skips pristine decode and skips coordinator re-render")
    func priority3PreBakedSongUsesFastHydrationPath() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_fast_p3_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.cancelAllSessionBackgroundTasks() }

        let fmt = engine.getCanonicalProcessingFormat()
        let srHz = Int(fmt.sampleRate.rounded())
        let maxResident = engine.effectiveMemoryWindowPolicy().maxResidentSongs
        let totalSongs = max(6, maxResident + 4)

        let m4aURL = tempDir.appendingPathComponent("PreBake_Guitar.m4a")
        let srcBuf = try Self.makeStereoBuffer(sampleRate: fmt.sampleRate, frameCount: 24_000, frequency: 330.0)
        try PlaybackFileManager.shared.writeCompressedStem(srcBuf, to: m4aURL)

        let stub = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 1))
        stub.frameLength = 1

        var songs: [Song] = []
        var createdIds: [UUID] = []
        for i in 0..<totalSongs {
            let sid = UUID()
            createdIds.append(sid)
            let isLast = (i == totalSongs - 1)
            songs.append(Song(
                id: sid,
                title: isLast ? "PreBaked OutOfWindow" : "Filler \(i + 1)",
                artist: "Test",
                bpm: 120.0,
                originalBPM: 120.0,
                musicalKey: "C",
                transposeSemitones: isLast ? -2 : 0,
                preserveVocalFormants: true,
                excludesClickAndGuide: true
            ))
        }
        defer {
            for sid in createdIds {
                PlaybackFileManager.shared.clearTransposedBuffersFromDisk(songId: sid)
            }
        }

        let lastIdx = totalSongs - 1
        let targetSongId = songs[lastIdx].id
        let targetTrack = StemTrack(name: "Electric Guitar", role: .stem, fileURL: m4aURL, sourceFileURL: nil)

        engine.currentSetlist = Setlist(name: "PreBake FastHydration Set", songs: songs)
        engine.currentSongIndex = 0
        engine.currentSong = songs[0]
        engine.songBuffersCache[targetSongId] = [(targetTrack, stub)]
        engine.songTrackMetadataBackup[targetSongId] = [targetTrack]
        engine.memoryEvictedSongIds.insert(targetSongId)

        // Run Priority 3 background disk pre-bake for the out-of-window song
        let expectedSig = MultitrackAudioEngine.PreBakeSignature(
            songId: targetSongId,
            semitones: -2,
            preserveVocalFormants: true,
            bpmHundredths: PlaybackFileManager.cacheBPMHundredths(120.0),
            keyChangeSignature: "",
            sampleRateHz: srHz
        )
        engine.pumpTransposeCoordinator()

        let preBaked = await waitUntil(timeoutSeconds: 15.0) {
            engine.backgroundPreBakedSongSignatures.contains(expectedSig) &&
            engine.activeTransposeJobSongId == nil
        }
        #expect(preBaked == true, "Priority 3 coordinator must pre-bake the out-of-window song to disk")
        #expect(engine.songTransposedBuffersCache[targetSongId] == nil,
                "Priority 3 pre-bake must not retain transposed PCM in RAM")
        #expect(PlaybackFileManager.shared.hasTransposedBuffersOnDisk(
            songId: targetSongId,
            semitones: -2,
            preserveVocalFormants: true,
            bpm: 120.0,
            originalBPM: 120.0,
            keyChangeSignature: "",
            trackIds: [targetTrack.id],
            sampleRateHz: srHz
        ))

        // Clear render history so we can prove selecting the song does NOT spawn a coordinator render
        engine.lastRenderedRubberBandTrackIdsBySong.removeValue(forKey: targetSongId)

        // Select the out-of-window pre-baked song -> must fast-hydrate from content_transposed/
        engine.selectSongInSetlist(at: lastIdx)
        let hydrated = await waitUntil(timeoutSeconds: 10.0) {
            !engine.isCurrentSongHydrating
        }
        #expect(hydrated == true)
        #expect(engine.cachedTransformedBuffers(for: engine.currentSong)?[targetTrack.id] != nil,
                "Fast hydration must load transposed buffer directly from content_transposed/")
        #expect((engine.channels[targetTrack.id]?.buffer?.frameLength ?? 0) > 100)
        #expect(engine.transposeTasksBySong[targetSongId] == nil,
                "Fast-hydrated pre-baked song must not spawn a coordinator render pass")
        #expect(engine.lastRenderedRubberBandTrackIdsBySong[targetSongId] == nil,
                "Fast-hydrated pre-baked song must perform zero Rubber Band renders on selection")
        #expect((engine.pristineMasterBuffers[targetTrack.id]?.frameLength ?? 0) <= 1,
                "skipPristineForTransformedTracks must leave pristine buffer as a 1-frame stub")
    }

    // MARK: - 8. Workstream B: Intra-Stem Fractional Progress & Fast C++ Cancellation

    @Test("Workstream B: AudioPitchRenderer emits smooth fractional progress and aborts fast on cancel")
    func audioPitchRendererProgressAndFastAbort() throws {
        // Use a ~3 second stereo buffer so Rubber Band runs many 4096-frame chunks
        let longBuf = try Self.makeStereoBuffer(sampleRate: 48_000.0, frameCount: 144_000, frequency: 330.0)
        var samples: [Double] = []

        let rendered = try AudioPitchRenderer.renderPitchShiftedBuffer(
            sourceBuffer: longBuf,
            semitones: -2.0,
            tonalityLimitHz: 0.0,
            formantSemitones: 0.0,
            compensateFormants: false,
            tempoScale: 1.0,
            onProgressAndShouldContinue: { frac in
                samples.append(frac)
                return true
            }
        )
        #expect(rendered.frameLength == 144_000)
        let intermediates = samples.filter { $0 > 0.0 && $0 < 1.0 }
        #expect(intermediates.count >= 10, "Expected smooth chunk-level progress callbacks (got \(intermediates.count) intermediates)")
        #expect(samples.last == 1.0)
        for i in 1..<samples.count {
            #expect(samples[i] >= samples[i - 1], "Progress must be monotonic")
        }

        // Verify early abort throws CancellationError (not generic DSP failure) and stops quickly
        var abortCalls = 0
        let t0 = CFAbsoluteTimeGetCurrent()
        var threwCancellation = false
        do {
            _ = try AudioPitchRenderer.renderPitchShiftedBuffer(
                sourceBuffer: longBuf,
                semitones: -3.0,
                tonalityLimitHz: 0.0,
                formantSemitones: 0.0,
                compensateFormants: false,
                tempoScale: 1.0,
                onProgressAndShouldContinue: { _ in
                    abortCalls += 1
                    return abortCalls < 3
                }
            )
        } catch is CancellationError {
            threwCancellation = true
        }
        let abortMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        #expect(threwCancellation == true, "Returning false from progress callback must throw CancellationError")
        #expect(abortCalls == 3)
        #expect(abortMs < 250.0, "Early abort should exit promptly (took \(abortMs)ms)")

        // Fast paths (unity & all-silence) must still invoke callback with 1.0
        var unityFinal: Double?
        _ = try AudioPitchRenderer.renderPitchShiftedBuffer(
            sourceBuffer: longBuf,
            semitones: 0.0,
            tempoScale: 1.0,
            onProgressAndShouldContinue: { frac in
                unityFinal = frac
                return true
            }
        )
        #expect(unityFinal == 1.0)

        let silentFmt = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2))
        let silentBuf = try #require(AVAudioPCMBuffer(pcmFormat: silentFmt, frameCapacity: 8_192))
        silentBuf.frameLength = 8_192
        var silenceFinal: Double?
        _ = try AudioPitchRenderer.renderPitchShiftedBuffer(
            sourceBuffer: silentBuf,
            semitones: 2.0,
            tempoScale: 1.0,
            onProgressAndShouldContinue: { frac in
                silenceFinal = frac
                return true
            }
        )
        #expect(silenceFinal == 1.0)
    }

    // MARK: - 9. Workstream C: Adaptive P/E-Core Concurrency & Heaviest-Stem-First Ordering

    @Test("Workstream C: Adaptive P/E concurrency and LPT heaviest-stem-first ordering")
    func adaptivePEConcurrencyAndHeaviestStemOrdering() throws {
        // 10P + 4E, 32 GB Mac: <= 20 stems stays strictly on 10 P-cores (no E-core stragglers)
        #expect(MultitrackAudioEngine.adaptiveTransposeConcurrency(
            remainingStemCount: 18, pCores: 10, eCores: 4, totalCores: 14, physicalRAMGB: 32, isPlaying: false, keepInRAM: true
        ) == 10)
        // 10P + 4E, 32 GB Mac: > 20 stems enlists half of E-cores (10 + 2 = 12)
        #expect(MultitrackAudioEngine.adaptiveTransposeConcurrency(
            remainingStemCount: 24, pCores: 10, eCores: 4, totalCores: 14, physicalRAMGB: 32, isPlaying: false, keepInRAM: true
        ) == 12)
        // 4P + 4E, 16 GB MacBook Air: <= 8 stems -> 4 P-cores; > 8 stems -> 4 + 2 = 6
        #expect(MultitrackAudioEngine.adaptiveTransposeConcurrency(
            remainingStemCount: 8, pCores: 4, eCores: 4, totalCores: 8, physicalRAMGB: 16, isPlaying: false, keepInRAM: true
        ) == 4)
        #expect(MultitrackAudioEngine.adaptiveTransposeConcurrency(
            remainingStemCount: 16, pCores: 4, eCores: 4, totalCores: 8, physicalRAMGB: 16, isPlaying: false, keepInRAM: true
        ) == 6)
        // 8 GB Mac always capped at 4 by RAM limit
        #expect(MultitrackAudioEngine.adaptiveTransposeConcurrency(
            remainingStemCount: 18, pCores: 4, eCores: 4, totalCores: 8, physicalRAMGB: 8, isPlaying: false, keepInRAM: true
        ) == 4)
        // Symmetric / Intel (eCores == 0): uses totalCores - 2 capped by RAM
        #expect(MultitrackAudioEngine.adaptiveTransposeConcurrency(
            remainingStemCount: 18, pCores: 0, eCores: 0, totalCores: 12, physicalRAMGB: 32, isPlaying: false, keepInRAM: true
        ) == 10)
        // Live playback throttle & Priority 3 background throttle
        #expect(MultitrackAudioEngine.adaptiveTransposeConcurrency(
            remainingStemCount: 18, pCores: 10, eCores: 4, totalCores: 14, physicalRAMGB: 32, isPlaying: true, keepInRAM: true
        ) == 6)
        #expect(MultitrackAudioEngine.adaptiveTransposeConcurrency(
            remainingStemCount: 18, pCores: 10, eCores: 4, totalCores: 14, physicalRAMGB: 32, isPlaying: false, keepInRAM: false
        ) == 4)

        // Heaviest-stem-first (LPT) ordering: vocal formant first, then descending frameCount/fileBytes
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_lpt_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let smallURL = tempDir.appendingPathComponent("small.bin")
        let bigURL = tempDir.appendingPathComponent("big.bin")
        try Data(repeating: 1, count: 1_024).write(to: smallURL)
        try Data(repeating: 2, count: 65_536).write(to: bigURL)

        let idSmall = UUID()
        let idBig = UUID()
        let idVocal = UUID()
        let idLongerInst = UUID()

        let longBuf = try Self.makeStereoBuffer(sampleRate: 48_000.0, frameCount: 8_192)
        let shortBuf = try Self.makeStereoBuffer(sampleRate: 48_000.0, frameCount: 4_096)

        let items: [MultitrackAudioEngine.TransposeStemSnapshotItem] = [
            .init(trackId: idSmall, isVocal: false, isClickOrGuide: false, buffer: shortBuf, losslessURL: nil, trackFileURL: smallURL, trackSourceFileURL: nil),
            .init(trackId: idBig, isVocal: false, isClickOrGuide: false, buffer: shortBuf, losslessURL: nil, trackFileURL: bigURL, trackSourceFileURL: nil),
            .init(trackId: idLongerInst, isVocal: false, isClickOrGuide: false, buffer: longBuf, losslessURL: nil, trackFileURL: smallURL, trackSourceFileURL: nil),
            .init(trackId: idVocal, isVocal: true, isClickOrGuide: false, buffer: shortBuf, losslessURL: nil, trackFileURL: smallURL, trackSourceFileURL: nil)
        ]

        let sorted = MultitrackAudioEngine.sortStemItemsHeaviestFirst(items, preserveVocalFormants: true, targetSemitones: -2)
        #expect(sorted.map(\.trackId) == [idVocal, idLongerInst, idBig, idSmall])
    }

    // MARK: - 10. Workstream A-Hardening & E: saveStem Bool Return & Invalidation Epoch Guard

    @Test("Workstreams A-Hardening & E: saveStem return contract and invalidation epoch blocks stale async writes")
    func saveStemReturnContractAndInvalidationEpochGuard() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_phase3_epoch_\(UUID().uuidString)", isDirectory: true)
        let stemCacheDir = tempRoot.appendingPathComponent("StemCache", isDirectory: true)
        try FileManager.default.createDirectory(at: stemCacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let cache = ContentAddressedTransposedCache(stemCacheDirectory: stemCacheDir)
        let validBuf = try Self.makeStereoBuffer(sampleRate: 48_000.0, frameCount: 8_192)
        let fmt = validBuf.format
        let invalidStub = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 1))
        invalidStub.frameLength = 1

        let songId = UUID()
        let trackId = UUID()
        let cacheKey = "rb3v4_epochtest01"
        let manifestKey = ContentAddressedTransposedCache.songTransformManifestKey(
            songId: songId,
            sampleRateHz: 48_000,
            semitones: -2,
            preserveVocalFormants: true,
            bpm: 120.0,
            originalBPM: 120.0,
            keyChangeSignature: ""
        )

        // Invalid buffer returns false
        #expect(cache.saveStem(buffer: invalidStub, forCacheKey: cacheKey, ownerSongIds: [songId], overwrite: true) == false)
        // New atomic write returns true
        #expect(cache.saveStem(buffer: validBuf, forCacheKey: cacheKey, ownerSongIds: [songId], overwrite: false) == true)
        // Early-exists (!overwrite && existingSize > 8192) also returns true
        #expect(cache.saveStem(buffer: validBuf, forCacheKey: cacheKey, ownerSongIds: [songId], overwrite: false) == true)

        // Capture epoch before detaching songId, then detach -> stale async write must be dropped
        let staleEpoch = cache.currentWriteEpoch(forSongId: songId)
        #expect(cache.isWriteEpochValid(staleEpoch, forSongId: songId) == true)
        _ = cache.detachOwners([songId], deleteUnreferenced: true)
        #expect(cache.isWriteEpochValid(staleEpoch, forSongId: songId) == false)

        let writer = BoundedTransposedDiskWriter(maxInFlight: 2)
        await writer.enqueueWrite(
            cache: cache,
            buffer: validBuf,
            cacheKey: cacheKey,
            manifestKey: manifestKey,
            trackId: trackId,
            songId: songId,
            ownerSongIds: [songId],
            overwrite: true,
            capturedEpoch: staleEpoch
        )
        await writer.flushAll(cache: cache)

        #expect(!cache.hasCachedStem(forCacheKey: cacheKey), "Stale epoch write must never resurrect deleted WAV")
        #expect(!cache.hasManifestStemsOnDisk(manifestKey: manifestKey, trackIds: [trackId]), "Stale epoch write must never re-register songManifests")

        // Fresh epoch write succeeds and registers manifest
        let freshEpoch = cache.currentWriteEpoch(forSongId: songId)
        await writer.enqueueWrite(
            cache: cache,
            buffer: validBuf,
            cacheKey: cacheKey,
            manifestKey: manifestKey,
            trackId: trackId,
            songId: songId,
            ownerSongIds: [songId],
            overwrite: true,
            capturedEpoch: freshEpoch
        )
        await writer.flushAll(cache: cache)

        #expect(cache.hasCachedStem(forCacheKey: cacheKey))
        #expect(cache.hasManifestStemsOnDisk(manifestKey: manifestKey, trackIds: [trackId]))
    }
}
