import Testing
import Foundation
@testable import PeanutButter

@Suite("Click & Pad Full Song Builder")
struct ClickAndPadFullSongTests {

    @MainActor
    @Test func fullSongModeStartsWithTwoBarCountOffAndNoInfiniteLoop() {
        let engine = MultitrackAudioEngine()
        engine.addClickAndPadToSetlist(
            name: "Custom Click Song",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            ambientPadEnabled: true,
            padPresetId: PadLibraryManager.shared.activePackId,
            musicalKey: "G",
            infiniteLoop: true,
            measures: 300,
            fullSongMode: true
        )

        #expect(engine.isCurrentSongStemlessClickAndPad)
        #expect(engine.currentSong.autoInfiniteLoop == false)
        #expect(engine.currentSong.sections.count == 1)
        let countOff = engine.currentSong.sections[0]
        #expect(countOff.name == "Count Off")
        #expect(countOff.abbreviation == "Co")
        #expect(countOff.measureCount == 2)
        #expect(abs(countOff.duration - 4.0) < 0.001)
        #expect(abs(engine.currentSongDuration - 4.0) < 0.001)
    }

    @MainActor
    @Test func insertResizeDuplicateAndRemoveBuildContiguousFullSongMap() {
        let engine = MultitrackAudioEngine()
        engine.addClickAndPadToSetlist(
            name: "Built Song",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            ambientPadEnabled: false,
            padPresetId: PadLibraryManager.shared.activePackId,
            musicalKey: "C",
            infiniteLoop: false,
            measures: 1,
            fullSongMode: true
        )

        // 1 bar @ 120 BPM 4/4 = 2.0s
        engine.insertStemlessSongSection(name: "Intro", abbreviation: "I", measures: 4, afterIndex: 0)
        engine.insertStemlessSongSection(name: "Verse 1", abbreviation: "V1", measures: 8, afterIndex: 1)
        engine.insertStemlessSongSection(name: "Chorus", abbreviation: "C", measures: 8, afterIndex: 2)
        engine.insertStemlessSongSection(name: "Ending", abbreviation: "E", measures: 1, afterIndex: 3)

        #expect(engine.currentSong.sections.map(\.name) == ["Count Off", "Intro", "Verse 1", "Chorus", "Ending"])
        #expect(engine.currentSong.sections.map(\.measureCount) == [2, 4, 8, 8, 1])
        #expect(engine.currentSong.sections.map(\.startMeasure) == [1, 3, 7, 15, 23])
        #expect(abs(engine.currentSongDuration - 46.0) < 0.001)
        #expect(engine.currentSong.defaultSections.count == 5)
        for sec in engine.currentSong.sections {
            #expect(abs(sec.sourceAudioStartTime - sec.startTime) < 0.001)
        }

        // Relabel & resize Chorus (8 bars) -> Bridge (16 bars)
        let chorusId = engine.currentSong.sections[3].id
        engine.updateSectionDetails(
            id: chorusId,
            name: "Bridge",
            abbreviation: "B",
            playGuideCue: true,
            playCountIn: true,
            includeNumberInGuide: true,
            measureCount: 16
        )
        #expect(engine.currentSong.sections[3].name == "Bridge")
        #expect(engine.currentSong.sections[3].measureCount == 16)
        #expect(engine.currentSong.sections[4].startMeasure == 31)
        #expect(abs(engine.currentSongDuration - 62.0) < 0.001)

        // Duplicate Bridge immediately after itself
        engine.duplicateSection(id: chorusId)
        #expect(engine.currentSong.sections.count == 6)
        #expect(engine.currentSong.sections[4].name == "Bridge")
        #expect(engine.currentSong.sections[4].measureCount == 16)
        #expect(abs(engine.currentSongDuration - 94.0) < 0.001)

        // Remove duplicated Bridge
        engine.removeSection(at: 4)
        #expect(engine.currentSong.sections.count == 5)
        #expect(abs(engine.currentSongDuration - 62.0) < 0.001)
    }

    @MainActor
    @Test func legacyInfiniteLoopAndFixedModesRemainUnchanged() {
        let engine = MultitrackAudioEngine()
        engine.addClickAndPadToSetlist(
            name: "Loop Click",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            ambientPadEnabled: false,
            padPresetId: PadLibraryManager.shared.activePackId,
            musicalKey: "C",
            infiniteLoop: true,
            measures: 16
        )
        #expect(engine.currentSong.autoInfiniteLoop == true)
        #expect(engine.currentSong.sections.map(\.name) == ["Count Off", "Click", "Ending"])
        #expect(engine.currentSong.sections.map(\.measureCount) == [2, 4, 1])

        engine.addClickAndPadToSetlist(
            name: "Fixed Click",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            ambientPadEnabled: false,
            padPresetId: PadLibraryManager.shared.activePackId,
            musicalKey: "C",
            infiniteLoop: false,
            measures: 16
        )
        #expect(engine.currentSong.autoInfiniteLoop == false)
        #expect(engine.currentSong.sections.map(\.name) == ["Count Off", "Click", "Ending"])
        #expect(engine.currentSong.sections.map(\.measureCount) == [2, 16, 1])
    }
}
