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
}
