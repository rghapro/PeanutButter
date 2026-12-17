import Foundation
import Testing
import JellyChartKit
@testable import PeanutButter

@Suite("Jelly Cloud Mirror Tests")
struct JellyCloudMirrorTests {

    private func makeTempCloudRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("JellyCloudMirrorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    @Test
    func mirrorSetlistSyncWritesExpectedFilesAndSkipsUnchangedRewrites() throws {
        let root = try makeTempCloudRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let song1Id = UUID()
        let song2Id = UUID()
        let setlistId = UUID()

        var chart1 = SongChart(title: "Main Theme", artist: "Band", baseKey: "E", sourceFormat: .structured, sections: [])
        chart1.refreshRevisionHash()

        var chart2 = SongChart(title: "PDF Song", artist: "Choir", baseKey: "G", sourceFormat: .pdf, sections: [])
        chart2.refreshRevisionHash()
        let pdfBytes = Data("%PDF-1.4\n%test\n".utf8)

        let song1 = Song(
            id: song1Id,
            title: "Main Theme",
            artist: "Band",
            bpm: 67.5,
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8,
            musicalKey: "E",
            sections: [SongSection(name: "Intro", abbreviation: "I", startTime: 0.0, duration: 16.0)],
            transitionType: .overlap,
            chart: chart1,
            skipInJellyCharts: true
        )
        let song2 = Song(
            id: song2Id,
            title: "PDF Song",
            artist: "Choir",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "G",
            sections: [SongSection(name: "Verse", abbreviation: "V", startTime: 0.0, duration: 20.0)],
            transitionType: .cueNextSong,
            chart: chart2,
            chartPdfData: pdfBytes
        )

        let setlist = Setlist(id: setlistId, name: "Sunday Dec 7", songs: [song1, song2])

        try JellyCloudMirror.shared.mirrorSetlistSync(setlist, cloudRoot: root)

        let jellyDir = root.appendingPathComponent("Jelly", isDirectory: true)
        let setlistFile = jellyDir.appendingPathComponent("Setlists/Sunday Dec 7.jellyset")
        let chart1File = jellyDir.appendingPathComponent("Charts/\(song1Id.uuidString).jellychart")
        let chart1Pdf = jellyDir.appendingPathComponent("Charts/\(song1Id.uuidString).pdf")
        let chart2File = jellyDir.appendingPathComponent("Charts/\(song2Id.uuidString).jellychart")
        let chart2Pdf = jellyDir.appendingPathComponent("Charts/\(song2Id.uuidString).pdf")
        let indexFile = jellyDir.appendingPathComponent("index.json")

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: setlistFile.path))
        #expect(fm.fileExists(atPath: chart1File.path))
        #expect(!fm.fileExists(atPath: chart1Pdf.path))
        #expect(fm.fileExists(atPath: chart2File.path))
        #expect(fm.fileExists(atPath: chart2Pdf.path))
        #expect(fm.fileExists(atPath: indexFile.path))

        let decoder = makeDecoder()
        let bundle = try decoder.decode(JellySetlistBundle.self, from: Data(contentsOf: setlistFile))
        #expect(bundle.setlistId == setlistId)
        #expect(bundle.setlistName == "Sunday Dec 7")
        #expect(bundle.songs.count == 2)
        #expect(bundle.songs[0].skipInCharts == true)
        #expect(bundle.songs[0].transitionType == "overlap")
        #expect(bundle.songs[0].transitionStartTime != nil)
        #expect(bundle.songs[1].hasPdf == true)

        let index = try decoder.decode(JellyCloudIndex.self, from: Data(contentsOf: indexFile))
        #expect(index.schemaVersion == 1)
        #expect(index.setlists.count == 1)
        #expect(index.setlists[0].setlistId == setlistId)
        #expect(index.setlists[0].chartedSongCount == 2)
        #expect(index.setlists[0].fileName == "Sunday Dec 7.jellyset")
        #expect(index.charts.count == 2)

