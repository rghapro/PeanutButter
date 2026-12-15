import Testing
import Foundation
@testable import PeanutButter
import JellyChartKit

@Suite("Jelly Charts Sync Tests", .serialized)
struct JellyChartsSyncTests {

    @Test("Song and SongPackageMetadata preserve chart and remain backward compatible")
    func songAndMetadataChartCodable() throws {
        let chart = ChordProParser.parse("""
        {title: Amazing Grace}
        {key: G}
        {comment: Verse 1}
        A[G]mazing [C]grace how [G]sweet
        """)

        let song = Song(
            title: "Amazing Grace",
            artist: "John Newton",
            bpm: 72,
            musicalKey: "G",
            transposeSemitones: 2,
            sections: [SongSection(name: "Verse 1", startTime: 0, duration: 16)],
            chart: chart,
            chartPdfData: Data([0x25, 0x50, 0x44, 0x46])
        )

        let encoded = try JSONEncoder().encode(song)
        let decoded = try JSONDecoder().decode(Song.self, from: encoded)
        #expect(decoded.chart == chart)
        #expect(decoded.chartPdfData == Data([0x25, 0x50, 0x44, 0x46]))

        let meta = SongPackageMetadata(
            title: song.title,
            artist: song.artist,
            bpm: song.bpm,
            musicalKey: song.musicalKey,
            sections: song.sections,
            chart: chart,
            chartPdfData: song.chartPdfData
        )
        let metaData = try JSONEncoder().encode(meta)
        let decodedMeta = try JSONDecoder().decode(SongPackageMetadata.self, from: metaData)
        #expect(decodedMeta.chart == chart)
        #expect(decodedMeta.chartPdfData == song.chartPdfData)
    }

