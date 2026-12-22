import Foundation
import Testing
@testable import PeanutButter

@Suite("MIDI Cues Tap-Along & Bus Lock")
struct MIDICuesTapAlongTests {

    @Test("MIDI Cues Tap-Along locks to armed bus (default Lyrics), isolates collision/velocity, and keeps Edit Mode open")
    @MainActor
    func midiCuesTapAlongStampingAndEditModeGuard() {
        let prevSavedBus = UserDefaults.standard.object(forKey: "PB_MIDI_tapAlongBus")
        let prevDisabled = MIDICueEngine.shared.disabledBuses
        UserDefaults.standard.removeObject(forKey: "PB_MIDI_tapAlongBus")
        MIDICueEngine.shared.disabledBuses = []
        defer {
            if let prevSavedBus {
                UserDefaults.standard.set(prevSavedBus, forKey: "PB_MIDI_tapAlongBus")
            } else {
                UserDefaults.standard.removeObject(forKey: "PB_MIDI_tapAlongBus")
            }
            MIDICueEngine.shared.disabledBuses = prevDisabled
        }

        let engine = MultitrackAudioEngine()
        #expect(engine.midiTapAlongBus == .lyrics)
        #expect(engine.resolvedMIDITapAlongBus == .lyrics)

        let v1 = SongSection(name: "Verse 1", startTime: 0.0, audioStartTime: 0.0, duration: 16.0)
        let song = Song(
            title: "MIDI Tap Song",
            artist: "",
            bpm: 120.0, // 1 beat = 0.5s, 1/8th note = 0.25s
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            sections: [v1]
        )
        engine.currentSetlist = Setlist(name: "Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.isMIDIMuted = true
        engine.playbackState = .playing

        engine.isEditDrawerOpen = true
        engine.selectedEditDrawerItem = .midiCues
        engine.isEditMIDICuesMode = true
        #expect(engine.isMIDICuesEditModeActive == true)
        #expect(engine.isCueTapAlongEditModeActive == true)

        // Seed a .lights1 cue (note 24, vel 127) directly on 0.25s;
        // Lyrics tap at 0.18s (snapping to 0.25s) must NOT be blocked, must stay on .lyrics, G-1 (19), vel 1.
        engine.currentSong.midiCues.append(
            MIDICue(time: 0.25, sectionId: v1.id, bus: .lights1, messageType: .note, primaryValue: 24, secondaryValue: 127)
        )

        let c1 = engine.stampNextMIDICue(at: 0.18)
        #expect(c1 != nil)
        #expect(abs((c1?.time ?? -1) - 0.25) < 0.01)
        #expect(c1?.bus == .lyrics)
        #expect(c1?.messageType == .note)
        #expect(c1?.primaryValue == 19)
        #expect(c1?.secondaryValue == 1)
        #expect(c1?.sectionId == v1.id)

        // Double-bounce within 0.04s of snapped slot (0.25s) on the SAME bus (.lyrics) is rejected
        #expect(engine.stampNextMIDICue(at: 0.26) == nil)
        #expect(engine.currentSong.midiCues.filter { $0.bus == .lyrics }.count == 1)

        // Place another .lights1 cue between Lyrics taps; Lyrics velocity must still increment 1 -> 2 -> 3
        engine.currentSong.midiCues.append(
            MIDICue(time: 0.50, sectionId: v1.id, bus: .lights1, messageType: .note, primaryValue: 30, secondaryValue: 99)
        )

        let c2 = engine.stampNextMIDICue(at: 0.72) // snaps to 0.75s
        #expect(abs((c2?.time ?? -1) - 0.75) < 0.01)
        #expect(c2?.bus == .lyrics)
        #expect(c2?.primaryValue == 19)
        #expect(c2?.secondaryValue == 2)

        let c3 = engine.stampNextMIDICue(at: 1.24) // snaps to 1.25s
        #expect(abs((c3?.time ?? -1) - 1.25) < 0.01)
        #expect(c3?.bus == .lyrics)
        #expect(c3?.secondaryValue == 3)

        // Switching Tap-Along bus to .lights1 inherits prior .lights1 cue note/velocity
        engine.midiTapAlongBus = .lights1
        let customCue = MIDICue(time: 4.0, sectionId: v1.id, bus: .lights1, messageType: .note, primaryValue: 24, secondaryValue: 10)
        engine.currentSong.midiCues.append(customCue)

        let c4 = engine.stampNextMIDICue(at: 4.48) // snaps to 4.50s
        #expect(abs((c4?.time ?? -1) - 4.50) < 0.01)
        #expect(c4?.bus == .lights1)
        #expect(c4?.primaryValue == 24)
        #expect(c4?.secondaryValue == 11)
        #expect(engine.selectedMIDICueId == c4?.id)
        #expect(engine.selectedMIDICueIds == [c4!.id])
    }
}
