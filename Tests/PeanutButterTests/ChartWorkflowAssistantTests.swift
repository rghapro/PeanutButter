import Foundation
import AppKit
import PDFKit
import Testing
import JellyChartKit
@testable import PeanutButter

@Suite("Chart Workflow Assistant")
struct ChartWorkflowAssistantTests {

    @Test
    func smartAutoBindingsMapsModifiersAliasesAndSubSections() {
        let verseChart = ChartSection(name: "Verse 1", lines: [
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "G", lyric: "Line 1")]),
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "C", lyric: "Line 2")])
        ])
        let chorusChart = ChartSection(name: "Chorus", lines: [
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "G", lyric: "Chorus line 1")]),
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "D", lyric: "Chorus line 2")])
        ])
        let bridgeChart = ChartSection(name: "Bridge", lines: [
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "Em", lyric: "Bridge part 1")]),
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "C", lyric: "Bridge part 2")]),
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "G", lyric: "Bridge part 3")]),
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "D", lyric: "Bridge part 4")])
        ])
        let interludeChart = ChartSection(name: "Interlude", lines: [
            ChartLine(kind: .chordsOnly, segments: [ChordLyricSegment(chord: "G", lyric: ""), ChordLyricSegment(chord: "D", lyric: "")])
        ])

        var chart = SongChart(
            title: "Test Song",
            baseKey: "G",
            sourceFormat: .structured,
            sections: [verseChart, chorusChart, bridgeChart, interludeChart]
        )

        let countIn = ArrangementSectionRef(name: "Count In")
        let downChorus = ArrangementSectionRef(name: "Down Chorus")
        let bigChorus = ArrangementSectionRef(name: "Big Chorus 2")
        let turnaround = ArrangementSectionRef(name: "Turnaround")
        let bridge1A = ArrangementSectionRef(name: "Bridge 1A")
        let bridge1B = ArrangementSectionRef(name: "Bridge 1B")

        let refs = [countIn, downChorus, bigChorus, turnaround, bridge1A, bridge1B]
        let suggestions = ChartWorkflowAssistant.smartAutoBindings(arrangementSections: refs, chart: chart)

        // Count In should not be bound; all 5 musical sections should be suggested (name-scoped so they follow arrangements)
        #expect(suggestions.count == 5)
        #expect(suggestions.allSatisfy { $0.arrangementSectionId == nil })
        #expect(!suggestions.contains(where: { $0.arrangementSectionName == "Count In" }))

        let byName = Dictionary(uniqueKeysWithValues: suggestions.map { ($0.arrangementSectionName, $0) })
        #expect(byName[downChorus.name]?.chartSectionId == chorusChart.id)
        #expect(byName[bigChorus.name]?.chartSectionId == chorusChart.id)
        #expect(byName[turnaround.name]?.chartSectionId == interludeChart.id)

        // Bridge 1A / 1B should auto-split into First Half (0...1) and Second Half (2...3)
        #expect(byName[bridge1A.name]?.chartSectionId == bridgeChart.id)
        #expect(byName[bridge1A.name]?.startLineIndex == 0)
        #expect(byName[bridge1A.name]?.endLineIndex == 1)

        #expect(byName[bridge1B.name]?.chartSectionId == bridgeChart.id)
        #expect(byName[bridge1B.name]?.startLineIndex == 2)
        #expect(byName[bridge1B.name]?.endLineIndex == 3)

        // Applying suggestions resolves every non-click section cleanly across BOTH original and brand-new arrangement UUIDs
        chart.sectionBindings.append(contentsOf: suggestions)
        let resolved = SectionMapper.resolve(arrangementSections: refs, chart: chart)
        #expect(resolved.first(where: { $0.arrangementSection.id == turnaround.id })?.chartSection?.id == interludeChart.id)
        #expect(resolved.first(where: { $0.arrangementSection.id == bridge1A.id })?.isSliced == true)
        #expect(resolved.first(where: { $0.arrangementSection.id == bridge1B.id })?.isSliced == true)

        let altRefs = [
            ArrangementSectionRef(name: "Down Chorus"),
            ArrangementSectionRef(name: "Turnaround"),
            ArrangementSectionRef(name: "Bridge 1A"),
            ArrangementSectionRef(name: "Bridge 1B")
        ]
        let altResolved = SectionMapper.resolve(arrangementSections: altRefs, chart: chart)
        #expect(altResolved[0].chartSection?.id == chorusChart.id)
        #expect(altResolved[1].chartSection?.id == interludeChart.id)
        #expect(altResolved[2].isSliced == true)
        #expect(altResolved[3].isSliced == true)
    }

    @Test
    func applyBindingToMatchingSectionsBindsAllOccurrences() {
        let secA = ChartSection(name: "Interlude")
        var chart = SongChart(title: "Test", baseKey: "C", sourceFormat: .structured, sections: [secA])

        let t1 = ArrangementSectionRef(name: "Turnaround")
        let v1 = ArrangementSectionRef(name: "Verse 1")
        let t2 = ArrangementSectionRef(name: "Turnaround")
        let refs = [t1, v1, t2]

        let affected = ChartWorkflowAssistant.applyBinding(
            to: &chart,
            arrangementSections: refs,
            targetSection: t1,
            chartSectionId: secA.id,
            applyToAllSameName: true
        )
        #expect(affected == 2)
        // Stored as a single arrangement-independent name-scoped binding
        #expect(chart.sectionBindings.count == 1)
        #expect(chart.sectionBindings[0].arrangementSectionId == nil)
        #expect(chart.sectionBindings[0].chartSectionId == secA.id)

        // Resolves on a completely different arrangement with new UUIDs
        let otherArrangementRefs = [ArrangementSectionRef(name: "Turnaround")]
        let otherResolved = SectionMapper.resolve(arrangementSections: otherArrangementRefs, chart: chart)
        #expect(otherResolved[0].chartSection?.id == secA.id)

        let cleared = ChartWorkflowAssistant.applyBinding(
            to: &chart,
            arrangementSections: refs,
            targetSection: t2,
            chartSectionId: nil,
            applyToAllSameName: true
        )
        #expect(cleared == 2)
        #expect(chart.sectionBindings.isEmpty)
    }

    @Test
    func scaffoldChordProMatchesAllTrackSectionsAndSkipsCountIn() {
        let song = Song(
            title: "Praise",
            artist: "Elevation Worship",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: [
                SongSection(name: "Count In", startTime: 0.0, duration: 2.0),
                SongSection(name: "Intro", startTime: 2.0, duration: 8.0),
                SongSection(name: "Verse 1", startTime: 10.0, duration: 16.0),
                SongSection(name: "Chorus", startTime: 26.0, duration: 16.0),
                SongSection(name: "Verse 1", startTime: 42.0, duration: 16.0) // duplicate section name
            ]
        )

        let scaffold = ChartWorkflowAssistant.scaffoldChordPro(for: song)
        #expect(scaffold.contains("{title: Praise}"))
        #expect(scaffold.contains("{artist: Elevation Worship}"))
        #expect(scaffold.contains("{key: A}"))
        #expect(!scaffold.contains("Count In"))
        #expect(scaffold.contains("{c: Intro}\n# 4 bars"))
        #expect(scaffold.contains("{c: Verse 1}\n# 8 bars"))
        #expect(scaffold.contains("{c: Chorus}"))

        let parsed = ChordProParser.parse(scaffold, defaultTitle: song.title, defaultKey: song.musicalKey)
        // Unique sections: Intro, Verse 1, Chorus
        #expect(parsed.sections.map(\.name) == ["Intro", "Verse 1", "Chorus"])
    }

    @Test
    func appendMissingSectionAndRenameHeaderModifyChordProCleanly() {
        let initial = """
        {title: Holy Forever}
        {key: Bb}

        {c: Interlude}
        [Bb]  [Eb]  [F]
        """

        let renamed = ChartWorkflowAssistant.renameChartSectionHeader(from: "Interlude", to: "Turnaround", in: initial)
        #expect(renamed.contains("{c: Turnaround}"))
        #expect(!renamed.contains("{c: Interlude}"))

        let appended = ChartWorkflowAssistant.appendMissingSection(named: "Outro", barCount: 4, to: renamed)
        #expect(appended.contains("{c: Outro}\n# 4 bars"))
    }

    @Test
    func extractChordProDraftFromGeneratedPDFMergesChordsAboveLyricsAndStripsNoise() throws {
        // Build a real vector PDF page using CoreGraphics so PDFKit can select text and bounds
        let pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try #require(CGDataConsumer(data: pdfData as CFMutableData))
        let ctx = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))

        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let boldFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 12, nil)

        func drawLine(_ text: String, x: CGFloat, y: CGFloat, bold: Bool = false) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: bold ? boldFont : font
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }

        drawLine("Key: G", x: 50, y: 740)
        drawLine("Verse 1", x: 50, y: 700, bold: true)
        drawLine("G                D/F#             Em7", x: 50, y: 676, bold: true)
        drawLine("Amazing grace how sweet the sound", x: 50, y: 660)
        drawLine("Chorus", x: 50, y: 620, bold: true)
        drawLine("C2               G", x: 50, y: 596, bold: true)
        drawLine("CCLI Song # 1234567 | All Rights Reserved", x: 50, y: 40)
        ctx.endPDFPage()
        ctx.closePDF()

        let song = Song(title: "Amazing Grace", artist: "John Newton", bpm: 72.0, musicalKey: "G")
        let result = try #require(ChartWorkflowAssistant.extractChordProDraft(fromPDFData: pdfData as Data, song: song))

        #expect(result.pageCount == 1)
        #expect(result.detectedSectionCount == 2)
        #expect(result.chordPro.contains("{key: G}"))
        #expect(result.chordPro.contains("{c: Verse 1}"))
        #expect(result.chordPro.contains("{c: Chorus}"))
        #expect(result.chordPro.contains("[G]"))
        #expect(result.chordPro.contains("[D/F#]"))
        #expect(result.chordPro.contains("[Em7]"))
        #expect(result.chordPro.contains("Amazing grace"))
        #expect(!result.chordPro.contains("CCLI Song #"))
    }

    @Test
    func normalizePlainTextSectionHeadersDetectsHeadersAndIgnoresLyrics() {
        let chordPro = """
        {title: Example Song}
        {key: G}

        Intro (4 bars)
        [G]  [D]  [Em7]  [C]

        Verse 1
        [G]Bridge over troubled water
        [D]Ending all my fears

        Pre-Chorus:
        [Em7]Chorus of angels singing

        CHORUS
        [G]Tag along with me

        Down Chorus
        [C]Quietly we sing

        Bridge 1A
        [Em7]We lift Your [C]name on high

        Turnaround (2x)
        [G]  [D]

        V2
        [G]Second verse lyric

        Spontaneous
        [C]Custom track section lyric
        """

        let normalized = ChartWorkflowAssistant.normalizePlainTextSectionHeaders(
            in: chordPro,
            trackSectionNames: ["Count In", "Intro", "Verse 1", "Spontaneous"]
        )
        let parsed = ChordProParser.parse(normalized, defaultTitle: "Example Song", defaultKey: "G")

        #expect(parsed.sections.map(\.name) == [
            "Intro",
            "Verse 1",
            "Pre-Chorus",
            "Chorus",
            "Down Chorus",
            "Bridge 1A",
            "Turnaround",
            "V2",
            "Spontaneous"
        ])

        // Confirm lyric lines starting with section words stayed inside their sections
        #expect(parsed.sections[1].lines.map(\.plainLyrics).contains("Bridge over troubled water"))
        #expect(parsed.sections[1].lines.map(\.plainLyrics).contains("Ending all my fears"))
        #expect(parsed.sections[2].lines.map(\.plainLyrics).contains("Chorus of angels singing"))
        #expect(parsed.sections[3].lines.map(\.plainLyrics).contains("Tag along with me"))
    }

    @MainActor
    @Test func persistSongChartsToExistingLibrariesSavesChartWithoutTouchingArrangementsAndSyncsToSetlist() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("PersistChartsTest-\(UUID().uuidString)", isDirectory: true)
        let localSongsDir = tempRoot.appendingPathComponent("LocalSongs", isDirectory: true)
        try fm.createDirectory(at: localSongsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let secIntro = SongSection(name: "Intro", startTime: 0.0, audioStartTime: 0.0, duration: 8.0)
        let existingArr = SavedArrangement(name: "Custom Arr", sections: [secIntro])
        let baseSong = Song(
            title: "Forever Song",
            artist: "Band",
            bpm: 120.0,
            musicalKey: "G",
            sections: [secIntro],
            defaultSections: [secIntro],
            savedArrangements: [existingArr]
        )

        // Create existing Library .pbsong with Custom Arr and NO chart
        let pkgDir = localSongsDir.appendingPathComponent("Forever Song.pbsong", isDirectory: true)
        try fm.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        let initialMeta = SongPackageMetadata(
            id: baseSong.id,
            title: baseSong.title,
            artist: baseSong.artist,
            bpm: baseSong.bpm,
            originalBPM: baseSong.bpm,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: baseSong.musicalKey,
            sections: [secIntro],
            savedArrangements: [existingArr],
            tracks: []
        )
        try JSONEncoder().encode(initialMeta).write(to: pkgDir.appendingPathComponent("song.json"))

        // Edit chart on a song copy that doesn't even have savedArrangements populated
        let chart = ChordProParser.parse("{title: Forever Song}\n{key: G}\n{c: Intro}\n[G]  [D]", defaultTitle: "Forever Song", defaultKey: "G")
        let variant = SongChartVariant(name: "Chord Chart", instrumentRole: .chordChart, chart: chart, isDefault: true)
        var editedSong = Song(
            id: baseSong.id,
            title: baseSong.title,
            artist: baseSong.artist,
            bpm: baseSong.bpm,
            musicalKey: baseSong.musicalKey,
            sections: [secIntro],
            chart: chart,
            chartVariants: [variant]
        )
        editedSong.normalizeChartVariants()

        let updated = LibraryBrowserManager.shared.persistSongChartsToExistingLibraries(
            song: editedSong,
            localSongsDirOverride: localSongsDir
        )
        #expect(updated == ["Local"])

        // Library song.json has the chart AND preserved its existing SavedArrangement untouched
        let reloadedData = try Data(contentsOf: pkgDir.appendingPathComponent("song.json"))
        let reloadedMeta = try JSONDecoder().decode(SongPackageMetadata.self, from: reloadedData)
        #expect(reloadedMeta.chart?.sections.count == 1)
        #expect(reloadedMeta.chartVariants?.count == 1)
        #expect(reloadedMeta.savedArrangements.map(\.id) == [existingArr.id])
        #expect(fm.fileExists(atPath: pkgDir.appendingPathComponent("charts/\(variant.id.uuidString).jellychart").path))

        // Older setlist copy with no chart automatically pulls it from Library on sync
        let setlistSong = Song(
            title: "Forever Song",
            artist: "Band",
            bpm: 120.0,
            musicalKey: "G",
            sections: [secIntro]
        )
        let engine = MultitrackAudioEngine()
        engine.currentSetlist = Setlist(name: "Test Set", songs: [setlistSong])
        engine.currentSongIndex = 0
        engine.currentSong = setlistSong

        engine.syncLibraryArrangements(forSongIndex: 0, localSongsDirOverride: localSongsDir)
        #expect(engine.currentSetlist.songs[0].chart?.sections.count == 1)
        #expect(engine.currentSetlist.songs[0].chartVariants.count == 1)
        #expect(engine.currentSong.chart?.sections.count == 1)
    }

    @MainActor
    @Test func perOccurrenceBindingsMirrorAcrossArrangementsBySourceAudioStartTime() {
        let inst1Chart = ChartSection(name: "Instrumental 1")
        let inst2Chart = ChartSection(name: "Instrumental 2")

        let defInst1 = SongSection(name: "Instrumental", startTime: 10.0, audioStartTime: 10.0, duration: 8.0)
        let defInst2 = SongSection(name: "Instrumental", startTime: 40.0, audioStartTime: 40.0, duration: 8.0)

        // Saved arrangement with DIFFERENT UUIDs at the same sourceAudioStartTime values
        let mainInst1 = SongSection(name: "Instrumental", startTime: 8.0, audioStartTime: 10.0, duration: 8.0)
        let mainInst2 = SongSection(name: "Instrumental", startTime: 24.0, audioStartTime: 40.0, duration: 8.0)
        let mainArr = SavedArrangement(name: "Main", sections: [mainInst1, mainInst2])

        var chart = SongChart(
            title: "Jesus Be The Name",
            baseKey: "Db",
            sourceFormat: .structured,
            sections: [inst1Chart, inst2Chart],
            sectionBindings: [
                SectionBinding(arrangementSectionId: defInst1.id, arrangementSectionName: "Instrumental", chartSectionId: inst1Chart.id),
                SectionBinding(arrangementSectionId: defInst2.id, arrangementSectionName: "Instrumental", chartSectionId: inst2Chart.id)
            ]
        )
        chart.refreshRevisionHash()

        var song = Song(
            title: "Jesus Be The Name",
            bpm: 120.0,
            musicalKey: "Db",
            sections: [defInst1, defInst2],
            defaultSections: [defInst1, defInst2],
            savedArrangements: [mainArr],
            chart: chart
        )
        song.normalizeChartVariants()

        let engine = MultitrackAudioEngine()
        engine.currentSetlist = Setlist(name: "Test Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        // Switching to Main should automatically mirror Default's per-occurrence bindings onto Main's UUIDs
        engine.selectArrangement(id: mainArr.id, forSongIndex: 0)

        let activeChart = engine.currentSong.chart!
        let resolved = SectionMapper.resolve(
            arrangementSections: engine.currentSong.jellyArrangementSectionRefs(),
            chart: activeChart
        )
        #expect(resolved.count == 2)
        #expect(resolved[0].chartSection?.id == inst1Chart.id)
        #expect(resolved[1].chartSection?.id == inst2Chart.id)
    }

    @MainActor
    @Test func syncLibraryChartsAcrossSetlistsMatchesBySourceSongIdAndMultiVariantSidecars() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("CrossSetlistChartSync-\(UUID().uuidString)", isDirectory: true)
        let cloudSongsDir = tempRoot.appendingPathComponent("CloudSongs", isDirectory: true)
        let localSongsDir = tempRoot.appendingPathComponent("LocalSongs", isDirectory: true)
        try fm.createDirectory(at: cloudSongsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: localSongsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let canonicalSongId = UUID()
        let pkgURL = cloudSongsDir.appendingPathComponent("O Come Emmanuel.pbsong", isDirectory: true)
        try fm.createDirectory(at: pkgURL, withIntermediateDirectories: true)

        let secVerse = SongSection(name: "Verse 1", startTime: 0.0, audioStartTime: 0.0, duration: 16.0)
        var oldChart = ChordProParser.parse("{title: O Come Emmanuel}\n{key: Em}\n{c: Verse 1}\n[Em]Old lyric\n", defaultTitle: "O Come Emmanuel", defaultKey: "Em")
        oldChart.refreshRevisionHash()

        let baseSongMeta = SongPackageMetadata(
            id: canonicalSongId,
            title: "O Come Emmanuel",
            artist: "Traditional",
            bpm: 69.0,
            originalBPM: 69.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "Em",
            transposeSemitones: 0,
            sections: [secVerse],
            tracks: [],
            chart: oldChart,
            chartsUpdatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(baseSongMeta).write(to: pkgURL.appendingPathComponent("song.json"))

        // Set A edits the chart and persists multi-variant ChordPro + PDF to Cloud Songs
        var updatedChordPro = ChordProParser.parse("{title: O Come Emmanuel}\n{key: Em}\n{c: Verse 1}\n[Em]Fixed chord chart\n", defaultTitle: "O Come Emmanuel", defaultKey: "Em")
        updatedChordPro.refreshRevisionHash()
        let pdfBytes = Data("%PDF-1.4\n%%EOF\n".utf8)
        let vChordPro = SongChartVariant(name: "ChordPro", instrumentRole: .chordChart, chart: updatedChordPro, isDefault: true)
        let vPdf = SongChartVariant(
            name: "Lead Sheet (PDF)",
            instrumentRole: .vocals,
            chart: SongChart(title: "O Come Emmanuel", baseKey: "Em", sourceFormat: .pdf, sections: []),
            pdfData: pdfBytes,
            isDefault: false
        )

        var setASong = Song(
            title: "O Come Emmanuel",
            artist: "Traditional",
            bpm: 69.0,
            musicalKey: "Em",
            sections: [secVerse],
            chartVariants: [vChordPro, vPdf],
            chartsUpdatedAt: Date(timeIntervalSince1970: 1_700_000_500)
        )
        setASong.sourceSongId = canonicalSongId
        setASong.normalizeChartVariants()

        let updatedLocs = LibraryBrowserManager.shared.persistSongChartsToExistingLibraries(
            song: setASong,
            cloudSongsDirOverride: cloudSongsDir,
            localSongsDirOverride: localSongsDir
        )
        #expect(updatedLocs == ["Cloud"])

        // Set B has the SAME canonical song linked via sourceSongId, but with a DIFFERENT display title
        var setBSong = Song(
            title: "O Come O Come Emmanuel (Live)",
            artist: "Traditional",
            bpm: 69.0,
            musicalKey: "Em",
            sections: [secVerse],
            chart: oldChart,
            chartsUpdatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        setBSong.sourceSongId = canonicalSongId
        setBSong.normalizeChartVariants()

        let engineB = MultitrackAudioEngine()
        engineB.currentSetlist = Setlist(name: "Set B", songs: [setBSong])
        engineB.currentSongIndex = 0
        engineB.currentSong = setBSong

        engineB.syncLibraryArrangementsForCurrentSetlist(
            cloudSongsDirOverride: cloudSongsDir,
            localSongsDirOverride: localSongsDir
        )

        let syncedVariants = engineB.currentSetlist.songs[0].resolvedChartVariants
        #expect(syncedVariants.count == 2)
        #expect(syncedVariants.first(where: { $0.isDefault })?.chart.sections.first?.lines.first?.plainLyrics == "Fixed chord chart")
        #expect(syncedVariants.first(where: { $0.name == "Lead Sheet (PDF)" })?.pdfData == pdfBytes)
        #expect(engineB.currentSong.chart?.sections.first?.lines.first?.plainLyrics == "Fixed chord chart")
    }

    @MainActor
    @Test func syncLibraryChartsAcrossSetlistsWorksForSetlistOnlySongsViaJellyCloudCharts() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("SetlistOnlyJellyChartSync-\(UUID().uuidString)", isDirectory: true)
        let cloudSongsDir = tempRoot.appendingPathComponent("Songs", isDirectory: true)
        let localSongsDir = tempRoot.appendingPathComponent("LocalSongs", isDirectory: true)
        try fm.createDirectory(at: cloudSongsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: localSongsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Song exists ONLY in Setlist A & Setlist B (no .pbsong in Songs/)
        let sharedSongId = UUID()
        let secVerse = SongSection(name: "Verse 1", startTime: 0.0, audioStartTime: 0.0, duration: 16.0)
        var chordProChart = ChordProParser.parse("{title: Christmas Eve Opener}\n{key: D}\n{c: Verse 1}\n[D]Joy to the world\n", defaultTitle: "Christmas Eve Opener", defaultKey: "D")
        chordProChart.refreshRevisionHash()
        let pdfBytes = Data("%PDF-1.4\n%%EOF\n".utf8)
        let vChordPro = SongChartVariant(name: "ChordPro", instrumentRole: .chordChart, chart: chordProChart, isDefault: true)
        let vPdf = SongChartVariant(
            name: "Lead Sheet (PDF)",
            instrumentRole: .vocals,
            chart: SongChart(title: "Christmas Eve Opener", baseKey: "D", sourceFormat: .pdf, sections: []),
            pdfData: pdfBytes,
            isDefault: false
        )

        var setASong = Song(
            id: sharedSongId,
            title: "Christmas Eve Opener",
            artist: "",
            bpm: 120.0,
            musicalKey: "D",
            sections: [secVerse],
            chartVariants: [vChordPro, vPdf],
            chartsUpdatedAt: Date(timeIntervalSince1970: 1_700_001_000)
        )
        setASong.normalizeChartVariants()

        let updatedLocs = LibraryBrowserManager.shared.persistSongChartsToExistingLibraries(
            song: setASong,
            cloudSongsDirOverride: cloudSongsDir,
            localSongsDirOverride: localSongsDir,
            cloudRootOverride: tempRoot
        )
        #expect(updatedLocs == ["Cloud"])

        // Set B has the same setlist-only song with no chart yet
        let setBSong = Song(
            id: sharedSongId,
            title: "Christmas Eve Opener",
            artist: "",
            bpm: 120.0,
            musicalKey: "D",
            sections: [secVerse]
        )

        let engineB = MultitrackAudioEngine()
        engineB.currentSetlist = Setlist(name: "Christmas Eve 2026 - Hutto", songs: [setBSong])
        engineB.currentSongIndex = 0
        engineB.currentSong = setBSong

        engineB.syncLibraryArrangementsForCurrentSetlist(
            cloudSongsDirOverride: cloudSongsDir,
            localSongsDirOverride: localSongsDir,
            cloudRootOverride: tempRoot
        )

        let syncedVariants = engineB.currentSetlist.songs[0].resolvedChartVariants
        #expect(syncedVariants.count == 2)
        #expect(syncedVariants.first(where: { $0.isDefault })?.chart.sections.first?.lines.first?.plainLyrics == "Joy to the world")
        #expect(syncedVariants.first(where: { $0.name == "Lead Sheet (PDF)" })?.pdfData == pdfBytes)
        #expect(engineB.currentSong.chart?.sections.first?.lines.first?.plainLyrics == "Joy to the world")
    }

    @MainActor
    @Test func syncLibraryChartsPullsLegacySingleFileJellyCloudChartWithoutVariantsManifest() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("LegacyJellyChartSync-\(UUID().uuidString)", isDirectory: true)
        let cloudSongsDir = tempRoot.appendingPathComponent("Songs", isDirectory: true)
        let localSongsDir = tempRoot.appendingPathComponent("LocalSongs", isDirectory: true)
        let chartsDir = tempRoot.appendingPathComponent("Jelly/Charts", isDirectory: true)
        try fm.createDirectory(at: cloudSongsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: localSongsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: chartsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sharedSongId = UUID()
        let secVerse = SongSection(name: "Verse 1", startTime: 0.0, audioStartTime: 0.0, duration: 16.0)
        var pdfChart = SongChart(title: "Silent Night, Holy Night", baseKey: "A", sourceFormat: .pdf, sections: [])
        pdfChart.refreshRevisionHash()
        let pdfBytes = Data("%PDF-1.4\n%SilentNight\n%%EOF\n".utf8)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(pdfChart).write(to: chartsDir.appendingPathComponent("\(sharedSongId.uuidString).jellychart"))
        try pdfBytes.write(to: chartsDir.appendingPathComponent("\(sharedSongId.uuidString).pdf"))

        let index = JellyCloudIndex(
            charts: [
                JellyCloudChartIndexEntry(
                    songId: sharedSongId,
                    sourceSongId: nil,
                    title: "Silent Night, Holy Night",
                    artist: "",
                    baseKey: "A",
                    bpm: 75.0,
                    timeSignatureNumerator: 6,
                    timeSignatureDenominator: 8,
                    hasPdf: true,
                    revisionHash: pdfChart.revisionHash,
                    updatedAt: Date(timeIntervalSince1970: 1_700_002_000)
                )
            ]
        )
        try enc.encode(index).write(to: tempRoot.appendingPathComponent("Jelly/index.json"))

        let setBSong = Song(
            id: sharedSongId,
            title: "Silent Night, Holy Night",
            artist: "",
            bpm: 75.0,
            musicalKey: "A",
            sections: [secVerse]
        )

        let engineB = MultitrackAudioEngine()
        engineB.currentSetlist = Setlist(name: "Christmas Eve 2026 - Hutto", songs: [setBSong])
        engineB.currentSongIndex = 0
        engineB.currentSong = setBSong

        engineB.syncLibraryArrangementsForCurrentSetlist(
            cloudSongsDirOverride: cloudSongsDir,
            localSongsDirOverride: localSongsDir,
            cloudRootOverride: tempRoot
        )

        let syncedVariants = engineB.currentSetlist.songs[0].resolvedChartVariants
        #expect(syncedVariants.count == 1)
        #expect(syncedVariants[0].chart.sourceFormat == .pdf)
        #expect(syncedVariants[0].pdfData == pdfBytes)
        #expect(engineB.currentSong.chartPdfData == pdfBytes)
    }
}
