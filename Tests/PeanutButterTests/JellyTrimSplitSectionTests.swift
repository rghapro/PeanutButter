import Foundation
import Testing
import JellyChartKit
@testable import PeanutButter

@Suite("JellyChartKit Trimmed & Split Section Slicing")
struct JellyTrimSplitSectionTests {

    @Test
    func jellyArrangementSectionRefsComputesTrimAndSplitFractions() {
        let untrimmed = SongSection(
            name: "Verse 1",
            startTime: 0.0,
            audioStartTime: 0.0,
            duration: 16.0
        )

        let trimmedFirstHalf = SongSection(
            name: "Chorus",
            startTime: 16.0,
            audioStartTime: 16.0,
            duration: 8.0,
            originalAudioStartTime: 16.0,
            originalDuration: 16.0,
            leadingTrimDuration: 0.0,
            trailingTrimDuration: 8.0
        )

        let splitLeft = SongSection(
            name: "Bridge",
            startTime: 24.0,
            audioStartTime: 32.0,
            duration: 8.0
        )
        let splitRight = SongSection(
            name: "Bridge B",
            startTime: 32.0,
            audioStartTime: 40.0,
            duration: 8.0
        )
        let splitRenamed = SongSection(
            name: "Pre-Chorus",
            startTime: 40.0,
            audioStartTime: 48.0,
            duration: 8.0
        )

        let defaultBridge = SongSection(
            name: "Bridge",
            startTime: 32.0,
            audioStartTime: 32.0,
            duration: 16.0
        )
        let defaultInterlude = SongSection(
            name: "Interlude",
            startTime: 48.0,
            audioStartTime: 48.0,
            duration: 16.0
        )

        let song = Song(
            title: "Slice Test",
            bpm: 120.0,
            sections: [untrimmed, trimmedFirstHalf, splitLeft, splitRight, splitRenamed],
            defaultSections: [untrimmed, defaultBridge, defaultInterlude]
        )

        let refs = song.jellyArrangementSectionRefs()
        #expect(refs.count == 5)

        // Untrimmed -> nil fractions
        #expect(refs[0].trimStartFraction == nil)
        #expect(refs[0].trimEndFraction == nil)

        // Explicitly trimmed first half -> 0.0...0.5
        #expect(abs((refs[1].trimStartFraction ?? -1) - 0.0) < 1e-5)
        #expect(abs((refs[1].trimEndFraction ?? -1) - 0.5) < 1e-5)

        // Split halves derived from defaultSections -> 0.0...0.5 and 0.5...1.0
        #expect(abs((refs[2].trimStartFraction ?? -1) - 0.0) < 1e-5)
        #expect(abs((refs[2].trimEndFraction ?? -1) - 0.5) < 1e-5)
        #expect(abs((refs[3].trimStartFraction ?? -1) - 0.5) < 1e-5)
        #expect(abs((refs[3].trimEndFraction ?? -1) - 1.0) < 1e-5)

        // Split section renamed to a different name -> nil fractions (no false slice)
        #expect(refs[4].trimStartFraction == nil)
        #expect(refs[4].trimEndFraction == nil)
    }

