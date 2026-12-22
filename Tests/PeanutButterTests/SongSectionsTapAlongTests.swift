import XCTest
@testable import PeanutButter

@MainActor
final class SongSectionsTapAlongTests: XCTestCase {
    private func makeEngine(bpm: Double = 120.0, bars: Int = 32) -> MultitrackAudioEngine {
        let engine = MultitrackAudioEngine()
        let secPerBar = (60.0 / bpm) * 4.0
        let totalDuration = secPerBar * Double(bars)
        engine.currentSong = Song(
            title: "Tap Along Test",
            bpm: bpm,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            sections: [
                SongSection(
                    name: "Intro",
                    abbreviation: "I",
                    startTime: 0.0,
                    audioStartTime: 0.0,
                    duration: totalDuration,
                    startMeasure: 1,
                    measureCount: bars,
                    originalAudioStartTime: 0.0,
                    originalDuration: totalDuration
                )
            ]
        )
        engine.currentSongDuration = totalDuration
        engine.rebuildPrecomputedBeatGrid()
        return engine
    }

    func testSnapTimeToBarDownbeatNearestVsNextBar() {
        let engine = makeEngine(bpm: 120.0, bars: 16) // 2.0s per bar

        // t = 2.4s (inside Bar 2): Nearest -> Bar 2 (2.0s), Next -> Bar 3 (4.0s)
        XCTAssertEqual(engine.snapTimeToBarDownbeat(2.4, mode: .nearestBar), 2.0, accuracy: 0.001)
        XCTAssertEqual(engine.snapTimeToBarDownbeat(2.4, mode: .nextBar), 4.0, accuracy: 0.001)

        // t = 3.6s (near end of Bar 2): both snap to Bar 3 (4.0s)
        XCTAssertEqual(engine.snapTimeToBarDownbeat(3.6, mode: .nearestBar), 4.0, accuracy: 0.001)
        XCTAssertEqual(engine.snapTimeToBarDownbeat(3.6, mode: .nextBar), 4.0, accuracy: 0.001)

        // t = 2.02s (right on Bar 2 downbeat within 80 ms): Next stays on Bar 2 (2.0s)
        XCTAssertEqual(engine.snapTimeToBarDownbeat(2.02, mode: .nextBar), 2.0, accuracy: 0.001)
    }