        // Verify unchanged write skips rewriting PDF/chart files
        let pdfModBefore = try pdfFileModDate(chart2Pdf)
        let chart1ModBefore = try pdfFileModDate(chart1File)
        Thread.sleep(forTimeInterval: 0.05)
        try JellyCloudMirror.shared.mirrorSetlistSync(setlist, cloudRoot: root)
        let pdfModAfter = try pdfFileModDate(chart2Pdf)
        let chart1ModAfter = try pdfFileModDate(chart1File)
        #expect(pdfModBefore == pdfModAfter)
        #expect(chart1ModBefore == chart1ModAfter)
    }

    private func pdfFileModDate(_ url: URL) throws -> Date {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.modificationDate] as? Date) ?? .distantPast
    }

    @Test
    func mirrorSongSyncAndRemovalsUpdateJellyFolderAndIndex() throws {
        let root = try makeTempCloudRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let songId = UUID()
        var chart = SongChart(title: "Standalone Song", artist: "Artist", baseKey: "C", sourceFormat: .structured, sections: [])
        chart.refreshRevisionHash()
        let song = Song(id: songId, title: "Standalone Song", artist: "Artist", bpm: 100.0, musicalKey: "C", chart: chart)

        try JellyCloudMirror.shared.mirrorSongSync(song, cloudRoot: root)

        let jellyDir = root.appendingPathComponent("Jelly", isDirectory: true)
        let chartFile = jellyDir.appendingPathComponent("Charts/\(songId.uuidString).jellychart")
        let indexFile = jellyDir.appendingPathComponent("index.json")

        let decoder = makeDecoder()
        let index1 = try decoder.decode(JellyCloudIndex.self, from: Data(contentsOf: indexFile))
        #expect(index1.charts.count == 1)
        #expect(index1.charts[0].songId == songId)
        #expect(index1.charts[0].bpm == 100.0)

        try JellyCloudMirror.shared.removeSongSync(songId: songId, cloudRoot: root)
        #expect(!FileManager.default.fileExists(atPath: chartFile.path))

        let index2 = try decoder.decode(JellyCloudIndex.self, from: Data(contentsOf: indexFile))
        #expect(index2.charts.isEmpty)
    }

    @Test
    func rebuildIndexIgnoresNonUUIDConflictFiles() throws {
        let root = try makeTempCloudRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let setlistId = UUID()
        let songId = UUID()
        let chart = SongChart(title: "Clean Song", artist: "", baseKey: "D", sourceFormat: .structured, sections: [])
        let song = Song(id: songId, title: "Clean Song", artist: "", bpm: 120.0, musicalKey: "D", chart: chart)
        let setlist = Setlist(id: setlistId, name: "Clean Set", songs: [song])

        try JellyCloudMirror.shared.mirrorSetlistSync(setlist, cloudRoot: root)

        let jellyDir = root.appendingPathComponent("Jelly", isDirectory: true)
        try Data("bad".utf8).write(to: jellyDir.appendingPathComponent("Setlists/Clean Set (conflicted copy).jellyset"))
        try Data("bad".utf8).write(to: jellyDir.appendingPathComponent("Charts/not-a-uuid.jellychart"))

        try JellyCloudMirror.shared.mirrorSongSync(song, cloudRoot: root)

        let index = try makeDecoder().decode(JellyCloudIndex.self, from: Data(contentsOf: jellyDir.appendingPathComponent("index.json")))
        #expect(index.setlists.count == 1)
        #expect(index.charts.count == 1)
    }

    @Test
    func backfillCloudLibrarySyncReadsMetadataOnlyWithoutStems() throws {
        let root = try makeTempCloudRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let setlistsDir = root.appendingPathComponent("Setlists", isDirectory: true)
        let songsDir = root.appendingPathComponent("Songs", isDirectory: true)
        try fm.createDirectory(at: setlistsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: songsDir, withIntermediateDirectories: true)

        let songInSetId = UUID()
        let standaloneSongId = UUID()
        let setlistId = UUID()

        let songInSetMeta = SongPackageMetadata(
            id: songInSetId,
            title: "Set Song",
            artist: "Band",
            bpm: 72.0,
            originalBPM: 72.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: [SongSection(name: "Chorus", abbreviation: "C", startTime: 0, duration: 12)],
            tracks: [],
            chart: SongChart(title: "Set Song", artist: "Band", baseKey: "A", sourceFormat: .structured, sections: [])
        )
        let sessionMeta = SessionPackageMetadata(
            id: setlistId,
            name: "Backfill Set",
            currentSongIndex: 0,
            songEntries: [songInSetMeta]
        )

        let setPkg = setlistsDir.appendingPathComponent("Backfill Set.pbsession", isDirectory: true)
        try fm.createDirectory(at: setPkg, withIntermediateDirectories: true)
        try JSONEncoder().encode(sessionMeta).write(to: setPkg.appendingPathComponent("session.json"), options: .atomic)

        let standaloneMeta = SongPackageMetadata(
            id: standaloneSongId,
            title: "Standalone Library Song",
            artist: "Solo",
            bpm: 128.0,
            originalBPM: 128.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "G",
            sections: [],
            tracks: [],
            chart: SongChart(title: "Standalone Library Song", artist: "Solo", baseKey: "G", sourceFormat: .structured, sections: [])
        )
        let songPkg = songsDir.appendingPathComponent("Standalone Library Song.pbsong", isDirectory: true)
        try fm.createDirectory(at: songPkg, withIntermediateDirectories: true)
        try JSONEncoder().encode(standaloneMeta).write(to: songPkg.appendingPathComponent("song.json"), options: .atomic)

        let result = try JellyCloudMirror.shared.backfillCloudLibrarySync(cloudRoot: root)
        #expect(result.setlistCount == 1)
        #expect(result.chartCount == 2)
        #expect(result.skippedOfflineCount == 0)

        let indexFile = root.appendingPathComponent("Jelly/index.json")
        let index = try makeDecoder().decode(JellyCloudIndex.self, from: Data(contentsOf: indexFile))
        #expect(index.setlists.count == 1)
        #expect(index.setlists[0].fileName == "Backfill Set.jellyset")
        #expect(index.charts.count == 2)
    }

    @Test
    func humanReadableSetlistFilenamesHandleSanitizationCollisionsRenamesAndMigrations() throws {
        let root = try makeTempCloudRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let jellySetlistsDir = root.appendingPathComponent("Jelly/Setlists", isDirectory: true)

        // 1. Sanitization & fallback
        #expect(JellyCloudMirror.sanitizedSetlistBaseName(from: "  Sunday: 12/7? *Live*  ") == "Sunday- 12-7- -Live-")
        #expect(JellyCloudMirror.sanitizedSetlistBaseName(from: "...") == "Setlist")

        // 2. Collision disambiguation for two different setlists sharing the same name
        let setId1 = UUID()
        let setId2 = UUID()
        let set1 = Setlist(id: setId1, name: "Sunday Morning", songs: [])
        let set2 = Setlist(id: setId2, name: "Sunday Morning", songs: [])
        try JellyCloudMirror.shared.mirrorSetlistSync(set1, cloudRoot: root)
        try JellyCloudMirror.shared.mirrorSetlistSync(set2, cloudRoot: root)

        let file1 = jellySetlistsDir.appendingPathComponent("Sunday Morning.jellyset")
        let file2 = jellySetlistsDir.appendingPathComponent("Sunday Morning (2).jellyset")
        #expect(fm.fileExists(atPath: file1.path))
        #expect(fm.fileExists(atPath: file2.path))

        // 3. Valid conflict copy with duplicate setlistId deduplicates in index.json
        let validConflict = jellySetlistsDir.appendingPathComponent("Sunday Morning (conflicted copy).jellyset")
        try Data(contentsOf: file1).write(to: validConflict, options: .atomic)
        try JellyCloudMirror.shared.mirrorSetlistSync(set2, cloudRoot: root)

        let indexAfterConflict = try makeDecoder().decode(
            JellyCloudIndex.self,
            from: Data(contentsOf: root.appendingPathComponent("Jelly/index.json"))
        )
        #expect(indexAfterConflict.setlists.count == 2)

        // 4. Rename cleans up old filename and conflict copy for set1, and removeSetlistSync deletes by setlistId
        let renamedSet1 = Setlist(id: setId1, name: "Remember The Manger", songs: [])
        try JellyCloudMirror.shared.mirrorSetlistSync(renamedSet1, cloudRoot: root)
        let renamedFile1 = jellySetlistsDir.appendingPathComponent("Remember The Manger.jellyset")
        #expect(fm.fileExists(atPath: renamedFile1.path))
        #expect(!fm.fileExists(atPath: file1.path))
        #expect(!fm.fileExists(atPath: validConflict.path))

        try JellyCloudMirror.shared.removeSetlistSync(setlistId: setId1, cloudRoot: root)
        #expect(!fm.fileExists(atPath: renamedFile1.path))
        #expect(fm.fileExists(atPath: file2.path))

        // 5. Backfill migrates legacy <UUID>.jellyset to human-readable filename
        let legacyId = UUID()
        let legacySet = Setlist(id: legacyId, name: "Migrated Set", songs: [])
        let legacyFile = jellySetlistsDir.appendingPathComponent("\(legacyId.uuidString).jellyset")
        try PlaybackFileManager.shared.exportJellySetlistBundle(setlist: legacySet, to: legacyFile)

        let setlistsDir = root.appendingPathComponent("Setlists", isDirectory: true)
        try fm.createDirectory(at: setlistsDir, withIntermediateDirectories: true)
        let sessionMeta = SessionPackageMetadata(id: legacyId, name: "Migrated Set", currentSongIndex: 0, songEntries: [])
        let pkg = setlistsDir.appendingPathComponent("Migrated Set.pbsession", isDirectory: true)
        try fm.createDirectory(at: pkg, withIntermediateDirectories: true)
        try JSONEncoder().encode(sessionMeta).write(to: pkg.appendingPathComponent("session.json"), options: .atomic)

        _ = try JellyCloudMirror.shared.backfillCloudLibrarySync(cloudRoot: root)
        #expect(!fm.fileExists(atPath: legacyFile.path))
        #expect(fm.fileExists(atPath: jellySetlistsDir.appendingPathComponent("Migrated Set.jellyset").path))
    }

    @Test
    func setlistScheduledDateIncludedInIndexAndPreservedAcrossSongMirror() throws {
        let root = try makeTempCloudRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let targetScheduledDate = ISO8601DateFormatter().date(from: "2026-12-20T15:00:00Z")!
        let setlistId = UUID()
        let setlist = Setlist(
            id: setlistId,
            name: "Sunday Service",
            date: targetScheduledDate,
            scheduledDate: targetScheduledDate,
            songs: []
        )

        try JellyCloudMirror.shared.mirrorSetlistSync(setlist, cloudRoot: root)

        let indexURL = root.appendingPathComponent("Jelly/index.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let rawJSON = try String(contentsOf: indexURL, encoding: .utf8)
        #expect(rawJSON.contains("\"scheduledDate\""))

        let index1 = try decoder.decode(JellyCloudIndex.self, from: Data(contentsOf: indexURL))
        let entry1 = try #require(index1.setlists.first(where: { $0.setlistId == setlistId }))
        #expect(abs((entry1.scheduledDate?.timeIntervalSince1970 ?? 0) - targetScheduledDate.timeIntervalSince1970) < 1.0)

        var extraChart = SongChart(title: "Extra Chart", artist: "Band", baseKey: "G", sourceFormat: .structured, sections: [])
        extraChart.refreshRevisionHash()
        let extraSong = Song(
            id: UUID(),
            title: "Extra Chart",
            artist: "Band",
            bpm: 120,
            musicalKey: "G",
            chart: extraChart
        )
        try JellyCloudMirror.shared.mirrorSongSync(extraSong, cloudRoot: root)

        let index2 = try decoder.decode(JellyCloudIndex.self, from: Data(contentsOf: indexURL))
        let entry2 = try #require(index2.setlists.first(where: { $0.setlistId == setlistId }))
        #expect(abs((entry2.scheduledDate?.timeIntervalSince1970 ?? 0) - targetScheduledDate.timeIntervalSince1970) < 1.0)
    }

    @Test
    func removeSetlistCleansUpPracticeBundleAndSupportsNameFallbackWhenIdIsNil() throws {
        let root = try makeTempCloudRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        let setlistId = UUID()
        let setlist = Setlist(id: setlistId, name: "Sunday Practice Test", songs: [])
        try JellyCloudMirror.shared.mirrorSetlistSync(setlist, cloudRoot: root)

        let practiceDir = root.appendingPathComponent("Jelly/Practice", isDirectory: true)
        try fm.createDirectory(at: practiceDir, withIntermediateDirectories: true)
        let practiceFile = practiceDir.appendingPathComponent("Sunday Practice Test.jellypractice")
        try Data("zip-bytes".utf8).write(to: practiceFile)

        let jellysetFile = root.appendingPathComponent("Jelly/Setlists/Sunday Practice Test.jellyset")
        #expect(fm.fileExists(atPath: jellysetFile.path))
        #expect(fm.fileExists(atPath: practiceFile.path))

        try JellyCloudMirror.shared.removeSetlistSync(setlistId: nil, setlistName: "Sunday Practice Test", cloudRoot: root)

        #expect(!fm.fileExists(atPath: jellysetFile.path))
        #expect(!fm.fileExists(atPath: practiceFile.path))
        let index = try makeDecoder().decode(JellyCloudIndex.self, from: Data(contentsOf: root.appendingPathComponent("Jelly/index.json")))
        #expect(!index.setlists.contains(where: { $0.setlistId == setlistId }))
    }

    @MainActor
    @Test
    func libraryChartSyncUpdatesOlderSetlistAndPreservesNewerOfflineSetlist() throws {
        let fm = FileManager.default
        let cloudSongsDir = try makeTempCloudRoot()
        let localSongsDir = try makeTempCloudRoot()
        defer {
            try? fm.removeItem(at: cloudSongsDir)
            try? fm.removeItem(at: localSongsDir)
        }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = Date(timeIntervalSince1970: 1_700_001_000)
        let t2 = Date(timeIntervalSince1970: 1_700_002_000)

        var oldChart = SongChart(
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            baseKey: "Em",
            sourceFormat: .structured,
            sections: [
                ChartSection(
                    id: UUID(),
                    name: "Verse 1",
                    lines: [ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "Em", lyric: "O come O come Emmanuel")])]
                )
            ]
        )
        oldChart.refreshRevisionHash()

        var fixedChart = SongChart(
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            baseKey: "Em",
            sourceFormat: .structured,
            sections: [
                ChartSection(
                    id: UUID(),
                    name: "Verse 1",
                    lines: [ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "Em", lyric: "O come, O come, "), ChordLyricSegment(chord: "C", lyric: "Emmanuel")])]
                )
            ]
        )
        fixedChart.refreshRevisionHash()

        var newerOfflineChart = SongChart(
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            baseKey: "Em",
            sourceFormat: .structured,
            sections: [
                ChartSection(
                    id: UUID(),
                    name: "Verse 1",
                    lines: [ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "G", lyric: "Offline newer edit")])]
                )
            ]
        )
        newerOfflineChart.refreshRevisionHash()

        let pkgURL = cloudSongsDir.appendingPathComponent("O Come O Come Emmanuel.pbsong", isDirectory: true)
        try fm.createDirectory(at: pkgURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let initialMeta = SongPackageMetadata(
            id: UUID(),
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            bpm: 72,
            musicalKey: "Em",
            chart: oldChart,
            chartsUpdatedAt: t0
        )
        try encoder.encode(initialMeta).write(to: pkgURL.appendingPathComponent("song.json"))

        // Persist fixed chart (t1) from Setlist A into the library package
        var editedFromSetA = Song(
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            bpm: 72,
            musicalKey: "Em",
            chart: fixedChart,
            chartsUpdatedAt: t1
        )
        editedFromSetA.normalizeChartVariants()
        let updatedLocs = LibraryBrowserManager.shared.persistSongChartsToExistingLibraries(
            song: editedFromSetA,
            cloudSongsDirOverride: cloudSongsDir,
            localSongsDirOverride: localSongsDir
        )
        #expect(updatedLocs == ["Cloud"])

        // Opening Setlist B (which still has oldChart @ t0) pulls fixedChart from Cloud library
        let engine = MultitrackAudioEngine()
        var setBSong = Song(
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            bpm: 72,
            musicalKey: "Em",
            chart: oldChart,
            chartsUpdatedAt: t0
        )
        setBSong.normalizeChartVariants()
        engine.currentSetlist = Setlist(name: "Setlist B", songs: [setBSong])
        engine.currentSongIndex = 0
        engine.currentSong = setBSong

        engine.syncLibraryArrangementsForCurrentSetlist(
            cloudSongsDirOverride: cloudSongsDir,
            localSongsDirOverride: localSongsDir
        )
        #expect(engine.currentSetlist.songs[0].chart?.revisionHash == fixedChart.revisionHash)
        #expect(engine.currentSong.chart?.revisionHash == fixedChart.revisionHash)

        // If Setlist C has a NEWER offline edit (t2 > t1), syncing must NOT downgrade it
        var setCSong = Song(
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            bpm: 72,
            musicalKey: "Em",
            chart: newerOfflineChart,
            chartsUpdatedAt: t2
        )
        setCSong.normalizeChartVariants()
        engine.currentSetlist = Setlist(name: "Setlist C", songs: [setCSong])
        engine.currentSongIndex = 0
        engine.currentSong = setCSong

        engine.syncLibraryArrangementsForCurrentSetlist(
            cloudSongsDirOverride: cloudSongsDir,
            localSongsDirOverride: localSongsDir
        )
        #expect(engine.currentSetlist.songs[0].chart?.revisionHash == newerOfflineChart.revisionHash)
    }

    @Test
    func mirrorSongSyncPropagatesChartUpdatesToOtherMirroredSetlists() throws {
        let root = try makeTempCloudRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let sharedSourceId = UUID()
        var oldChart = SongChart(
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            baseKey: "Em",
            sourceFormat: .structured,
            sections: [
                ChartSection(
                    id: UUID(),
                    name: "Verse 1",
                    lines: [ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "Em", lyric: "Old chord line")])]
                )
            ]
        )
        oldChart.refreshRevisionHash()

        var songB = Song(
            id: UUID(),
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            bpm: 72,
            musicalKey: "Em",
            transposeSemitones: 2,
            chart: oldChart
        )
        songB.sourceSongId = sharedSourceId
        songB.normalizeChartVariants()
        let setlistB = Setlist(id: UUID(), name: "Christmas Eve", songs: [songB])
        try JellyCloudMirror.shared.mirrorSetlistSync(setlistB, cloudRoot: root)

        var fixedChart = SongChart(
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            baseKey: "Em",
            sourceFormat: .structured,
            sections: [
                ChartSection(
                    id: UUID(),
                    name: "Verse 1",
                    lines: [ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "Em", lyric: "Fixed chord "), ChordLyricSegment(chord: "D", lyric: "line")])]
                )
            ]
        )
        fixedChart.refreshRevisionHash()

        var songA = Song(
            id: UUID(),
            title: "O Come O Come Emmanuel",
            artist: "Traditional",
            bpm: 72,
            musicalKey: "Em",
            chart: fixedChart
        )
        songA.sourceSongId = sharedSourceId
        songA.normalizeChartVariants()

        try JellyCloudMirror.shared.mirrorSongSync(songA, cloudRoot: root)

        let setlistBURL = root.appendingPathComponent("Jelly/Setlists/Christmas Eve.jellyset")
        let updatedBundle = try makeDecoder().decode(JellySetlistBundle.self, from: Data(contentsOf: setlistBURL))
        let summaryB = try #require(updatedBundle.songs.first)
        #expect(summaryB.chartRevisionHash == fixedChart.revisionHash)
        #expect(summaryB.transposeSemitones == 2)
        #expect(updatedBundle.charts[songB.id.uuidString]?.revisionHash == fixedChart.revisionHash)
    }
}
