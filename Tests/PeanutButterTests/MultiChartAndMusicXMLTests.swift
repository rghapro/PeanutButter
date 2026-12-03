import Foundation
import Testing
import JellyChartKit
@testable import PeanutButter

@Suite("Multi-Chart & MusicXML Tests")
struct MultiChartAndMusicXMLTests {

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func sampleMusicXML() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <score-partwise version="4.0">
          <part-list>
            <score-part id="P1"><part-name>Piano</part-name></score-part>
            <score-part id="P2"><part-name>Lead Vocal</part-name></score-part>
          </part-list>
          <part id="P1">
            <measure number="0" implicit="yes">
              <attributes><key><fifths>4</fifths><mode>major</mode></key></attributes>
            </measure>
            <measure number="1">
              <direction><direction-type><rehearsal>Intro</rehearsal></direction-type></direction>
            </measure>
            <measure number="4"/>
            <measure number="5">
              <direction><direction-type><rehearsal>Verse 1</rehearsal></direction-type></direction>
            </measure>
            <measure number="12a">
              <direction><direction-type><rehearsal>Chorus</rehearsal></direction-type></direction>
            </measure>
            <measure number="16"/>
          </part>
        </score-partwise>
        """
    }

    @Test
    func musicXMLImporterParsesScorePartsPickupsKeysRehearsalsAndMxl() throws {
        let tempDir = try makeTempDir("MusicXMLImporterTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let xmlString = sampleMusicXML()
        let xmlURL = tempDir.appendingPathComponent("Test Score.musicxml")
        try Data(xmlString.utf8).write(to: xmlURL, options: .atomic)

        let direct = try MusicXMLImporter.importFile(at: xmlURL)
        #expect(direct.filename == "Test Score.musicxml")
        #expect(direct.partNames == ["Piano", "Lead Vocal"])
        #expect(direct.detectedBaseKey == "E")
        #expect(direct.totalMeasures == 16)
        #expect(direct.rehearsalMarks.count == 3)
        #expect(direct.rehearsalMarks[0] == MusicXMLRehearsalMark(measure: 1, label: "Intro"))
        #expect(direct.rehearsalMarks[1] == MusicXMLRehearsalMark(measure: 5, label: "Verse 1"))
        #expect(direct.rehearsalMarks[2] == MusicXMLRehearsalMark(measure: 12, label: "Chorus"))

        // Also test .mxl archive extraction via META-INF/container.xml
        let mxlSourceDir = tempDir.appendingPathComponent("mxl_src", isDirectory: true)
        let metaInf = mxlSourceDir.appendingPathComponent("META-INF", isDirectory: true)
        try FileManager.default.createDirectory(at: metaInf, withIntermediateDirectories: true)
        let containerXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container>
          <rootfiles>
            <rootfile full-path="score/main_score.musicxml" media-type="application/vnd.recordare.musicxml+xml"/>
          </rootfiles>
        </container>
        """
        try Data(containerXML.utf8).write(to: metaInf.appendingPathComponent("container.xml"), options: .atomic)
        let scoreSubdir = mxlSourceDir.appendingPathComponent("score", isDirectory: true)
        try FileManager.default.createDirectory(at: scoreSubdir, withIntermediateDirectories: true)
        try Data(xmlString.utf8).write(to: scoreSubdir.appendingPathComponent("main_score.musicxml"), options: .atomic)

        let mxlURL = tempDir.appendingPathComponent("Compressed Score.mxl")
        let zipProc = Process()
        zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProc.currentDirectoryURL = mxlSourceDir
        zipProc.arguments = ["-qr", mxlURL.path, "META-INF", "score"]
        try zipProc.run()
        zipProc.waitUntilExit()
        #expect(zipProc.terminationStatus == 0)

        let fromMxl = try MusicXMLImporter.importFile(at: mxlURL)
        #expect(fromMxl.filename == "Compressed Score.musicxml")
        #expect(fromMxl.partNames == ["Piano", "Lead Vocal"])
        #expect(fromMxl.totalMeasures == 16)
        #expect(fromMxl.detectedBaseKey == "E")

        // Verify rehearsal matching + shared measure range support for repeated sections
        let introSec = SongSection(name: "Intro", abbreviation: "I", startTime: 0, duration: 8, startMeasure: 1, measureCount: 4)
        let verseSec = SongSection(name: "Verse 1", abbreviation: "V1", startTime: 8, duration: 14, startMeasure: 5, measureCount: 7)
        let chorus1Sec = SongSection(name: "Chorus", abbreviation: "C", startTime: 22, duration: 8, startMeasure: 12, measureCount: 5)
        let anchors = MusicXMLImporter.suggestedSectionAnchors(
            rehearsalMarks: direct.rehearsalMarks,
            totalMeasures: direct.totalMeasures,
            arrangementSections: [introSec, verseSec, chorus1Sec]
        )
        #expect(anchors.count == 3)
        #expect(anchors[0].startMeasure == 1 && anchors[0].endMeasure == 4)
        #expect(anchors[1].startMeasure == 5 && anchors[1].endMeasure == 11)
        #expect(anchors[2].startMeasure == 12 && anchors[2].endMeasure == 16)

