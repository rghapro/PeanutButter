import Testing
import Foundation
import AVFoundation
import SQLite3
@testable import PeanutButter

@Suite("Playback Importer & Click Race Fixes")
struct PlaybackImporterAndClickRaceTests {
    @Test
    func mapPlaybackTransitionExactIdentityMapping() {
        #expect(PlaybackImporter.mapPlaybackTransition(0) == .cueNextSong)
        #expect(PlaybackImporter.mapPlaybackTransition(1) == .autoLink)
        #expect(PlaybackImporter.mapPlaybackTransition(2) == .overlap)
        #expect(PlaybackImporter.mapPlaybackTransition(3) == .crossfade)
        #expect(PlaybackImporter.mapPlaybackTransition(4) == .stayInSong)
        #expect(PlaybackImporter.mapPlaybackTransition(5) == .cueFirstSong)
        #expect(PlaybackImporter.mapPlaybackTransition(99) == .cueNextSong)
        #expect(PlaybackImporter.mapPlaybackTransition(-1, fallback: .stayInSong) == .stayInSong)
    }

    @Test
    func fetchAllUniqueSongsAndExportToLibraryPreservesCueNextSongWithContinuePad() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PBImporterTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("AppData.storedata")
        let songsCacheDir = tempRoot.appendingPathComponent("SongsCache", isDirectory: true)
        let libraryDestDir = tempRoot.appendingPathComponent("LibrarySongs", isDirectory: true)
        try FileManager.default.createDirectory(at: songsCacheDir, withIntermediateDirectories: true)

        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schemaAndSeed = """
        CREATE TABLE ZMETADATAKEY (ZID INTEGER, ZTITLE TEXT);
        CREATE TABLE ZMETADATASECTION (ZID INTEGER, ZTITLE TEXT, ZABBREVIATION TEXT);
        CREATE TABLE ZMETADATATIMESIGNATURE (ZID INTEGER, ZNUMERATOR INTEGER, ZDENOMINATOR INTEGER);
        CREATE TABLE ZPAD (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT);
        CREATE TABLE ZSONG (
            Z_PK INTEGER PRIMARY KEY,
            ZSETLIST INTEGER,
            Z_FOK_SETLIST INTEGER,
            ZORDER INTEGER,
            ZTITLE TEXT,
            ZARTISTNAME TEXT,
            ZCONTENTID INTEGER,
            ZCONTENTTYPEID INTEGER,
            ZBPM REAL,
            ZBPMORIGINAL REAL,
            ZKEYID INTEGER,
            ZKEYIDORIGINAL INTEGER,
            ZSTOREDOFFICIALKEYID INTEGER,
            ZWORKINGCOPYARRANGEMENTID INTEGER,
            ZARTWORKDATA BLOB,
            ZTIMESIGNATURESDATA BLOB,
            ZSTOREDARRANGEMENTSNAPSHOTS BLOB,
            ZMIDIPROPRESENTERPLAYLIST INTEGER,
            ZMIDIPROPRESENTERPLAYLISTITEM INTEGER,
            ZCUSTOMNAME TEXT,
            ZSTOREDBEHAVIORTYPE INTEGER,
            ZCLICKSONGMEASURECOUNT INTEGER,
            ZSTOREDTIMESIGNATUREIDORIGINAL INTEGER
        );
        CREATE TABLE ZSONGARRANGEMENT (
            Z_PK INTEGER PRIMARY KEY,
            ZSONG INTEGER,
            ZID INTEGER,
            ZSTOREDTRANSITION INTEGER,
            ZTRANSITIONCONTINUEPAD INTEGER,
            ZENDFADE INTEGER,
            ZINCLUDEPAD INTEGER,
            ZPADINTROOUTROONLY INTEGER,
            ZINFINITELOOP INTEGER,
            ZSTOREDPAD INTEGER
        );

        INSERT INTO ZMETADATAKEY (ZID, ZTITLE) VALUES (1, 'C'), (2, 'G');
        -- Song 1 (older duplicate in setlist 1)
        INSERT INTO ZSONG (Z_PK, ZSETLIST, ZTITLE, ZARTISTNAME, ZCONTENTID, ZCONTENTTYPEID, ZBPM, ZBPMORIGINAL, ZKEYID, ZWORKINGCOPYARRANGEMENTID, ZSTOREDBEHAVIORTYPE)
        VALUES (10, 1, 'The Joy', 'Belonging Co', 55501, 1, 132.0, 132.0, 1, 100, 0);
        -- Song 2 (newer duplicate in setlist 2 with updated arrangement)
        INSERT INTO ZSONG (Z_PK, ZSETLIST, ZTITLE, ZARTISTNAME, ZCONTENTID, ZCONTENTTYPEID, ZBPM, ZBPMORIGINAL, ZKEYID, ZWORKINGCOPYARRANGEMENTID, ZSTOREDBEHAVIORTYPE)
        VALUES (20, 2, 'The Joy', 'Belonging Co', 55501, 1, 132.0, 132.0, 2, 200, 0);
        -- Song 3 (Click & Pad song should be skipped in library song import)
        INSERT INTO ZSONG (Z_PK, ZSETLIST, ZTITLE, ZARTISTNAME, ZCONTENTID, ZCONTENTTYPEID, ZBPM, ZBPMORIGINAL, ZKEYID, ZWORKINGCOPYARRANGEMENTID, ZSTOREDBEHAVIORTYPE)
        VALUES (30, 2, 'Click', '', 0, 12, 120.0, 120.0, 1, 0, 5);

        -- Arrangement for PK 20: ZSTOREDTRANSITION = 0 (Cue Next Song) AND ZTRANSITIONCONTINUEPAD = 1
        INSERT INTO ZSONGARRANGEMENT (Z_PK, ZSONG, ZID, ZSTOREDTRANSITION, ZTRANSITIONCONTINUEPAD, ZENDFADE, ZINCLUDEPAD, ZPADINTROOUTROONLY, ZINFINITELOOP)
        VALUES (200, 20, 200, 0, 1, 0, 1, 0, 0);
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        let execRC = sqlite3_exec(db, schemaAndSeed, nil, nil, &errMsg)
        if execRC != SQLITE_OK, let errMsg = errMsg {
            let msg = String(cString: errMsg)
            sqlite3_free(errMsg)
            Issue.record("SQLite seed failed: \(msg)")
            return
        }

        let uniqueSongs = try PlaybackImporter.shared.fetchAllUniqueSongs(dbURL: dbURL, songsDirURL: songsCacheDir)
        #expect(uniqueSongs.count == 1)
        #expect(uniqueSongs.first?.title == "The Joy")
        #expect(uniqueSongs.first?.representativeSongPK == 20)

        let result = try PlaybackImporter.shared.performSongLibraryImport(
            dbURL: dbURL,
            songsDirURL: songsCacheDir,
            uniqueSongs: uniqueSongs,
            matchByContentKey: [:],
            destinationSongsDir: libraryDestDir
        )

        #expect(result.isLibrarySongImport)
        #expect(result.songCount == 1)
        #expect(result.importedSongURLs.count == 1)

        let songURL = try #require(result.importedSongURLs.first)
        #expect(FileManager.default.fileExists(atPath: songURL.path))
        let loaded = try PlaybackFileManager.shared.loadSongPackage(from: songURL)
        #expect(loaded.song.title == "The Joy")
        #expect(abs(loaded.song.bpm - 132.0) < 0.01)
        #expect(loaded.song.transitionType == .cueNextSong)
        #expect(loaded.song.continuePad)
    }

    private func makeTrackSlot(pk: Int64, title: String, filename: String = "") -> PlaybackTrackSlot {
        PlaybackTrackSlot(
            pk: pk,
            title: title,
            abbreviation: "",
            volume: 1.0,
            isMuted: false,
            isClickOrGuide: false,
            filename: filename,
            orderBy: Int(pk),
            partId: Int(pk),
            storedUUID: "",
            localM4AURL: nil
        )
    }

    @Test
    func autoMatchTracksHandlesCamelCaseSpacesNumbersPluralsAndFuzzy() {
        let dir = URL(fileURLWithPath: "/tmp/stems", isDirectory: true)
        let voxChopFile = dir.appendingPathComponent("05 - Vox Chop.wav")
        let synthBassFile = dir.appendingPathComponent("Synth Bass.wav")
        let eg2File = dir.appendingPathComponent("EG 2.wav")
        let shakerFile = dir.appendingPathComponent("Shakers.wav")
        let tamborineFile = dir.appendingPathComponent("Tamborine.wav")

        let tracks = [
            makeTrackSlot(pk: 1, title: "VoxChop"),
            makeTrackSlot(pk: 2, title: "SynthBass"),
            makeTrackSlot(pk: 3, title: "EG1"),
            makeTrackSlot(pk: 4, title: "EG2"),
            makeTrackSlot(pk: 5, title: "Shaker"),
            makeTrackSlot(pk: 6, title: "Tambourine")
        ]

        let matches = PlaybackImporter.shared.autoMatchTracks(
            audioFiles: [voxChopFile, synthBassFile, eg2File, shakerFile, tamborineFile],
            tracks: tracks
        )

        #expect(matches[1] == voxChopFile)
        #expect(matches[2] == synthBassFile)
        #expect(matches[3] == nil) // EG1 must NOT mismatch onto EG 2.wav when EG 1.wav is absent
        #expect(matches[4] == eg2File)
        #expect(matches[5] == shakerFile)
        #expect(matches[6] == tamborineFile)
    }

    @Test
    func performImportWithAlsoSaveSongsToLibraryExportsBothSessionAndSongs() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PBSetlistAndLibraryTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("AppData.storedata")
        let songsCacheDir = tempRoot.appendingPathComponent("SongsCache", isDirectory: true)
        let setlistsDestDir = tempRoot.appendingPathComponent("Setlists", isDirectory: true)
        let libraryDestDir = tempRoot.appendingPathComponent("LibrarySongs", isDirectory: true)
        try FileManager.default.createDirectory(at: songsCacheDir, withIntermediateDirectories: true)

        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schemaAndSeed = """
        CREATE TABLE ZMETADATAKEY (ZID INTEGER, ZTITLE TEXT);
        CREATE TABLE ZMETADATASECTION (ZID INTEGER, ZTITLE TEXT, ZABBREVIATION TEXT);
        CREATE TABLE ZMETADATATIMESIGNATURE (ZID INTEGER, ZNUMERATOR INTEGER, ZDENOMINATOR INTEGER);
        CREATE TABLE ZPAD (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT);
        CREATE TABLE ZSONG (
            Z_PK INTEGER PRIMARY KEY,
            ZSETLIST INTEGER,
            Z_FOK_SETLIST INTEGER,
            ZORDER INTEGER,
            ZTITLE TEXT,
            ZARTISTNAME TEXT,
            ZCONTENTID INTEGER,
            ZCONTENTTYPEID INTEGER,
            ZBPM REAL,
            ZBPMORIGINAL REAL,
            ZKEYID INTEGER,
            ZKEYIDORIGINAL INTEGER,
            ZSTOREDOFFICIALKEYID INTEGER,
            ZWORKINGCOPYARRANGEMENTID INTEGER,
            ZARTWORKDATA BLOB,
            ZTIMESIGNATURESDATA BLOB,
            ZSTOREDARRANGEMENTSNAPSHOTS BLOB,
            ZMIDIPROPRESENTERPLAYLIST INTEGER,
            ZMIDIPROPRESENTERPLAYLISTITEM INTEGER,
            ZCUSTOMNAME TEXT,
            ZSTOREDBEHAVIORTYPE INTEGER,
            ZCLICKSONGMEASURECOUNT INTEGER,
            ZSTOREDTIMESIGNATUREIDORIGINAL INTEGER
        );
        CREATE TABLE ZSONGARRANGEMENT (
            Z_PK INTEGER PRIMARY KEY,
            ZSONG INTEGER,
            ZID INTEGER,
            ZSTOREDTRANSITION INTEGER,
            ZTRANSITIONCONTINUEPAD INTEGER,
            ZENDFADE INTEGER,
            ZINCLUDEPAD INTEGER,
            ZPADINTROOUTROONLY INTEGER,
            ZINFINITELOOP INTEGER,
            ZSTOREDPAD INTEGER
        );
        CREATE TABLE ZSONGTRACK (
            Z_PK INTEGER PRIMARY KEY,
            ZARRANGEMENT INTEGER,
            ZTITLE TEXT,
            ZSTOREDABBREVIATION TEXT,
            ZVOLUME REAL,
            ZISMUTED INTEGER,
            ZISCLICKORGUIDE INTEGER,
            ZFILENAME TEXT,
            ZORDERBY INTEGER,
            ZSTOREDUUID TEXT,
            ZPARTID INTEGER
        );