    @Test("RemoteControlServer builds Charts setlist response and handles open and passcode-protected hellos")
    @MainActor
    func remoteServerChartsSyncHandshakeAndSetlist() async throws {
        let suiteName = "JellyChartsSyncTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let engine = MultitrackAudioEngine()
        let chart = ChordProParser.parse("{title: Test Song}\n{key: D}\n{comment: Chorus}\n[D]Praise [G]Him")
        let song = Song(
            title: "Test Song",
            artist: "Band",
            bpm: 120,
            musicalKey: "D",
            transposeSemitones: 2,
            sections: [SongSection(name: "Chorus 1", startTime: 0, duration: 16)],
            chart: chart
        )
        engine.currentSetlist = Setlist(name: "Sunday Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        let server = RemoteControlServer(engine: engine, userDefaults: defaults)

        let setlistResp = try #require(server.buildChartsSetlistResponse())
        #expect(setlistResp.protocolVersion == ChartSyncProtocolVersion)
        #expect(setlistResp.setlistName == "Sunday Set")
        #expect(setlistResp.songs.count == 1)
        #expect(setlistResp.songs[0].effectiveKey == "E")
        #expect(setlistResp.songs[0].chartRevisionHash == chart.revisionHash)
        #expect(server.chart(forSongId: song.id) == chart)

        // 1. Open LAN join (default)
        let hello = ChartClientHello(deviceName: "Sam's iPad")
        let openResult = await server.evaluateChartsHelloForTesting(hello)
        #expect(openResult.accepted == true)
        let welcome = try JSONDecoder().decode(ChartServerWelcome.self, from: Data(openResult.responseText.utf8))
        #expect(welcome.protocolVersion == ChartSyncProtocolVersion)
        #expect(welcome.setlistId == engine.currentSetlist.id)

        // 2. Passcode-protected join
        server.isChartsPasscodeRequired = true
        server.setChartsPasscode("4321")

        let missingResult = await server.evaluateChartsHelloForTesting(ChartClientHello(deviceName: "Sam's iPad"))
        #expect(missingResult.accepted == false)
        let missingEvent = try JSONDecoder().decode(ChartSyncEvent.self, from: Data(missingResult.responseText.utf8))
        #expect(missingEvent == .authRequired)

        let badResult = await server.evaluateChartsHelloForTesting(ChartClientHello(deviceName: "Sam's iPad", passcode: "0000"))
        #expect(badResult.accepted == false)
        let badEvent = try JSONDecoder().decode(ChartSyncEvent.self, from: Data(badResult.responseText.utf8))
        #expect(badEvent == .authFailed(locked: false))

        let goodResult = await server.evaluateChartsHelloForTesting(ChartClientHello(deviceName: "Sam's iPad", passcode: "4321"))
        #expect(goodResult.accepted == true)
    }

    @Test("PlaybackFileManager exports .jellyset bundle with charts")
    func exportJellySetlistBundle() throws {
        let chart = ChordProParser.parse("{title: Way Maker}\n{key: E}\n{comment: Chorus}\n[E]Way maker")
        let song = Song(
            title: "Way Maker",
            artist: "Sinach",
            bpm: 68,
            musicalKey: "E",
            sections: [SongSection(name: "Chorus", startTime: 0, duration: 24)],
            chart: chart
        )
        let setlist = Setlist(name: "Wednesday Night", songs: [song])
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).jellyset")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        try PlaybackFileManager.shared.exportJellySetlistBundle(setlist: setlist, to: tmpURL)
        let data = try Data(contentsOf: tmpURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(JellySetlistBundle.self, from: data)
        #expect(bundle.setlistName == "Wednesday Night")
        #expect(bundle.songs.count == 1)
        #expect(bundle.charts[song.id.uuidString] == chart)
    }

    @Test("PlaybackFileManager preserves song chart and skipInJellyCharts across session export and load")
    func sessionExportAndLoadPreservesCharts() throws {
        let chart = ChordProParser.parse("{title: All Hail King Jesus}\n{key: C}\n{comment: Verse 1}\n[C]There was a moment")
        let song = Song(
            title: "All Hail King Jesus",
            artist: "Jeremy Riddle",
            bpm: 74,
            musicalKey: "C",
            sections: [SongSection(name: "Verse 1", startTime: 0, duration: 16)],
            chart: chart,
            skipInJellyCharts: true
        )
        let setlist = Setlist(name: "Sunday Morning", songs: [song])
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb-chart-session-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let sessionURL = tmpDir.appendingPathComponent("Sunday.pbsession", isDirectory: true)
        try PlaybackFileManager.shared.exportSession(
            setlist: setlist,
            currentSongIndex: 0,
            allSongsData: [(song: song, tracks: [], buffers: [:])],
            to: sessionURL,
            asDirectoryPackage: true
        )

        let hydrated = try PlaybackFileManager.shared.loadSessionMetadataFast(from: sessionURL, canonicalFormat: nil)
        #expect(hydrated.setlist.songs.count == 1)
        #expect(hydrated.setlist.songs[0].chart == chart)
        #expect(hydrated.setlist.songs[0].skipInJellyCharts == true)
    }

    @Test
    @MainActor
    func liveChartsEffectiveKeyTracksMidSongKeyChangesAndHandoverSections() {
        let song = Song(
            title: "Modulation Song",
            artist: "Band",
            bpm: 120.0,
            musicalKey: "C",
            transposeSemitones: 2, // base transposed key = D
            sections: [
                SongSection(name: "Verse", startTime: 0.0, audioStartTime: 0.0, duration: 16.0),
                SongSection(name: "Bridge", startTime: 16.0, audioStartTime: 32.0, duration: 16.0)
            ],
            keyChanges: [
                KeyChangeEvent(audioTime: 32.0, targetKey: "D") // +2 global -> E
            ]
        )
        let engine = MultitrackAudioEngine()
        let server = RemoteControlServer()
        engine.currentSong = song

        // Before Bridge (sourceAudioStartTime < 32.0): base transposed key "D"
        #expect(server.liveChartsEffectiveKey(for: song, arrangementTime: 4.0, engine: engine) == "D")
        // Inside Bridge (sourceAudioStartTime == 32.0): modulated "D" + 2 semitones = "E"
        #expect(server.liveChartsEffectiveKey(for: song, arrangementTime: 18.0, engine: engine) == "E")

        // Handover fallback when engine.currentSong is still the outgoing song: maps via song.sections safely
        let otherSong = Song(title: "Outgoing", artist: "Band", bpm: 120.0, musicalKey: "G", sections: [])
        engine.currentSong = otherSong
        #expect(server.liveChartsEffectiveKey(for: song, arrangementTime: 4.0, engine: engine) == "D")
        #expect(server.liveChartsEffectiveKey(for: song, arrangementTime: 18.0, engine: engine) == "E")
    }

    @Test("Remote and Jelly Charts Sync toggles control server lifecycle independently")
    @MainActor
    func independentRemoteAndJellyChartsSyncToggles() async throws {
        let engine = MultitrackAudioEngine()
        let prevRemote = UserDefaults.standard.object(forKey: "Playback_RemoteControlEnabled")
        let prevJelly = UserDefaults.standard.object(forKey: "Playback_JellyChartsSyncEnabled")
        defer {
            engine.setRemoteControlEnabled(false)
            engine.setJellyChartsSyncEnabled(false)
            if let prevRemote {
                UserDefaults.standard.set(prevRemote, forKey: "Playback_RemoteControlEnabled")
            } else {
                UserDefaults.standard.removeObject(forKey: "Playback_RemoteControlEnabled")
            }
            if let prevJelly {
                UserDefaults.standard.set(prevJelly, forKey: "Playback_JellyChartsSyncEnabled")
            } else {
                UserDefaults.standard.removeObject(forKey: "Playback_JellyChartsSyncEnabled")
            }
        }

        engine.setRemoteControlEnabled(false)
        engine.setJellyChartsSyncEnabled(false)
        #expect(!engine.remoteServer.isRunning)
        #expect(!engine.remoteServer.isRemoteFeatureEnabled)
        #expect(!engine.remoteServer.isChartsSyncEnabled)

        engine.setJellyChartsSyncEnabled(true)
        for _ in 0..<50 where !engine.remoteServer.isRunning {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(engine.remoteServer.isRunning)
        #expect(!engine.remoteServer.isRemoteFeatureEnabled)
        #expect(engine.remoteServer.isChartsSyncEnabled)

        engine.setRemoteControlEnabled(true)
        #expect(engine.remoteServer.isRunning)
        #expect(engine.remoteServer.isRemoteFeatureEnabled)
        #expect(engine.remoteServer.isChartsSyncEnabled)

        engine.setJellyChartsSyncEnabled(false)
        #expect(engine.remoteServer.isRunning)
        #expect(engine.remoteServer.isRemoteFeatureEnabled)
        #expect(!engine.remoteServer.isChartsSyncEnabled)

        engine.setRemoteControlEnabled(false)
        #expect(!engine.remoteServer.isRunning)
        #expect(!engine.remoteServer.isRemoteFeatureEnabled)
        #expect(!engine.remoteServer.isChartsSyncEnabled)
    }
}
