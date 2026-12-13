import Foundation
import CoreMIDI
import Darwin
import Testing
@testable import PeanutButter

@Suite("MIDI Clock Stability", .serialized)
struct MIDIClockStabilityTests {

    @MainActor
    @Test func startMIDIClockSeparatesStartByteFromTickZeroAndBatchesLookahead() {
        let engine = MIDICueEngine.shared
        let savedEnabled = engine.isMIDIClockEnabled
        let savedHook = engine.onClockPacketsScheduledForTesting
        defer {
            engine.stopMIDIClock()
            engine.flushClockQueueForTesting()
            engine.onClockPacketsScheduledForTesting = savedHook
            engine.isMIDIClockEnabled = savedEnabled
        }

        var batches: [[(bytes: [UInt8], timestamp: MIDITimeStamp)]] = []
        engine.onClockPacketsScheduledForTesting = { batch in
            batches.append(batch)
        }

        engine.isMIDIClockEnabled = true
        engine.startMIDIClock(bpm: 120.0, isResume: false)
        engine.flushClockQueueForTesting()

        // First batch: single 0xFA Start byte; second batch: batched 0xF8 pulses covering ~95 ms
        #expect(batches.count >= 2)
        #expect(batches[0].count == 1)
        #expect(batches[0][0].bytes == [0xFA])

        let pulses = batches[1]
        #expect(pulses.count >= 4) // 120 BPM = 20.833 ms/tick -> 4-5 ticks in 95 ms
        #expect(pulses.allSatisfy { $0.bytes == [0xF8] })

        // 0xFA must precede Tick 0 by ~2.0 ms
        let startTs = batches[0][0].timestamp
        let tick0Ts = pulses[0].timestamp
        #expect(tick0Ts > startTs)

        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let diffNanos = Double(tick0Ts - startTs) * Double(info.numer) / Double(info.denom)
        #expect(diffNanos >= 1_500_000.0 && diffNanos <= 2_500_000.0)

        // All timestamps in batch must be strictly increasing
        for i in 1..<pulses.count {
            #expect(pulses[i].timestamp > pulses[i - 1].timestamp)
        }
    }

    @Test func phaseAccumulatorHasZeroCumulativeDriftOverManyPulses() {
        let engine = MIDICueEngine.shared
        let bpm = 127.3
        let anchor: UInt64 = 1_000_000_000
        let pulseCount: UInt64 = 2400 // 100 beats at 24 PPQN

        let tsEnd = engine.pulseTimestamp(anchor: anchor, index: pulseCount, bpm: bpm)
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)