        INSERT INTO ZMETADATAKEY (ZID, ZTITLE) VALUES (1, 'C');
        INSERT INTO ZSONG (Z_PK, ZSETLIST, ZTITLE, ZARTISTNAME, ZCONTENTID, ZCONTENTTYPEID, ZBPM, ZBPMORIGINAL, ZKEYID, ZWORKINGCOPYARRANGEMENTID, ZSTOREDBEHAVIORTYPE)
        VALUES (10, 1, 'Gratitude', 'Brandon Lake', 77701, 1, 78.0, 78.0, 1, 100, 0);
        INSERT INTO ZSONGARRANGEMENT (Z_PK, ZSONG, ZID, ZSTOREDTRANSITION, ZTRANSITIONCONTINUEPAD, ZENDFADE, ZINCLUDEPAD, ZPADINTROOUTROONLY, ZINFINITELOOP, ZSTOREDPAD)
        VALUES (100, 10, 100, 0, 0, 0, 0, 0, 0, 0);
        INSERT INTO ZSONGTRACK (Z_PK, ZARRANGEMENT, ZTITLE, ZSTOREDABBREVIATION, ZVOLUME, ZISMUTED, ZISCLICKORGUIDE, ZFILENAME, ZORDERBY, ZSTOREDUUID, ZPARTID)
        VALUES (1001, 100, 'Drums', 'DR', 0.8, 0, 0, 'Drums.m4a', 1, 'uuid-drums', 1);
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        let execRC = sqlite3_exec(db, schemaAndSeed, nil, nil, &errMsg)
        if execRC != SQLITE_OK, let errMsg = errMsg {
            let msg = String(cString: errMsg)
            sqlite3_free(errMsg)
            Issue.record("SQLite seed failed: \(msg)")
            return
        }

