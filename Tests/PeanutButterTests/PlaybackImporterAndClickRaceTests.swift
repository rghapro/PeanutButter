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

    @Test
    func libraryMatchingDisambiguatesSameTitleAndPrefersCloudAndContentKey() {
        let importer = PlaybackImporter.shared

        let elevationLive = LibrarySongCandidate(
            url: URL(fileURLWithPath: "/tmp/cloud/Graves Into Gardens (Live).pbsong"),
            title: "Graves Into Gardens (Live)",
            artist: "Elevation Worship",
            bpm: 70.0,
            originalBPM: 70.0,
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8,
            musicalKey: "B",
            source: .cloud,
            isDownloaded: true,
            playbackContentKey: nil
        )
        let brandonStudio = LibrarySongCandidate(
            url: URL(fileURLWithPath: "/tmp/cloud/Graves Into Gardens.pbsong"),
            title: "Graves Into Gardens",
            artist: "Brandon Lake",
            bpm: 72.0,
            originalBPM: 72.0,
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8,
            musicalKey: "B",
            source: .cloud,
            isDownloaded: true,
            playbackContentKey: nil
        )
        let localDuplicate = LibrarySongCandidate(
            url: URL(fileURLWithPath: "/tmp/local/Graves Into Gardens (Live).pbsong"),
            title: "Graves Into Gardens (Live)",
            artist: "Elevation Worship",
            bpm: 70.0,
            originalBPM: 70.0,
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8,
            musicalKey: "B",
            source: .local,
            isDownloaded: true,
            playbackContentKey: nil
        )

        // 1. Different artist with same title should cleanly pick the matching artist & prefer Cloud over identical Local
        let playbackElevation = PlaybackUniqueSong(
            id: "1:1001",
            representativeSongPK: 1,
            title: "Graves Into Gardens (Live)",
            artist: "Elevation Worship",
            contentId: 1001,
            contentTypeId: 1,
            bpm: 70.0,
            musicalKey: "C", // transposed in setlist
            artworkData: nil,
            tracks: [],
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8
        )
        let match1 = importer.matchLibrarySongs(
            for: [playbackElevation],
            candidates: [localDuplicate, brandonStudio, elevationLive],
            fallbackFolderRoot: nil
        )
        #expect(match1.count == 1)
        #expect(match1[0].libraryMatchConfidence == .high)
        #expect(match1[0].matchedLibrarySong?.url == elevationLive.url)

        // 2. Two close versions by same artist (e.g. Live 70 BPM vs Acoustic 70 BPM) should flag ambiguous instead of guessing
        let acousticVersion = LibrarySongCandidate(
            url: URL(fileURLWithPath: "/tmp/cloud/Praise (Acoustic).pbsong"),
            title: "Praise (Acoustic)",
            artist: "Elevation Worship",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            source: .cloud
        )
        let liveVersion = LibrarySongCandidate(
            url: URL(fileURLWithPath: "/tmp/cloud/Praise (Live).pbsong"),
            title: "Praise (Live)",
            artist: "Elevation Worship",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            source: .cloud
        )
        let genericPraise = PlaybackUniqueSong(
            id: "1:2002",
            representativeSongPK: 2,
            title: "Praise",
            artist: "Elevation Worship",
            contentId: 2002,
            contentTypeId: 1,
            bpm: 127.0,
            musicalKey: "A",
            artworkData: nil,
            tracks: []
        )
        let match2 = importer.matchLibrarySongs(
            for: [genericPraise],
            candidates: [acousticVersion, liveVersion],
            fallbackFolderRoot: nil
        )
        #expect(match2.count == 1)
        #expect(match2[0].libraryMatchConfidence == .ambiguous)
        #expect(match2[0].matchedLibrarySong == nil)
        #expect(match2[0].libraryCandidates.count == 2)

        // 3. Exact playbackContentKey wins even if title was renamed
        let renamedLinked = LibrarySongCandidate(
            url: URL(fileURLWithPath: "/tmp/cloud/Custom Renamed Praise.pbsong"),
            title: "Custom Renamed Praise",
            artist: "Elevation Worship",
            bpm: 127.0,
            originalBPM: 127.0,
            musicalKey: "A",
            source: .cloud,
            playbackContentKey: "1:2002"
        )
        let match3 = importer.matchLibrarySongs(
            for: [genericPraise],
            candidates: [acousticVersion, liveVersion, renamedLinked],
            fallbackFolderRoot: nil
        )
        #expect(match3[0].libraryMatchConfidence == .high)
        #expect(match3[0].matchedLibrarySong?.url == renamedLinked.url)
    }

    @Test
    func buildSongFromLibraryMatchAppliesOptionAMerge() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_lib_merge_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000) else {
            Issue.record("Failed to allocate buffer")
            return
        }
        buf.frameLength = 48000

        let track = StemTrack(name: "Keys", role: .stem, volume: 0.72, isMuted: false)
        let section = SongSection(name: "Chorus", abbreviation: "C", startTime: 0.0, duration: 4.0)
        let midiCue = MIDICue(time: 1.0, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 127)
        let baseSong = Song(
            title: "Goodness of God",
            artist: "Bethel Music",
            bpm: 72.0,
            originalBPM: 72.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            sections: [section],
            midiCues: [midiCue]
        )

        let songPkgURL = tempDir.appendingPathComponent("Goodness of God.pbsong", isDirectory: true)
        try PlaybackFileManager.shared.exportSongPackage(
            song: baseSong,
            tracks: [track],
            buffers: [track.id: buf],
            to: songPkgURL,
            asDirectoryPackage: true
        )

        let candidate = LibrarySongCandidate(
            url: songPkgURL,
            title: baseSong.title,
            artist: baseSong.artist,
            bpm: baseSong.bpm,
            originalBPM: baseSong.originalBPM,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            source: .cloud,
            isDownloaded: true
        )

        let merged = try PlaybackImporter.shared.buildSongFromLibraryMatch(
            libraryCandidate: candidate,
            targetKey: "D",
            targetBPM: 76.0,
            contentKey: "1:9999",
            transitionType: .autoLink,
            continuePad: true
        )

        #expect(merged.song.title == "Goodness of God")
        #expect(merged.song.musicalKey == "C")
        #expect(merged.song.transposeSemitones == 2)
        #expect(merged.song.transitionType == .autoLink)
        #expect(merged.song.continuePad == false)
        #expect(abs(merged.song.bpm - 76.0) < 0.01)
        #expect(abs(merged.song.originalBPM - 72.0) < 0.01)
        #expect(merged.song.sections.count == 1)
        #expect(merged.song.midiCues.count == 1)
        #expect(merged.song.playbackContentKey == "1:9999")
        #expect(merged.tracks.count == 1)
        #expect(merged.buffers[merged.tracks[0].id]?.frameLength == 48000)
    }

    @Test
    func resolveOriginalAudioKeyPrefersLocalWavFolderKeyOverPlaybackM4A() {
        let keyMap: [Int64: String] = [1: "D", 2: "Eb"]
        let wavURL = URL(fileURLWithPath: "/tmp/O Come All Ye Faithful (His Name Shall Be)-Hope Has a Name-Eb-76.00bpm/MultiTracks/Piano.wav")
        let cachedM4AURL = URL(fileURLWithPath: "/tmp/PlaybackCache/piano.m4a")
        let slot = PlaybackTrackSlot(
            pk: 101,
            title: "Piano",
            abbreviation: "PNO",
            volume: 0.8,
            isMuted: false,
            isClickOrGuide: false,
            filename: "piano.m4a",
            orderBy: 1,
            partId: 1,
            storedUUID: "u-1",
            localM4AURL: cachedM4AURL
        )

        let resolved = PlaybackImporter.resolveOriginalAudioKey(
            trackSlots: [slot],
            trackFileMatches: [101: wavURL],
            matchedFolderURL: wavURL.deletingLastPathComponent(),
            origKeyId: 1,
            officialKeyId: 2,
            keyId: 1,
            keyMap: keyMap
        )

        #expect(resolved == "Eb")
        #expect(PlaybackImporter.shared.computeSemitoneDelta(from: resolved, to: "D") == -1)
    }

    @Test
    func resolveOriginalAudioKeyUsesOfficialKeyWhenMatchedLocalWavFolderHasNoKey() {
        let keyMap: [Int64: String] = [1: "D", 2: "Eb"]
        let wavURL = URL(fileURLWithPath: "/tmp/My Song/Stems/Piano.wav")
        let cachedM4AURL = URL(fileURLWithPath: "/tmp/PlaybackCache/piano.m4a")
        let slot = PlaybackTrackSlot(
            pk: 102,
            title: "Piano",
            abbreviation: "PNO",
            volume: 0.8,
            isMuted: false,
            isClickOrGuide: false,
            filename: "piano.m4a",
            orderBy: 1,
            partId: 1,
            storedUUID: "u-2",
            localM4AURL: cachedM4AURL
        )

        let resolved = PlaybackImporter.resolveOriginalAudioKey(
            trackSlots: [slot],
            trackFileMatches: [102: wavURL],
            matchedFolderURL: wavURL.deletingLastPathComponent(),
            origKeyId: 1,
            officialKeyId: 2,
            keyId: 1,
            keyMap: keyMap
        )

        #expect(resolved == "Eb")
    }

    @Test
    func resolveOriginalAudioKeyRespectsMatchedLocalWavFolderKeyOverOfficialKey() {
        let keyMap: [Int64: String] = [1: "D", 2: "Eb"]
        let wavURL = URL(fileURLWithPath: "/tmp/Song-Album-D-76.00bpm/MultiTracks/Piano.wav")
        let slot = PlaybackTrackSlot(
            pk: 103,
            title: "Piano",
            abbreviation: "PNO",
            volume: 0.8,
            isMuted: false,
            isClickOrGuide: false,
            filename: "piano.m4a",
            orderBy: 1,
            partId: 1,
            storedUUID: "u-3",
            localM4AURL: nil
        )

        let resolved = PlaybackImporter.resolveOriginalAudioKey(
            trackSlots: [slot],
            trackFileMatches: [103: wavURL],
            matchedFolderURL: wavURL.deletingLastPathComponent(),
            origKeyId: 1,
            officialKeyId: 2,
            keyId: 1,
            keyMap: keyMap
        )

        #expect(resolved == "D")
    }

    @Test
    func resolveOriginalAudioKeyUsesOriginalKeyIdForPurePlaybackM4AImport() {
        let keyMap: [Int64: String] = [1: "D", 2: "Eb"]
        let cachedM4AURL = URL(fileURLWithPath: "/tmp/PlaybackCache/piano.m4a")
        let slot = PlaybackTrackSlot(
            pk: 104,
            title: "Piano",
            abbreviation: "PNO",
            volume: 0.8,
            isMuted: false,
            isClickOrGuide: false,
            filename: "piano.m4a",
            orderBy: 1,
            partId: 1,
            storedUUID: "u-4",
            localM4AURL: cachedM4AURL
        )

        let resolved = PlaybackImporter.resolveOriginalAudioKey(
            trackSlots: [slot],
            trackFileMatches: nil,
            matchedFolderURL: nil,
            origKeyId: 1,
            officialKeyId: 2,
            keyId: 1,
            keyMap: keyMap
        )

        #expect(resolved == "D")
    }

    @Test
    @MainActor
    func bounceSessionReferenceIgnoreMixAndAutomationResetsMixWhileKeepingExcludedTracksExcluded() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PBIgnoreMixBounceTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        let sr = engine.getCanonicalProcessingFormat().sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let frameCount = AVAudioFrameCount(0.5 * sr)

        func constantBuffer(_ value: Float) throws -> AVAudioPCMBuffer {
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
            buf.frameLength = frameCount
            let ch = try #require(buf.floatChannelData)
            for i in 0..<Int(frameCount) {
                ch[0][i] = value
                ch[1][i] = value
            }
            return buf
        }

        let bufA = try constantBuffer(0.25)
        let bufExcluded = try constantBuffer(0.30)
        let bufClick = try constantBuffer(0.20)

        let trackA = StemTrack(name: "Drums", role: .stem, volume: 0.10, pan: -1.0, isMuted: true, isIncluded: true)
        trackA.assignedBusName = "Drums"
        let trackExcluded = StemTrack(name: "Demo Vocal", role: .stem, volume: 0.80, pan: 0.0, isMuted: false, isIncluded: false)
        trackExcluded.assignedBusName = "Vocals"
        let trackClick = StemTrack(name: "Click", role: .click, volume: 0.80, pan: 0.0, isMuted: false, isIncluded: true)

        let drumsBus = AudioBus(name: "Drums", volume: 0.20, isMuted: true, isMono: true)
        let vocalsBus = AudioBus(name: "Vocals", volume: 0.80, isMuted: false)
        engine.busses = [drumsBus, vocalsBus]

        let sec = SongSection(name: "Verse", startTime: 0.0, duration: 0.5)
        let muteAuto = AutomationPoint(
            time: 0.1,
            name: "Mute A",
            sectionId: sec.id,
            trackFaders: [trackA.id: 0.05],
            trackMutes: [trackA.id: true],
            busMutes: ["Drums": true]
        )
        let song = Song(
            title: "Clean Mix Song",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "C",
            sections: [sec],
            automationPoints: [muteAuto],
            transitionType: .cueNextSong,
            continuePad: false,
            startPadWithSong: false
        )

        engine.currentSetlist = Setlist(name: "Clean Mix Set", songs: [song])
        engine.songBuffersCache[song.id] = [(trackA, bufA), (trackExcluded, bufExcluded), (trackClick, bufClick)]

        let cleanURL = tempDir.appendingPathComponent("clean.wav")
        try await OfflineBounceEngine.bounceSessionReference(
            engine: engine,
            includedSongIds: Set([song.id]),
            includeClick: false,
            includeGuide: false,
            ignoreMixAndAutomation: true,
            format: .wav,
            outputURL: cleanURL,
            progress: { _, _ in }
        )

        let cleanFile = try AVAudioFile(forReading: cleanURL)
        let cleanRead = try #require(AVAudioPCMBuffer(pcmFormat: cleanFile.processingFormat, frameCapacity: AVAudioFrameCount(cleanFile.length)))
        try cleanFile.read(into: cleanRead)
        let cleanCh = try #require(cleanRead.floatChannelData)
        let midIdx = Int(0.25 * sr)
        // Only Track A should be present at unity (0.25) centered (L == R); excluded track and click remain silent.
        #expect(abs(cleanCh[0][midIdx] - 0.25) < 0.005)
        #expect(abs(cleanCh[1][midIdx] - 0.25) < 0.005)

        let normalURL = tempDir.appendingPathComponent("normal.wav")
        try await OfflineBounceEngine.bounceSessionReference(
            engine: engine,
            includedSongIds: Set([song.id]),
            includeClick: false,
            includeGuide: false,
            ignoreMixAndAutomation: false,
            format: .wav,
            outputURL: normalURL,
            progress: { _, _ in }
        )

        let normalFile = try AVAudioFile(forReading: normalURL)
        let normalRead = try #require(AVAudioPCMBuffer(pcmFormat: normalFile.processingFormat, frameCapacity: AVAudioFrameCount(normalFile.length)))
        try normalFile.read(into: normalRead)
        let normalCh = try #require(normalRead.floatChannelData)
        #expect(abs(normalCh[0][midIdx]) < 0.0005)
        #expect(abs(normalCh[1][midIdx]) < 0.0005)
    }

    @Test
    @MainActor
    func bounceSessionReferenceNormalModeAppliesBusAutomationAndSparseCueCarryForward() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PBBusAutoSparseTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        let sr = engine.getCanonicalProcessingFormat().sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let frameCount = AVAudioFrameCount(0.8 * sr)

        func constantBuffer(_ value: Float) throws -> AVAudioPCMBuffer {
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
            buf.frameLength = frameCount
            let ch = try #require(buf.floatChannelData)
            for i in 0..<Int(frameCount) {
                ch[0][i] = value
                ch[1][i] = value
            }
            return buf
        }

        let bufKeys = try constantBuffer(0.20)
        let bufDrums = try constantBuffer(0.30)

        let trackA = StemTrack(name: "Keys", role: .stem, volume: 0.80, pan: 0.0, isMuted: false, isIncluded: true)
        trackA.assignedBusName = "Keys"
        let trackB = StemTrack(name: "Drums", role: .stem, volume: 0.80, pan: 0.0, isMuted: false, isIncluded: true)
        trackB.assignedBusName = "Drums"

        engine.busses = [
            AudioBus(name: "Keys", volume: 0.80, isMuted: false),
            AudioBus(name: "Drums", volume: 0.80, isMuted: false)
        ]

        let sec = SongSection(name: "Verse", startTime: 0.0, duration: 0.8)
        let cue1 = AutomationPoint(
            time: 0.25,
            name: "Mute Keys Track",
            sectionId: sec.id,
            trackMutes: [trackA.id: true]
        )
        let cue2 = AutomationPoint(
            time: 0.50,
            name: "Mute Drums Bus",
            sectionId: sec.id,
            busMutes: ["Drums": true]
        )
        let song = Song(
            title: "Bus Auto Sparse Song",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "C",
            sections: [sec],
            automationPoints: [cue1, cue2],
            transitionType: .cueNextSong,
            continuePad: false,
            startPadWithSong: false
        )

        engine.currentSetlist = Setlist(name: "Bus Auto Set", songs: [song])
        engine.songBuffersCache[song.id] = [(trackA, bufKeys), (trackB, bufDrums)]

        let outURL = tempDir.appendingPathComponent("sparse.wav")
        try await OfflineBounceEngine.bounceSessionReference(
            engine: engine,
            includedSongIds: Set([song.id]),
            includeClick: false,
            includeGuide: false,
            ignoreMixAndAutomation: false,
            format: .wav,
            outputURL: outURL,
            progress: { _, _ in }
        )

        let file = try AVAudioFile(forReading: outURL)
        let readBuf = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: readBuf)
        let ch = try #require(readBuf.floatChannelData)

        let idxBefore = Int(0.12 * sr)
        let idxAfterCue1 = Int(0.38 * sr)
        let idxAfterCue2 = Int(0.65 * sr)

        // [0.05..0.20]: Track A (0.20) + Track B (0.30) = 0.50
        #expect(abs(ch[0][idxBefore] - 0.50) < 0.005)
        // [0.30..0.45]: Track A muted, only Track B (0.30)
        #expect(abs(ch[0][idxAfterCue1] - 0.30) < 0.005)
        // [0.55..0.75]: Track A stays muted (carry-forward) AND Drums bus muted -> silent
        #expect(abs(ch[0][idxAfterCue2]) < 0.0005)
    }

    @Test
    @MainActor
    func bounceSessionReferenceNormalModeSkipsTrimmedOutAndOrphanedAutomationCues() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PBTrimmedOrphanAutoTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        let sr = engine.getCanonicalProcessingFormat().sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let frameCount = AVAudioFrameCount(1.0 * sr)

        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buf.frameLength = frameCount
        let srcCh = try #require(buf.floatChannelData)
        for i in 0..<Int(frameCount) {
            srcCh[0][i] = 0.25
            srcCh[1][i] = 0.25
        }

        let trackA = StemTrack(name: "Keys", role: .stem, volume: 0.80, pan: 0.0, isMuted: false, isIncluded: true)
        trackA.assignedBusName = "Keys"
        engine.busses = [AudioBus(name: "Keys", volume: 0.80, isMuted: false)]

        let sec = SongSection(
            name: "Verse",
            startTime: 0.0,
            duration: 1.0,
            originalDuration: 2.0,
            leadingTrimDuration: 0.5,
            trailingTrimDuration: 0.5
        )
        let trimmedLeadCue = AutomationPoint(
            time: -0.25,
            name: "Trimmed Lead Mute",
            sectionId: sec.id,
            trackMutes: [trackA.id: true]
        )
        let orphanedCue = AutomationPoint(
            time: 0.10,
            name: "Orphaned Section Mute",
            sectionId: UUID(),
            trackMutes: [trackA.id: true]
        )
        let song = Song(
            title: "Trimmed Auto Song",
            artist: "Artist",
            bpm: 120.0,
            musicalKey: "C",
            sections: [sec],
            automationPoints: [trimmedLeadCue, orphanedCue],
            transitionType: .cueNextSong,
            continuePad: false,
            startPadWithSong: false
        )

        #expect(OfflineBounceEngine.activeAutomationPoints(for: song).isEmpty)

        engine.currentSetlist = Setlist(name: "Trimmed Auto Set", songs: [song])
        engine.songBuffersCache[song.id] = [(trackA, buf)]

        let outURL = tempDir.appendingPathComponent("trimmed.wav")
        try await OfflineBounceEngine.bounceSessionReference(
            engine: engine,
            includedSongIds: Set([song.id]),
            includeClick: false,
            includeGuide: false,
            ignoreMixAndAutomation: false,
            format: .wav,
            outputURL: outURL,
            progress: { _, _ in }
        )

        let file = try AVAudioFile(forReading: outURL)
        let readBuf = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: readBuf)
        let ch = try #require(readBuf.floatChannelData)
        // Both cues were skipped, so Track A stays at 0.25 throughout.
        #expect(abs(ch[0][Int(0.25 * sr)] - 0.25) < 0.005)
        #expect(abs(ch[0][Int(0.75 * sr)] - 0.25) < 0.005)
    }

    @Test
    func linkOrCopyFileSucceedsWhenCalledTwiceOnSameHardlinkedDestination() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
            .appendingPathComponent("PBLinkOrCopySameInode-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let src = tempDir.appendingPathComponent("source.m4a")
        let dst = tempDir.appendingPathComponent("dest.m4a")
        let payload = Data(repeating: 0x42, count: 4096)
        try payload.write(to: src)

        try PlaybackFileManager.shared.linkOrCopyFile(from: src, to: dst)
        // Second call hits the same inode (APFS replaceItemAt would previously throw EINVAL / Cocoa 512).
        try PlaybackFileManager.shared.linkOrCopyFile(from: src, to: dst)

        #expect(fm.fileExists(atPath: dst.path))
        let readBack = try Data(contentsOf: dst)
        #expect(readBack == payload)
    }

    @Test
    func playbackUniqueSongHasCompletePlaybackAudioIgnoresClickAndGuidePlaceholders() {
        let drumsURL = URL(fileURLWithPath: "/tmp/PlaybackCache/drums.m4a")
        let keysURL = URL(fileURLWithPath: "/tmp/PlaybackCache/keys.m4a")
        let tracks: [PlaybackTrackSlot] = [
            PlaybackTrackSlot(pk: 1, title: "Click", abbreviation: "CLK", volume: 0.8, isMuted: false, isClickOrGuide: true, filename: "silence-long.m4a", orderBy: 0, partId: 44, storedUUID: "u1", localM4AURL: nil),
            PlaybackTrackSlot(pk: 2, title: "Guide", abbreviation: "GDE", volume: 0.8, isMuted: false, isClickOrGuide: true, filename: "", orderBy: 1, partId: 51, storedUUID: "u2", localM4AURL: nil),
            PlaybackTrackSlot(pk: 3, title: "Drums", abbreviation: "DRM", volume: 0.8, isMuted: false, isClickOrGuide: false, filename: "drums.m4a", orderBy: 2, partId: 1, storedUUID: "u3", localM4AURL: drumsURL),
            PlaybackTrackSlot(pk: 4, title: "Keys", abbreviation: "KEY", volume: 0.8, isMuted: false, isClickOrGuide: false, filename: "keys.m4a", orderBy: 3, partId: 2, storedUUID: "u4", localM4AURL: keysURL)
        ]
        let song = PlaybackUniqueSong(
            id: "song-complete",
            representativeSongPK: 10,
            title: "You Deserve It All",
            artist: "Josh Baldwin",
            contentId: 100,
            contentTypeId: 1,
            bpm: 70,
            musicalKey: "C",
            artworkData: nil,
            tracks: tracks
        )

        #expect(song.embeddedM4ACount == 2)
        #expect(song.missingMusicalAudioCount == 0)
        #expect(song.hasCompletePlaybackAudio == true)

        let match = PlaybackSongMatch(song: song, matchedFolderURL: nil, trackFileMatches: [:], availableAudioFiles: [])
        #expect(match.isAudioSatisfied == true)
    }

    @Test
    func playbackUniqueSongDetectsPartialPlaybackAudioWhenMusicalStemMissing() {
        let drumsURL = URL(fileURLWithPath: "/tmp/PlaybackCache/drums.m4a")
        let keysURL = URL(fileURLWithPath: "/tmp/PlaybackCache/keys.m4a")
        let partialTracks: [PlaybackTrackSlot] = [
            PlaybackTrackSlot(pk: 1, title: "Drums", abbreviation: "DRM", volume: 0.8, isMuted: false, isClickOrGuide: false, filename: "drums.m4a", orderBy: 0, partId: 1, storedUUID: "u1", localM4AURL: drumsURL),
            PlaybackTrackSlot(pk: 2, title: "Keys", abbreviation: "KEY", volume: 0.8, isMuted: false, isClickOrGuide: false, filename: "keys.m4a", orderBy: 1, partId: 2, storedUUID: "u2", localM4AURL: keysURL),
            PlaybackTrackSlot(pk: 3, title: "EG 3", abbreviation: "EG3", volume: 0.8, isMuted: false, isClickOrGuide: false, filename: "", orderBy: 2, partId: 3, storedUUID: "u3", localM4AURL: nil)
        ]
        let partialSong = PlaybackUniqueSong(
            id: "song-partial",
            representativeSongPK: 11,
            title: "Praise",
            artist: "Elevation Worship",
            contentId: 101,
            contentTypeId: 1,
            bpm: 127,
            musicalKey: "A",
            artworkData: nil,
            tracks: partialTracks
        )

        #expect(partialSong.embeddedM4ACount == 2)
        #expect(partialSong.missingMusicalAudioCount == 1)
        #expect(partialSong.hasCompletePlaybackAudio == false)
        let partialMatch = PlaybackSongMatch(song: partialSong, matchedFolderURL: nil, trackFileMatches: [:], availableAudioFiles: [])
        #expect(partialMatch.isAudioSatisfied == false)

        let emptySong = PlaybackUniqueSong(
            id: "song-empty",
            representativeSongPK: 12,
            title: "Holy Forever",
            artist: "Chris Tomlin",
            contentId: 102,
            contentTypeId: 1,
            bpm: 72,
            musicalKey: "Db",
            artworkData: nil,
            tracks: []
        )
        #expect(emptySong.hasCompletePlaybackAudio == false)
        let emptyMatch = PlaybackSongMatch(song: emptySong, matchedFolderURL: nil, trackFileMatches: [:], availableAudioFiles: [])
        #expect(emptyMatch.isAudioSatisfied == false)
    }
}
