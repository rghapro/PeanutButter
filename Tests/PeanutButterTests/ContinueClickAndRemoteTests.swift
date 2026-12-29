import Testing
import Foundation
import AVFoundation
import CoreAudio
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import JavaScriptCore
@testable import PeanutButter

@Suite("Continue Click & Remote Tests", .serialized)
struct ContinueClickAndRemoteTests {

    private func makeTestPCMBuffer(
        frequency: Float = 440.0,
        frameCount: AVAudioFrameCount = 4_800,
        sampleRate: Double = 48_000.0
    ) throws -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let ch0 = try #require(buffer.floatChannelData?[0])
        let ch1 = try #require(buffer.floatChannelData?[1])
        let phaseInc = 2.0 * Float.pi * frequency / Float(sampleRate)
        for i in 0..<Int(frameCount) {
            let sample = 0.25 * sin(phaseInc * Float(i))
            ch0[i] = sample
            ch1[i] = sample * 0.8
        }
        return buffer
    }

    private func renderMixBlocks(
        mixState: RealTimeMixEngineState,
        blockCount: Int,
        frameCount: Int = 512
    ) -> [Float] {
        var maxPerChannel = [Float](repeating: 0.0, count: 4)
        var c0 = [Float](repeating: 0.0, count: frameCount)
        var c1 = [Float](repeating: 0.0, count: frameCount)
        var c2 = [Float](repeating: 0.0, count: frameCount)
        var c3 = [Float](repeating: 0.0, count: frameCount)
        let ablSize = MemoryLayout<AudioBufferList>.size + 3 * MemoryLayout<AudioBuffer>.size
        let rawABL = UnsafeMutableRawPointer.allocate(byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawABL.deallocate() }
        let abl = rawABL.bindMemory(to: AudioBufferList.self, capacity: 1)

        for _ in 0..<blockCount {
            for i in 0..<frameCount {
                c0[i] = 0.0
                c1[i] = 0.0
                c2[i] = 0.0
                c3[i] = 0.0
            }
            abl.pointee.mNumberBuffers = 4
            c0.withUnsafeMutableBufferPointer { p0 in
                c1.withUnsafeMutableBufferPointer { p1 in
                    c2.withUnsafeMutableBufferPointer { p2 in
                        c3.withUnsafeMutableBufferPointer { p3 in
                            let ablPtr = UnsafeMutableAudioBufferListPointer(abl)
                            let ptrs = [p0.baseAddress!, p1.baseAddress!, p2.baseAddress!, p3.baseAddress!]
                            for ch in 0..<4 {
                                ablPtr[ch].mNumberChannels = 1
                                ablPtr[ch].mDataByteSize = UInt32(frameCount * MemoryLayout<Float>.size)
                                ablPtr[ch].mData = UnsafeMutableRawPointer(ptrs[ch])
                            }
                            var isSilence = ObjCBool(false)
                            mixState.render(isSilence: &isSilence, frameCount: frameCount, audioBufferList: abl)
                        }
                    }
                }
            }
            for i in 0..<frameCount {
                maxPerChannel[0] = max(maxPerChannel[0], abs(c0[i]))
                maxPerChannel[1] = max(maxPerChannel[1], abs(c1[i]))
                maxPerChannel[2] = max(maxPerChannel[2], abs(c2[i]))
                maxPerChannel[3] = max(maxPerChannel[3], abs(c3[i]))
            }
        }
        return maxPerChannel
    }

    @Test
    @MainActor
    func continueClickPersistenceBackwardsCompatAndAutoReset() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_cc_persist_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        var createdTrackIds: [UUID] = []
        let defaults = UserDefaults.standard
        let savedLastSession = defaults.object(forKey: "Playback_LastSessionPath")
        defaults.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            if let v = savedLastSession {
                defaults.set(v, forKey: "Playback_LastSessionPath")
            } else {
                defaults.removeObject(forKey: "Playback_LastSessionPath")
            }
            for tid in createdTrackIds {
                try? fm.removeItem(at: PlaybackFileManager.shared.cachedStemURL(for: tid))
            }
            try? fm.removeItem(at: tempRoot)
        }

        // 1. Backwards-compatible decoding when continueClick key is absent
        let baseSong = Song(
            title: "Continue Click Song",
            artist: "Band",
            bpm: 120.0,
            musicalKey: "G",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 4.0)],
            transitionType: .cueNextSong,
            continuePad: true,
            continueClick: true
        )
        let encoded = try JSONEncoder().encode(baseSong)
        var obj = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        obj.removeValue(forKey: "continueClick")
        let strippedData = try JSONSerialization.data(withJSONObject: obj)
        let legacyDecoded = try JSONDecoder().decode(Song.self, from: strippedData)
        #expect(!legacyDecoded.continueClick)
        #expect(legacyDecoded.continuePad)

        // 2. .pbsong and .pbsession round-trip persistence
        let buf = try makeTestPCMBuffer(frameCount: 4_800, sampleRate: 48_000.0)
        let track = StemTrack(name: "Keys", role: .stem)
        track.duration = 0.1
        createdTrackIds.append(track.id)

        let songURL = tempRoot.appendingPathComponent("ContinueClick.pbsong")
        try PlaybackFileManager.shared.exportSongPackage(
            song: baseSong,
            tracks: [track],
            buffers: [track.id: buf],
            to: songURL,
            asDirectoryPackage: true
        )
        let loadedSongPkg = try PlaybackFileManager.shared.loadSongPackage(from: songURL)
        #expect(loadedSongPkg.song.continueClick)

        let song2 = Song(
            title: "Second Song",
            artist: "Band",
            bpm: 132.0,
            musicalKey: "A",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 4.0)]
        )
        let sessionURL = tempRoot.appendingPathComponent("ContinueClick.pbsession")
        try PlaybackFileManager.shared.exportSession(
            setlist: Setlist(name: "CC Set", songs: [baseSong, song2]),
            currentSongIndex: 0,
            allSongsData: [
                (song: baseSong, tracks: [track], buffers: [track.id: buf]),
                (song: song2, tracks: [], buffers: [:])
            ],
            transposedBuffersMap: [:],
            to: sessionURL,
            asDirectoryPackage: true
        )
        let loadedSession = try PlaybackFileManager.shared.loadSession(from: sessionURL)
        #expect(loadedSession.setlist.songs.count == 2)
        #expect(loadedSession.setlist.songs[0].continueClick)
        #expect(!loadedSession.setlist.songs[1].continueClick)

        // 3. Switching to overlap or crossfade resets continueClick to false, while autoLink preserves it
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }
        engine.currentSetlist = Setlist(name: "Reset Test", songs: [baseSong, song2])
        engine.currentSongIndex = 0
        engine.loadSong(baseSong)

        engine.updateSongTransition(at: 0, type: .cueNextSong)
        engine.updateSongContinueClick(at: 0, continueClick: true)
        engine.updateSongTransition(at: 0, type: .autoLink)
        #expect(engine.currentSetlist.songs[0].continueClick)
        #expect(engine.currentSong.continueClick)

        for incompatible in [SongTransitionType.overlap, .crossfade] {
            engine.updateSongTransition(at: 0, type: .cueNextSong)
            engine.updateSongContinueClick(at: 0, continueClick: true)
            #expect(engine.currentSetlist.songs[0].continueClick)
            #expect(engine.currentSong.continueClick)

            engine.updateSongTransition(at: 0, type: incompatible)
            #expect(!engine.currentSetlist.songs[0].continueClick)
            #expect(!engine.currentSong.continueClick)
        }
    }

    @Test
    func clickGeneratorEndCutoffSuppression() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!
        let gen = ClickGenerator()
        let sections = [
            SongSection(name: "Intro", startTime: 0.0, duration: 2.0),
            SongSection(name: "End", startTime: 2.0, duration: 2.0)
        ]

        let cutOffBuf = try #require(gen.generateClickBuffer(
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            duration: 4.0,
            sections: sections,
            soundType: .beep,
            suppressEndCutoff: false,
            format: format
        ))
        let continuedBuf = try #require(gen.generateClickBuffer(
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            duration: 4.0,
            sections: sections,
            soundType: .beep,
            suppressEndCutoff: true,
            format: format
        ))

        let startSample = Int(2.4 * format.sampleRate)
        let endSample = min(Int(cutOffBuf.frameLength), Int(3.9 * format.sampleRate))
        let ptrCut = try #require(cutOffBuf.floatChannelData?[0])
        let ptrCont = try #require(continuedBuf.floatChannelData?[0])

        var maxCut: Float = 0.0
        var maxCont: Float = 0.0
        for i in startSample..<endSample {
            maxCut = max(maxCut, abs(ptrCut[i]))
            maxCont = max(maxCont, abs(ptrCont[i]))
        }
        #expect(maxCut < 1e-5, "Normal End section must cut off click beats after downbeat")
        #expect(maxCont > 0.05, "suppressEndCutoff: true must keep click playing through End section")
    }

    @Test
    @MainActor
    func postSongClickStayInSongCueNextSongRoutingMIDIClockAndStopLifecycle() async throws {
        let defaults = UserDefaults.standard
        let savedLastSession = defaults.object(forKey: "Playback_LastSessionPath")
        defaults.removeObject(forKey: "Playback_LastSessionPath")
        let savedMIDIClock = MIDICueEngine.shared.isMIDIClockEnabled
        MIDICueEngine.shared.stopMIDIClock()

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer {
            engine.stopPostSongClick()
            engine.clearAllTracks()
            MIDICueEngine.shared.stopMIDIClock()
            MIDICueEngine.shared.isMIDIClockEnabled = savedMIDIClock
            if let v = savedLastSession {
                defaults.set(v, forKey: "Playback_LastSessionPath")
            } else {
                defaults.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        MIDICueEngine.shared.isMIDIClockEnabled = true
        engine.isMIDIMuted = false

        // Configure Click -> Out 2 (ch 1) and Tracks -> Out 1 (ch 0) in memory without persisting UserDefaults
        // so Routing Isolation passes identically on both 2-channel built-in audio and multi-channel interfaces.
        if let clickBusIdx = engine.busses.firstIndex(where: { $0.name.lowercased() == "click" }) {
            engine.busses[clickBusIdx].physicalOutputChannel = "Out 2"
            engine.busses[clickBusIdx].isMuted = false
            engine.busses[clickBusIdx].isMono = false
        }
        if let tracksBusIdx = engine.busses.firstIndex(where: { $0.name.lowercased() == "tracks" }) {
            engine.busses[tracksBusIdx].physicalOutputChannel = "Out 1"
            engine.busses[tracksBusIdx].isMuted = false
        }

        let sr = engine.getCanonicalProcessingFormat().sampleRate
        let stemBuf = try makeTestPCMBuffer(frameCount: AVAudioFrameCount(max(4_800, Int(round(2.4 * sr)))), sampleRate: sr)

        let song1 = Song(
            title: "Song One",
            artist: "Band",
            bpm: 100.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 2.4)],
            transitionType: .stayInSong,
            continueClick: true,
            clickSound: .beep,
            usesDefaultClickSound: false
        )
        let song2 = Song(
            title: "Song Two",
            artist: "Band",
            bpm: 132.0,
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8,
            musicalKey: "D",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 3.0)],
            transitionType: .cueNextSong,
            continueClick: false,
            clickSound: .beep,
            usesDefaultClickSound: false
        )

        let s1Keys = StemTrack(name: "Keys", role: .stem)
        let s1Click = StemTrack(name: "Click", role: .click)
        let s2Keys = StemTrack(name: "Keys", role: .stem)
        let s2Click = StemTrack(name: "Click", role: .click)

        engine.currentSetlist = Setlist(name: "Post Click Set", songs: [song1, song2])
        engine.currentSongIndex = 0
        engine.songBuffersCache[song1.id] = [(s1Keys, stemBuf), (s1Click, stemBuf)]
        engine.songBuffersCache[song2.id] = [(s2Keys, stemBuf), (s2Click, stemBuf)]
        engine.loadSong(song1)

        // 1. Stay In Song: keeps Click & MIDI Clock running at Song 1's 100 BPM strictly on Out 3/4
        engine.handleSongEndTransition()
        #expect(engine.isPostSongClickActive)
        #expect(engine.currentSongIndex == 0)
        #expect(abs(engine.activePostSongClickBPM - 100.0) < 1e-5)

        let blocksForOneSec = max(40, Int(ceil(sr / 512.0)))
        let peaksActive = renderMixBlocks(mixState: engine.mixState, blockCount: blocksForOneSec)
        #expect(peaksActive[0] < 1e-5, "Post-song click must not bleed to FOH Tracks channel (Out 1)")
        #expect(peaksActive[1] > 0.05, "Post-song click must output to Click bus channel (Out 2)")
        #expect(peaksActive[2] < 1e-5 && peaksActive[3] < 1e-5, "Post-song click must not bleed to unrelated channels")

        // Muting Click channel silences post-song click immediately; unmuting restores it
        let clickTrack = try #require(engine.tracks.first(where: { $0.isClickTrackCached }))
        clickTrack.isMuted = true
        engine.updateSingleTrackGain(clickTrack)
        let peaksMuted = renderMixBlocks(mixState: engine.mixState, blockCount: blocksForOneSec)
        #expect(peaksMuted[1] < 1e-5, "Muting Click must silence post-song click")

        clickTrack.isMuted = false
        engine.updateSingleTrackGain(clickTrack)
        let peaksUnmuted = renderMixBlocks(mixState: engine.mixState, blockCount: blocksForOneSec)
        #expect(peaksUnmuted[1] > 0.05, "Unmuting Click must restore post-song click")

        try await Task.sleep(nanoseconds: 60_000_000)
        let clockRunningStay = MIDICueEngine.shared.currentMIDIClockStatusForTesting()
        #expect(clockRunningStay.isRunning)
        #expect(abs(clockRunningStay.bpm - 100.0) < 1e-5)

        // RTZ / Stop button stops post-song click and MIDI Clock
        engine.returnToZero()
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(!engine.isPostSongClickActive)
        #expect(!MIDICueEngine.shared.currentMIDIClockStatusForTesting().isRunning)

        // 2. Cue Next Song: cues Song 2 and runs Click at Song 2's 132 BPM in 6/8
        engine.updateSongTransition(at: 0, type: .cueNextSong)
        engine.updateSongContinueClick(at: 0, continueClick: true)
        engine.handleSongEndTransition()

        #expect(engine.currentSongIndex == 1)
        #expect(engine.isPostSongClickActive)
        #expect(abs(engine.activePostSongClickBPM - 132.0) < 1e-5)
        #expect(engine.activePostSongClickNumerator == 6)
        #expect(engine.activePostSongClickDenominator == 8)

        // Live BPM edit while post-song click is active updates post-song click & MIDI clock live
        engine.setBPM(140.0)
        #expect(abs(engine.activePostSongClickBPM - 140.0) < 1e-5)

        // Starting playback hands over cleanly with no post-song click active
        engine.play()
        #expect(!engine.isPostSongClickActive)
        engine.stop()
        #expect(!engine.isPostSongClickActive)
    }

    @Test
    @MainActor
    func remoteLoopControlsAndTapTempoRemoval() throws {
        let fm = FileManager.default
        let padsRoot = fm.temporaryDirectory.appendingPathComponent("pb_remote_loop_pads_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: padsRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: padsRoot) }

        let suiteName = "com.peanutbutter.tests.remote.loop.\(UUID().uuidString)"
        let isolatedDefaults = try #require(UserDefaults(suiteName: suiteName))
        let lastSessionBackup = UserDefaults.standard.object(forKey: "Playback_LastSessionPath")
        UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            isolatedDefaults.removePersistentDomain(forName: suiteName)
            if let v = lastSessionBackup {
                UserDefaults.standard.set(v, forKey: "Playback_LastSessionPath")
            } else {
                UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        // 1. HTML controls layout check
        let html = RemoteControlServer.remoteWebClientHTML
        #expect(!html.contains("tapTempoBtn"))
        #expect(!html.contains("TAP TEMPO"))
        #expect(html.contains("id=\"clearSolosBtn\""))
        #expect(html.contains("id=\"muteMidiBtn\""))
        #expect(html.contains("id=\"busesBtn\""))
        #expect(html.contains("id=\"padPlayerBtn\""))
        #expect(html.contains("id=\"loop1xBtn\""))
        #expect(html.contains("id=\"loopInfBtn\""))

        // 2. Remote command dispatch + snapshot state
        let padLib = PadLibraryManager(customPadsDirectoryOverride: padsRoot)
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }

        let song = Song(
            title: "Remote Loop Song",
            artist: "Band",
            bpm: 120.0,
            musicalKey: "C",
            sections: [SongSection(name: "Chorus", startTime: 0.0, duration: 8.0)]
        )
        engine.currentSetlist = Setlist(name: "Remote Set", songs: [song])
        engine.currentSongIndex = 0
        engine.loadSong(song)

        let server = RemoteControlServer(engine: engine, userDefaults: isolatedDefaults, padLibrary: padLib)
        server.attach(to: engine)

        let cmd1x = try JSONDecoder().decode(RemoteCommand.self, from: Data("{\"type\":\"toggleSingleLoop\"}".utf8))
        server.applyCommand(cmd1x)
        let snap1x = try #require(server.buildStateSnapshot())
        #expect(snap1x.isLoopActive)
        #expect(snap1x.loopMode == "single")

        let cmdInf = try JSONDecoder().decode(RemoteCommand.self, from: Data("{\"type\":\"toggleInfiniteLoop\"}".utf8))
        server.applyCommand(cmdInf)
        let snapInf = try #require(server.buildStateSnapshot())
        #expect(snapInf.isLoopActive)
        #expect(snapInf.loopMode == "infinite")
    }

    @Test
    @MainActor
    func remoteConsoleParityFieldsCommandsAndArtworkPipeline() throws {
        let fm = FileManager.default
        let padsRoot = fm.temporaryDirectory.appendingPathComponent("pb_remote_parity_pads_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: padsRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: padsRoot) }

        let suiteName = "com.peanutbutter.tests.remoteparity.\(UUID().uuidString)"
        let isolatedDefaults = try #require(UserDefaults(suiteName: suiteName))
        let lastSessionBackup = UserDefaults.standard.object(forKey: "Playback_LastSessionPath")
        UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            isolatedDefaults.removePersistentDomain(forName: suiteName)
            if let v = lastSessionBackup {
                UserDefaults.standard.set(v, forKey: "Playback_LastSessionPath")
            } else {
                UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        // Synthesize a small valid PNG image for artwork thumbnail testing
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: 320,
            height: 180,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.25, green: 0.85, blue: 0.45, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        let cgImg = try #require(ctx.makeImage())
        let pngData = NSMutableData()
        let pngDest = try #require(CGImageDestinationCreateWithData(pngData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(pngDest, cgImg, nil)
        #expect(CGImageDestinationFinalize(pngDest))

        let padLib = PadLibraryManager(customPadsDirectoryOverride: padsRoot)
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }

        let chorus = SongSection(name: "Chorus", startTime: 0.0, duration: 8.0)
        var song = Song(
            title: "Parity Song",
            artist: "Band",
            bpm: 120.0,
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8,
            musicalKey: "G",
            sections: [chorus]
        )
        song.artworkData = pngData as Data
        engine.currentSetlist = Setlist(name: "Sunday Morning", songs: [song])
        engine.currentSongIndex = 0
        engine.loadSong(song)
        engine.loopedSection = chorus
        engine.isLoopActive = true
        engine.isFadedOut = true
        engine.isMIDIMuted = false

        let track = StemTrack(name: "Keys", role: .stem, isSoloed: true, isSoloSafe: true, isIncluded: true)
        engine.addTrack(track, with: try makeTestPCMBuffer(), recalculateWaveform: false)

        let server = RemoteControlServer(engine: engine, userDefaults: isolatedDefaults, padLibrary: padLib)
        server.attach(to: engine)

        let snap = try #require(server.buildStateSnapshot())
        #expect(snap.setlistName == "Sunday Morning")
        #expect(snap.timeSignatureNumerator == 6)
        #expect(snap.timeSignatureDenominator == 8)
        #expect(snap.currentBar >= 1)
        #expect(snap.currentBeat >= 1)
        #expect(snap.isFadedOut)
        #expect(!snap.isMIDIMuted)
        #expect(snap.hasAnySolo)
        #expect(snap.loopedSectionId == chorus.id.uuidString)

        let songInfo = try #require(snap.setlist.first)
        #expect(songInfo.timeSignature == "6/8")
        #expect(songInfo.hasArtwork)
        #expect(!songInfo.artworkKey.isEmpty)

        let trackInfo = try #require(snap.tracks.first(where: { $0.id == track.id.uuidString }))
        #expect(trackInfo.isSoloSafe)

        // Commands: clearAllSolos & toggleMuteMIDI
        let clearCmd = try JSONDecoder().decode(RemoteCommand.self, from: Data("{\"type\":\"clearAllSolos\"}".utf8))
        server.applyCommand(clearCmd)
        #expect(!engine.hasAnySolo)

        let muteMidiCmd = try JSONDecoder().decode(RemoteCommand.self, from: Data("{\"type\":\"toggleMuteMIDI\"}".utf8))
        server.applyCommand(muteMidiCmd)
        #expect(engine.isMIDIMuted)

        // Command: fade toggles between faded-out and faded-in
        let fadeCmd = try JSONDecoder().decode(RemoteCommand.self, from: Data("{\"type\":\"fade\"}".utf8))
        #expect(engine.isFadedOut)
        server.applyCommand(fadeCmd)
        #expect(!engine.isFadedOut)
        server.applyCommand(fadeCmd)
        #expect(engine.isFadedOut)

        let snap2 = try #require(server.buildStateSnapshot())
        #expect(!snap2.hasAnySolo)
        #expect(snap2.isMIDIMuted)

        // Section abbreviation parity
        let secInfo = try #require(snap.sections.first)
        #expect(secInfo.abbreviation == chorus.displayAbbreviation.trimmingCharacters(in: .whitespacesAndNewlines))

        // Higher-resolution default waveform packet (1400 buckets) while preserving explicit 360 override
        engine.aggregateWaveform = Array(repeating: Float(0.5), count: 2000)
        let defaultWaveform = try #require(server.buildWaveformPacket())
        #expect(defaultWaveform.peaks.count == 1400)
        let explicitWaveform = try #require(server.buildWaveformPacket(targetBuckets: 360))
        #expect(explicitWaveform.peaks.count == 360)

        // Console, Classic, and Simple views preserve security invariants & viewModeSelect switcher
        let consoleHTML = RemoteControlServer.buildRemoteWebClientHTML(cspNonce: "consoleNonce")
        let classicHTML = RemoteControlServer.buildClassicRemoteWebClientHTML(cspNonce: "classicNonce")
        let simpleHTML = RemoteControlServer.buildSimpleRemoteWebClientHTML(cspNonce: "simpleNonce")
        let inlineEventRegex = try NSRegularExpression(
            pattern: "\\son(click|input|change|keydown|pointerdown|pointerup|pointercancel|dblclick)\\s*=",
            options: [.caseInsensitive]
        )
        for (label, html, nonce) in [
            ("console", consoleHTML, "consoleNonce"),
            ("classic", classicHTML, "classicNonce"),
            ("simple", simpleHTML, "simpleNonce")
        ] {
            #expect(html.contains("<script nonce=\"\(nonce)\">"), "\(label) missing CSP nonce")
            #expect(!html.contains(".innerHTML"), "\(label) must not use .innerHTML")
            #expect(!html.contains("type=\"range\""), "\(label) must not use range inputs")
            #expect(html.contains("id=\"viewModeSelect\""), "\(label) missing viewModeSelect")
            #expect(html.contains("value=\"simple\""), "\(label) missing simple layout option")
            let range = NSRange(location: 0, length: (html as NSString).length)
            #expect(inlineEventRegex.firstMatch(in: html, options: [], range: range) == nil, "\(label) has inline event handler")

            let scriptOpen = "<script nonce=\"\(nonce)\">"
            let openRange = try #require(html.range(of: scriptOpen), "\(label) missing script open tag")
            let closeRange = try #require(html.range(of: "</script>", range: openRange.upperBound..<html.endIndex), "\(label) missing script close tag")
            let jsSource = String(html[openRange.upperBound..<closeRange.lowerBound])
            let jsContext = try #require(JSContext())
            let jsScript = try #require(JSStringCreateWithUTF8CString(jsSource))
            defer { JSStringRelease(jsScript) }
            var syntaxException: JSValueRef? = nil
            let isValidJS = JSCheckScriptSyntax(jsContext.jsGlobalContextRef, jsScript, nil, 0, &syntaxException)
            let exceptionDetail: String = {
                guard let ex = syntaxException, let val = JSValue(jsValueRef: ex, in: jsContext) else { return "" }
                return val.toString() ?? ""
            }()
            #expect(isValidJS && syntaxException == nil, "\(label) JS syntax error: \(exceptionDetail)")
        }
        #expect(consoleHTML.contains("id=\"barBeatReadout\""))
        #expect(consoleHTML.contains("value=\"waveform-full\""))
        #expect(consoleHTML.contains("id=\"progressBarSections\""), "console missing progressBarSections")
        let mobSelRange = try #require(consoleHTML.range(of: "id=\"mobViewModeSelect\""))
        let mobSelEnd = try #require(consoleHTML.range(of: "</select>", range: mobSelRange.upperBound..<consoleHTML.endIndex))
        let mobSelBlock = String(consoleHTML[mobSelRange.lowerBound..<mobSelEnd.upperBound])
        #expect(mobSelBlock.contains("value=\"simple\""), "console mobile switcher missing simple option")

        // Classic collapsible controls, hidden mixer scrollbars, single-row alphabetical pad grid, section progress bar & loop buttons
        for marker in [
            "id=\"setlistCollapsedRail\"",
            "id=\"mixerCollapsedRail\"",
            "id=\"timelineSummaryPill\"",
            "id=\"padSummaryPill\"",
            "pb_remote_classic_collapsed",
            "id=\"loop1xBtn\"",
            "id=\"loopInfBtn\"",
            ".console-scroll::-webkit-scrollbar { display: none; }",
            "#mixerBody::-webkit-scrollbar { display: none; }",
            ".keys-grid { grid-template-columns: repeat(12, 1fr);",
            "[\"A\", \"Bb\", \"B\", \"C\", \"Db\", \"D\", \"Eb\", \"E\", \"F\", \"Gb\", \"G\", \"Ab\"]",
            ".prog-seg"
        ] {
            #expect(classicHTML.contains(marker), "classic missing \(marker)")
        }

        // Simple mode core controls
        #expect(!simpleHTML.contains("PAD ON"), "simple PAD button text must stay PAD")
        for marker in [
            "class=\"sidebar-slot\"",
            "id=\"clockProgressSections\"",
            "id=\"simpleSongList\"",
            "id=\"phonePickerToggle\"",
            "id=\"clockElapsed\"",
            "id=\"clockRemaining\"",
            "id=\"clockTotal\"",
            "id=\"playBtn\"",
            "id=\"rtzBtn\"",
            "id=\"fadeBtn\"",
            "id=\"prevSongBtn\"",
            "id=\"nextSongBtn\"",
            "id=\"padPackSelect\"",
            "id=\"padLinkBtn\"",
            "id=\"padFireBtn\"",
            "id=\"padKeys\"",
            "id=\"padVolSlot\""
        ] {
            #expect(simpleHTML.contains(marker), "simple missing \(marker)")
        }

        // Routing check for Classic, Simple, and Console query-string & path
        #expect(!RemoteControlServer.isClassicRemoteRequest(rawPath: "/"))
        #expect(!RemoteControlServer.isClassicRemoteRequest(rawPath: "/?view=console"))
        #expect(RemoteControlServer.isClassicRemoteRequest(rawPath: "/?view=classic"))
        #expect(RemoteControlServer.isClassicRemoteRequest(rawPath: "/classic"))
        #expect(!RemoteControlServer.isSimpleRemoteRequest(rawPath: "/"))
        #expect(!RemoteControlServer.isSimpleRemoteRequest(rawPath: "/?view=console"))
        #expect(!RemoteControlServer.isSimpleRemoteRequest(rawPath: "/?view=classic"))
        #expect(RemoteControlServer.isSimpleRemoteRequest(rawPath: "/?view=simple"))
        #expect(RemoteControlServer.isSimpleRemoteRequest(rawPath: "/simple"))

        // Artwork thumbnail generation & packet caching
        let packet1 = try #require(server.buildArtworkPacket())
        #expect(packet1.type == "artwork")
        let dataURL = try #require(packet1.images[song.id.uuidString])
        #expect(dataURL.hasPrefix("data:image/jpeg;base64,"))
        let packet2 = try #require(server.buildArtworkPacket())
        #expect(packet2.signature == packet1.signature)
        #expect(packet2.images[song.id.uuidString] == dataURL)
    }

    @Test
    @MainActor
    func remoteConsoleSongTransitionsSnapshotCommandsAndHTML() throws {
        let fm = FileManager.default
        let padsRoot = fm.temporaryDirectory.appendingPathComponent("pb_remote_trans_pads_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: padsRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: padsRoot) }

        let suiteName = "com.peanutbutter.tests.remotetrans.\(UUID().uuidString)"
        let isolatedDefaults = try #require(UserDefaults(suiteName: suiteName))
        let lastSessionBackup = UserDefaults.standard.object(forKey: "Playback_LastSessionPath")
        UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            isolatedDefaults.removePersistentDomain(forName: suiteName)
            if let v = lastSessionBackup {
                UserDefaults.standard.set(v, forKey: "Playback_LastSessionPath")
            } else {
                UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        let padLib = PadLibraryManager(customPadsDirectoryOverride: padsRoot)
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }

        let song1 = Song(
            title: "Very Long Song Title That Truncates",
            artist: "Band",
            bpm: 120.0,
            musicalKey: "Eb",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 4.0)],
            transitionType: .cueNextSong,
            continuePad: false,
            continueClick: false,
            autoLinkDelaySeconds: 0.0,
            autoLinkDelayMeasures: 2,
            continuePadKeySource: .nextSong,
            autoLinkClickTempoSource: .currentSong,
            cueNextSongSection: false
        )
        let song2 = Song(
            title: "Closing Song",
            artist: "Band",
            bpm: 96.0,
            musicalKey: "G",
            sections: [SongSection(name: "Outro", startTime: 0.0, duration: 4.0)],
            transitionType: .cueFirstSong
        )
        engine.currentSetlist = Setlist(name: "Transition Test Set", songs: [song1, song2])
        engine.currentSongIndex = 0
        engine.loadSong(song1)

        let server = RemoteControlServer(engine: engine, userDefaults: isolatedDefaults, padLibrary: padLib)
        server.attach(to: engine)

        // 1. Snapshot includes all transition fields on RemoteSongInfo
        let initialSnap = try #require(server.buildStateSnapshot())
        #expect(initialSnap.setlist.count == 2)
        let s1 = initialSnap.setlist[0]
        #expect(s1.transitionType == SongTransitionType.cueNextSong.rawValue)
        #expect(!s1.continuePad)
        #expect(!s1.continueClick)
        #expect(s1.continuePadKeySource == TransitionTargetSource.nextSong.rawValue)
        #expect(s1.autoLinkClickTempoSource == TransitionTargetSource.currentSong.rawValue)
        #expect(s1.autoLinkDelaySeconds == 0.0)
        #expect(s1.autoLinkDelayMeasures == 2)
        #expect(!s1.cueNextSongSection)
        #expect(!s1.excludesClickAndGuide)

        func send(_ json: String) throws {
            let cmd = try JSONDecoder().decode(RemoteCommand.self, from: Data(json.utf8))
            server.applyCommand(cmd)
        }

        // 2. All 8 new transition commands mutate engine state & clamp properly
        try send("{\"type\":\"setSongContinuePad\",\"songIndex\":0,\"boolValue\":true}")
        #expect(engine.currentSetlist.songs[0].continuePad)

        try send("{\"type\":\"setSongContinuePadKeySource\",\"songIndex\":0,\"targetSource\":\"Current Song\"}")
        #expect(engine.currentSetlist.songs[0].continuePadKeySource == .currentSong)

        try send("{\"type\":\"setSongContinueClick\",\"songIndex\":0,\"boolValue\":true}")
        #expect(engine.currentSetlist.songs[0].continueClick)

        try send("{\"type\":\"setSongTransition\",\"songIndex\":0,\"transitionType\":\"AutoLink\"}")
        #expect(engine.currentSetlist.songs[0].transitionType == .autoLink)

        try send("{\"type\":\"setSongAutoLinkClickTempoSource\",\"songIndex\":0,\"targetSource\":\"Next Song\"}")
        #expect(engine.currentSetlist.songs[0].autoLinkClickTempoSource == .nextSong)

        try send("{\"type\":\"setSongAutoLinkDelayMeasures\",\"songIndex\":0,\"delayMeasures\":99}")
        #expect(engine.currentSetlist.songs[0].autoLinkDelayMeasures == 32)
        try send("{\"type\":\"setSongAutoLinkDelayMeasures\",\"songIndex\":0,\"delayMeasures\":0}")
        #expect(engine.currentSetlist.songs[0].autoLinkDelayMeasures == 1)

        try send("{\"type\":\"setSongAutoLinkDelaySeconds\",\"songIndex\":0,\"delaySeconds\":180}")
        #expect(engine.currentSetlist.songs[0].autoLinkDelaySeconds == 120.0)
        try send("{\"type\":\"setSongAutoLinkDelaySeconds\",\"songIndex\":0,\"delaySeconds\":-5}")
        #expect(engine.currentSetlist.songs[0].autoLinkDelaySeconds == 0.0)

        try send("{\"type\":\"setSongCueNextSection\",\"songIndex\":0,\"boolValue\":true}")
        #expect(engine.currentSetlist.songs[0].cueNextSongSection)

        let midSnap = try #require(server.buildStateSnapshot())
        #expect(midSnap.setlist[0].transitionType == "AutoLink")
        #expect(midSnap.setlist[0].continuePad)
        #expect(midSnap.setlist[0].continueClick)
        #expect(midSnap.setlist[0].continuePadKeySource == "Current Song")
        #expect(midSnap.setlist[0].autoLinkClickTempoSource == "Next Song")
        #expect(midSnap.setlist[0].autoLinkDelayMeasures == 1)
        #expect(midSnap.setlist[0].cueNextSongSection)

        // Switching to Overlap clears continuePad & continueClick, and ignores unavailable setSongContinuePad
        try send("{\"type\":\"setSongTransition\",\"songIndex\":0,\"transitionType\":\"Overlap\"}")
        #expect(engine.currentSetlist.songs[0].transitionType == .overlap)
        #expect(!engine.currentSetlist.songs[0].continuePad)
        #expect(!engine.currentSetlist.songs[0].continueClick)

        try send("{\"type\":\"setSongContinuePad\",\"songIndex\":0,\"boolValue\":true}")
        #expect(!engine.currentSetlist.songs[0].continuePad)

        // Last song supports Stay In Song + Continue Pad
        try send("{\"type\":\"setSongTransition\",\"songIndex\":1,\"transitionType\":\"Stay In Song\"}")
        try send("{\"type\":\"setSongContinuePad\",\"songIndex\":1,\"boolValue\":true}")
        #expect(engine.currentSetlist.songs[1].transitionType == .stayInSong)
        #expect(engine.currentSetlist.songs[1].continuePad)

        // 3. Console HTML markers & security invariants
        let consoleHTML = RemoteControlServer.buildRemoteWebClientHTML(cspNonce: "transNonce")
        #expect(consoleHTML.contains("<script nonce=\"transNonce\">"))
        #expect(consoleHTML.contains(".song-card-key"))
        #expect(consoleHTML.contains(".transition-badge-btn"))
        #expect(consoleHTML.contains("id=\"transitionPopover\""))
        #expect(!consoleHTML.contains(".innerHTML"))
        #expect(!consoleHTML.contains("type=\"range\""))
        let inlineEventRegex = try NSRegularExpression(
            pattern: "\\son(click|input|change|keydown|pointerdown|pointerup|pointercancel|dblclick)\\s*=",
            options: [.caseInsensitive]
        )
        let range = NSRange(location: 0, length: (consoleHTML as NSString).length)
        #expect(inlineEventRegex.firstMatch(in: consoleHTML, options: [], range: range) == nil)
    }

    @Test
    @MainActor
    func remoteConsoleEnabledMIDICuesAndOfflineOverlayHTML() throws {
        let savedDisabledBuses = MIDICueEngine.shared.disabledBuses
        defer { MIDICueEngine.shared.disabledBuses = savedDisabledBuses }

        let fm = FileManager.default
        let padsRoot = fm.temporaryDirectory.appendingPathComponent("pb_remote_cues_pads_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: padsRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: padsRoot) }

        let suiteName = "com.peanutbutter.tests.remotecues.\(UUID().uuidString)"
        let isolatedDefaults = try #require(UserDefaults(suiteName: suiteName))
        let lastSessionBackup = UserDefaults.standard.object(forKey: "Playback_LastSessionPath")
        UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            isolatedDefaults.removePersistentDomain(forName: suiteName)
            if let v = lastSessionBackup {
                UserDefaults.standard.set(v, forKey: "Playback_LastSessionPath")
            } else {
                UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        let padLib = PadLibraryManager(customPadsDirectoryOverride: padsRoot)
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }

        let cueLyrics = MIDICue(
            time: 2.0,
            bus: .lyrics,
            messageType: .note,
            primaryValue: 19,
            secondaryValue: 5,
            cueDescription: "Slide 1"
        )
        let cueLights = MIDICue(
            time: 6.0,
            bus: .lights1,
            messageType: .note,
            primaryValue: 24,
            secondaryValue: 100
        )
        let autoPoint = AutomationPoint(
            time: 4.0,
            name: "Bridge Swell",
            transitionBeats: 4,
            descriptionText: "Mute acoustic guitar",
            padActive: true
        )
        let dirCue = DirectionalCue(time: 3.0, label: "Build")
        let smpte = SMPTECue(
            time: 1.0,
            timeStartHours: 1,
            timeStartMinutes: 2,
            timeStartSeconds: 3,
            timeStartFrames: 4
        )
        let song = Song(
            title: "Cue Test Song",
            artist: "Band",
            bpm: 120.0,
            musicalKey: "C",
            sections: [SongSection(name: "Verse 1", startTime: 0.0, duration: 10.0)],
            midiCues: [cueLights, cueLyrics],
            directionalCues: [dirCue],
            automationPoints: [autoPoint],
            smpteCue: smpte
        )
        engine.currentSetlist = Setlist(name: "Cue Set", songs: [song])
        engine.currentSongIndex = 0
        engine.loadSong(song)
        let savedSMPTE = engine.isSMPTEEnabled
        defer { engine.isSMPTEEnabled = savedSMPTE }
        engine.isSMPTEEnabled = false

        let server = RemoteControlServer(engine: engine, userDefaults: isolatedDefaults, padLibrary: padLib)
        server.attach(to: engine)

        // All buses enabled -> both cues included & sorted by time
        MIDICueEngine.shared.setBusEnabled(.lyrics, enabled: true)
        MIDICueEngine.shared.setBusEnabled(.lights1, enabled: true)
        let snapAll = try #require(server.buildStateSnapshot())
        #expect(snapAll.midiCues.count == 2)
        #expect(snapAll.midiCues[0].bus == MIDIBus.lyrics.rawValue)
        #expect(snapAll.midiCues[0].colorHex == "#F7941D")
        #expect(snapAll.midiCues[0].time == 2.0)
        #expect(snapAll.midiCues[0].label.contains("Slide 1"))
        #expect(snapAll.midiCues[1].bus == MIDIBus.lights1.rawValue)
        #expect(snapAll.midiCues[1].colorHex == "#FFF067")
        #expect(snapAll.midiCues[1].time == 6.0)

        // Disable Lyrics bus -> only Lights 1 remains
        MIDICueEngine.shared.setBusEnabled(.lyrics, enabled: false)
        let snapNoLyrics = try #require(server.buildStateSnapshot())
        #expect(snapNoLyrics.midiCues.count == 1)
        #expect(snapNoLyrics.midiCues[0].bus == MIDIBus.lights1.rawValue)

        // Re-enable Lyrics bus -> both return
        MIDICueEngine.shared.setBusEnabled(.lyrics, enabled: true)
        let snapRestored = try #require(server.buildStateSnapshot())
        #expect(snapRestored.midiCues.count == 2)

        // Automation, Directional, and SMPTE lane markers
        #expect(snapRestored.automationPoints.count == 1)
        let ap = snapRestored.automationPoints[0]
        #expect(ap.name == "Bridge Swell")
        #expect(ap.time == 4.0)
        #expect(abs(ap.durationSeconds - 2.0) < 0.001)
        #expect(ap.detail == "4 Beats (1 Bar)")
        #expect(ap.description == "Mute acoustic guitar")

        #expect(snapRestored.directionalCues.count == 1)
        #expect(snapRestored.directionalCues[0].label == "Build")
        #expect(snapRestored.directionalCues[0].time == 3.0)

        #expect(snapRestored.smpteCue == nil)
        engine.isSMPTEEnabled = true
        let snapWithSMPTE = try #require(server.buildStateSnapshot())
        let smpteInfo = try #require(snapWithSMPTE.smpteCue)
        #expect(smpteInfo.time == 1.0)
        #expect(smpteInfo.timeStart == "01:02:03:04")

        // HTML markers, JS syntax, and security invariants for Console, Classic & Simple
        let consoleHTML = RemoteControlServer.buildRemoteWebClientHTML(cspNonce: "cueConsoleNonce")
        let classicHTML = RemoteControlServer.buildClassicRemoteWebClientHTML(cspNonce: "cueClassicNonce")
        let simpleHTML = RemoteControlServer.buildSimpleRemoteWebClientHTML(cspNonce: "cueSimpleNonce")
        #expect(consoleHTML.contains("id=\"midiCueTooltip\""))
        let inlineEventRegex = try NSRegularExpression(
            pattern: "\\son(click|input|change|keydown|pointerdown|pointerup|pointercancel|dblclick)\\s*=",
            options: [.caseInsensitive]
        )
        for (label, html, nonce) in [
            ("console", consoleHTML, "cueConsoleNonce"),
            ("classic", classicHTML, "cueClassicNonce"),
            ("simple", simpleHTML, "cueSimpleNonce")
        ] {
            #expect(html.contains("id=\"offlineOverlay\""), "\(label) missing offlineOverlay")
            #expect(html.contains("PeanutButter Remote is Offline"), "\(label) missing offline warning copy")
            #expect(html.contains("id=\"offlineRetryBtn\""), "\(label) missing offlineRetryBtn")
            #expect(!html.contains(".innerHTML"), "\(label) must not use .innerHTML")
            #expect(!html.contains("type=\"range\""), "\(label) must not use range inputs")
            let r = NSRange(location: 0, length: (html as NSString).length)
            #expect(inlineEventRegex.firstMatch(in: html, options: [], range: r) == nil, "\(label) has inline event handler")

            let scriptOpen = "<script nonce=\"\(nonce)\">"
            let openRange = try #require(html.range(of: scriptOpen))
            let closeRange = try #require(html.range(of: "</script>", range: openRange.upperBound..<html.endIndex))
            let jsSource = String(html[openRange.upperBound..<closeRange.lowerBound])
            let jsContext = try #require(JSContext())
            let jsScript = try #require(JSStringCreateWithUTF8CString(jsSource))
            defer { JSStringRelease(jsScript) }
            var syntaxException: JSValueRef? = nil
            let isValidJS = JSCheckScriptSyntax(jsContext.jsGlobalContextRef, jsScript, nil, 0, &syntaxException)
            let exceptionDetail: String = {
                guard let ex = syntaxException, let val = JSValue(jsValueRef: ex, in: jsContext) else { return "" }
                return val.toString() ?? ""
            }()
            #expect(isValidJS && syntaxException == nil, "\(label) JS syntax error: \(exceptionDetail)")
        }
    }

    @Test
    func proPresenterSongStartFiresPlaylistAndItemBeforeDownbeatCue() {
        let savedDisabledBuses = MIDICueEngine.shared.disabledBuses
        let savedHook = MIDICueEngine.shared.onRawBytesSentForTesting
        defer {
            MIDICueEngine.shared.onRawBytesSentForTesting = savedHook
            MIDICueEngine.shared.disabledBuses = savedDisabledBuses
        }

        MIDICueEngine.shared.disabledBuses.remove(.lyrics)

        let lock = NSLock()
        var noteOns: [(note: UInt8, velocity: UInt8)] = []
        MIDICueEngine.shared.onRawBytesSentForTesting = { bytes, bus in
            guard bus == .lyrics, bytes.count == 3, (bytes[0] & 0xF0) == 0x90 else { return }
            lock.lock()
            noteOns.append((bytes[1], bytes[2]))
            lock.unlock()
        }

        MIDICueEngine.shared.fireProPresenterSongStart(playlist: 2, playlistItem: 5)
        MIDICueEngine.shared.fire(cue: MIDICue(
            time: 0.0,
            bus: .lyrics,
            messageType: .note,
            primaryValue: 19,
            secondaryValue: 1,
            disableLoop: false,
            cueDescription: "G-1 Downbeat"
        ))
        MIDICueEngine.shared.flushQueueForTesting()

        #expect(noteOns.count == 3)
        #expect(noteOns[0].note == 17 && noteOns[0].velocity == 2)
        #expect(noteOns[1].note == 18 && noteOns[1].velocity == 5)
        #expect(noteOns[2].note == 19 && noteOns[2].velocity == 1)
    }

    @Test
    @MainActor
    func delayedAutoLinkModelRoundTripAndEngineSetters() throws {
        var song1 = Song(
            title: "Song 1",
            artist: "Band",
            bpm: 128,
            musicalKey: "D",
            sections: [],
            transitionType: .autoLink,
            continuePad: true,
            continueClick: true,
            autoLinkDelaySeconds: 3.5,
            autoLinkDelayMeasures: 4,
            continuePadKeySource: .currentSong,
            autoLinkClickTempoSource: .nextSong
        )
        #expect(song1.isDelayedAutoLink(isLastSongInSetlist: false))
        #expect(!song1.isDelayedAutoLink(isLastSongInSetlist: true))
        #expect(song1.isContinueClickEffective(isLastSongInSetlist: false))

        let data = try JSONEncoder().encode(song1)
        let decoded = try JSONDecoder().decode(Song.self, from: data)
        #expect(decoded.autoLinkDelaySeconds == 3.5)
        #expect(decoded.autoLinkDelayMeasures == 4)
        #expect(decoded.continuePadKeySource == .currentSong)
        #expect(decoded.autoLinkClickTempoSource == .nextSong)

        let engine = MultitrackAudioEngine()
        let song2 = Song(title: "Song 2", artist: "Band", bpm: 76, musicalKey: "G", sections: [])
        engine.currentSetlist = Setlist(name: "Test", songs: [song1, song2])

        engine.updateSongContinueClick(at: 0, continueClick: false)
        engine.updateSongAutoLinkDelaySeconds(at: 0, seconds: 2.5)
        #expect(engine.currentSetlist.songs[0].isDelayedAutoLink(isLastSongInSetlist: false))
        #expect(engine.currentSetlist.songs[0].continuePad)

        // Setting delay to 0s with Continue Click OFF makes it an immediate AutoLink and clears Continue Pad
        engine.updateSongAutoLinkDelaySeconds(at: 0, seconds: 0.0)
        #expect(!engine.currentSetlist.songs[0].isDelayedAutoLink(isLastSongInSetlist: false))
        #expect(!engine.currentSetlist.songs[0].continuePad)

        // Countdown cancellation clears state cleanly
        engine.pendingAutoLinkCountdownText = "2.5s"
        engine.cancelPendingAutoLinkDelay()
        #expect(engine.pendingAutoLinkCountdownText == nil)

        song1.transitionType = .overlap
        #expect(!song1.isContinueClickEffective(isLastSongInSetlist: false))
    }

    @Test
    @MainActor
    func delayedAutoLinkSkipsRealtimeSeamlessStagingAndPreSongAnnouncement() throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }

        let format = engine.getCanonicalProcessingFormat()
        let frameCount = AVAudioFrameCount(max(1, Int(format.sampleRate * 2.0)))
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buf.frameLength = frameCount

        let s1Track = StemTrack(name: "Keys", role: .stem)
        let s2Track = StemTrack(name: "Keys", role: .stem)

        let song1 = Song(
            title: "Song 1",
            artist: "Band",
            bpm: 120,
            musicalKey: "D",
            sections: [SongSection(name: "Outro", startTime: 0.0, duration: 2.0)],
            transitionType: .autoLink,
            continuePad: false,
            continueClick: false,
            autoLinkDelaySeconds: 0.0,
            autoLinkDelayMeasures: 2,
            cueNextSongSection: true
        )
        let song2 = Song(
            title: "Song 2",
            artist: "Band",
            bpm: 76,
            musicalKey: "G",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 2.0)],
            announceSongEnabled: true
        )

        engine.songBuffersCache[song1.id] = [(s1Track, buf)]
        engine.songBuffersCache[song2.id] = [(s2Track, buf)]
        engine.currentSetlist = Setlist(name: "Staging Test", songs: [song1, song2])
        engine.selectSongInSetlist(at: 0)
        engine.syncMixState()

        // 1. Immediate AutoLink (0s, Continue Click OFF) stages Song 2 for seamless real-time promotion
        #expect(!engine.currentSong.isDelayedAutoLink(isLastSongInSetlist: false))
        #expect(engine.currentSong.isCueNextSongSectionEffective(isLastSongInSetlist: false))
        #expect(engine.mixState.hasStagedSeamlessTransition)
        #expect(MultitrackAudioEngine.transitionAnnouncementTiming(
            from: engine.currentSong,
            currentDuration: 2.0,
            to: song2,
            announcementDuration: 0.5,
            nextSongCueFirstBeatTime: nil
        ) != nil)

        // 2. Delayed AutoLink (3s delay) must NOT stage Song 2 for immediate real-time promotion
        engine.updateSongAutoLinkDelaySeconds(at: 0, seconds: 3.0)
        #expect(engine.currentSong.isDelayedAutoLink(isLastSongInSetlist: false))
        #expect(!engine.currentSong.isCueNextSongSectionEffective(isLastSongInSetlist: false))
        #expect(!engine.mixState.hasStagedSeamlessTransition)
        #expect(MultitrackAudioEngine.transitionAnnouncementTiming(
            from: engine.currentSong,
            currentDuration: 2.0,
            to: song2,
            announcementDuration: 0.5,
            nextSongCueFirstBeatTime: nil
        ) == nil)

        // 3. Delayed AutoLink via Continue Click ON (measures delay) also must NOT stage Song 2
        engine.updateSongAutoLinkDelaySeconds(at: 0, seconds: 0.0)
        engine.updateSongContinueClick(at: 0, continueClick: true)
        #expect(engine.currentSong.isDelayedAutoLink(isLastSongInSetlist: false))
        #expect(!engine.mixState.hasStagedSeamlessTransition)
    }

    @Test
    func postSongClickAutoStartTransitionsSampleAccuratelyOnDownbeat() throws {
        let mixState = RealTimeMixEngineState()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2))

        // Song 2 buffer: 2000 frames of constant 0.5 on ch 0/1
        let song2Frames = 2000
        let song2Buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(song2Frames)))
        song2Buf.frameLength = AVAudioFrameCount(song2Frames)
        let s2Ch = try #require(song2Buf.floatChannelData)
        for i in 0..<song2Frames {
            s2Ch[0][i] = 0.5
            s2Ch[1][i] = 0.5
        }

        // 1-bar post-song click buffer: 1000 frames with downbeat impulse (0.9) only at frame 0
        let barFrames = 1000
        let clickBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(barFrames)))
        clickBuf.frameLength = AVAudioFrameCount(barFrames)
        let clkCh = try #require(clickBuf.floatChannelData)
        for i in 0..<barFrames {
            let v: Float = (i == 0) ? 0.9 : 0.0
            clkCh[0][i] = v
            clkCh[1][i] = v
        }

        let trackId = UUID()
        let slice = RenderTimelineSlice(timelineStartFrame: 0, timelineEndFrame: Int64(song2Frames), sourceStartFrame: 0)
        mixState.configure(
            sampleRate: 48_000.0,
            totalDuration: Double(song2Frames) / 48_000.0,
            slices: [slice],
            tracks: [
                RenderTrackEntry(
                    trackId: trackId,
                    leftPtr: UnsafePointer(s2Ch[0]),
                    rightPtr: UnsafePointer(s2Ch[1]),
                    frameLength: Int64(song2Frames),
                    gainL: 1.0,
                    gainR: 1.0,
                    isClickOrGuide: false,
                    isTimelineAligned: false,
                    outChannelL: 0,
                    outChannelR: 1
                )
            ],
            retainedBuffers: [song2Buf],
            loopActive: false,
            loopIsSingle: false,
            loopStart: 0.0,
            loopEnd: 0.0,
            masterGain: 1.0,
            singleLoopRemaining: 0
        )
        mixState.setPlaying(false)
        mixState.setPlayhead(seconds: 0.0)
        mixState.activateOrUpdatePostSongClick(
            buffer: clickBuf,
            initialPhaseFrame: 0,
            preserveNormalizedPhase: false,
            trackId: nil,
            gainL: 1.0,
            gainR: 1.0,
            outL: 0,
            outR: 1
        )
        mixState.armPostSongClickAutoStart(
            remainingFrames: Int64(barFrames),
            totalFrames: Int64(barFrames),
            barFrames: Int64(barFrames)
        )

        let blockSize = 512
        let outBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(blockSize)))
        outBuf.frameLength = AVAudioFrameCount(blockSize)
        var isSilence: ObjCBool = false

        // Block 1 (512 frames): only post-song click plays; Song 2 has not started yet
        let st1 = mixState.render(isSilence: &isSilence, frameCount: blockSize, audioBufferList: outBuf.mutableAudioBufferList)
        #expect(st1 == noErr)
        let outCh1 = try #require(outBuf.floatChannelData)
        #expect(abs(outCh1[0][0] - 0.9) < 0.001)
        #expect(abs(outCh1[0][100]) < 0.001)
        let status1 = mixState.postSongClickAutoStartStatus()
        #expect(status1.isArmed)
        #expect(!status1.didAutoStart)
        #expect(status1.elapsedFrames == 512)

        // Block 2 (512 frames): crosses frame 1000 at splitOffset = 488 -> exact sample handoff to Song 2!
        let st2 = mixState.render(isSilence: &isSilence, frameCount: blockSize, audioBufferList: outBuf.mutableAudioBufferList)
        #expect(st2 == noErr)
        let outCh2 = try #require(outBuf.floatChannelData)
        // Before splitOffset (0..<488): silent tail of post-song click (no extra downbeat click)
        #expect(abs(outCh2[0][487]) < 0.001)
        // At and after splitOffset (488..<512): Song 2's 0.5 audio starts on exact sample 488
        #expect(abs(outCh2[0][488] - 0.5) < 0.001)
        #expect(abs(outCh2[0][511] - 0.5) < 0.001)

        let status2 = mixState.postSongClickAutoStartStatus()
        #expect(!status2.isArmed)
        #expect(status2.didAutoStart)
        #expect(!mixState.currentPostSongClickStatus().isActive)
    }

    @Test
    @MainActor
    func contentTracksSelectionSilencesAudioAndPersistsInArrangements() throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.clearAllTracks() }

        let format = engine.getCanonicalProcessingFormat()
        let frameCount = AVAudioFrameCount(max(1, Int(format.sampleRate * 0.5)))
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buf.frameLength = frameCount

        let clickTrack = StemTrack(name: "Click", role: .click)
        let guideTrack = StemTrack(name: "Guide", role: .guide)
        let drumsTrack = StemTrack(name: "Drums", role: .stem)
        let bgvsTrack = StemTrack(name: "BGVS", role: .stem)

        let song = Song(title: "Track Filter Song", artist: "Band", bpm: 120, musicalKey: "C", sections: [])
        engine.songBuffersCache[song.id] = [
            (clickTrack, buf),
            (guideTrack, buf),
            (drumsTrack, buf),
            (bgvsTrack, buf)
        ]
        engine.currentSetlist = Setlist(name: "Track Filter Set", songs: [song])
        engine.selectSongInSetlist(at: 0)

        // 1. Click and Guide are excluded from selectableContentTracks
        let selectable = engine.selectableContentTracks(for: song)
        #expect(selectable.map(\.name) == ["Drums", "BGVS"])

        // 2. Deselect BGVS -> BGVS gain becomes 0, Drums stays audible, Click/Guide unaffected
        engine.setTrackIncluded(trackId: bgvsTrack.id, forSongId: song.id, isIncluded: false)
        #expect(!bgvsTrack.isIncluded)
        #expect(drumsTrack.isIncluded)

        let drumsGain = engine.computeTrackOutputGain(
            track: drumsTrack,
            channel: try #require(engine.channels[drumsTrack.id]),
            anyTrackSoloed: false,
            anyBusSoloed: false
        )
        let bgvsGain = engine.computeTrackOutputGain(
            track: bgvsTrack,
            channel: try #require(engine.channels[bgvsTrack.id]),
            anyTrackSoloed: false,
            anyBusSoloed: false
        )
        #expect(drumsGain.gainL > 0.1)
        #expect(bgvsGain.gainL == 0.0 && bgvsGain.gainR == 0.0)
        #expect(!engine.tracksWithBuffersForBounce(song: song).contains(where: { $0.track.id == bgvsTrack.id }))

        // 3. Attempting to exclude Click does nothing
        engine.setTrackIncluded(trackId: clickTrack.id, forSongId: song.id, isIncluded: false)
        #expect(clickTrack.isIncluded)

        // 4. Arrangement snapshot captures and restores isIncluded
        let captured = engine.captureTrackMixStates(for: song, isActiveSong: true)
        let encoded = try JSONEncoder().encode(captured)
        let decoded = try JSONDecoder().decode([ArrangementTrackMixState].self, from: encoded)
        engine.setAllContentTracksIncluded(forSongId: song.id, isIncluded: true)
        #expect(bgvsTrack.isIncluded)
        engine.applyTrackMixStates(decoded, to: song, isActiveSong: true, resetToDefaultIfNil: true)
        #expect(!bgvsTrack.isIncluded)
        #expect(drumsTrack.isIncluded)

        // 5. TrackFileMetadata persists isIncluded
        let meta = TrackFileMetadata(name: "BGVS", role: .stem, relativeAudioPath: "stems/bgvs.wav", isIncluded: false)
        let metaData = try JSONEncoder().encode(meta)
        let decodedMeta = try JSONDecoder().decode(TrackFileMetadata.self, from: metaData)
        #expect(!decodedMeta.isIncluded)
    }

    @Test
    @MainActor
    func continuePadKeySourceDefaultsAndHandoverForStayInSongAndCueNextSong() throws {
        // 1. Model default & Codable fallback are transition-aware
        let stayDefault = Song(title: "O Come", artist: "Band", bpm: 120, musicalKey: "D", sections: [], transitionType: .stayInSong)
        let cueDefault = Song(title: "O Come", artist: "Band", bpm: 120, musicalKey: "D", sections: [], transitionType: .cueNextSong)
        #expect(stayDefault.continuePadKeySource == .currentSong)
        #expect(cueDefault.continuePadKeySource == .nextSong)

        let legacyStayJSON = """
        {"id":"\(UUID().uuidString)","title":"Legacy Stay","artist":"Band","bpm":120,"timeSignatureNumerator":4,"timeSignatureDenominator":4,"musicalKey":"D","sections":[],"stemURLs":[],"transitionType":"Stay In Song","continuePad":true}
        """
        let decodedLegacyStay = try JSONDecoder().decode(Song.self, from: Data(legacyStayJSON.utf8))
        #expect(decodedLegacyStay.continuePadKeySource == .currentSong)

        let legacyCueJSON = """
        {"id":"\(UUID().uuidString)","title":"Legacy Cue","artist":"Band","bpm":120,"timeSignatureNumerator":4,"timeSignatureDenominator":4,"musicalKey":"D","sections":[],"stemURLs":[],"transitionType":"Cue Next Song","continuePad":true}
        """
        let decodedLegacyCue = try JSONDecoder().decode(Song.self, from: Data(legacyCueJSON.utf8))
        #expect(decodedLegacyCue.continuePadKeySource == .nextSong)

        // 2. Switching transition updates default; enabling Continue Pad resets stale default
        let engine = MultitrackAudioEngine()
        defer { engine.clearAllTracks() }

        let song1 = Song(
            title: "Song 1",
            artist: "Band",
            bpm: 120,
            musicalKey: "D",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 4.0)],
            transitionType: .cueNextSong,
            continuePad: false,
            continuePadKeySource: .nextSong
        )
        let song2 = Song(
            title: "Song 2",
            artist: "Band",
            bpm: 90,
            musicalKey: "G",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 4.0)],
            transitionType: .cueFirstSong
        )
        engine.currentSetlist = Setlist(name: "Pad Test", songs: [song1, song2])
        engine.currentSongIndex = 0
        engine.currentSong = song1

        engine.updateSongTransition(at: 0, type: .stayInSong)
        #expect(engine.currentSetlist.songs[0].continuePadKeySource == .currentSong)
        #expect(engine.currentSong.continuePadKeySource == .currentSong)

        // Simulate older saved song with .stayInSong + continuePad == false + stale .nextSong
        engine.currentSetlist.songs[0].continuePadKeySource = .nextSong
        engine.currentSong.continuePadKeySource = .nextSong
        engine.updateSongContinuePad(at: 0, continuePad: true)
        #expect(engine.currentSetlist.songs[0].continuePadKeySource == .currentSong)
        #expect(engine.currentSong.continuePadKeySource == .currentSong)

        // Switching to Cue Next Song updates default to .nextSong
        engine.updateSongTransition(at: 0, type: .cueNextSong)
        #expect(engine.currentSetlist.songs[0].continuePadKeySource == .nextSong)
        #expect(engine.currentSong.continuePadKeySource == .nextSong)

        // 3. handleSongEndTransition: Stay In Song + Continue Pad (default .currentSong keeps D)
        engine.currentSetlist.songs[0].transitionType = .stayInSong
        engine.currentSetlist.songs[0].continuePad = true
        engine.currentSetlist.songs[0].continuePadKeySource = .currentSong
        engine.currentSong = engine.currentSetlist.songs[0]
        engine.currentSongIndex = 0
        engine.isPadActive = true
        engine.currentPadKey = "D"
        engine.handleSongEndTransition()
        #expect(engine.currentSongIndex == 0)
        #expect(engine.currentPadKey == "D")

        // 4. handleSongEndTransition: Stay In Song + Continue Pad (override .nextSong transitions to G)
        engine.updateSongContinuePadKeySource(at: 0, source: .nextSong)
        engine.isPadActive = true
        engine.currentPadKey = "D"
        engine.handleSongEndTransition()
        #expect(engine.currentSongIndex == 0)
        #expect(engine.currentPadKey == "G")

        // 5. handleSongEndTransition: Cue Next Song + Continue Pad (default .nextSong moves to G)
        engine.currentSetlist.songs[0].transitionType = .cueNextSong
        engine.currentSetlist.songs[0].continuePad = true
        engine.currentSetlist.songs[0].continuePadKeySource = .nextSong
        engine.currentSong = engine.currentSetlist.songs[0]
        engine.currentSongIndex = 0
        engine.isPadActive = true
        engine.currentPadKey = "D"
        engine.handleSongEndTransition()
        #expect(engine.currentSongIndex == 1)
        #expect(engine.currentPadKey == "G")

        // 6. handleSongEndTransition: Cue Next Song + Continue Pad (override .currentSong holds D)
        engine.currentSetlist.songs[0].transitionType = .cueNextSong
        engine.currentSetlist.songs[0].continuePad = true
        engine.currentSetlist.songs[0].continuePadKeySource = .currentSong
        engine.currentSong = engine.currentSetlist.songs[0]
        engine.currentSongIndex = 0
        engine.isPadActive = true
        engine.currentPadKey = "D"
        engine.handleSongEndTransition()
        #expect(engine.currentSongIndex == 1)
        #expect(engine.currentPadKey == "D")
    }
}