        let stemFolder = tempRoot.appendingPathComponent("Stems", isDirectory: true)
        try FileManager.default.createDirectory(at: stemFolder, withIntermediateDirectories: true)
        let drumsWavURL = stemFolder.appendingPathComponent("Drums.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 128))
        buf.frameLength = 128
        do {
            let audioFile = try AVAudioFile(forWriting: drumsWavURL, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ])
            try audioFile.write(from: buf)
        }

        let uniqueSongs = try PlaybackImporter.shared.fetchAllUniqueSongs(dbURL: dbURL, songsDirURL: songsCacheDir)
        let uniqueSong = try #require(uniqueSongs.first)
        let match = PlaybackImporter.shared.buildMatchState(for: uniqueSong, folderURL: stemFolder)

        let summary = PlaybackSetlistSummary(
            pk: 1,
            setlistId: 1,
            title: "Sunday Morning",
            performanceDate: nil,
            serviceTypeTitle: nil,
            notes: nil,
            songCount: 1
        )
        let result = try PlaybackImporter.shared.performImport(
            dbURL: dbURL,
            songsDirURL: songsCacheDir,
            selectedSetlists: [summary],
            matchByContentKey: [uniqueSong.id: match],
            destinationDirectory: setlistsDestDir,
            alsoSaveSongsToLibrary: true,
            destinationSongsDirectory: libraryDestDir
        )

