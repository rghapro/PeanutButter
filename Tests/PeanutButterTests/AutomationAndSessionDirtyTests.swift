import Foundation
import Testing
@testable import PeanutButter

@Suite("Automation Detection & Phantom Dirty State")
struct AutomationAndSessionDirtyTests {

    @Test("setKeyAndTempo does not mark session dirty on no-op or background re-renders")
    @MainActor
    func setKeyAndTempoOnlyMarksDirtyWhenParametersChange() {
        let engine = MultitrackAudioEngine()
        defer { engine.clearAllTracks() }

        let song = Song(
            title: "Transposed Song",
            artist: "Band",
            bpm: 120.0,
            originalBPM: 120.0,
            musicalKey: "C",
            transposeSemitones: 2,
            preserveVocalFormants: true,
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 8.0)]
        )
        engine.currentSetlist = Setlist(name: "Test Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.markSessionSaved()
        #expect(engine.hasUnsavedChanges == false)

        // Calling with identical key/tempo/formants (e.g., after background hydration) must NOT set red dot
        engine.setKeyAndTempo(forSongIndex: 0)
        #expect(engine.hasUnsavedChanges == false)

        // Calling with markChanged: false must NOT set red dot even if parameters differ
        engine.setKeyAndTempo(semitones: 3, forSongIndex: 0, markChanged: false)
        #expect(engine.hasUnsavedChanges == false)

        // User-initiated real change MUST set red dot
        engine.setKeyAndTempo(semitones: 4, forSongIndex: 0)
        #expect(engine.hasUnsavedChanges == true)

        engine.markSessionSaved()
        #expect(engine.hasUnsavedChanges == false)

        // Real tempo change MUST set red dot
        engine.setKeyAndTempo(tempoBPM: 126.0, forSongIndex: 0)
        #expect(engine.hasUnsavedChanges == true)
    }

    @Test("isTrackAutomated detects single full-snapshot cue changes against base mix")
    @MainActor
    func isTrackAutomatedSingleCueDetection() {
        let engine = MultitrackAudioEngine()
        defer { engine.clearAllTracks() }

        let ag = StemTrack(name: "AG", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        let keys = StemTrack(name: "Keys", role: .stem, volume: 0.70, pan: 0.0, isMuted: false)
        let eg = StemTrack(name: "EG 1", role: .stem, volume: 0.65, pan: -0.2, isMuted: false)
        engine.tracks = [ag, keys, eg]

        let sec = SongSection(name: "Chorus", startTime: 0.0, duration: 16.0)
        var song = Song(title: "Auto Track Test", artist: "Band", bpm: 120.0, sections: [sec])
        engine.currentSetlist = Setlist(name: "Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.currentSongDuration = 16.0
        engine.captureBaseMixSnapshot()

        // Single full-snapshot cue that only mutes AG and pans EG 1 (Keys stays at base mix)
        let pt = AutomationPoint(
            id: UUID(),
            time: 4.0,
            name: "Chorus Auto",
            sectionId: sec.id,
            trackFaders: [ag.id: 0.80, keys.id: 0.70, eg.id: 0.65],
            trackPans: [ag.id: 0.0, keys.id: 0.0, eg.id: 0.35],
            trackMutes: [ag.id: true, keys.id: false, eg.id: false],
            busFaders: [:],
            busMutes: [:]
        )
        song.automationPoints = [pt]
        engine.currentSong = song

        #expect(engine.isTrackAutomated(ag.id) == true)
        #expect(engine.isTrackAutomated(eg.id) == true)
        #expect(engine.isTrackAutomated(keys.id) == false)
    }

    @Test("isBusAutomated detects single full-snapshot cue changes case-insensitively against base mix")
    @MainActor
    func isBusAutomatedSingleCueDetection() {
        let engine = MultitrackAudioEngine()
        defer { engine.clearAllTracks() }

        let drumsBus = AudioBus(name: "Drums", volume: 0.80, isMuted: false)
        let keysBus = AudioBus(name: "Keys", volume: 0.80, isMuted: false)
        engine.busses = [drumsBus, keysBus]

        let sec = SongSection(name: "Bridge", startTime: 0.0, duration: 16.0)
        var song = Song(title: "Auto Bus Test", artist: "Band", bpm: 120.0, sections: [sec])
        engine.currentSetlist = Setlist(name: "Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.currentSongDuration = 16.0
        engine.captureBaseMixSnapshot()

        let pt = AutomationPoint(
            id: UUID(),
            time: 2.0,
            name: "Bridge Auto",
            sectionId: sec.id,
            trackFaders: [:],
            trackPans: [:],
            trackMutes: [:],
            busFaders: ["drums": 0.45, "Keys": 0.80],
            busMutes: ["Drums": false, "Keys": false]
        )
        song.automationPoints = [pt]
        engine.currentSong = song

        #expect(engine.isBusAutomated("Drums") == true)
        #expect(engine.isBusAutomated("Keys") == false)
    }

    @Test("isPadAutomated detects pad automation without false positives on regular track cues")
    @MainActor
    func isPadAutomatedDetection() {
        let engine = MultitrackAudioEngine()
        defer { engine.clearAllTracks() }

        let ag = StemTrack(name: "AG", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        engine.tracks = [ag]
        engine.padChannelVolume = 0.80
        engine.padChannelPan = 0.0
        engine.padChannelMuted = false

        let sec = SongSection(name: "Verse", startTime: 0.0, duration: 16.0)
        var song = Song(title: "Pad Auto Test", artist: "Band", bpm: 120.0, sections: [sec])
        engine.currentSetlist = Setlist(name: "Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.currentSongDuration = 16.0
        engine.captureBaseMixSnapshot()

        // Regular track-only cue must NOT highlight Pad
        song.automationPoints = [
            AutomationPoint(
                id: UUID(),
                time: 2.0,
                name: "AG Mute",
                sectionId: sec.id,
                trackFaders: [ag.id: 0.80],
                trackPans: [ag.id: 0.0],
                trackMutes: [ag.id: true],
                busFaders: [:],
                busMutes: [:]
            )
        ]
        engine.currentSong = song
        #expect(engine.isPadAutomated == false)

        // Pad volume change relative to base state MUST highlight Pad
        song.automationPoints = [
            AutomationPoint(
                id: UUID(),
                time: 4.0,
                name: "Pad Swell",
                sectionId: sec.id,
                trackFaders: [:],
                trackPans: [:],
                trackMutes: [:],
                busFaders: [:],
                busMutes: [:],
                padVolume: 0.35
            )
        ]
        engine.currentSong = song
        #expect(engine.isPadAutomated == true)

        // Explicit pad key trigger MUST highlight Pad
        song.automationPoints = [
            AutomationPoint(
                id: UUID(),
                time: 6.0,
                name: "Pad Key",
                sectionId: sec.id,
                trackFaders: [:],
                trackPans: [:],
                trackMutes: [:],
                busFaders: [:],
                busMutes: [:],
                padKey: "G"
            )
        ]
        engine.currentSong = song
        #expect(engine.isPadAutomated == true)
    }

    @Test
    func rightAlignedTextFieldPreservesTrailingSpacesAndNormalizesBack() {
        let cases: [(input: String, expectedDisplay: String)] = [
            ("", ""),
            ("Sunday", "Sunday"),
            ("Sunday ", "Sunday \u{200D}"),
            ("Sunday  ", "Sunday  \u{200D}"),
            ("Sunday Morning ", "Sunday Morning \u{200D}"),
            ("Christmas Eve 2026 - RR  ", "Christmas Eve 2026 - RR  \u{200D}"),
            ("   ", "   \u{200D}"),
            ("Sunday M", "Sunday M"),
            ("A\u{00A0}B ", "A B \u{200D}")
        ]

        for testCase in cases {
            let display = RightAlignedTextField.displayStringPreservingTrailingSpaces(testCase.input)
            #expect(display == testCase.expectedDisplay)

            let normalized = RightAlignedTextField.normalizeSpaces(display)
            let expectedNormalized = testCase.input.replacingOccurrences(of: "\u{00A0}", with: " ")
            #expect(normalized == expectedNormalized)
            #expect(!normalized.contains("\u{200D}"))
            #expect(!normalized.contains("\u{00A0}"))
        }

        // Caret mapping checks for TextKit 2 sentinel edits
        let r1 = RightAlignedTextField.mappedSelectionRange(
            from: "Sunday ",
            selection: NSRange(location: 7, length: 0),
            to: "Sunday \u{200D}"
        )
        #expect(r1 == NSRange(location: 8, length: 0))

        let r2 = RightAlignedTextField.mappedSelectionRange(
            from: "Sunday \u{200D} ",
            selection: NSRange(location: 9, length: 0),
            to: "Sunday  \u{200D}"
        )
        #expect(r2 == NSRange(location: 9, length: 0))

        let r3 = RightAlignedTextField.mappedSelectionRange(
            from: "Sunday \u{200D}M",
            selection: NSRange(location: 9, length: 0),
            to: "Sunday M"
        )
        #expect(r3 == NSRange(location: 8, length: 0))

        let r4 = RightAlignedTextField.mappedSelectionRange(
            from: "SunXday \u{200D}",
            selection: NSRange(location: 4, length: 0),
            to: "SunXday \u{200D}"
        )
        #expect(r4 == NSRange(location: 4, length: 0))
    }

    @Test
    func effectiveDurationTracksArrangementAndTempoScaling() {
        let defaultSec = SongSection(name: "Full", abbreviation: "V1", startTime: 0, duration: 342, startMeasure: 1, measureCount: 64)
        let shortSec = SongSection(name: "Short", abbreviation: "V1", startTime: 0, duration: 258, startMeasure: 1, measureCount: 48)
        let liveEditedSec = SongSection(name: "Live", abbreviation: "V1", startTime: 0, duration: 300, startMeasure: 1, measureCount: 56)
        let fastSec = SongSection(name: "Fast", abbreviation: "V1", startTime: 0, duration: 200, startMeasure: 1, measureCount: 40)

        let shortArr = SavedArrangement(name: "Short Version", sections: [shortSec], bpm: 120)
        let fastArr = SavedArrangement(name: "Upbeat", sections: [fastSec], bpm: 150)

        let song = Song(
            title: "Test Song",
            bpm: 120,
            originalBPM: 120,
            sections: [liveEditedSec],
            defaultSections: [defaultSec],
            savedArrangements: [shortArr, fastArr],
            activeArrangementId: shortArr.id
        )

        #expect(Song.formatDurationMMSS(258) == "4:18")
        #expect(Song.formatDurationMMSS(342) == "5:42")

        // Active arrangement uses live `sections` (including unsaved edits)
        #expect(abs(song.effectiveDuration(forArrangementId: shortArr.id) - 300.0) < 0.01)

        // Default (`nil`) uses `defaultSections`
        #expect(abs(song.effectiveDuration(forArrangementId: nil) - 342.0) < 0.01)

        // Saved arrangement with custom BPM scales cleanly (`120 / 150`)
        #expect(abs(song.effectiveDuration(forArrangementId: fastArr.id) - 160.0) < 0.01)

        // Explicit tempo override scales preview duration (`120 / 160`)
        #expect(abs(song.effectiveDuration(forArrangementId: shortArr.id, targetBPM: 160) - 225.0) < 0.01)
    }

    @Test
    func verticalFaderDragStateRequiresCapGrabAndRelativeOffset() {
        let slotWidth: CGFloat = 50
        let slotHeight: CGFloat = 234
        let capWidth: CGFloat = 42
        let capHeight: CGFloat = 34
        let travel: CGFloat = slotHeight - capHeight // 200
        let currentVolume: Float = 0.50
        let capY = VerticalFaderDragState.capCenterY(normalizedVolume: currentVolume, capHeight: capHeight, travel: travel)
        #expect(abs(capY - 117.0) < 0.01)

        var state = VerticalFaderDragState()

        // 1. Clicking / dragging empty groove above the cap does nothing and never commits
        let above = CGPoint(x: 25, y: 20)
        #expect(state.handleChanged(
            startLocation: above,
            currentLocation: above,
            currentVolume: currentVolume,
            slotWidth: slotWidth,
            slotHeight: slotHeight,
            capWidth: capWidth,
            capHeight: capHeight,
            travel: travel,
            isCommandDown: false,
            now: 1.0,
            doubleClickInterval: 0.4
        ) == .none)
        #expect(state.handleChanged(
            startLocation: above,
            currentLocation: CGPoint(x: 25, y: 60),
            currentVolume: currentVolume,
            slotWidth: slotWidth,
            slotHeight: slotHeight,
            capWidth: capWidth,
            capHeight: capHeight,
            travel: travel,
            isCommandDown: false,
            now: 1.1,
            doubleClickInterval: 0.4
        ) == .none)
        #expect(state.handleEnded(startLocation: above, endLocation: CGPoint(x: 25, y: 60), capHeight: capHeight, slotHeight: slotHeight, travel: travel, now: 1.2) == .none)

        // 2. Command-click on empty groove does nothing; Command-click on cap resets
        #expect(state.handleChanged(
            startLocation: CGPoint(x: 25, y: 210),
            currentLocation: CGPoint(x: 25, y: 210),
            currentVolume: currentVolume,
            slotWidth: slotWidth,
            slotHeight: slotHeight,
            capWidth: capWidth,
            capHeight: capHeight,
            travel: travel,
            isCommandDown: true,
            now: 2.0,
            doubleClickInterval: 0.4
        ) == .none)
        _ = state.handleEnded(startLocation: CGPoint(x: 25, y: 210), endLocation: CGPoint(x: 25, y: 210), capHeight: capHeight, slotHeight: slotHeight, travel: travel, now: 2.05)

        let onCapEdge = CGPoint(x: 25, y: capY - 12)
        #expect(state.handleChanged(
            startLocation: onCapEdge,
            currentLocation: onCapEdge,
            currentVolume: currentVolume,
            slotWidth: slotWidth,
            slotHeight: slotHeight,
            capWidth: capWidth,
            capHeight: capHeight,
            travel: travel,
            isCommandDown: true,
            now: 3.0,
            doubleClickInterval: 0.4
        ) == .resetToDefault)
        #expect(state.handleEnded(startLocation: onCapEdge, endLocation: onCapEdge, capHeight: capHeight, slotHeight: slotHeight, travel: travel, now: 3.05) == .none)

        // 3. Double-click on empty groove does nothing; double-click on cap resets
        #expect(state.handleChanged(startLocation: above, currentLocation: above, currentVolume: currentVolume, slotWidth: slotWidth, slotHeight: slotHeight, capWidth: capWidth, capHeight: capHeight, travel: travel, isCommandDown: false, now: 4.0, doubleClickInterval: 0.4) == .none)
        _ = state.handleEnded(startLocation: above, endLocation: above, capHeight: capHeight, slotHeight: slotHeight, travel: travel, now: 4.05)
        #expect(state.handleChanged(startLocation: above, currentLocation: above, currentVolume: currentVolume, slotWidth: slotWidth, slotHeight: slotHeight, capWidth: capWidth, capHeight: capHeight, travel: travel, isCommandDown: false, now: 4.15, doubleClickInterval: 0.4) == .none)
        _ = state.handleEnded(startLocation: above, endLocation: above, capHeight: capHeight, slotHeight: slotHeight, travel: travel, now: 4.2)

        // First stationary tap on cap does NOT commit
        #expect(state.handleChanged(startLocation: onCapEdge, currentLocation: onCapEdge, currentVolume: currentVolume, slotWidth: slotWidth, slotHeight: slotHeight, capWidth: capWidth, capHeight: capHeight, travel: travel, isCommandDown: false, now: 5.0, doubleClickInterval: 0.4) == .none)
        #expect(state.handleEnded(startLocation: onCapEdge, endLocation: onCapEdge, capHeight: capHeight, slotHeight: slotHeight, travel: travel, now: 5.05) == .none)
        // Second tap within interval resets
        #expect(state.handleChanged(startLocation: onCapEdge, currentLocation: onCapEdge, currentVolume: currentVolume, slotWidth: slotWidth, slotHeight: slotHeight, capWidth: capWidth, capHeight: capHeight, travel: travel, isCommandDown: false, now: 5.2, doubleClickInterval: 0.4) == .resetToDefault)
        _ = state.handleEnded(startLocation: onCapEdge, endLocation: onCapEdge, capHeight: capHeight, slotHeight: slotHeight, travel: travel, now: 5.25)

        // 4. Relative drag from top edge of cap has zero jump on press and tracks 1:1
        #expect(state.handleChanged(startLocation: onCapEdge, currentLocation: onCapEdge, currentVolume: currentVolume, slotWidth: slotWidth, slotHeight: slotHeight, capWidth: capWidth, capHeight: capHeight, travel: travel, isCommandDown: false, now: 10.0, doubleClickInterval: 0.4) == .none)
        let draggedUp20 = CGPoint(x: 25, y: onCapEdge.y - 20)
        if case .setLiveVolume(let vol) = state.handleChanged(startLocation: onCapEdge, currentLocation: draggedUp20, currentVolume: currentVolume, slotWidth: slotWidth, slotHeight: slotHeight, capWidth: capWidth, capHeight: capHeight, travel: travel, isCommandDown: false, now: 10.1, doubleClickInterval: 0.4) {
            // Moving up 20pt on 200pt travel adds exactly +0.10 volume (0.50 -> 0.60)
            #expect(abs(vol - 0.60) < 0.005)
        } else {
            Issue.record("Expected live volume update when dragging cap")
        }
        if case .commitVolume(let committed) = state.handleEnded(startLocation: onCapEdge, endLocation: draggedUp20, capHeight: capHeight, slotHeight: slotHeight, travel: travel, now: 10.2) {
            #expect(abs(committed - 0.60) < 0.005)
        } else {
            Issue.record("Expected commitVolume on drag end")
        }
    }

    @Test("sparse automation recording and per-item removal support separate Undo/Redo steps")
    @MainActor
    func sparseAutomationRecordingAndPerItemRemovalWithUndoRedo() {
        let engine = MultitrackAudioEngine()
        defer { engine.clearAllTracks() }

        let eg1 = StemTrack(name: "EG 1", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        let keys1 = StemTrack(name: "Keys 1", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        let piano = StemTrack(name: "Piano", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        let drumsBus = AudioBus(name: "Drums", volume: 0.80, isMuted: false)
        engine.tracks = [eg1, keys1, piano]
        engine.busses = [drumsBus]
        engine.padChannelVolume = 0.80
        engine.padChannelPan = 0.0
        engine.padChannelMuted = false
        engine.isMIDIMuted = false

        let sec = SongSection(name: "Bridge", startTime: 0.0, duration: 16.0)
        let song = Song(title: "Sparse Auto Test", artist: "Band", bpm: 120.0, sections: [sec])
        engine.currentSetlist = Setlist(name: "Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.currentSongDuration = 16.0
        engine.captureBaseMixSnapshot()
        engine.resetUndoHistoryToCurrentState()

        engine.isEditAutomationMode = true
        let cue = engine.addAutomationPoint(name: "Bridge Drop", time: 4.0, transitionBeats: 0, descriptionText: "")
        #expect(engine.recordedAutomationItems(for: cue.id).isEmpty)

        // Record sparse changes across track, bus, Pad, and MIDI
        eg1.isMuted = true
        engine.updateTrackParameters(track: eg1)

        drumsBus.volume = 0.50
        engine.updateBusParameters(bus: drumsBus)

        engine.recordAutomationPadActive(true)
        engine.recordAutomationPadKey("D")

        engine.isMIDIMuted = true
        engine.recordAutomationMIDIMuted(true)

        #expect(engine.isTrackAutomated(eg1.id) == true)
        #expect(engine.isTrackAutomated(piano.id) == false)
        #expect(engine.isBusAutomated("Drums") == true)
        #expect(engine.isPadAutomated == true)

        let items = engine.recordedAutomationItems(for: cue.id)
        #expect(items.count == 5)
        #expect(items.contains { $0.kind == .track(eg1.id) })
        #expect(items.contains { $0.kind == .bus("Drums") })
        #expect(items.contains { $0.kind == .padActive })
        #expect(items.contains { $0.kind == .padKey })
        #expect(items.contains { $0.kind == .midiMuted })

        // Rapidly remove two items back-to-back: each must be a distinct Undo step
        engine.removeAutomationItem(.track(eg1.id), from: cue.id)
        #expect(eg1.isMuted == false)
        #expect(engine.isTrackAutomated(eg1.id) == false)

        engine.removeAutomationItem(.padKey, from: cue.id)
        let afterBothRemoved = engine.recordedAutomationItems(for: cue.id)
        #expect(afterBothRemoved.count == 3)
        #expect(afterBothRemoved.contains { $0.kind == .padActive })
        #expect(!afterBothRemoved.contains { $0.kind == .padKey })
        #expect(!afterBothRemoved.contains { $0.kind == .track(eg1.id) })

        // First Undo restores Pad Key ONLY (EG 1 stays removed)
        engine.undo()
        let afterUndo1 = engine.recordedAutomationItems(for: cue.id)
        #expect(afterUndo1.contains { $0.kind == .padKey })
        #expect(!afterUndo1.contains { $0.kind == .track(eg1.id) })
        #expect(eg1.isMuted == false)

        // Second Undo restores EG 1 AND its muted state AND green highlight
        engine.undo()
        let afterUndo2 = engine.recordedAutomationItems(for: cue.id)
        #expect(afterUndo2.contains { $0.kind == .track(eg1.id) })
        #expect(eg1.isMuted == true)
        #expect(engine.isTrackAutomated(eg1.id) == true)

        // Redo removes EG 1 again and restores its base mix state
        engine.redo()
        let afterRedo = engine.recordedAutomationItems(for: cue.id)
        #expect(!afterRedo.contains { $0.kind == .track(eg1.id) })
        #expect(eg1.isMuted == false)
        #expect(engine.isTrackAutomated(eg1.id) == false)

        // Recording another track does NOT re-add previously removed EG 1
        piano.isMuted = true
        engine.updateTrackParameters(track: piano)
        let afterPiano = engine.recordedAutomationItems(for: cue.id)
        #expect(afterPiano.contains { $0.kind == .track(piano.id) })
        #expect(!afterPiano.contains { $0.kind == .track(eg1.id) })

        // Undo/Redo restores live isMIDIMuted when undoing MIDI Mute removal
        engine.removeAutomationItem(.midiMuted, from: cue.id)
        #expect(engine.isMIDIMuted == false)
        engine.undo()
        #expect(engine.isMIDIMuted == true)
        engine.redo()
        #expect(engine.isMIDIMuted == false)
    }

    @Test("removing an item from a legacy full-snapshot cue prunes untouched tracks cleanly")
    @MainActor
    func legacyFullSnapshotCuePerItemRemovalPrunesUntouchedTracksCleanly() {
        let engine = MultitrackAudioEngine()
        defer { engine.clearAllTracks() }

        let eg1 = StemTrack(name: "EG 1", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        let keys1 = StemTrack(name: "Keys 1", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        let piano = StemTrack(name: "Piano", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        engine.tracks = [eg1, keys1, piano]

        let sec = SongSection(name: "Chorus", startTime: 0.0, duration: 16.0)
        var song = Song(title: "Legacy Cue Test", artist: "Band", bpm: 120.0, sections: [sec])
        let legacyPoint = AutomationPoint(
            id: UUID(),
            time: 4.0,
            name: "Legacy Full Snapshot",
            sectionId: sec.id,
            trackFaders: [eg1.id: 0.80, keys1.id: 0.80, piano.id: 0.80],
            trackPans: [eg1.id: 0.0, keys1.id: 0.40, piano.id: 0.0],
            trackMutes: [eg1.id: true, keys1.id: false, piano.id: false],
            busFaders: [:],
            busMutes: [:]
        )
        song.automationPoints = [legacyPoint]
        engine.currentSetlist = Setlist(name: "Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.currentSongDuration = 16.0
        engine.captureBaseMixSnapshot()
        engine.resetUndoHistoryToCurrentState()

        let initialItems = engine.recordedAutomationItems(for: legacyPoint.id)
        #expect(initialItems.count == 2)
        #expect(initialItems.contains { $0.kind == .track(eg1.id) })
        #expect(initialItems.contains { $0.kind == .track(keys1.id) })
        #expect(!initialItems.contains { $0.kind == .track(piano.id) })

        engine.removeAutomationItem(.track(eg1.id), from: legacyPoint.id)
        #expect(engine.isTrackAutomated(eg1.id) == false)
        #expect(engine.isTrackAutomated(piano.id) == false)
        #expect(engine.isTrackAutomated(keys1.id) == true)
    }
}
