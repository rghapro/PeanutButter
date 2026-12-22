import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Cloud Download & Sync Safety (Phase 1)", .serialized)
struct CloudDownloadAndSafetyTests {

    private func makeTestPCMBuffer(
        frequency: Float = 440.0,
        frameCount: AVAudioFrameCount = 4_800,
        sampleRate: Double = 48_000.0
    ) throws -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buf.frameLength = frameCount
        let ch0 = try #require(buf.floatChannelData?[0])
        let ch1 = try #require(buf.floatChannelData?[1])
        let phaseInc = 2.0 * Float.pi * frequency / Float(sampleRate)
        for i in 0..<Int(frameCount) {
            let s = 0.25 * sin(phaseInc * Float(i))
            ch0[i] = s
            ch1[i] = s
        }
        return buf
    }

    private func makeTempRoot(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func withTempCloudRoot(_ body: (URL) throws -> Void) throws {
        let cloudRoot = try makeTempRoot(prefix: "pb_cloud_safety")
        let fm = FileManager.default
        let stemsDir = cloudRoot.appendingPathComponent("Stems", isDirectory: true)
        let songsDir = cloudRoot.appendingPathComponent("Songs", isDirectory: true)
        let setlistsDir = cloudRoot.appendingPathComponent("Setlists", isDirectory: true)
        try fm.createDirectory(at: stemsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: songsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: setlistsDir, withIntermediateDirectories: true)

        let defaults = UserDefaults.standard
        let key = "Playback_CloudLibraryPath"
        let prev = defaults.string(forKey: key)
        defaults.set(cloudRoot.path, forKey: key)
        defer {
            if let prev = prev {
                defaults.set(prev, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
            try? fm.removeItem(at: cloudRoot)
        }
        try body(cloudRoot)
    }

    private func writeValidM4A(for buffer: AVAudioPCMBuffer, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pfm = PlaybackFileManager.shared
        // Use a temporary track cache write or export directly
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: buffer.format.sampleRate,
            AVNumberOfChannelsKey: Int(buffer.format.channelCount),
            AVEncoderBitRateKey: 128_000
        ]
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: buffer.format.commonFormat, interleaved: false)
        try file.write(from: buffer)
        _ = pfm
    }

    private func makeCloudSongMetadata(
        songId: UUID,
        sourceSongId: UUID? = nil,
        title: String,
        artist: String = "Test Artist",
        bpm: Double = 120.0,
        trackIds: [(UUID, String, TrackRole)],
        stemOwnerSongId: UUID? = nil,
        playbackContentKey: String? = nil,
        duration: Double = 2.0
    ) -> SongPackageMetadata {
        let ownerId = stemOwnerSongId ?? sourceSongId ?? songId
        let tracks = trackIds.map { (tid, name, role) in
            TrackFileMetadata(
                id: tid,
                name: name,
                role: role,
                relativeAudioPath: "cloudstems/\(ownerId.uuidString)/\(tid.uuidString).m4a",
                volume: 0.8,
                pan: 0.0,
                isMuted: false,
                isSoloed: false,
                isSoloSafe: false,
                isIncluded: true,
                routing: .mainOut,
                assignedBusName: "",
                includeInWaveform: true,
                duration: duration,
                waveformPeaksData: nil
            )
        }
        return SongPackageMetadata(
            version: 3,
            id: songId,
            title: title,
            artist: artist,
            bpm: bpm,
            originalBPM: bpm,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            transposeSemitones: 0,
            preserveVocalFormants: true,
            sections: [SongSection(name: "Verse 1", abbreviation: "V1", startTime: 0, audioStartTime: 0, duration: duration, startMeasure: 1, measureCount: 1)],
            defaultSections: [],
            savedArrangements: [],
            activeArrangementId: nil,
            tracks: tracks,
            playbackContentKey: playbackContentKey,
            sourceSongId: sourceSongId
        )
    }

    private func removeCachedStems(_ ids: [UUID]) {
        let fm = FileManager.default
        for id in ids {
            try? fm.removeItem(at: PlaybackFileManager.shared.cachedStemURL(for: id))
        }
    }

    // MARK: - Test 1: Non-destructive partial failure, cancel, AutoSaveSession round-trip, play() warning

    @Test
    @MainActor
    func testNonDestructivePartialFailureCancelAutoSaveAndPlayGuard() throws {
        try withTempCloudRoot { cloudRoot in
            let pfm = PlaybackFileManager.shared
            let fm = FileManager.default
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!
            let songId = UUID()
            let tDrums = UUID()
            let tBass = UUID()
            let tKeys = UUID()
            let allTrackIds = [tDrums, tBass, tKeys]
            defer { removeCachedStems(allTrackIds) }

            let stemsDir = cloudRoot.appendingPathComponent("Stems", isDirectory: true)
            // Put ONLY Drums in local StemCache; Bass and Keys are missing (simulating offline/partial failure)
            let pcm = try makeTestPCMBuffer(frequency: 220.0, frameCount: 4_800)
            try writeValidM4A(for: pcm, to: pfm.cachedStemURL(for: tDrums))

            let songMeta = makeCloudSongMetadata(
                songId: songId,
                title: "Partial Cloud Song",
                trackIds: [
                    (tDrums, "Drums", .stem),
                    (tBass, "Bass", .stem),
                    (tKeys, "Keys", .stem)
                ]
            )

            // Decode with 2 missing stems -> all 3 tracks MUST be preserved, only Drums hydrated
            let fakeSessionDir = cloudRoot.appendingPathComponent("Setlists/TestPartial.pbsession", isDirectory: true)
            try fm.createDirectory(at: fakeSessionDir, withIntermediateDirectories: true)
            let decodeRes = pfm.decodeSongEntryAudioWithStatus(
                songEntry: songMeta,
                rootFolder: fakeSessionDir,
                canonicalFormat: format
            )
            #expect(decodeRes.tracks.count == 3)
            #expect(decodeRes.hydratedAudioTrackIds == Set([tDrums]))
            let returnedIds = Set(decodeRes.tracks.map { $0.0.id })
            #expect(returnedIds == Set(allTrackIds))

            // Decode while cancelled -> still non-destructive (all 3 tracks preserved)
            let cancelledRes = pfm.decodeSongEntryAudioWithStatus(
                songEntry: songMeta,
                rootFolder: fakeSessionDir,
                canonicalFormat: format,
                isCancelled: { true }
            )
            #expect(cancelledRes.tracks.count == 3)
            #expect(Set(cancelledRes.tracks.map { $0.0.id }) == Set(allTrackIds))

            // Apply Stage-1 tracks with healthy Drums, then apply stubbed Bass+Keys update -> no tracks dropped, healthy Drums preserved
            let engine = MultitrackAudioEngine()
            engine.cancelAllSessionBackgroundTasks()
            defer { engine.cancelAllSessionBackgroundTasks() }

            let song = Song(id: songId, title: "Partial Cloud Song", artist: "Test Artist", bpm: 120.0, sections: songMeta.sections)
            engine.currentSetlist = Setlist(name: "Partial Set", songs: [song])
            engine.currentSongIndex = 0
            engine.currentSong = song
            let s1Drums = StemTrack(id: tDrums, name: "Drums", role: .stem, fileURL: pfm.cachedStemURL(for: tDrums))
            let s1Bass = StemTrack(id: tBass, name: "Bass", role: .stem, fileURL: stemsDir.appendingPathComponent("\(songId.uuidString)/\(tBass.uuidString).m4a"))
            let s1Keys = StemTrack(id: tKeys, name: "Keys", role: .stem, fileURL: stemsDir.appendingPathComponent("\(songId.uuidString)/\(tKeys.uuidString).m4a"))
            engine.tracks = [s1Drums, s1Bass, s1Keys]
            engine.songBuffersCache[songId] = [(s1Drums, pcm), (s1Bass, AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1)!), (s1Keys, AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1)!)]
            for (_, buf) in engine.songBuffersCache[songId]! where buf.frameLength == 0 {
                buf.frameLength = 1
            }

            // Simulate a partial decode containing only Bass (stub) -> Drums and Keys must survive
            let stubBass = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1)!
            stubBass.frameLength = 1
            engine.applyHydratedSongAudioBuffers(
                songId: songId,
                decodedTracks: [(s1Bass, stubBass)],
                decodedTransposed: [:],
                canonicalFormat: format
            )
            let cachedAfter = engine.songBuffersCache[songId] ?? []
            #expect(cachedAfter.count == 3)
            #expect(Set(cachedAfter.map { $0.0.id }) == Set(allTrackIds))
            let drumsAfter = cachedAfter.first(where: { $0.0.id == tDrums })
            #expect((drumsAfter?.1.frameLength ?? 0) > 100)

            // Guard play() when song is failed or cancelled
            engine.setSongCloudTransferState(.failed(missingCount: 2, message: "Missing 2 stems."), for: songId)
            engine.play()
            #expect(engine.showDownloadFailedWarning == true)
            engine.showDownloadFailedWarning = false

            engine.cancelSongDownload(songId: songId)
            #expect(engine.songCloudTransferStates[songId] == .cancelled)
            engine.play()
            #expect(engine.showDownloadFailedWarning == true)

            // AutoSaveSession.pbsession (local root, associatedSessionPath != nil) MUST succeed & preserve cloudstems/... paths
            let autoSaveDir = try makeTempRoot(prefix: "pb_autosave_test")
                .appendingPathComponent("AutoSaveSession.pbsession", isDirectory: true)
            defer { try? fm.removeItem(at: autoSaveDir.deletingLastPathComponent()) }

            let cloudSessURL = cloudRoot.appendingPathComponent("Setlists/CloudOrigin.pbsession", isDirectory: true)
            try fm.createDirectory(at: cloudSessURL, withIntermediateDirectories: true)
            let initialSessJSON = SessionPackageMetadata(
                version: 3,
                id: engine.currentSetlist.id,
                name: engine.currentSetlist.name,
                date: Date(),
                currentSongIndex: 0,
                songEntries: [songMeta]
            )
            try JSONEncoder().encode(initialSessJSON).write(to: cloudSessURL.appendingPathComponent("session.json"))

            let s1Tracks = [s1Drums, s1Bass, s1Keys]
            let s1Buffers: [UUID: AVAudioPCMBuffer] = [
                tDrums: pcm,
                tBass: stubBass,
                tKeys: stubBass
            ]
            try pfm.exportSession(
                setlist: engine.currentSetlist,
                currentSongIndex: 0,
                allSongsData: [(song: song, tracks: s1Tracks, buffers: s1Buffers)],
                to: autoSaveDir,
                associatedSessionPath: cloudSessURL.path
            )

            let savedData = try Data(contentsOf: autoSaveDir.appendingPathComponent("session.json"))
            let savedMeta = try JSONDecoder().decode(SessionPackageMetadata.self, from: savedData)
            let savedTracks = try #require(savedMeta.songEntries.first?.tracks)
            #expect(savedTracks.count == 3)
            for tm in savedTracks {
                if tm.id == tDrums {
                    #expect(!tm.relativeAudioPath.isEmpty)
                } else {
                    #expect(tm.relativeAudioPath.hasPrefix("cloudstems/\(songId.uuidString)/"))
                }
            }

            // Reloading AutoSaveSession.pbsession resolves cloudstems/... cleanly via cloudStemsDirectoryURL
            let reloadedFast = try pfm.loadSessionMetadataFast(from: autoSaveDir, canonicalFormat: format)
            #expect(reloadedFast.songEntries.first?.tracks.count == 3)
            let expectedDrumsCache = pfm.cachedStemURL(for: tDrums)
            let resolvedDrums = reloadedFast.songsPlaceholderData.first?.tracks.first(where: { $0.0.id == tDrums })?.0.fileURL
            #expect(resolvedDrums?.standardizedFileURL == expectedDrumsCache.standardizedFileURL)

            // Verify resolvePackageStemURL resolves cloudstems path against CloudRoot/Stems
            let bassRel = "cloudstems/\(songId.uuidString)/\(tBass.uuidString).m4a"
            let resolvedBass = pfm.resolvePackageStemURL(relativePath: bassRel, rootFolder: autoSaveDir, triggerDownload: false, skipCloudExistenceCheck: true)
            let expectedBass = stemsDir.appendingPathComponent("\(songId.uuidString)/\(tBass.uuidString).m4a")
            #expect(resolvedBass?.standardizedFileURL == expectedBass.standardizedFileURL)

            // exportSongPackage preserves all 3 tracks and cloudstems/... paths without writing loose files into Cloud/Stems/<songId>/
            let cloudSongPkg = cloudRoot.appendingPathComponent("Songs/Partial Cloud Song.pbsong", isDirectory: true)
            try fm.createDirectory(at: cloudSongPkg, withIntermediateDirectories: true)
            try JSONEncoder().encode(songMeta).write(to: cloudSongPkg.appendingPathComponent("song.json"))
            try pfm.exportSongPackage(song: song, tracks: s1Tracks, buffers: s1Buffers, to: cloudSongPkg)
            let exportedSongMeta = try JSONDecoder().decode(
                SongPackageMetadata.self,
                from: Data(contentsOf: cloudSongPkg.appendingPathComponent("song.json"))
            )
            #expect(exportedSongMeta.tracks.count == 3)
            for tm in exportedSongMeta.tracks {
                #expect(tm.relativeAudioPath.hasPrefix("cloudstems/\(songId.uuidString)/"))
            }
            #expect(!fm.fileExists(atPath: stemsDir.appendingPathComponent(songId.uuidString).path))
        }
    }

    // MARK: - Test 2: Evicted `.icloud` placeholder blindness & partial `.pbstems` overwrite guard

    @Test
    func testEvictedICloudPlaceholderNeverOverwrittenWithPartialPack() throws {
        try withTempCloudRoot { cloudRoot in
            let pfm = PlaybackFileManager.shared
            let fm = FileManager.default
            let songId = UUID()
            let t1 = UUID(), t2 = UUID(), t3 = UUID(), t4 = UUID()
            let allTrackIds = [t1, t2, t3, t4]
            defer { removeCachedStems(allTrackIds) }

            let stemsDir = cloudRoot.appendingPathComponent("Stems", isDirectory: true)
            // Create evicted `.<songId>.pbstems.icloud` placeholder (no materialized `.pbstems`, so packSize is nil!)
            let placeholderURL = stemsDir.appendingPathComponent(".\(songId.uuidString).pbstems.icloud")
            try Data("evicted".utf8).write(to: placeholderURL)

            // Write `.tracks.json` manifest claiming all 4 tracks live inside the evicted pack
            let manifestURL = pfm.resolveCloudStemPackManifestURL(cloudStemsDir: stemsDir, songId: songId)
            let manifest = PlaybackFileManager.CloudStemPackManifest(
                songId: songId,
                byId: [
                    t1.uuidString: "\(t1.uuidString).m4a",
                    t2.uuidString: "\(t2.uuidString).m4a",
                    t3.uuidString: "\(t3.uuidString).m4a",
                    t4.uuidString: "\(t4.uuidString).m4a"
                ],
                byName: [
                    "drums": "\(t1.uuidString).m4a",
                    "bass": "\(t2.uuidString).m4a",
                    "keys": "\(t3.uuidString).m4a",
                    "guitar": "\(t4.uuidString).m4a"
                ]
            )
            let manifestData = try JSONEncoder().encode(manifest)
            try manifestData.write(to: manifestURL)

            // Only 1 of 4 tracks is in local StemCache
            let pcm = try makeTestPCMBuffer()
            try writeValidM4A(for: pcm, to: pfm.cachedStemURL(for: t1))

            let meta = makeCloudSongMetadata(
                songId: songId,
                title: "Evicted Pack Song",
                trackIds: [
                    (t1, "Drums", .stem),
                    (t2, "Bass", .stem),
                    (t3, "Keys", .stem),
                    (t4, "Guitar", .stem)
                ]
            )

            // 1. writeCloudStemPack MUST abort without overwriting or creating a partial `.pbstems`
            pfm.writeCloudStemPack(cloudStemsDir: stemsDir, songId: songId, tracks: meta.tracks)
            let packURL = pfm.resolveCloudStemPackURL(cloudStemsDir: stemsDir, songId: songId)
            #expect(!fm.fileExists(atPath: packURL.path))
            #expect(fm.fileExists(atPath: placeholderURL.path))
            #expect((try? Data(contentsOf: manifestURL)) == manifestData)

            // 2. exportSession targeting Cloud MUST recognize evicted pack via readCloudPackManifest & not create a partial pack
            let song = Song(id: songId, title: "Evicted Pack Song", artist: "Test Artist", bpm: 120.0, sections: meta.sections)
            let stub = AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: 1)!
            stub.frameLength = 1
            let tracksList: [StemTrack] = [
                StemTrack(id: t1, name: "Drums", role: .stem, fileURL: pfm.cachedStemURL(for: t1)),
                StemTrack(id: t2, name: "Bass", role: .stem, fileURL: nil),
                StemTrack(id: t3, name: "Keys", role: .stem, fileURL: nil),
                StemTrack(id: t4, name: "Guitar", role: .stem, fileURL: nil)
            ]
            let buffersMap: [UUID: AVAudioPCMBuffer] = [
                t1: pcm, t2: stub, t3: stub, t4: stub
            ]
            let cloudSessURL = cloudRoot.appendingPathComponent("Setlists/EvictedSet.pbsession", isDirectory: true)
            try pfm.exportSession(
                setlist: Setlist(name: "Evicted Set", songs: [song]),
                currentSongIndex: 0,
                allSongsData: [(song: song, tracks: tracksList, buffers: buffersMap)],
                to: cloudSessURL
            )
            #expect(!fm.fileExists(atPath: packURL.path))
            #expect(fm.fileExists(atPath: placeholderURL.path))

            // 3. migrateLegacyCloudStemsInBackground MUST NOT treat evicted placeholder as missing
            let cloudSongURL = cloudRoot.appendingPathComponent("Songs/Evicted Pack Song.pbsong", isDirectory: true)
            try fm.createDirectory(at: cloudSongURL, withIntermediateDirectories: true)
            try JSONEncoder().encode(meta).write(to: cloudSongURL.appendingPathComponent("song.json"))

            pfm.migrateLegacyCloudStemsInBackground(cloudRootOverride: cloudRoot, synchronous: true)
            #expect(!fm.fileExists(atPath: packURL.path))
            #expect(fm.fileExists(atPath: placeholderURL.path))
        }
    }

    // MARK: - Test 3: Zero loose-stem writes & metadata-only re-export skips `.pbstems` repack

    @Test
    func testNoLooseCloudStemsWrittenAndMetadataReExportSkipsRepack() throws {
        try withTempCloudRoot { cloudRoot in
            let pfm = PlaybackFileManager.shared
            let fm = FileManager.default
            let songId = UUID()
            let t1 = UUID(), t2 = UUID()
            defer { removeCachedStems([t1, t2]) }

            let stemsDir = cloudRoot.appendingPathComponent("Stems", isDirectory: true)
            let looseDir = stemsDir.appendingPathComponent(songId.uuidString, isDirectory: true)
            let pcm = try makeTestPCMBuffer()
            try writeValidM4A(for: pcm, to: pfm.cachedStemURL(for: t1))
            try writeValidM4A(for: pcm, to: pfm.cachedStemURL(for: t2))

            let song = Song(
                id: songId,
                title: "Clean Cloud Song",
                artist: "Test Artist",
                bpm: 120.0,
                sections: [SongSection(name: "Verse 1", abbreviation: "V1", startTime: 0, audioStartTime: 0, duration: 2.0, startMeasure: 1, measureCount: 1)]
            )
            let tracksList: [StemTrack] = [
                StemTrack(id: t1, name: "Drums", role: .stem, fileURL: pfm.cachedStemURL(for: t1)),
                StemTrack(id: t2, name: "Bass", role: .stem, fileURL: pfm.cachedStemURL(for: t2))
            ]
            let buffersMap: [UUID: AVAudioPCMBuffer] = [t1: pcm, t2: pcm]

            // 1. exportSongPackage to Cloud -> builds `.pbstems`, ZERO loose files in `<CloudRoot>/Stems/<songId>/`
            let cloudSongURL = cloudRoot.appendingPathComponent("Songs/Clean Cloud Song.pbsong", isDirectory: true)
            try pfm.exportSongPackage(song: song, tracks: tracksList, buffers: buffersMap, to: cloudSongURL)
            let packURL = pfm.resolveCloudStemPackURL(cloudStemsDir: stemsDir, songId: songId)
            #expect(fm.fileExists(atPath: packURL.path))
            #expect(!fm.fileExists(atPath: looseDir.path))

            let initialMTime = try #require(
                try packURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            )

            // Wait slightly so a repack would visibly change contentModificationDate
            Thread.sleep(forTimeInterval: 1.1)

            // 2. Metadata-only re-export of song & session -> `.pbstems` mtime MUST remain unchanged & no loose dir created
            var updatedSong = song
            updatedSong.title = "Clean Cloud Song (Updated)"
            try pfm.exportSongPackage(song: updatedSong, tracks: tracksList, buffers: buffersMap, to: cloudSongURL)
            let afterSongMTime = try #require(
                try packURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            )
            #expect(afterSongMTime == initialMTime)
            #expect(!fm.fileExists(atPath: looseDir.path))

            let cloudSessURL = cloudRoot.appendingPathComponent("Setlists/CleanSet.pbsession", isDirectory: true)
            try pfm.exportSession(
                setlist: Setlist(name: "Clean Set", songs: [updatedSong]),
                currentSongIndex: 0,
                allSongsData: [(song: updatedSong, tracks: tracksList, buffers: buffersMap)],
                to: cloudSessURL
            )
            let afterSessMTime = try #require(
                try packURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            )
            #expect(afterSessMTime == initialMTime)
            #expect(!fm.fileExists(atPath: looseDir.path))

            // 3. copyLibraryPackage from local `.pbsong` to Cloud -> ZERO loose files in `<CloudRoot>/Stems/<songId>/`
            let localDir = try makeTempRoot(prefix: "pb_local_copy")
            defer { try? fm.removeItem(at: localDir) }
            let localSongURL = localDir.appendingPathComponent("Local Copy Song.pbsong", isDirectory: true)
            let localSongId = UUID()
            let lt1 = UUID()
            defer { removeCachedStems([lt1]) }
            let localTrack = StemTrack(id: lt1, name: "Guitar", role: .stem, fileURL: nil)
            let localSong = Song(id: localSongId, title: "Local Copy Song", artist: "Artist", bpm: 120.0, sections: song.sections)
            try pfm.exportSongPackage(song: localSong, tracks: [localTrack], buffers: [lt1: pcm], to: localSongURL)

            let cloudCopyURL = cloudRoot.appendingPathComponent("Songs/Local Copy Song.pbsong", isDirectory: true)
            try pfm.copyLibraryPackage(from: localSongURL, to: cloudCopyURL, isSong: true)
            #expect(fm.fileExists(atPath: pfm.resolveCloudStemPackURL(cloudStemsDir: stemsDir, songId: localSongId).path))
            #expect(!fm.fileExists(atPath: stemsDir.appendingPathComponent(localSongId.uuidString).path))
        }
    }

    // MARK: - Test 4: Duplicate song (`sourceSongId`) pack coalescing & incremental retry

    @Test
    func testDuplicateSongPackCoalescingAndIncrementalRetry() throws {
        try withTempCloudRoot { cloudRoot in
            let pfm = PlaybackFileManager.shared
            let fm = FileManager.default
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!
            let originalSongId = UUID()
            let duplicateSongAId = UUID()
            let duplicateSongBId = UUID()
            let t1 = UUID(), t2 = UUID()
            defer { removeCachedStems([t1, t2]) }

            let stemsDir = cloudRoot.appendingPathComponent("Stems", isDirectory: true)
            let pcm1 = try makeTestPCMBuffer(frequency: 330.0, frameCount: 4_800)
            let pcm2 = try makeTestPCMBuffer(frequency: 550.0, frameCount: 4_800)

            // Build a real `<originalSongId>.pbstems` pack using a temp source staging cache, then clear StemCache
            try writeValidM4A(for: pcm1, to: pfm.cachedStemURL(for: t1))
            try writeValidM4A(for: pcm2, to: pfm.cachedStemURL(for: t2))
            let packMeta = makeCloudSongMetadata(
                songId: originalSongId,
                title: "Shared Song",
                trackIds: [(t1, "Drums", .stem), (t2, "Keys", .stem)]
            )
            pfm.writeCloudStemPack(cloudStemsDir: stemsDir, songId: originalSongId, tracks: packMeta.tracks)
            let packURL = pfm.resolveCloudStemPackURL(cloudStemsDir: stemsDir, songId: originalSongId)
            #expect(fm.fileExists(atPath: packURL.path))

            // Remove from StemCache so unpack MUST run
            removeCachedStems([t1, t2])
            #expect(!pfm.hasValidCachedStem(for: t1))
            #expect(!pfm.hasValidCachedStem(for: t2))

            let entryA = makeCloudSongMetadata(
                songId: duplicateSongAId,
                sourceSongId: originalSongId,
                title: "Shared Song",
                trackIds: [(t1, "Drums", .stem), (t2, "Keys", .stem)],
                stemOwnerSongId: originalSongId
            )
            let entryB = makeCloudSongMetadata(
                songId: duplicateSongBId,
                sourceSongId: originalSongId,
                title: "Shared Song",
                trackIds: [(t1, "Drums", .stem), (t2, "Keys", .stem)],
                stemOwnerSongId: originalSongId
            )
            let rootFolder = cloudRoot.appendingPathComponent("Setlists/Coalesce.pbsession", isDirectory: true)
            try fm.createDirectory(at: rootFolder, withIntermediateDirectories: true)

            // Run both concurrently; cancel B immediately -> A MUST still succeed & unpack the shared pack
            let group = DispatchGroup()
            var okA = false
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                okA = pfm.unpackCloudStemPackIfNeeded(
                    for: entryA,
                    rootFolder: rootFolder,
                    isCancelled: { false }
                )
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                _ = pfm.unpackCloudStemPackIfNeeded(
                    for: entryB,
                    rootFolder: rootFolder,
                    isCancelled: { true }
                )
                group.leave()
            }
            group.wait()

            #expect(okA == true)
            #expect(pfm.hasValidCachedStem(for: t1))
            #expect(pfm.hasValidCachedStem(for: t2))

            // Incremental retry skips already-hydrated t1 and hydrates only missing t2
            var progressUpdates: [(Int, Int)] = []
            let retryRes = pfm.decodeSongEntryAudioWithStatus(
                songEntry: entryA,
                rootFolder: rootFolder,
                canonicalFormat: format,
                alreadyHydratedTrackIds: Set([t1]),
                progressHandler: { done, total in
                    progressUpdates.append((done, total))
                }
            )
            #expect(retryRes.hydratedAudioTrackIds == Set([t1, t2]))
            let t1Item = try #require(retryRes.tracks.first(where: { $0.0.id == t1 }))
            let t2Item = try #require(retryRes.tracks.first(where: { $0.0.id == t2 }))
            // t1 was skipped (stub returned for caller to keep its existing buffer), t2 freshly decoded
            #expect(t1Item.1.frameLength == 1)
            #expect(t2Item.1.frameLength > 100)
            #expect(!progressUpdates.isEmpty)
        }
    }

    // MARK: - Phase 2 Test 5: Materialize pinned fd, unwrap `.icloud`, cancel & missing guards

    @Test
    func testMaterializeCloudFilePinnedUnwrapsICloudAndPinsFD() throws {
        let fm = FileManager.default
        let tempDir = try makeTempRoot(prefix: "pb_pin_fd")
        defer { try? fm.removeItem(at: tempDir) }

        let targetURL = tempDir.appendingPathComponent("sample.pbstems")
        let placeholderURL = tempDir.appendingPathComponent(".sample.pbstems.icloud")
        let payload = Data("Pinned vnode test payload 1234567890".utf8)
        try payload.write(to: targetURL)

        // Pass the `.icloud` placeholder URL -> must unwrap to `sample.pbstems` and return a pinned `O_RDONLY` fd
        let mat = LibraryBrowserManager.materializeCloudFilePinned(
            at: placeholderURL,
            stallTimeout: 5.0,
            maxTotalTimeout: 10.0,
            openPinnedFD: true
        )
        #expect(mat.success == true)
        #expect(mat.wasCancelled == false)
        let fd = try #require(mat.pinnedFD)
        defer { Darwin.close(fd) }

        // Unlink the path on disk; pinned fd MUST still read the exact payload
        try fm.removeItem(at: targetURL)
        #expect(!fm.fileExists(atPath: targetURL.path))
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try handle.seek(toOffset: 0)
        let readBack = try #require(try handle.readToEnd())
        #expect(readBack == payload)

        // Missing file fails cleanly without crashing
        let missingURL = tempDir.appendingPathComponent("does_not_exist.pbstems")
        let missingRes = LibraryBrowserManager.materializeCloudFilePinned(at: missingURL, stallTimeout: 2.0, openPinnedFD: true)
        #expect(missingRes.success == false)
        #expect(missingRes.pinnedFD == nil)

        // Cancelled before start returns wasCancelled == true
        try payload.write(to: targetURL)
        let cancelledRes = LibraryBrowserManager.materializeCloudFilePinned(
            at: targetURL,
            stallTimeout: 2.0,
            openPinnedFD: true,
            isCancelled: { true }
        )
        #expect(cancelledRes.success == false)
        #expect(cancelledRes.wasCancelled == true)
        #expect(cancelledRes.pinnedFD == nil)
    }

    // MARK: - Phase 2 Test 6: Dynamic hydration priority queue

    @Test
    func testDynamicHydrationPriorityQueuePromotesClickedSong() {
        let s1 = makeCloudSongMetadata(songId: UUID(), title: "Song 1", trackIds: [])
        let s2 = makeCloudSongMetadata(songId: UUID(), title: "Song 2", trackIds: [])
        let s3 = makeCloudSongMetadata(songId: UUID(), title: "Song 3", trackIds: [])
        let s4 = makeCloudSongMetadata(songId: UUID(), title: "Song 4", trackIds: [])
        let s5 = makeCloudSongMetadata(songId: UUID(), title: "Song 5", trackIds: [])

        let queue = MultitrackAudioEngine.SessionHydrationPriorityQueue(
            entries: [s1, s2, s3, s4, s5],
            activeSongId: s1.id,
            nextSongId: s2.id
        )

        #expect(queue.popNext()?.id == s1.id)
        // User clicks Song 4 mid-flight -> Song 4 becomes active, Song 5 becomes next
        queue.updatePriority(activeSongId: s4.id, nextSongId: s5.id)
        #expect(queue.popNext()?.id == s4.id)
        #expect(queue.popNext()?.id == s5.id)
        #expect(queue.popNext()?.id == s2.id)
        #expect(queue.popNext()?.id == s3.id)
        #expect(queue.popNext() == nil)
    }

    // MARK: - Phase 2 Test 7: Setlist & Song package caches refresh stem status & protect sourceSongId

    @Test
    func testSetlistAndSongPackageCachesRefreshStemStatusAndProtectSourceSongId() throws {
        try withTempCloudRoot { cloudRoot in
            let pfm = PlaybackFileManager.shared
            let fm = FileManager.default
            let originalSongId = UUID()
            let dupSongId = UUID()
            let t1 = UUID()
            defer {
                removeCachedStems([t1])
                LibraryBrowserManager.invalidateSetlistPackageCache(for: nil)
                LibraryBrowserManager.invalidateSongPackageCache(for: nil)
            }

            let cloudSongsDir = cloudRoot.appendingPathComponent("Songs", isDirectory: true)
            let cloudSetlistsDir = cloudRoot.appendingPathComponent("Setlists", isDirectory: true)
            let songDir = cloudSongsDir.appendingPathComponent("CacheTestSong.pbsong", isDirectory: true)
            let sessDir = cloudSetlistsDir.appendingPathComponent("CacheTestSet.pbsession", isDirectory: true)
            try fm.createDirectory(at: songDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: sessDir, withIntermediateDirectories: true)

            let meta = makeCloudSongMetadata(
                songId: dupSongId,
                sourceSongId: originalSongId,
                title: "Cache Test Song",
                trackIds: [(t1, "Drums", .stem)],
                stemOwnerSongId: originalSongId
            )
            let sessMeta = SessionPackageMetadata(
                id: UUID(),
                name: "Cache Test Set",
                date: Date(),
                currentSongIndex: 0,
                songEntries: [meta]
            )
            try JSONEncoder().encode(meta).write(to: songDir.appendingPathComponent("song.json"))
            try JSONEncoder().encode(sessMeta).write(to: sessDir.appendingPathComponent("session.json"))

            LibraryBrowserManager.invalidateSetlistPackageCache(for: nil)
            LibraryBrowserManager.invalidateSongPackageCache(for: nil)

            // Initially stem is NOT in StemCache -> both scans must report isDownloaded == false
            let initialSongs = LibraryBrowserManager.scanSongsSync(in: cloudSongsDir, source: .cloud)
            let initialSets = LibraryBrowserManager.scanSetlistsSync(in: cloudSetlistsDir, source: .cloud).items
            #expect(initialSongs.first?.isDownloaded == false)
            #expect(initialSets.first?.isDownloaded == false)

            // Materialize stem into local StemCache WITHOUT modifying song.json/session.json mtime
            let pcm = try makeTestPCMBuffer()
            try writeValidM4A(for: pcm, to: pfm.cachedStemURL(for: t1))

            // Second scan hits cache for parsed metadata yet MUST refresh isDownloaded == true!
            let updatedSongs = LibraryBrowserManager.scanSongsSync(in: cloudSongsDir, source: .cloud)
            let updatedSets = LibraryBrowserManager.scanSetlistsSync(in: cloudSetlistsDir, source: .cloud).items
            #expect(updatedSongs.first?.isDownloaded == true)
            #expect(updatedSets.first?.isDownloaded == true)

            // collectLocalProtectedIds MUST include song.id, sourceSongId, and cloudstems/<ownerId>
            let localDir = try makeTempRoot(prefix: "pb_local_prot")
            defer { try? fm.removeItem(at: localDir) }
            let localSetlists = localDir.appendingPathComponent("Setlists", isDirectory: true)
            let localSongs = localDir.appendingPathComponent("Songs", isDirectory: true)
            let localSessDir = localSetlists.appendingPathComponent("LocalRef.pbsession", isDirectory: true)
            try fm.createDirectory(at: localSessDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: localSongs, withIntermediateDirectories: true)
            let cloudRefOwnerId = UUID()
            let localMeta = makeCloudSongMetadata(
                songId: dupSongId,
                sourceSongId: originalSongId,
                title: "Local Ref Song",
                trackIds: [(t1, "Drums", .stem)],
                stemOwnerSongId: cloudRefOwnerId
            )
            let localSess = SessionPackageMetadata(name: "Local Ref", songEntries: [localMeta])
            try JSONEncoder().encode(localSess).write(to: localSessDir.appendingPathComponent("session.json"))

            let protected = LibraryBrowserManager.collectLocalProtectedIds(
                localSetlistsDir: localSetlists,
                localSongsDir: localSongs
            )
            #expect(protected.songIds.contains(dupSongId))
            #expect(protected.songIds.contains(originalSongId))
            #expect(protected.songIds.contains(cloudRefOwnerId))
            #expect(protected.trackIds.contains(t1))
        }
    }

    // MARK: - Phase 2 Test 8: Local readPCMBuffer fast path & deferred cloud sidecars

    @Test
    func testLocalReadPCMBufferFastPathAndDeferredCloudSidecars() throws {
        let fm = FileManager.default
        let tempDir = try makeTempRoot(prefix: "pb_local_fast")
        defer { try? fm.removeItem(at: tempDir) }

        let pcm = try makeTestPCMBuffer(frequency: 440.0, frameCount: 4_800)
        let localM4A = tempDir.appendingPathComponent("local_stem.m4a")
        try writeValidM4A(for: pcm, to: localM4A)

        // Direct read fast-path for local audio
        let readBuf = try PlaybackFileManager.shared.readPCMBuffer(from: localM4A)
        #expect(readBuf.frameLength > 100)

        // loadSongMetadataOnly uses deferCloudSidecars: true and reads song.json cleanly
        let songPkg = tempDir.appendingPathComponent("FastSong.pbsong", isDirectory: true)
        try fm.createDirectory(at: songPkg, withIntermediateDirectories: true)
        let songMeta = makeCloudSongMetadata(
            songId: UUID(),
            title: "Deferred Sidecar Song",
            trackIds: [(UUID(), "Keys", .stem)]
        )
        try JSONEncoder().encode(songMeta).write(to: songPkg.appendingPathComponent("song.json"))
        let loaded = try PlaybackFileManager.shared.loadSongMetadataOnly(from: songPkg)
        #expect(loaded.title == "Deferred Sidecar Song")
    }

    // MARK: - Phase 3 Test 9: Parallel pread selective extraction from pinned O_RDONLY fd

    @Test
    func testParallelPreadSelectiveExtractionFromPinnedFD() throws {
        try withTempCloudRoot { cloudRoot in
            let pfm = PlaybackFileManager.shared
            let fm = FileManager.default
            let songId = UUID()
            let tCached = UUID()
            let tMiss1 = UUID()
            let tMiss2 = UUID()
            let tRemapped = UUID()
            defer { removeCachedStems([tCached, tMiss1, tMiss2, tRemapped]) }

            let stemsDir = cloudRoot.appendingPathComponent("Stems", isDirectory: true)
            let pcmCached = try makeTestPCMBuffer(frequency: 220.0, frameCount: 4_800)
            let pcm1 = try makeTestPCMBuffer(frequency: 330.0, frameCount: 4_800)
            let pcm2 = try makeTestPCMBuffer(frequency: 440.0, frameCount: 4_800)

            try writeValidM4A(for: pcmCached, to: pfm.cachedStemURL(for: tCached))
            try writeValidM4A(for: pcm1, to: pfm.cachedStemURL(for: tMiss1))
            try writeValidM4A(for: pcm2, to: pfm.cachedStemURL(for: tMiss2))

            let originalData1 = try Data(contentsOf: pfm.cachedStemURL(for: tMiss1))
            let originalData2 = try Data(contentsOf: pfm.cachedStemURL(for: tMiss2))
            let sentinelCachedData = Data(repeating: 0x5A, count: 1024)

            let packMeta = makeCloudSongMetadata(
                songId: songId,
                title: "Pread Pack Song",
                trackIds: [
                    (tCached, "Drums", .stem),
                    (tMiss1, "Bass", .stem),
                    (tMiss2, "Keys", .stem)
                ]
            )
            pfm.writeCloudStemPack(cloudStemsDir: stemsDir, songId: songId, tracks: packMeta.tracks)
            let packURL = pfm.resolveCloudStemPackURL(cloudStemsDir: stemsDir, songId: songId)
            #expect(fm.fileExists(atPath: packURL.path))

            // Keep tCached in StemCache with a sentinel to prove selective extraction does NOT overwrite it
            removeCachedStems([tMiss1, tMiss2, tRemapped])
            try sentinelCachedData.write(to: pfm.cachedStemURL(for: tCached))

            // Open pinned O_RDONLY fd, then UNLINK `.pbstems` from disk
            let fd = Darwin.open(packURL.path, O_RDONLY)
            #expect(fd >= 0)
            defer { Darwin.close(fd) }
            try fm.removeItem(at: packURL)
            #expect(!fm.fileExists(atPath: packURL.path))

            // Caller has a remapped UUID for "Keys" (should resolve via tracks.json byName)
            let callerMeta = makeCloudSongMetadata(
                songId: UUID(),
                sourceSongId: songId,
                title: "Pread Pack Song",
                trackIds: [
                    (tCached, "Drums", .stem),
                    (tMiss1, "Bass", .stem),
                    (tRemapped, "Keys", .stem)
                ],
                stemOwnerSongId: songId
            )

            try pfm.extractCloudStemPackParallel(
                fromFileDescriptor: fd,
                songEntry: callerMeta,
                stemsRoot: stemsDir,
                songId: songId
            )

            // 1. Pre-cached stem untouched
            #expect((try Data(contentsOf: pfm.cachedStemURL(for: tCached))) == sentinelCachedData)
            // 2. Missing + remapped stems extracted byte-for-byte
            #expect((try Data(contentsOf: pfm.cachedStemURL(for: tMiss1))) == originalData1)
            #expect((try Data(contentsOf: pfm.cachedStemURL(for: tMiss2))) == originalData2)
            #expect((try Data(contentsOf: pfm.cachedStemURL(for: tRemapped))) == originalData2)
            // 3. Zero tmp_* files left in StemCache
            let remainingTmp = (try fm.contentsOfDirectory(at: pfm.stemCacheDirectory, includingPropertiesForKeys: nil))
                .filter { $0.lastPathComponent.hasPrefix("tmp_") }
            #expect(remainingTmp.isEmpty)
        }
    }

    // MARK: - Phase 3 Test 10: True VBR AAC encoding size reduction, 0-sample parity & impulse alignment

    @Test
    func testTrueVBRAACEncodingSizeReductionZeroSampleParityAndImpulseAlignment() throws {
        let fm = FileManager.default
        let tempDir = try makeTempRoot(prefix: "pb_vbr_aac")
        defer { try? fm.removeItem(at: tempDir) }
        let pfm = PlaybackFileManager.shared

        let sampleRates: [Double] = [44_100.0, 48_000.0]
        let durationSeconds = 20.0
        let impulseFrame = 24_000

        for sr in sampleRates {
            let totalFrames = Int(sr * durationSeconds)
            for isStereo in [false, true] {
                let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: isStereo ? 2 : 1)!
                let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(totalFrames)))
                buf.frameLength = AVAudioFrameCount(totalFrames)
                // Realistic sparse stem (20s): >85% silence so MP4 header overhead does not dominate,
                // with a sharp transient impulse at frame 24_000 and a decaying tone tail.
                for ch in 0..<Int(fmt.channelCount) {
                    let dst = try #require(buf.floatChannelData?[ch])
                    for i in 0..<totalFrames {
                        dst[i] = 0.0
                    }
                    dst[impulseFrame] = 0.95
                    for i in (impulseFrame + 1)..<min(totalFrames, impulseFrame + 32_000) {
                        let t = Double(i - impulseFrame) / sr
                        let freq = (ch == 0) ? 440.0 : 660.0
                        dst[i] = Float(0.35 * exp(-t * 8.0) * sin(2.0 * .pi * freq * t))
                    }
                }

                let label = "\(Int(sr))_\(isStereo ? "stereo" : "mono")"
                let outURL = tempDir.appendingPathComponent("sparse_\(label).m4a")
                try pfm.writeCompressedStem(buf, to: outURL)

                let fileSize = try #require((try outURL.resourceValues(forKeys: [.fileSizeKey])).fileSize)
                let cbrBitsPerSec = isStereo ? 256_000.0 : 160_000.0
                let cbrBytesEstimate = (cbrBitsPerSec / 8.0) * durationSeconds
                // True VBR AAC on sparse stem must be >= 40% smaller than equivalent 256k/160k CBR
                #expect(Double(fileSize) <= cbrBytesEstimate * 0.60, "Expected >=40% size reduction for \(label): got \(fileSize) vs CBR \(Int(cbrBytesEstimate))")

                let readFile = try AVAudioFile(forReading: outURL)
                let formatId = readFile.fileFormat.settings[AVFormatIDKey] as? UInt32
                #expect(formatId == kAudioFormatMPEG4AAC, "Expected MPEG4AAC for \(label)")

                let decoded = try pfm.readPCMBuffer(from: outURL)
                #expect(Int(decoded.frameLength) == totalFrames, "Expected exact 0-sample parity for \(label): got \(decoded.frameLength)")

                let ch0 = try #require(decoded.floatChannelData?[0])
                var peakIdx = 0
                var peakAbs: Float = 0.0
                for i in 0..<Int(decoded.frameLength) {
                    let a = abs(ch0[i])
                    if a > peakAbs {
                        peakAbs = a
                        peakIdx = i
                    }
                }
                #expect(abs(peakIdx - impulseFrame) <= 1, "Expected impulse peak at \(impulseFrame) ±1 for \(label), got \(peakIdx)")
            }
        }
    }

    @Test
    func testTrueVBRQ118DitheredSparseStemAndNonMutation() throws {
        struct SplitMix64 {
            var state: UInt64
            mutating func nextUnitFloat() -> Float {
                state &+= 0x9e3779b97f4a7c15
                var z = state
                z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
                z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
                z = z ^ (z >> 31)
                let norm = Float(Double(z >> 40) / Double(1 << 24)) // [0, 1)
                return norm * 2.0 - 1.0
            }
            mutating func nextTPDF16Bit(lsbScale: Float = 2.0) -> Float {
                (nextUnitFloat() + nextUnitFloat()) * (lsbScale / 32_768.0)
            }
        }

        let fm = FileManager.default
        let tempDir = try makeTempRoot(prefix: "pb_vbr_q118_dither")
        defer { try? fm.removeItem(at: tempDir) }
        let pfm = PlaybackFileManager.shared

        let sr = 48_000.0
        let durationSeconds = 20.0
        let totalFrames = Int(sr * durationSeconds)
        let burstStart = Int(sr * 5.0)
        let burstFrames = Int(sr * 2.0)
        let impulseFrame = burstStart + 1_200

        // Part A: Stereo 20s @ 48 kHz with realistic 16-bit TPDF dither in >85% resting bars
        let stereoFmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let stereoBuf = try #require(AVAudioPCMBuffer(pcmFormat: stereoFmt, frameCapacity: AVAudioFrameCount(totalFrames)))
        stereoBuf.frameLength = AVAudioFrameCount(totalFrames)
        let sCh0 = try #require(stereoBuf.floatChannelData?[0])
        let sCh1 = try #require(stereoBuf.floatChannelData?[1])

        var rng = SplitMix64(state: 0xDEADBEEFCAFEBABE)
        for i in 0..<totalFrames {
            sCh0[i] = rng.nextTPDF16Bit()
            sCh1[i] = rng.nextTPDF16Bit()
        }
        for i in 0..<burstFrames {
            let idx = burstStart + i
            let t = Double(i) / sr
            sCh0[idx] += Float(0.32 * sin(2.0 * .pi * 440.0 * t))
            sCh1[idx] += Float(0.32 * sin(2.0 * .pi * 660.0 * t))
        }
        sCh0[impulseFrame] = 0.95
        sCh1[impulseFrame] = 0.90

        let snap0 = Array(UnsafeBufferPointer(start: sCh0, count: totalFrames))
        let snap1 = Array(UnsafeBufferPointer(start: sCh1, count: totalFrames))

        let stereoOutURL = tempDir.appendingPathComponent("dithered_stereo_q118.m4a")
        try pfm.writeCompressedStem(stereoBuf, to: stereoOutURL)

        // 1. Strict bit-for-bit non-mutation of inputBuffer
        let afterEq0 = memcmp(sCh0, snap0, totalFrames * MemoryLayout<Float>.size) == 0
        let afterEq1 = memcmp(sCh1, snap1, totalFrames * MemoryLayout<Float>.size) == 0
        #expect(afterEq0 && afterEq1, "writeCompressedStem must never mutate live Float32 inputBuffer in place")

        // 2. Dither-gated q118 VBR size reduction vs 256 kbps CBR baseline
        let fileSize = try #require((try stereoOutURL.resourceValues(forKeys: [.fileSizeKey])).fileSize)
        let cbrBytesEstimate = (256_000.0 / 8.0) * durationSeconds
        #expect(Double(fileSize) <= cbrBytesEstimate * 0.60, "Expected >=40% size reduction for dithered stereo q118: got \(fileSize) vs CBR \(Int(cbrBytesEstimate))")

        let readFile = try AVAudioFile(forReading: stereoOutURL)
        #expect(readFile.fileFormat.channelCount == 2)
        #expect(readFile.fileFormat.settings[AVFormatIDKey] as? UInt32 == kAudioFormatMPEG4AAC)

        // 3. Exact 0-sample frameLength parity and ±1 frame impulse peak alignment
        let decoded = try pfm.readPCMBuffer(from: stereoOutURL)
        #expect(Int(decoded.frameLength) == totalFrames)
        let dCh0 = try #require(decoded.floatChannelData?[0])
        var peakIdx = 0
        var peakAbs: Float = 0.0
        for i in 0..<Int(decoded.frameLength) {
            let a = abs(dCh0[i])
            if a > peakAbs {
                peakAbs = a
                peakIdx = i
            }
        }
        #expect(abs(peakIdx - impulseFrame) <= 1, "Expected impulse peak at \(impulseFrame) ±1, got \(peakIdx)")

        // Part B: Independent L/R 16-bit TPDF-dithered dual-mono stem collapses cleanly to 1-channel mono
        let monoDuration = 10.0
        let monoFrames = Int(sr * monoDuration)
        let dualMonoBuf = try #require(AVAudioPCMBuffer(pcmFormat: stereoFmt, frameCapacity: AVAudioFrameCount(monoFrames)))
        dualMonoBuf.frameLength = AVAudioFrameCount(monoFrames)
        let mCh0 = try #require(dualMonoBuf.floatChannelData?[0])
        let mCh1 = try #require(dualMonoBuf.floatChannelData?[1])
        for i in 0..<monoFrames {
            let t = Double(i) / sr
            let active: Float = (t >= 2.0 && t < 4.0) ? Float(0.30 * sin(2.0 * .pi * 523.25 * t)) : 0.0
            mCh0[i] = active + rng.nextTPDF16Bit(lsbScale: 1.0) // ±2 LSB per ch => max |L-R| <= 4 LSB (0.000122)
            mCh1[i] = active + rng.nextTPDF16Bit(lsbScale: 1.0)
        }
        let mSnap0 = Array(UnsafeBufferPointer(start: mCh0, count: monoFrames))
        let mSnap1 = Array(UnsafeBufferPointer(start: mCh1, count: monoFrames))

        let monoOutURL = tempDir.appendingPathComponent("dithered_dual_mono_q118.m4a")
        try pfm.writeCompressedStem(dualMonoBuf, to: monoOutURL)

        #expect(memcmp(mCh0, mSnap0, monoFrames * MemoryLayout<Float>.size) == 0)
        #expect(memcmp(mCh1, mSnap1, monoFrames * MemoryLayout<Float>.size) == 0)
        let monoFile = try AVAudioFile(forReading: monoOutURL)
        #expect(monoFile.fileFormat.channelCount == 1, "Expected 16-bit TPDF-dithered dual-mono stem to encode as 1-channel mono")
    }

    // MARK: - Phase 3 Test 11: 30-day True-LRU transpose cache pruning & protected IDs

    @Test
    func testThirtyDayTransposeLRUPruningAndProtectedIds() throws {
        let fm = FileManager.default
        let root = try makeTempRoot(prefix: "pb_lru_test")
        defer { try? fm.removeItem(at: root) }

        let stemCacheDir = root.appendingPathComponent("StemCache", isDirectory: true)
        let localSetlistsDir = root.appendingPathComponent("Setlists", isDirectory: true)
        let localSongsDir = root.appendingPathComponent("Songs", isDirectory: true)
        try fm.createDirectory(at: stemCacheDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: localSetlistsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: localSongsDir, withIntermediateDirectories: true)

        let now = Date()
        let oldDate = now.addingTimeInterval(-35.0 * 86_400.0)
        let recentDate = now.addingTimeInterval(-5.0 * 86_400.0)

        let staleCloudSongId = UUID()
        let recentCloudSongId = UUID()
        let localOrigSongId = UUID()
        let localDupSongId = UUID()
        let activeSongId = UUID()
        let regularTrackId = UUID()

        // Local song references localOrigSongId via sourceSongId
        let localSongPkg = localSongsDir.appendingPathComponent("Protected.pbsong", isDirectory: true)
        try fm.createDirectory(at: localSongPkg, withIntermediateDirectories: true)
        let localMeta = makeCloudSongMetadata(
            songId: localDupSongId,
            sourceSongId: localOrigSongId,
            title: "Protected Song",
            trackIds: [(UUID(), "Drums", .stem)]
        )
        try JSONEncoder().encode(localMeta).write(to: localSongPkg.appendingPathComponent("song.json"))

        func makeTransDir(_ id: UUID, mtime: Date) throws -> URL {
            let url = stemCacheDir.appendingPathComponent("transposed_\(id.uuidString)_p2", isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
            return url
        }

        let staleDir = try makeTransDir(staleCloudSongId, mtime: oldDate)
        let recentDir = try makeTransDir(recentCloudSongId, mtime: recentDate)
        let localProtectedDir = try makeTransDir(localOrigSongId, mtime: oldDate)
        let activeProtectedDir = try makeTransDir(activeSongId, mtime: oldDate)
        let regularStem = stemCacheDir.appendingPathComponent("\(regularTrackId.uuidString).m4a")
        try Data(repeating: 0x11, count: 512).write(to: regularStem)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: regularStem.path)

        let removed = LibraryBrowserManager.pruneStaleCloudTransposedCaches(
            stemCacheDir: stemCacheDir,
            localSetlistsDir: localSetlistsDir,
            localSongsDir: localSongsDir,
            activeSetlistSongIds: Set([activeSongId]),
            maxAgeDays: 30.0,
            now: now
        )

        #expect(removed == 1)
        #expect(!fm.fileExists(atPath: staleDir.path))
        #expect(fm.fileExists(atPath: recentDir.path))
        #expect(fm.fileExists(atPath: localProtectedDir.path))
        #expect(fm.fileExists(atPath: activeProtectedDir.path))
        #expect(fm.fileExists(atPath: regularStem.path))
    }

    // MARK: - Phase 3 Test 12: Evicted `.icloud` discovery in custom sample packs & stale pad completion guard

    @Test
    func testCloudSampleICloudUnwrapAndStalePadGuard() throws {
        let fm = FileManager.default
        let tempDir = try makeTempRoot(prefix: "pb_cloud_samples")
        defer { try? fm.removeItem(at: tempDir) }

        // 1. CustomClickPack.resolvedURL discovers evicted `.<file>.icloud`
        let clickDir = tempDir.appendingPathComponent("ClickPack", isDirectory: true)
        try fm.createDirectory(at: clickDir, withIntermediateDirectories: true)
        try Data("evicted".utf8).write(to: clickDir.appendingPathComponent(".accent.wav.icloud"))
        let clickPack = CustomClickPack(id: "c1", name: "Evicted Click", folderPath: clickDir.path, accentFile: "accent.wav", isCloud: true)
        #expect(clickPack.resolvedURL(for: .accent)?.lastPathComponent == "accent.wav")

        // 2. CustomGuidePack.fileURL discovers evicted `.<file>.icloud`
        let guideDir = tempDir.appendingPathComponent("GuidePack", isDirectory: true)
        try fm.createDirectory(at: guideDir, withIntermediateDirectories: true)
        try Data("evicted".utf8).write(to: guideDir.appendingPathComponent(".chorus.wav.icloud"))
        let guidePack = CustomGuidePack(id: "g1", name: "Evicted Guide", folderPath: guideDir.path, phraseFiles: ["chorus": "chorus.wav"], isCloud: true)
        #expect(guidePack.fileURL(forNormalizedPhrase: "chorus")?.lastPathComponent == "chorus.wav")

        // 3. PadLibraryManager unwraps evicted `.icloud` pad files while ignoring `.DS_Store`
        let padDir = tempDir.appendingPathComponent("PadPack", isDirectory: true)
        try fm.createDirectory(at: padDir, withIntermediateDirectories: true)
        try Data("ds".utf8).write(to: padDir.appendingPathComponent(".DS_Store"))
        try Data("evicted".utf8).write(to: padDir.appendingPathComponent(".C Pad.wav.icloud"))
        let matchedPad = PadLibraryManager.findPadFileURL(for: "C", in: padDir)
        #expect(matchedPad?.lastPathComponent == "C Pad.wav")

        // 4. PadPlayerEngine.swapInMaterializedPadBuffer discards stale buffers when stopped or switched
        let padEngine = PadPlayerEngine()
        let pcm = try makeTestPCMBuffer()
        // Stopped -> ignored cleanly
        padEngine.swapInMaterializedPadBuffer(pcm, expectedPackId: "custom-abc", expectedKey: "C")
        #expect(padEngine.isPlaying == false)
    }

    // MARK: - Test 13: Automatic past-date Cloud setlist eviction eligibility rules

    @Test
    func testAutoEvictPastCloudSetlistsEligibilityRules() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 15, minute: 0))!
        let startOfToday = calendar.startOfDay(for: now)
        let daysAgo: (Int) -> Date = { n in
            calendar.date(byAdding: .day, value: -n, to: startOfToday)!
        }
        let baseURL = URL(fileURLWithPath: "/tmp/pb_evict_rules", isDirectory: true)

        func makeItem(
            _ filename: String,
            source: LibrarySource = .cloud,
            isDownloaded: Bool = true,
            scheduledDate: Date?,
            modifiedDate: Date? = nil
        ) -> SetlistLibraryItem {
            let url = baseURL.appendingPathComponent(filename, isDirectory: true)
            return SetlistLibraryItem(
                id: url,
                url: url,
                name: filename,
                songCount: 1,
                formattedDate: "",
                formattedDuration: "3:00",
                artworks: [],
                modifiedDate: modifiedDate ?? scheduledDate ?? daysAgo(30),
                source: source,
                isDownloaded: isDownloaded,
                hasCloudUpdate: false,
                scheduledDate: scheduledDate
            )
        }

        let localPast = makeItem("LocalPast.pbsession", source: .local, scheduledDate: daysAgo(30))
        let upcomingCloud = makeItem("Upcoming.pbsession", scheduledDate: calendar.date(byAdding: .day, value: 5, to: startOfToday)!)
        let todayCloud = makeItem("Today.pbsession", scheduledDate: startOfToday)
        let exactCutoff = makeItem("ExactCutoff.pbsession", scheduledDate: daysAgo(14))
        let eligibleOld = makeItem("EligibleOld.pbsession", scheduledDate: daysAgo(15))
        let notDownloaded = makeItem("NotDownloaded.pbsession", isDownloaded: false, scheduledDate: daysAgo(30))
        let activeCloud = makeItem("ActiveCloud.pbsession", scheduledDate: daysAgo(30))
        let autoSaveCloud = makeItem("AutoSaveCloud.pbsession", scheduledDate: daysAgo(30))
        let downloadingCloud = makeItem("DownloadingCloud.pbsession", scheduledDate: daysAgo(30))
        let recentlyOpenedOld = makeItem("RecentlyOpenedOld.pbsession", scheduledDate: daysAgo(60))
        let staleOpenedOld = makeItem("StaleOpenedOld.pbsession", scheduledDate: daysAgo(60))

        let items = [
            localPast,
            upcomingCloud,
            todayCloud,
            exactCutoff,
            eligibleOld,
            notDownloaded,
            activeCloud,
            autoSaveCloud,
            downloadingCloud,
            recentlyOpenedOld,
            staleOpenedOld
        ]

        let accessDates: [String: Date] = [
            LibraryBrowserManager.cloudSetlistAccessKey(for: recentlyOpenedOld.url): daysAgo(5),
            LibraryBrowserManager.cloudSetlistAccessKey(for: staleOpenedOld.url): daysAgo(20)
        ]

        let eligible = LibraryBrowserManager.eligiblePastCloudSetlistsForEviction(
            from: items,
            retentionDays: 14,
            activeCloudSetlistURL: activeCloud.url,
            autoSaveAssociatedCloudURL: autoSaveCloud.url,
            activeOfflineDownloadURLs: [downloadingCloud.url],
            lastAccessDatesByKey: accessDates,
            now: now,
            calendar: calendar
        )

        let eligibleNames = Set(eligible.map(\.name))
        #expect(eligibleNames == Set(["EligibleOld.pbsession", "StaleOpenedOld.pbsession"]))
    }

    // MARK: - Test 14: Batch eviction protects shared stems & active setlist while freeing unshared caches

    @Test
    func testBatchEvictPastCloudSetlistsPreservesSharedStemsAndFreesUnshared() throws {
        let fm = FileManager.default
        let root = try makeTempRoot(prefix: "pb_batch_evict")
        defer { try? fm.removeItem(at: root) }

        let localSetlistsDir = root.appendingPathComponent("LocalSetlists", isDirectory: true)
        let localSongsDir = root.appendingPathComponent("LocalSongs", isDirectory: true)
        let cloudSetlistsDir = root.appendingPathComponent("Cloud/Setlists", isDirectory: true)
        let cloudSongsDir = root.appendingPathComponent("Cloud/Songs", isDirectory: true)
        let cloudStemsDir = root.appendingPathComponent("Cloud/Stems", isDirectory: true)
        let stemCacheDir = PlaybackFileManager.shared.stemCacheDirectory
        for dir in [localSetlistsDir, localSongsDir, cloudSetlistsDir, cloudSongsDir, cloudStemsDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let uniqueSongId = UUID()
        let uniqueTrackId = UUID()
        let sharedUpcomingSongId = UUID()
        let sharedUpcomingTrackId = UUID()
        let sharedLocalSongId = UUID()
        let sharedLocalTrackId = UUID()

        let uniqueSong = makeCloudSongMetadata(
            songId: uniqueSongId,
            title: "Unique Past Song",
            trackIds: [(uniqueTrackId, "Drums", .stem)]
        )
        let sharedUpcomingSong = makeCloudSongMetadata(
            songId: sharedUpcomingSongId,
            title: "Shared With Upcoming",
            trackIds: [(sharedUpcomingTrackId, "Keys", .stem)]
        )
        let sharedLocalSong = makeCloudSongMetadata(
            songId: sharedLocalSongId,
            title: "Shared With Local",
            trackIds: [(sharedLocalTrackId, "Bass", .stem)]
        )

        func writeSessionDir(at url: URL, name: String, songs: [SongPackageMetadata]) throws {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            let meta = SessionPackageMetadata(
                version: 3,
                id: UUID(),
                name: name,
                date: Date(),
                currentSongIndex: 0,
                songEntries: songs
            )
            let data = try JSONEncoder().encode(meta)
            try data.write(to: url.appendingPathComponent("session.json"))
        }

        let past1URL = cloudSetlistsDir.appendingPathComponent("Past1.pbsession", isDirectory: true)
        let past2URL = cloudSetlistsDir.appendingPathComponent("Past2.pbsession", isDirectory: true)
        let upcomingURL = cloudSetlistsDir.appendingPathComponent("Upcoming.pbsession", isDirectory: true)
        try writeSessionDir(at: past1URL, name: "Past 1", songs: [uniqueSong, sharedUpcomingSong])
        try writeSessionDir(at: past2URL, name: "Past 2", songs: [uniqueSong, sharedLocalSong])
        try writeSessionDir(at: upcomingURL, name: "Upcoming", songs: [sharedUpcomingSong])

        // Local song protecting sharedLocalSong
        let localSongURL = localSongsDir.appendingPathComponent("Shared With Local.pbsong", isDirectory: true)
        try fm.createDirectory(at: localSongURL, withIntermediateDirectories: true)
        try JSONEncoder().encode(sharedLocalSong).write(to: localSongURL.appendingPathComponent("song.json"))

        // Populate StemCache .m4a files and content_transposed WAV entries
        let pcm = try makeTestPCMBuffer()
        let uniqueCachedStem = PlaybackFileManager.shared.cachedStemURL(for: uniqueTrackId)
        let sharedUpcomingCachedStem = PlaybackFileManager.shared.cachedStemURL(for: sharedUpcomingTrackId)
        let sharedLocalCachedStem = PlaybackFileManager.shared.cachedStemURL(for: sharedLocalTrackId)
        defer {
            removeCachedStems([uniqueTrackId, sharedUpcomingTrackId, sharedLocalTrackId])
            let cache = PlaybackFileManager.contentTransposedCache(for: stemCacheDir)
            _ = cache.detachOwners([uniqueSongId, sharedUpcomingSongId, sharedLocalSongId], deleteUnreferenced: true)
        }
        try writeValidM4A(for: pcm, to: uniqueCachedStem)
        try writeValidM4A(for: pcm, to: sharedUpcomingCachedStem)
        try writeValidM4A(for: pcm, to: sharedLocalCachedStem)

        let contentCache = PlaybackFileManager.contentTransposedCache(for: stemCacheDir)
        let uniqueDesc = ContentAddressedTransposedCache.StemCacheDescriptor(
            stemSHA256: "batch_evict_unique_\(uniqueSongId.uuidString)",
            canonicalSampleRate: 48_000,
            effectiveSemitones: 2,
            effectiveFormant: false,
            inputFrames: 4_800,
            outputFrames: 4_800,
            tempoScale: 1.0,
            keyChangeSignature: ""
        )
        let sharedUpcomingDesc = ContentAddressedTransposedCache.StemCacheDescriptor(
            stemSHA256: "batch_evict_upcoming_\(sharedUpcomingSongId.uuidString)",
            canonicalSampleRate: 48_000,
            effectiveSemitones: 2,
            effectiveFormant: false,
            inputFrames: 4_800,
            outputFrames: 4_800,
            tempoScale: 1.0,
            keyChangeSignature: ""
        )
        let sharedLocalDesc = ContentAddressedTransposedCache.StemCacheDescriptor(
            stemSHA256: "batch_evict_local_\(sharedLocalSongId.uuidString)",
            canonicalSampleRate: 48_000,
            effectiveSemitones: 2,
            effectiveFormant: false,
            inputFrames: 4_800,
            outputFrames: 4_800,
            tempoScale: 1.0,
            keyChangeSignature: ""
        )
        #expect(contentCache.saveStem(buffer: pcm, forCacheKey: uniqueDesc.cacheKey, ownerSongIds: [uniqueSongId]))
        #expect(contentCache.saveStem(buffer: pcm, forCacheKey: sharedUpcomingDesc.cacheKey, ownerSongIds: [sharedUpcomingSongId]))
        #expect(contentCache.saveStem(buffer: pcm, forCacheKey: sharedLocalDesc.cacheKey, ownerSongIds: [sharedLocalSongId]))

        let result = LibraryBrowserManager.performRemoveSetlistsFromDevice(
            urls: [past1URL, past2URL, upcomingURL],
            localSetlistsDir: localSetlistsDir,
            localSongsDir: localSongsDir,
            cloudSetlistsDir: cloudSetlistsDir,
            cloudStemsDir: cloudStemsDir,
            cloudSongsDir: cloudSongsDir,
            stemCacheDir: stemCacheDir,
            activeCloudSetlistURL: upcomingURL
        )

        // Active setlist must be skipped even though it was passed in urls
        #expect(result.processedSetlistCount == 2)
        #expect(!result.evictedURLs.map(\.standardizedFileURL).contains(upcomingURL.standardizedFileURL))
        #expect(result.freedSetlistCount >= 1)
        #expect(result.freedLocalCacheBytes > 0)

        // Unique song shared only across the two evicted past setlists must be freed
        #expect(!fm.fileExists(atPath: uniqueCachedStem.path))
        #expect(!contentCache.hasCachedStem(forCacheKey: uniqueDesc.cacheKey))

        // Shared stems protected by upcoming active setlist and local song must remain intact
        #expect(fm.fileExists(atPath: sharedUpcomingCachedStem.path))
        #expect(contentCache.hasCachedStem(forCacheKey: sharedUpcomingDesc.cacheKey))
        #expect(fm.fileExists(atPath: sharedLocalCachedStem.path))
        #expect(contentCache.hasCachedStem(forCacheKey: sharedLocalDesc.cacheKey))
    }

    @Test
    @MainActor
    func testNewSetlistDestinationResolutionAndInitialSave() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PBNewSetlistDestTest_\(UUID().uuidString)", isDirectory: true)
        let localDir = root.appendingPathComponent("Local/Setlists", isDirectory: true)
        let cloudRoot = root.appendingPathComponent("Cloud", isDirectory: true)
        let cloudDir = cloudRoot.appendingPathComponent("Setlists", isDirectory: true)
        try fm.createDirectory(at: localDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cloudDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. Cloud selected with connected cloud directory
        let cloudDest = LibraryBrowserManager.resolveNewSetlistDestinationURL(
            name: "Sunday Service",
            saveToCloud: true,
            cloudSetlistsDirectory: cloudDir,
            localSetlistsDirectory: localDir
        )
        #expect(cloudDest.isCloud == true)
        #expect(cloudDest.url.deletingLastPathComponent().standardizedFileURL == cloudDir.standardizedFileURL)
        #expect(cloudDest.url.lastPathComponent == "Sunday Service.pbsession")

        let engine = MultitrackAudioEngine()
        engine.newSession(name: "Sunday Service", date: Date(), serviceType: "Sunday", serviceTime: "9:00 AM")
        try await engine.saveSessionAsync(to: cloudDest.url, recordAsLastSession: false, changeDescription: "Created setlist")
        #expect(fm.fileExists(atPath: cloudDest.url.path))
        #expect(MultitrackAudioEngine.sessionStorageLocation(for: cloudDest.url, cloudRootURL: cloudRoot) == .cloud)

        // 2. Duplicate name increments cleanly without overwriting
        let dupDest = LibraryBrowserManager.resolveNewSetlistDestinationURL(
            name: "Sunday Service",
            saveToCloud: true,
            cloudSetlistsDirectory: cloudDir,
            localSetlistsDirectory: localDir
        )
        #expect(dupDest.isCloud == true)
        #expect(dupDest.url.lastPathComponent == "Sunday Service (2).pbsession")

        // 3. Local selected targets local directory
        let localDest = LibraryBrowserManager.resolveNewSetlistDestinationURL(
            name: "Rehearsal",
            saveToCloud: false,
            cloudSetlistsDirectory: cloudDir,
            localSetlistsDirectory: localDir
        )
        #expect(localDest.isCloud == false)
        #expect(localDest.url.deletingLastPathComponent().standardizedFileURL == localDir.standardizedFileURL)
        try await engine.saveSessionAsync(to: localDest.url, recordAsLastSession: false)
        #expect(fm.fileExists(atPath: localDest.url.path))
        #expect(MultitrackAudioEngine.sessionStorageLocation(for: localDest.url, cloudRootURL: cloudRoot) == .local)

        // 4. Cloud requested when cloud is disconnected safely falls back to Local
        let fallbackDest = LibraryBrowserManager.resolveNewSetlistDestinationURL(
            name: "Offline Set",
            saveToCloud: true,
            cloudSetlistsDirectory: nil,
            localSetlistsDirectory: localDir
        )
        #expect(fallbackDest.isCloud == false)
        #expect(fallbackDest.url.deletingLastPathComponent().standardizedFileURL == localDir.standardizedFileURL)
    }
}