    func testAutoNumberingAndSameBarRelabeling() {
        let engine = makeEngine(bpm: 120.0, bars: 32) // 2.0s per bar

        let v = LiveSectionTapPreset.preset(forKey: "v")!
        let c = LiveSectionTapPreset.preset(forKey: "c")!
        let b = LiveSectionTapPreset.preset(forKey: "b")!
        let m = LiveSectionTapPreset.preset(forKey: "m")!
        let i = LiveSectionTapPreset.preset(forKey: "i")!
        let p = LiveSectionTapPreset.preset(forKey: "p")!
        let o = LiveSectionTapPreset.preset(forKey: "o")!
        let e = LiveSectionTapPreset.preset(forKey: "e")!

        // Bar 1 (0.0s) relabels initial Intro -> Verse 1
        let r1 = engine.stampLiveSection(preset: v, at: 0.0, snapMode: .nearestBar)
        XCTAssertEqual(r1?.section.name, "Verse 1")
        XCTAssertEqual(r1?.section.abbreviation, "V1")
        XCTAssertEqual(r1?.wasRelabeled, true)

        // Bar 5 (8.0s) -> Verse 2
        let r2 = engine.stampLiveSection(preset: v, at: 8.0, snapMode: .nearestBar)
        XCTAssertEqual(r2?.section.name, "Verse 2")
        XCTAssertEqual(r2?.section.abbreviation, "V2")
        XCTAssertEqual(r2?.wasRelabeled, false)

        // Bar 9 (16.0s) -> Chorus 1, Bar 13 (24.0s) -> Chorus 2
        XCTAssertEqual(engine.stampLiveSection(preset: c, at: 16.0, snapMode: .nearestBar)?.section.name, "Chorus 1")
        XCTAssertEqual(engine.stampLiveSection(preset: c, at: 24.0, snapMode: .nearestBar)?.section.name, "Chorus 2")

        // Bar 17 (32.0s) -> Bridge 1
        XCTAssertEqual(engine.stampLiveSection(preset: b, at: 32.0, snapMode: .nearestBar)?.section.name, "Bridge 1")

        // Bar 21 (40.0s) -> Marker 1, Bar 25 (48.0s) -> Marker 2
        let m1 = engine.stampLiveSection(preset: m, at: 40.0, snapMode: .nearestBar)
        let m2 = engine.stampLiveSection(preset: m, at: 48.0, snapMode: .nearestBar)
        XCTAssertEqual(m1?.section.name, "Marker 1")
        XCTAssertEqual(m1?.section.abbreviation, "M1")
        XCTAssertEqual(m2?.section.name, "Marker 2")
        XCTAssertEqual(m2?.section.abbreviation, "M2")

        // Non-auto-numbered presets keep exact base names
        XCTAssertEqual(engine.stampLiveSection(preset: i, at: 50.0, snapMode: .nearestBar)?.section.name, "Intro")
        XCTAssertEqual(engine.stampLiveSection(preset: p, at: 52.0, snapMode: .nearestBar)?.section.name, "Pre-Chorus")
        XCTAssertEqual(engine.stampLiveSection(preset: o, at: 54.0, snapMode: .nearestBar)?.section.name, "Outro")
        XCTAssertEqual(engine.stampLiveSection(preset: e, at: 56.0, snapMode: .nearestBar)?.section.name, "Ending")

        // Relabel Bar 5 (Verse 2) -> Chorus 3 in place without duplicating
        let countBefore = engine.currentSong.sections.count
        let relabel = engine.stampLiveSection(preset: c, at: 8.0, snapMode: .nearestBar)
        XCTAssertEqual(engine.currentSong.sections.count, countBefore)
        XCTAssertEqual(relabel?.wasRelabeled, true)
        XCTAssertEqual(relabel?.section.name, "Chorus 3")

        // Stamping V again after Verse 2 was relabeled away should produce Verse 2 (no skipped gap)
        let nextV = engine.stampLiveSection(preset: v, at: 58.0, snapMode: .nearestBar)
        XCTAssertEqual(nextV?.section.name, "Verse 2")
    }

    func testPresetsHotkeysAndEditModeStayOpen() {
        XCTAssertEqual(LiveSectionTapPreset.allPresets.count, 11)
        XCTAssertEqual(Set(LiveSectionTapPreset.allPresets.map(\.hotkey)).count, 11)
        XCTAssertEqual(LiveSectionTapPreset.hotkeyBadge(forStandardSectionName: "Verse"), "V")
        XCTAssertNil(LiveSectionTapPreset.hotkeyBadge(forStandardSectionName: "Verse 1"))
        XCTAssertEqual(LiveSectionTapPreset.hotkeyBadge(forStandardSectionName: "Marker"), "M")
        XCTAssertEqual(SongSection.abbreviation(for: "Tag"), "Tg")
        XCTAssertEqual(SongSection.abbreviation(for: "Tag 2"), "Tg2")
        XCTAssertEqual(SongSection.abbreviation(for: "Turnaround"), "Ta")
        XCTAssertEqual(SongSection.abbreviation(for: "Turnaround 2"), "Ta2")
        XCTAssertEqual(LiveSectionTapPreset.preset(forKey: "g")?.abbreviation, "Tg")
        XCTAssertEqual(LiveSectionTapPreset.preset(forKey: "t")?.abbreviation, "Ta")

        let engine = makeEngine()
        engine.isEditDrawerOpen = true
        engine.selectedEditDrawerItem = .songSections
        engine.isEditingTempoCurve = false
        XCTAssertTrue(engine.isSongSectionsEditModeActive)
        XCTAssertTrue(engine.isCueTapAlongEditModeActive)

        // While editing Tempo Curve, section tap-along disables so keys don't collide
        engine.isEditingTempoCurve = true
        XCTAssertFalse(engine.isSongSectionsEditModeActive)
        XCTAssertFalse(engine.isCueTapAlongEditModeActive)

        let prevMode = engine.sectionTapSnapMode
        defer { engine.sectionTapSnapMode = prevMode }
        engine.sectionTapSnapMode = .nextBar
        XCTAssertEqual(UserDefaults.standard.string(forKey: "PB_SongSections_tapSnapMode"), SectionTapSnapMode.nextBar.rawValue)
    }
}