        let actualNanos = Double(tsEnd - anchor) * Double(info.numer) / Double(info.denom)
        let idealNanos = (Double(pulseCount) / 24.0) * (60.0 / bpm) * 1_000_000_000.0
        // Zero cumulative drift: within 1 microsecond after 2400 pulses
        #expect(abs(actualNanos - idealNanos) < 1_000.0)
    }

    @MainActor
    @Test func syncMIDIClockPlaybackDebouncesIdenticalCallsAndStartsDirectly() {
        let engine = MIDICueEngine.shared
        let savedEnabled = engine.isMIDIClockEnabled
        let savedHook = engine.onClockPacketsScheduledForTesting
        defer {
            engine.stopMIDIClock()
            engine.flushClockQueueForTesting()
            engine.onClockPacketsScheduledForTesting = savedHook
            engine.isMIDIClockEnabled = savedEnabled
        }

        var startByteCount = 0
        engine.onClockPacketsScheduledForTesting = { batch in
            for item in batch where item.bytes == [0xFA] || item.bytes == [0xFB] {
                startByteCount += 1
            }
        }

        engine.stopMIDIClock()
        engine.flushClockQueueForTesting()
        engine.isMIDIClockEnabled = true

        // First sync starts clock directly (without bouncing back to main)
        engine.syncMIDIClockPlayback(isPlayingAndUnmuted: true, bpm: 120.0, isResume: false)
        engine.flushClockQueueForTesting()
        #expect(engine.currentMIDIClockStatusForTesting().isRunning == true)
        #expect(abs(engine.currentMIDIClockStatusForTesting().bpm - 120.0) < 0.001)
        #expect(startByteCount == 1)

        // Repeated identical sync calls are strict no-ops
        for _ in 0..<50 {
            engine.syncMIDIClockPlayback(isPlayingAndUnmuted: true, bpm: 120.0, isResume: true)
        }
        engine.flushClockQueueForTesting()
        #expect(startByteCount == 1)

        // Tempo change updates immediately
        engine.syncMIDIClockPlayback(isPlayingAndUnmuted: true, bpm: 132.5, isResume: true)
        engine.flushClockQueueForTesting()
        #expect(abs(engine.currentMIDIClockStatusForTesting().bpm - 132.5) < 0.001)
        #expect(startByteCount == 1)

        // Muted / stopped stops clock
        engine.syncMIDIClockPlayback(isPlayingAndUnmuted: false, bpm: 132.5, isResume: true)
        engine.flushClockQueueForTesting()
        #expect(engine.currentMIDIClockStatusForTesting().isRunning == false)
    }

    @MainActor
    @Test func stepTempoChangeReanchorsWithoutDoubleTicking() {
        let engine = MIDICueEngine.shared
        let savedEnabled = engine.isMIDIClockEnabled
        let savedHook = engine.onClockPacketsScheduledForTesting
        defer {
            engine.stopMIDIClock()
            engine.flushClockQueueForTesting()
            engine.onClockPacketsScheduledForTesting = savedHook
            engine.isMIDIClockEnabled = savedEnabled
        }

        var allPulses: [MIDITimeStamp] = []
        engine.onClockPacketsScheduledForTesting = { batch in
            for item in batch where item.bytes == [0xF8] {
                allPulses.append(item.timestamp)
            }
        }

        engine.isMIDIClockEnabled = true
        engine.startMIDIClock(bpm: 100.0, isResume: false)
        engine.flushClockQueueForTesting()
        let countBeforeTempoChange = allPulses.count
        #expect(countBeforeTempoChange >= 3)

        engine.updateMIDIClockTempo(140.0)
        engine.flushClockQueueForTesting()
        #expect(allPulses.count > countBeforeTempoChange)
        #expect(abs(engine.currentMIDIClockStatusForTesting().bpm - 140.0) < 0.001)

        // Verify no duplicate timestamp at the re-anchor boundary
        let postChangePulses = Array(allPulses.dropFirst(countBeforeTempoChange))
        for i in 1..<postChangePulses.count {
            #expect(postChangePulses[i] > postChangePulses[i - 1])
        }
    }

    @MainActor
    @Test func tapTempoBurstEmitsExactCCFormatAndQuarterNoteSpacing() async throws {
        let engine = MIDICueEngine.shared
        let savedEnabled = engine.isMIDIClockEnabled
        let savedMode = engine.midiClockMode
        let savedChannel = engine.tapTempoChannel
        let savedCC = engine.tapTempoCCNumber
        let savedCount = engine.tapTempoBurstCount
        let savedHook = engine.onClockPacketsScheduledForTesting
        defer {
            engine.stopMIDIClock()
            engine.flushClockQueueForTesting()
            engine.onClockPacketsScheduledForTesting = savedHook
            engine.midiClockMode = savedMode
            engine.tapTempoChannel = savedChannel
            engine.tapTempoCCNumber = savedCC
            engine.tapTempoBurstCount = savedCount
            engine.isMIDIClockEnabled = savedEnabled
            engine.flushClockQueueForTesting()
        }

        var emitted: [(bytes: [UInt8], timestamp: MIDITimeStamp)] = []
        engine.onClockPacketsScheduledForTesting = { batch in
            emitted.append(contentsOf: batch)
        }

        engine.stopMIDIClock()
        engine.flushClockQueueForTesting()
        engine.midiClockMode = .tapTempoCC
        engine.tapTempoChannel = 3
        engine.tapTempoCCNumber = 64
        engine.tapTempoBurstCount = 4
        engine.isMIDIClockEnabled = true
        engine.flushClockQueueForTesting()

        engine.startMIDIClock(bpm: 128.0, isResume: false)

        // 4 taps at 128 BPM span 3 * 468.75 ms = 1.40625 s; wait until all 4 are scheduled
        for _ in 0..<40 {
            engine.flushClockQueueForTesting()
            if emitted.count >= 4 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        #expect(emitted.count == 4)
        #expect(emitted.allSatisfy { $0.bytes == [0xB2, 64, 127] })

        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let expectedBeatNanos = (60.0 / 128.0) * 1_000_000_000.0
        for i in 1..<emitted.count {
            let deltaNanos = Double(emitted[i].timestamp - emitted[i - 1].timestamp) * Double(info.numer) / Double(info.denom)
            #expect(abs(deltaNanos - expectedBeatNanos) < 100_000.0) // within 0.1 ms
        }
    }

    @MainActor
    @Test func tapTempoModeDebouncesRapidTempoChangesAndTriggersStepChangeBurst() async throws {
        let engine = MIDICueEngine.shared
        let savedEnabled = engine.isMIDIClockEnabled
        let savedMode = engine.midiClockMode
        let savedChannel = engine.tapTempoChannel
        let savedCC = engine.tapTempoCCNumber
        let savedCount = engine.tapTempoBurstCount
        let savedHook = engine.onClockPacketsScheduledForTesting
        defer {
            engine.stopMIDIClock()
            engine.flushClockQueueForTesting()
            engine.onClockPacketsScheduledForTesting = savedHook
            engine.midiClockMode = savedMode
            engine.tapTempoChannel = savedChannel
            engine.tapTempoCCNumber = savedCC
            engine.tapTempoBurstCount = savedCount
            engine.isMIDIClockEnabled = savedEnabled
            engine.flushClockQueueForTesting()
        }

        var emitted: [(bytes: [UInt8], timestamp: MIDITimeStamp)] = []
        engine.onClockPacketsScheduledForTesting = { batch in
            emitted.append(contentsOf: batch)
        }

        engine.stopMIDIClock()
        engine.flushClockQueueForTesting()
        engine.midiClockMode = .tapTempoCC
        engine.tapTempoChannel = 1
        engine.tapTempoCCNumber = 64
        engine.tapTempoBurstCount = 4
        engine.isMIDIClockEnabled = true
        engine.flushClockQueueForTesting()

        engine.startMIDIClock(bpm: 120.0, isResume: false)
        engine.flushClockQueueForTesting()
        let initialTapCount = emitted.count
        #expect(initialTapCount == 1) // Only tap 0 falls inside the initial 25 ms lookahead

        // Rapidly ramp BPM: should debounce into a single burst at 140 BPM instead of spamming intermediates
        engine.updateMIDIClockTempo(125.0)
        engine.updateMIDIClockTempo(132.0)
        engine.updateMIDIClockTempo(140.0)

        // Wait past the 120 ms debounce window so the final burst starts
        try await Task.sleep(nanoseconds: 180_000_000)
        engine.flushClockQueueForTesting()

        #expect(abs(engine.currentMIDIClockStatusForTesting().bpm - 140.0) < 0.001)
        // Exactly 1 new tap (tap 0 of the 140 BPM burst) should have fired so far
        #expect(emitted.count == initialTapCount + 1)
    }

    @MainActor
    @Test func liveSwitchFromBeatClockToTapTempoSendsStopByteAndEmitsTapCC() {
        let engine = MIDICueEngine.shared
        let savedEnabled = engine.isMIDIClockEnabled
        let savedMode = engine.midiClockMode
        let savedChannel = engine.tapTempoChannel
        let savedCC = engine.tapTempoCCNumber
        let savedHook = engine.onClockPacketsScheduledForTesting
        defer {
            engine.stopMIDIClock()
            engine.flushClockQueueForTesting()
            engine.onClockPacketsScheduledForTesting = savedHook
            engine.midiClockMode = savedMode
            engine.tapTempoChannel = savedChannel
            engine.tapTempoCCNumber = savedCC
            engine.isMIDIClockEnabled = savedEnabled
            engine.flushClockQueueForTesting()
        }

        var emitted: [(bytes: [UInt8], timestamp: MIDITimeStamp)] = []
        engine.onClockPacketsScheduledForTesting = { batch in
            emitted.append(contentsOf: batch)
        }

        engine.stopMIDIClock()
        engine.flushClockQueueForTesting()
        engine.midiClockMode = .beatClock
        engine.tapTempoChannel = 1
        engine.tapTempoCCNumber = 64
        engine.isMIDIClockEnabled = true
        engine.flushClockQueueForTesting()

        engine.startMIDIClock(bpm: 120.0, isResume: false)
        engine.flushClockQueueForTesting()
        let countBeforeSwitch = emitted.count

        engine.midiClockMode = .tapTempoCC
        engine.flushClockQueueForTesting()

        let postSwitch = Array(emitted.dropFirst(countBeforeSwitch))
        #expect(postSwitch.contains { $0.bytes == [0xFC] })
        #expect(postSwitch.contains { $0.bytes == [0xB0, 64, 127] })
    }

    @MainActor
    @Test func perDeviceConfigClampsAndPersistsSettings() {
        let engine = MIDICueEngine.shared
        let savedConfigs = engine.midiClockDeviceConfigs
        defer {
            engine.midiClockDeviceConfigs = savedConfigs
            engine.flushClockQueueForTesting()
        }

        let devA = "test_device_a"
        let devB = "test_device_b"

        engine.setClockConfig(
            MIDIClockDeviceConfig(mode: .tapTempoCC, channel: 99, ccNumber: -5, burstCount: 12),
            for: devA
        )
        engine.setClockConfig(
            MIDIClockDeviceConfig(mode: .beatClock, channel: 4, ccNumber: 80, burstCount: 3),
            for: devB
        )

        let resolvedA = engine.clockConfig(for: devA)
        let resolvedB = engine.clockConfig(for: devB)
        #expect(resolvedA == MIDIClockDeviceConfig(mode: .tapTempoCC, channel: 16, ccNumber: 0, burstCount: 8))
        #expect(resolvedB == MIDIClockDeviceConfig(mode: .beatClock, channel: 4, ccNumber: 80, burstCount: 3))
    }

    @MainActor
    @Test func mixedBeatClockAndTapTempoDevicesRunSimultaneously() {
        let engine = MIDICueEngine.shared
        let savedEnabled = engine.isMIDIClockEnabled
        let savedMode = engine.midiClockMode
        let savedTargets = engine.midiClockDestinationIDs
        let savedConfigs = engine.midiClockDeviceConfigs
        let savedHook = engine.onClockPacketsScheduledForTesting
        defer {
            engine.stopMIDIClock()
            engine.flushClockQueueForTesting()
            engine.onClockPacketsScheduledForTesting = savedHook
            engine.midiClockDeviceConfigs = savedConfigs
            engine.midiClockDestinationIDs = savedTargets
            engine.midiClockMode = savedMode
            engine.isMIDIClockEnabled = savedEnabled
            engine.flushClockQueueForTesting()
        }

        var emitted: [(bytes: [UInt8], timestamp: MIDITimeStamp)] = []
        engine.onClockPacketsScheduledForTesting = { batch in
            emitted.append(contentsOf: batch)
        }

        let clockID = "test_clock_usb"
        let tapID = "test_tap_widi"

        engine.stopMIDIClock()
        engine.flushClockQueueForTesting()
        engine.midiClockMode = .beatClock
        engine.midiClockDestinationIDs = [clockID, tapID]
        engine.setClockConfig(MIDIClockDeviceConfig(mode: .beatClock), for: clockID)
        engine.setClockConfig(MIDIClockDeviceConfig(mode: .tapTempoCC, channel: 3, ccNumber: 64, burstCount: 4), for: tapID)
        engine.isMIDIClockEnabled = true
        engine.flushClockQueueForTesting()

        engine.startMIDIClock(bpm: 128.0, isResume: false)
        engine.flushClockQueueForTesting()

        #expect(emitted.contains { $0.bytes == [0xFA] })
        #expect(emitted.contains { $0.bytes == [0xF8] })
        #expect(emitted.contains { $0.bytes == [0xB2, 64, 127] })

        // Manual tap burst targeting only tapID must emit tap CC without emitting 0xF8
        emitted.removeAll()
        engine.stopMIDIClock()
        engine.flushClockQueueForTesting()
        emitted.removeAll()

        engine.sendManualTapTempoBurst(bpm: 128.0, for: tapID)
        engine.flushClockQueueForTesting()
        #expect(emitted.contains { $0.bytes == [0xB2, 64, 127] })
        #expect(!emitted.contains { $0.bytes == [0xF8] })
    }

    @MainActor
    @Test func perDeviceLiveSwitchFromBeatClockToTapTempoKeepsOtherClockRunning() {
        let engine = MIDICueEngine.shared
        let savedEnabled = engine.isMIDIClockEnabled
        let savedMode = engine.midiClockMode
        let savedTargets = engine.midiClockDestinationIDs
        let savedConfigs = engine.midiClockDeviceConfigs
        let savedHook = engine.onClockPacketsScheduledForTesting
        defer {
            engine.stopMIDIClock()
            engine.flushClockQueueForTesting()
            engine.onClockPacketsScheduledForTesting = savedHook
            engine.midiClockDeviceConfigs = savedConfigs
            engine.midiClockDestinationIDs = savedTargets
            engine.midiClockMode = savedMode
            engine.isMIDIClockEnabled = savedEnabled
            engine.flushClockQueueForTesting()
        }

        var emitted: [(bytes: [UInt8], timestamp: MIDITimeStamp)] = []
        engine.onClockPacketsScheduledForTesting = { batch in
            emitted.append(contentsOf: batch)
        }

        let dev1 = "test_dev_1"
        let dev2 = "test_dev_2"

        engine.stopMIDIClock()
        engine.flushClockQueueForTesting()
        engine.midiClockMode = .beatClock
        engine.midiClockDestinationIDs = [dev1, dev2]
        engine.setClockConfig(MIDIClockDeviceConfig(mode: .beatClock), for: dev1)
        engine.setClockConfig(MIDIClockDeviceConfig(mode: .beatClock), for: dev2)
        engine.isMIDIClockEnabled = true
        engine.flushClockQueueForTesting()

        engine.startMIDIClock(bpm: 120.0, isResume: false)
        engine.flushClockQueueForTesting()
        let beforeSwitch = emitted.count

        engine.setClockConfig(MIDIClockDeviceConfig(mode: .tapTempoCC, channel: 2, ccNumber: 64, burstCount: 4), for: dev2)
        engine.flushClockQueueForTesting()

        let postSwitch = Array(emitted.dropFirst(beforeSwitch))
        #expect(postSwitch.contains { $0.bytes == [0xFC] })
        #expect(postSwitch.contains { $0.bytes == [0xB1, 64, 127] })
        #expect(engine.currentMIDIClockStatusForTesting().isRunning == true)
    }

    @Test func dualTransitionClockBPMSwitchesAtOverlapAndCrossfadeStart() {
        var songA = Song(title: "Song A", bpm: 72.0, transitionType: .overlap)
        songA.sections = [
            SongSection(name: "Chorus", abbreviation: "C", startTime: 0.0, duration: 16.0),
            SongSection(name: "End", abbreviation: "End", startTime: 16.0, duration: 8.0)
        ]
        var songB = Song(title: "Song B", bpm: 128.0)
        songB.sections = [
            SongSection(name: "Count In", abbreviation: "CI", startTime: 0.0, duration: 2.0),
            SongSection(name: "Intro", abbreviation: "I", startTime: 2.0, duration: 8.0)
        ]

        // Overlap starts at 24.0 - 2.0 = 22.0s
        let beforeOverlap = MultitrackAudioEngine.resolvedDualTransitionClockBPM(
            currentSong: songA,
            currentDuration: 24.0,
            nextSong: songB,
            currentSec: 21.5,
            baseBPM: 72.0,
            isLoopActive: false,
            hasStagedTransition: true
        )
        #expect(beforeOverlap == 72.0)

        let atOverlap = MultitrackAudioEngine.resolvedDualTransitionClockBPM(
            currentSong: songA,
            currentDuration: 24.0,
            nextSong: songB,
            currentSec: 22.0,
            baseBPM: 72.0,
            isLoopActive: false,
            hasStagedTransition: true
        )
        #expect(atOverlap == 128.0)

        // Loop active or unstaged transition keeps Song A BPM
        #expect(MultitrackAudioEngine.resolvedDualTransitionClockBPM(
            currentSong: songA,
            currentDuration: 24.0,
            nextSong: songB,
            currentSec: 22.5,
            baseBPM: 72.0,
            isLoopActive: true,
            hasStagedTransition: true
        ) == 72.0)
        #expect(MultitrackAudioEngine.resolvedDualTransitionClockBPM(
            currentSong: songA,
            currentDuration: 24.0,
            nextSong: songB,
            currentSec: 22.5,
            baseBPM: 72.0,
            isLoopActive: false,
            hasStagedTransition: false
        ) == 72.0)

        // Crossfade: 2 bars of 128 BPM 4/4 = 3.75s -> starts at 20.25s
        songA.transitionType = .crossfade
        #expect(MultitrackAudioEngine.resolvedDualTransitionClockBPM(
            currentSong: songA,
            currentDuration: 24.0,
            nextSong: songB,
            currentSec: 20.0,
            baseBPM: 72.0,
            isLoopActive: false,
            hasStagedTransition: true
        ) == 72.0)
        #expect(MultitrackAudioEngine.resolvedDualTransitionClockBPM(
            currentSong: songA,
            currentDuration: 24.0,
            nextSong: songB,
            currentSec: 20.3,
            baseBPM: 72.0,
            isLoopActive: false,
            hasStagedTransition: true
        ) == 128.0)

        // Auto-Link and Cue Next Song stay on Song A BPM until handover
        for mode in [SongTransitionType.autoLink, .cueNextSong] {
            songA.transitionType = mode
            #expect(MultitrackAudioEngine.resolvedDualTransitionClockBPM(
                currentSong: songA,
                currentDuration: 24.0,
                nextSong: songB,
                currentSec: 23.9,
                baseBPM: 72.0,
                isLoopActive: false,
                hasStagedTransition: true
            ) == 72.0)
        }
    }
}