    @Test
    func sectionMapperSlicesSplitAndManualLineRangeOverrides() {
        let chorusLines = [
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "C", lyric: "Line 1")]),
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "G", lyric: "Line 2")]),
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "Am", lyric: "Line 3")]),
            ChartLine(kind: .lyricAndChords, segments: [ChordLyricSegment(chord: "F", lyric: "Line 4")])
        ]
        let chorusChartSection = ChartSection(name: "Chorus", lines: chorusLines)

        let defaultChorus = SongSection(name: "Chorus", startTime: 0.0, audioStartTime: 0.0, duration: 16.0)
        let firstHalf = SongSection(name: "Chorus", startTime: 0.0, audioStartTime: 0.0, duration: 8.0)
        let secondHalf = SongSection(name: "Chorus B", startTime: 8.0, audioStartTime: 8.0, duration: 8.0)

        let song = Song(
            title: "Mapper Test",
            bpm: 120.0,
            sections: [firstHalf, secondHalf],
            defaultSections: [defaultChorus]
        )

        let refs = song.jellyArrangementSectionRefs()
        var chart = SongChart(title: "Mapper Test", sections: [chorusChartSection])

        let autoResolved = SectionMapper.resolve(arrangementSections: refs, chart: chart)
        #expect(autoResolved.count == 2)
        #expect(autoResolved[0].isSliced == true)
        #expect(autoResolved[0].sliceLabel == "1ST HALF")
        #expect(autoResolved[0].chartSection?.lines.map(\.plainLyrics) == ["Line 1", "Line 2"])

        #expect(autoResolved[1].isSliced == true)
        #expect(autoResolved[1].sliceLabel == "2ND HALF")
        #expect(autoResolved[1].chartSection?.lines.map(\.plainLyrics) == ["Line 3", "Line 4"])

        // Manual SectionBinding line range overrides automatic trim fractions
        chart.sectionBindings = [
            SectionBinding(
                arrangementSectionId: secondHalf.id,
                arrangementSectionName: secondHalf.name,
                chartSectionId: chorusChartSection.id,
                startLineIndex: 3,
                endLineIndex: 3
            )
        ]
        let manualResolved = SectionMapper.resolve(arrangementSections: refs, chart: chart)
        #expect(manualResolved[1].isSliced == true)
        #expect(manualResolved[1].sliceLabel == "LINE 4")
        #expect(manualResolved[1].chartSection?.lines.map(\.plainLyrics) == ["Line 4"])
        // First half stays unaffected
        #expect(manualResolved[0].chartSection?.lines.map(\.plainLyrics) == ["Line 1", "Line 2"])
    }

    @Test
    func arrangementRefsPopulateStartBarAndBarCount() {
        // 120 BPM, 4/4 => 2.0s per bar
        let intro = SongSection(name: "Intro", startTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let verse = SongSection(name: "Verse 1", startTime: 4.0, duration: 8.0, startMeasure: 3, measureCount: 4)
        let beatGrid = [
            BeatGridMarker(time: 0.0, bar: 1, beat: 1, instantaneousBPM: 120.0),
            BeatGridMarker(time: 2.0, bar: 2, beat: 1, instantaneousBPM: 120.0),
            BeatGridMarker(time: 4.0, bar: 3, beat: 1, instantaneousBPM: 120.0),
            BeatGridMarker(time: 6.0, bar: 4, beat: 1, instantaneousBPM: 120.0),
            BeatGridMarker(time: 8.0, bar: 5, beat: 1, instantaneousBPM: 120.0),
            BeatGridMarker(time: 10.0, bar: 6, beat: 1, instantaneousBPM: 120.0)
        ]

        let song = Song(
            title: "Bar Pill Test",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            sections: [intro, verse],
            beatGrid: beatGrid
        )

        let refs = song.jellyArrangementSectionRefs()
        #expect(refs.count == 2)
        #expect(refs[0].startBar == 1)
        #expect(refs[0].barCount == 2)
        #expect(refs[1].startBar == 3)
        #expect(refs[1].barCount == 4)

        // Fallback when beatGrid is empty
        let fallbackSong = Song(
            title: "Fallback Bar Pill Test",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            sections: [intro, verse],
            beatGrid: []
        )
        let fallbackRefs = fallbackSong.jellyArrangementSectionRefs()
        #expect(fallbackRefs[0].startBar == 1)
        #expect(fallbackRefs[0].barCount == 2)
        #expect(fallbackRefs[1].startBar == 3)
        #expect(fallbackRefs[1].barCount == 4)
    }

    @Test
    @MainActor
    func updateTransportPositionReflectsPerBarBeatGridTimeSignatures() {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.cancelAllSessionBackgroundTasks() }

        // Bar 1: 4/4 inferred from beat count (4 beats)
        // Bar 2: 2/4 inferred from beat count (2 beats)
        // Bar 3: explicit 6/8 on marker
        let beatGrid = [
            BeatGridMarker(time: 0.0, bar: 1, beat: 1, instantaneousBPM: 120.0),
            BeatGridMarker(time: 0.5, bar: 1, beat: 2, instantaneousBPM: 120.0),
            BeatGridMarker(time: 1.0, bar: 1, beat: 3, instantaneousBPM: 120.0),
            BeatGridMarker(time: 1.5, bar: 1, beat: 4, instantaneousBPM: 120.0),
            BeatGridMarker(time: 2.0, bar: 2, beat: 1, instantaneousBPM: 120.0),
            BeatGridMarker(time: 2.5, bar: 2, beat: 2, instantaneousBPM: 120.0),
            BeatGridMarker(time: 3.0, bar: 3, beat: 1, instantaneousBPM: 120.0, timeSignatureNumerator: 6, timeSignatureDenominator: 8),
            BeatGridMarker(time: 3.25, bar: 3, beat: 2, instantaneousBPM: 120.0, timeSignatureNumerator: 6, timeSignatureDenominator: 8)
        ]

        let song = Song(
            title: "Odd Meter Grid Test",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 3)],
            beatGrid: beatGrid
        )
        engine.currentSetlist = Setlist(name: "Meter Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.rebuildPrecomputedBeatGrid()

        engine.updateTransportPosition(to: 0.6)
        #expect(engine.transportPosition.bar == 1)
        #expect(engine.transportPosition.beat == 2)
        #expect(engine.transportPosition.currentTimeSignatureNumerator == 4)
        #expect(engine.transportPosition.currentTimeSignatureDenominator == 4)

        engine.updateTransportPosition(to: 2.1)
        #expect(engine.transportPosition.bar == 2)
        #expect(engine.transportPosition.beat == 1)
        #expect(engine.transportPosition.currentTimeSignatureNumerator == 2)
        #expect(engine.transportPosition.currentTimeSignatureDenominator == 4)

        engine.updateTransportPosition(to: 3.05)
        #expect(engine.transportPosition.bar == 3)
        #expect(engine.transportPosition.beat == 1)
        #expect(engine.transportPosition.currentTimeSignatureNumerator == 6)
        #expect(engine.transportPosition.currentTimeSignatureDenominator == 8)
    }

    @Test
    @MainActor
    func displayTimeAndSongTimeRoundTripWithLeadingAndTrailingTrim() throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }

        // Section 0 ("Count In"): 8 beats @ 120 BPM = 4.0s baseDuration, first 4 beats (2.0s) trimmed off
        var countIn = SongSection(
            name: "Count In",
            startTime: 0.0,
            audioStartTime: 2.0,
            duration: 2.0,
            startMeasure: 1,
            measureCount: 1
        )
        countIn.originalDuration = 4.0
        countIn.originalAudioStartTime = 0.0
        countIn.leadingTrimDuration = 2.0
        let verse = SongSection(
            name: "Verse 1",
            startTime: 2.0,
            audioStartTime: 4.0,
            duration: 8.0,
            startMeasure: 2,
            measureCount: 4
        )

        let song = Song(
            title: "Calm Christmas",
            artist: "Band",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            sections: [countIn, verse]
        )
        engine.currentSetlist = Setlist(name: "Test Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        // Enter Edit Mode (Song Sections / Setlist Song Map)
        engine.isEditDrawerOpen = true
        engine.selectedEditDrawerItem = .songSections
        #expect(engine.isEditingArrangement)

        // Expanded displaySections should show the full 4.0s Count In starting at 0.0
        #expect(abs((engine.displaySections.first?.duration ?? 0) - 4.0) < 0.001)
        #expect(abs(engine.displayTimeForSongPosition(0.0) - 2.0) < 0.001)

        // Scrolling back into the leading trimmed beats (0.0s .. 2.0s) maps cleanly to songTime 0.0
        #expect(abs(engine.songTimeForDisplayPosition(0.0) - 0.0) < 0.001)
        #expect(abs(engine.songTimeForDisplayPosition(1.0) - 0.0) < 0.001)
        // Scrolling to 2.5s in display coordinates maps to 0.5s in active song coordinates
        #expect(abs(engine.songTimeForDisplayPosition(2.5) - 0.5) < 0.001)
    }
}