        let fromSongMeasures = MusicXMLImporter.anchorsFromSongMeasures(
            arrangementSections: [introSec, verseSec, chorus1Sec],
            totalMeasures: 16
        )
        #expect(fromSongMeasures.count == 3)
        #expect(fromSongMeasures[0].startMeasure == 1 && fromSongMeasures[0].endMeasure == 4)
    }

    @Test
    func songChartVariantBridgingAndPackageSidecarRoundTrip() throws {
        let tempDir = try makeTempDir("SongChartVariantTests")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Legacy Song auto-migration on Codable decode
        var legacyChart = SongChart(title: "Legacy", artist: "Band", baseKey: "G", sourceFormat: .structured, sections: [])
        legacyChart.refreshRevisionHash()
        let legacySong = Song(id: UUID(), title: "Legacy", artist: "Band", bpm: 120, musicalKey: "G", chart: legacyChart)
        #expect(legacySong.chartVariants.count == 1)
        #expect(legacySong.chartVariants[0].isDefault == true)
        #expect(legacySong.chartVariants[0].instrumentRole == .chordChart)

        let encodedLegacy = try JSONEncoder().encode(legacySong)
        let decodedLegacy = try JSONDecoder().decode(Song.self, from: encodedLegacy)
        #expect(decodedLegacy.chartVariants.count == 1)
        #expect(decodedLegacy.chart?.title == "Legacy")

        // 2. Multi-variant .pbsong package sidecar round-trip
        let v1Id = UUID()
        let v2Id = UUID()
        let v3Id = UUID()
        let xmlData = Data(sampleMusicXML().utf8)
        let pdfData = Data("%PDF-1.4\n%multi\n".utf8)

        let c1 = SongChart(id: v1Id, title: "Multi Song", artist: "Band", baseKey: "E", sourceFormat: .structured, sections: [ChartSection(name: "Chorus", abbreviation: "C")])
        let c2 = SongChart(id: v2Id, title: "Multi Song", artist: "Band", baseKey: "E", sourceFormat: .pdf, sections: [], pdfFilename: "Lead.pdf")
        let c3 = SongChart(
            id: v3Id,
            title: "Multi Song",
            artist: "Band",
            baseKey: "E",
            sourceFormat: .musicXml,
            musicXmlFilename: "Piano.musicxml",
            musicXmlSectionAnchors: [MusicXmlSectionAnchor(arrangementSectionName: "Chorus", startMeasure: 12, endMeasure: 16)]
        )

        let multiSong = Song(
            id: UUID(),
            title: "Multi Song",
            artist: "Band",
            bpm: 120,
            musicalKey: "E",
            chartVariants: [
                SongChartVariant(id: v1Id, name: "Chord Chart", instrumentRole: .chordChart, chart: c1, isDefault: false),
                SongChartVariant(id: v2Id, name: "Lead Sheet", instrumentRole: .leadSheet, chart: c2, pdfData: pdfData, isDefault: false),
                SongChartVariant(id: v3Id, name: "Piano Score", instrumentRole: .piano, chart: c3, musicXmlData: xmlData, partNames: ["Piano"], isDefault: true)
            ]
        )
        #expect(multiSong.chart?.sourceFormat == .musicXml)

        let pbsongURL = tempDir.appendingPathComponent("Multi Song.pbsong", isDirectory: true)
        try PlaybackFileManager.shared.exportSongPackage(song: multiSong, tracks: [], buffers: [:], to: pbsongURL, asDirectoryPackage: true)

        let hydrated = try PlaybackFileManager.shared.loadSongMetadataFast(from: pbsongURL, canonicalFormat: nil)
        if let cleanup = hydrated.cleanupFolder {
            try? FileManager.default.removeItem(at: cleanup)
        }
        #expect(hydrated.song.chartVariants.count == 3)
        let restoredPiano = try #require(hydrated.song.chartVariants.first(where: { $0.id == v3Id }))
        #expect(restoredPiano.isDefault == true)
        #expect(restoredPiano.instrumentRole == .piano)
        #expect(restoredPiano.musicXmlData == xmlData)
        #expect(restoredPiano.partNames == ["Piano"])
        #expect(restoredPiano.chart.musicXmlSectionAnchors.count == 1)
        let restoredPdf = try #require(hydrated.song.chartVariants.first(where: { $0.id == v2Id }))
        #expect(restoredPdf.pdfData == pdfData)

        // 3. Multi-variant .pbsession round-trip
        let setlist = Setlist(id: UUID(), name: "Multi Set", songs: [multiSong])
        let pbsessionURL = tempDir.appendingPathComponent("Multi Set.pbsession", isDirectory: true)
        try PlaybackFileManager.shared.exportSession(
            setlist: setlist,
            currentSongIndex: 0,
            allSongsData: [(song: multiSong, tracks: [], buffers: [:])],
            to: pbsessionURL,
            asDirectoryPackage: true
        )
        let fastSession = try PlaybackFileManager.shared.loadSessionMetadataFast(from: pbsessionURL, canonicalFormat: nil)
        if let cleanup = fastSession.cleanupFolder {
            try? FileManager.default.removeItem(at: cleanup)
        }
        #expect(fastSession.setlist.songs.count == 1)
        #expect(fastSession.setlist.songs[0].chartVariants.count == 3)
        #expect(fastSession.setlist.songs[0].defaultChartVariant?.musicXmlData == xmlData)
    }

    @Test
    @MainActor
    func remoteControlServerAndJellyCloudMirrorSupportVariantsAndMusicXml() throws {
        let root = try makeTempDir("MultiChartSyncAndMirrorTests")
        defer { try? FileManager.default.removeItem(at: root) }

        let songId = UUID()
        let vDefaultId = UUID()
        let vPdfId = UUID()
        let xmlData = Data(sampleMusicXML().utf8)
        let pdfData = Data("%PDF-1.4\n%variant\n".utf8)

        let cDefault = SongChart(
            id: vDefaultId,
            title: "Sync Song",
            artist: "Band",
            baseKey: "E",
            sourceFormat: .musicXml,
            musicXmlFilename: "Score.musicxml",
            musicXmlSectionAnchors: [MusicXmlSectionAnchor(arrangementSectionName: "Intro", startMeasure: 1, endMeasure: 4)]
        )
        let cPdf = SongChart(id: vPdfId, title: "Sync Song", artist: "Band", baseKey: "E", sourceFormat: .pdf, pdfFilename: "Bass.pdf")

        let song = Song(
            id: songId,
            title: "Sync Song",
            artist: "Band",
            bpm: 120,
            musicalKey: "E",
            chartVariants: [
                SongChartVariant(id: vDefaultId, name: "Piano", instrumentRole: .piano, chart: cDefault, musicXmlData: xmlData, partNames: ["Piano"], isDefault: true),
                SongChartVariant(id: vPdfId, name: "Bass", instrumentRole: .bass, chart: cPdf, pdfData: pdfData, isDefault: false)
            ]
        )

        let setlist = Setlist(id: UUID(), name: "Sync Set", songs: [song])
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }
        engine.currentSetlist = setlist
        engine.currentSongIndex = 0
        engine.currentSong = song

        let suiteName = "com.peanutbutter.tests.multichart.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let server = RemoteControlServer(engine: engine, userDefaults: defaults)
        server.attach(to: engine)

        let resp = try #require(server.buildChartsSetlistResponse())
        #expect(resp.songs.count == 1)
        #expect(resp.songs[0].chartVariants.count == 2)
        #expect(resp.songs[0].chartVariants.contains(where: { $0.id == vDefaultId && $0.isDefault && $0.hasMusicXml }))
        #expect(resp.songs[0].chartVariants.contains(where: { $0.id == vPdfId && !$0.isDefault && $0.hasPdf }))

        #expect(server.chartMusicXmlData(forSongId: songId) == xmlData)
        #expect(server.chartVariant(forSongId: songId, variantId: vPdfId)?.sourceFormat == .pdf)
        #expect(server.chartVariantPdfData(forSongId: songId, variantId: vPdfId) == pdfData)
        #expect(server.chartVariantMusicXmlData(forSongId: songId, variantId: vDefaultId) == xmlData)

        // JellyCloudMirror + .jellyset variant export + cleanup
        try JellyCloudMirror.shared.mirrorSetlistSync(setlist, cloudRoot: root)

        let fm = FileManager.default
        let jellySetFile = root.appendingPathComponent("Jelly/Setlists/Sync Set.jellyset")
        let chartsDir = root.appendingPathComponent("Jelly/Charts", isDirectory: true)
        #expect(fm.fileExists(atPath: jellySetFile.path))
        #expect(fm.fileExists(atPath: chartsDir.appendingPathComponent("\(songId.uuidString).jellychart").path))
        #expect(fm.fileExists(atPath: chartsDir.appendingPathComponent("\(songId.uuidString).musicxml").path))
        #expect(fm.fileExists(atPath: chartsDir.appendingPathComponent("\(vDefaultId.uuidString).musicxml").path))
        #expect(fm.fileExists(atPath: chartsDir.appendingPathComponent("\(vPdfId.uuidString).pdf").path))

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(JellySetlistBundle.self, from: Data(contentsOf: jellySetFile))
        #expect(bundle.songs[0].chartVariants.count == 2)
        #expect(bundle.variantCharts?[vPdfId.uuidString]?.sourceFormat == .pdf)
        #expect(bundle.variantMusicXml?[vDefaultId.uuidString] == sampleMusicXML())

        let index = try decoder.decode(JellyCloudIndex.self, from: Data(contentsOf: root.appendingPathComponent("Jelly/index.json")))
        #expect(index.charts.count == 1)
        #expect(index.charts[0].songId == songId)

        try JellyCloudMirror.shared.removeSongSync(songId: songId, variantIds: [vDefaultId, vPdfId], cloudRoot: root)
        #expect(!fm.fileExists(atPath: chartsDir.appendingPathComponent("\(vDefaultId.uuidString).musicxml").path))
        #expect(!fm.fileExists(atPath: chartsDir.appendingPathComponent("\(vPdfId.uuidString).pdf").path))
    }
}