        #expect(result.importedSessionURLs.count == 1)
        #expect(result.importedSongURLs.count == 1)
        let sessionURL = try #require(result.importedSessionURLs.first)
        let songURL = try #require(result.importedSongURLs.first)
        #expect(FileManager.default.fileExists(atPath: sessionURL.path))
        #expect(FileManager.default.fileExists(atPath: songURL.path))
        let loaded = try PlaybackFileManager.shared.loadSongPackage(from: songURL)
        #expect(loaded.song.title == "Gratitude")
        let drumsTrack = try #require(loaded.tracks.first(where: { $0.0.name == "Drums" })?.0)
        #expect(abs(drumsTrack.volume - 0.80) < 0.001)
    }

    @Test
    func offlineBouncePadTrimMatchesLiveMixTrim() {
        #expect(abs(PadPlayerEngine.defaultPadMixTrimGain - 0.355) < 0.0001)
    }

    @Test
    @MainActor
    func tracksWithBuffersForBounceUsesTransformedBuffersForNonActiveTransposedSong() throws {
        let engine = MultitrackAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let rawBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256))
        rawBuf.frameLength = 256
        let shiftedBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 256))
        shiftedBuf.frameLength = 256
        shiftedBuf.floatChannelData?[0][0] = 0.75

        let track = StemTrack(name: "Keys", role: .stem)
        let song = Song(
            title: "All Hail King Jesus",
            artist: "Jeremy Riddle",
            bpm: 74.0,
            originalBPM: 74.0,
            musicalKey: "C",
            transposeSemitones: 4,
            sections: []
        )

        engine.songBuffersCache[song.id] = [(track, rawBuf)]
        engine.songTransposedBuffersCache[song.id] = (
            semitones: 4,
            preserveVocalFormants: song.preserveVocalFormants,
            bpmHundredths: PlaybackFileManager.cacheBPMHundredths(74.0),
            keyChangeSignature: song.pitchKeyChangeSignature,
            buffers: [track.id: shiftedBuf]
        )

        let resolved = engine.tracksWithBuffersForBounce(song: song)
        #expect(resolved.count == 1)
        #expect(resolved.first?.buffer === shiftedBuf)
    }

    @Test
    @MainActor
    func bounceSessionReferenceTwoSongsWithPadCompletesWithoutCrash() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PBReferenceBounceTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let buf1 = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
        buf1.frameLength = 4410
        let buf2 = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
        buf2.frameLength = 4410

        let track1 = StemTrack(name: "Keys", role: .stem)
        let track2 = StemTrack(name: "Bass", role: .stem)
        let song1 = Song(
            title: "Song One",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "C",
            sections: [SongSection(name: "Verse", startTime: 0, duration: 0.1)],
            continuePad: true,
            startPadWithSong: true
        )
        let song2 = Song(
            title: "Song Two",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "G",
            sections: [SongSection(name: "Chorus", startTime: 0, duration: 0.1)],
            continuePad: false,
            startPadWithSong: true
        )

        engine.currentSetlist = Setlist(name: "Test Set", songs: [song1, song2])
        engine.songBuffersCache[song1.id] = [(track1, buf1)]
        engine.songBuffersCache[song2.id] = [(track2, buf2)]

        let wavURL = tempDir.appendingPathComponent("ref.wav")
        try await OfflineBounceEngine.bounceSessionReference(
            engine: engine,
            includedSongIds: Set([song1.id, song2.id]),
            includeClick: false,
            includeGuide: false,
            format: .wav,
            outputURL: wavURL,
            progress: { _, _ in }
        )
        #expect(FileManager.default.fileExists(atPath: wavURL.path))

        let mp3URL = tempDir.appendingPathComponent("ref.mp3")
        try await OfflineBounceEngine.bounceSessionReference(
            engine: engine,
            includedSongIds: Set([song1.id, song2.id]),
            includeClick: false,
            includeGuide: false,
            format: .mp3,
            outputURL: mp3URL,
            progress: { _, _ in }
        )
        #expect(FileManager.default.fileExists(atPath: mp3URL.path))
    }

    @Test
    @MainActor
    func bounceSessionReferenceContinuePadBridgesCueNextSongGapWithoutSilence() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PBPadGapTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        let sr = engine.getCanonicalProcessingFormat().sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let oneSecFrames = AVAudioFrameCount(sr)
        let buf1 = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: oneSecFrames))
        buf1.frameLength = oneSecFrames
        let buf2 = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: oneSecFrames))
        buf2.frameLength = oneSecFrames

        let track1 = StemTrack(name: "Keys", role: .stem)
        let track2 = StemTrack(name: "Bass", role: .stem)
        let song1 = Song(
            title: "Song One",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "C",
            sections: [SongSection(name: "Verse", startTime: 0, duration: 1.0)],
            transitionType: .cueNextSong,
            continuePad: true,
            startPadWithSong: true
        )
        let song2 = Song(
            title: "Song Two",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "E",
            sections: [SongSection(name: "Chorus", startTime: 0, duration: 1.0)],
            transitionType: .cueNextSong,
            continuePad: false,
            startPadWithSong: true
        )

        engine.currentSetlist = Setlist(name: "Pad Gap Test Set", songs: [song1, song2])
        engine.songBuffersCache[song1.id] = [(track1, buf1)]
        engine.songBuffersCache[song2.id] = [(track2, buf2)]

        let wavURL = tempDir.appendingPathComponent("pad_gap.wav")
        try await OfflineBounceEngine.bounceSessionReference(
            engine: engine,
            includedSongIds: Set([song1.id, song2.id]),
            includeClick: false,
            includeGuide: false,
            format: .wav,
            outputURL: wavURL,
            progress: { _, _ in }
        )

        let file = try AVAudioFile(forReading: wavURL)
        let totalFrames = AVAudioFrameCount(file.length)
        let readBuf = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: totalFrames))
        try file.read(into: readBuf)

        // Song 1 = 1s, gap = 5s (frames 1s..6s), Song 2 = 1s.
        // Check the middle of the 5s gap (around 3.5s) to confirm the pad is actively sounding, not silent.
        let ch0 = try #require(readBuf.floatChannelData?[0])
        let gapMidStart = Int(3.0 * sr)
        let gapMidEnd = Int(4.0 * sr)
        var maxAbs: Float = 0.0
        for i in gapMidStart..<min(gapMidEnd, Int(readBuf.frameLength)) {
            maxAbs = max(maxAbs, abs(ch0[i]))
        }
        #expect(maxAbs > 0.001)
    }

    @Test
    @MainActor
    func bounceSessionReferenceOverlapAndCrossfadeMatchLiveTimingAndSum() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PBOverlapCrossfadeTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        let sr = engine.getCanonicalProcessingFormat().sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let fourSecFrames = AVAudioFrameCount(4.0 * sr)
        let buf1 = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: fourSecFrames))
        buf1.frameLength = fourSecFrames
        let buf2 = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: fourSecFrames))
        buf2.frameLength = fourSecFrames
        if let ch1 = buf1.floatChannelData, let ch2 = buf2.floatChannelData {
            for i in 0..<Int(fourSecFrames) {
                ch1[0][i] = 0.25
                ch1[1][i] = 0.25
                ch2[0][i] = 0.25
                ch2[1][i] = 0.25
            }
        }

        let track1 = StemTrack(name: "Keys", role: .stem, volume: 0.80)
        let track2 = StemTrack(name: "Bass", role: .stem, volume: 0.80)

        // Song 1: 4.0 s total with Outro starting at 2.0 s
        let song1 = Song(
            title: "Song One",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "C",
            sections: [
                SongSection(name: "Chorus", startTime: 0.0, duration: 2.0),
                SongSection(name: "Outro", startTime: 2.0, duration: 2.0)
            ],
            transitionType: .overlap,
            continuePad: false,
            startPadWithSong: false
        )
        // Song 2: 4.0 s total with 2.0 s Count In
        let song2 = Song(
            title: "Song Two",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "C",
            sections: [
                SongSection(name: "Count In", abbreviation: "Co", startTime: 0.0, duration: 2.0),
                SongSection(name: "Verse", startTime: 2.0, duration: 2.0)
            ],
            transitionType: .cueNextSong,
            continuePad: false,
            startPadWithSong: false
        )

        let expectedOverlap = OfflineBounceEngine.nextSongStartOffsetSeconds(from: song1, currentDuration: 4.0, to: song2)
        #expect(abs(expectedOverlap.startOffset - 2.0) < 0.01)
        #expect(expectedOverlap.crossfadeDuration == 0.0)

        engine.currentSetlist = Setlist(name: "Overlap Test Set", songs: [song1, song2])
        engine.songBuffersCache[song1.id] = [(track1, buf1)]
        engine.songBuffersCache[song2.id] = [(track2, buf2)]

        let overlapWav = tempDir.appendingPathComponent("overlap.wav")
        try await OfflineBounceEngine.bounceSessionReference(
            engine: engine,
            includedSongIds: Set([song1.id, song2.id]),
            includeClick: false,
            includeGuide: false,
            format: .wav,
            outputURL: overlapWav,
            progress: { _, _ in }
        )
        let overlapFile = try AVAudioFile(forReading: overlapWav)
        let overlapDuration = Double(overlapFile.length) / overlapFile.fileFormat.sampleRate
        // 4.0 s + 4.0 s overlapped by 2.0 s = 6.0 s total
        #expect(abs(overlapDuration - 6.0) < 0.05)

        // Now test Crossfade: 2 bars of 4/4 at 120 BPM = 4.0 s -> starts at 0.0 s of Song 1
        var xfadeSong1 = song1
        xfadeSong1.transitionType = .crossfade
        let expectedXfade = OfflineBounceEngine.nextSongStartOffsetSeconds(from: xfadeSong1, currentDuration: 4.0, to: song2)
        #expect(abs(expectedXfade.crossfadeDuration - 4.0) < 0.01)
        #expect(abs(expectedXfade.startOffset - 0.0) < 0.01)
    }
}
