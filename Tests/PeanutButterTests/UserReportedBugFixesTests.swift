import Testing
import Foundation
import AVFoundation
import SQLite3
@testable import PeanutButter

@Suite("User Reported Bug Fixes", .serialized)
struct UserReportedBugFixesTests {

    private func makeTestPCMBuffer(
        frequency: Float = 440.0,
        amplitude: Float = 0.25,
        durationSeconds: TimeInterval = 2.0,
        sampleRate: Double = 48_000.0
    ) throws -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let frameCount = AVAudioFrameCount(max(1, Int(round(durationSeconds * sampleRate))))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let ch0 = try #require(buffer.floatChannelData?[0])
        let ch1 = try #require(buffer.floatChannelData?[1])
        let phaseInc = 2.0 * Float.pi * frequency / Float(sampleRate)
        for i in 0..<Int(frameCount) {
            let sample = amplitude * sin(phaseInc * Float(i))
            ch0[i] = sample
            ch1[i] = sample
        }
        return buffer
    }

    private func peakAmplitude(
        in buffer: AVAudioPCMBuffer,
        from startTime: TimeInterval,
        to endTime: TimeInterval
    ) -> Float {
        guard let ch0 = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0.0 }
        let sr = buffer.format.sampleRate
        let startFrame = max(0, min(Int(buffer.frameLength), Int(floor(startTime * sr))))
        let endFrame = max(startFrame, min(Int(buffer.frameLength), Int(ceil(endTime * sr))))
        var peak: Float = 0.0
        for i in startFrame..<endFrame {
            peak = max(peak, abs(ch0[i]))
        }
        return peak
    }

    @Test
    func guideDoesNotCountIntoOpeningSectionWhilePlaying() async throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!

        // Case A: Song starts directly with Intro (0..16s, 8 bars at 120 BPM 4/4) -> Verse 1 (16..32s).
        // Guide MUST be silent during Bars 1-2 (Intro already playing) and cue Verse 1 during Bar 8 (14..16s).
        let intro8 = SongSection(name: "Intro", startTime: 0.0, duration: 16.0, startMeasure: 1, measureCount: 8)
        let verse1 = SongSection(name: "Verse 1", startTime: 16.0, duration: 16.0, startMeasure: 9, measureCount: 8)
        let bufA = await Task.detached {
            GuideAudioGenerator.shared.generateGuideBuffer(
                sections: [intro8, verse1],
                bpm: 120.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                duration: 32.0,
                voice: .rita,
                fallbackVoice: .zoe,
                countInEnabled: true,
                format: format
            )
        }.value
        let unwrappedA = try #require(bufA)
        #expect(peakAmplitude(in: unwrappedA, from: 0.0, to: 13.5) == 0.0)
        #expect(peakAmplitude(in: unwrappedA, from: 13.8, to: 16.0) > 0.01)

        // Case B: Song starts directly with a 1-bar Intro (0..2s) -> Verse 1 (2..18s), no Count In.
        // Bar 1 (0..2s) cues Verse 1 strictly before 2.0s; Bar 2 (2.2..4.0s) must stay silent.
        let intro1 = SongSection(name: "Intro", startTime: 0.0, duration: 2.0, startMeasure: 1, measureCount: 1)
        let verseAfterIntro1 = SongSection(name: "Verse 1", startTime: 2.0, duration: 16.0, startMeasure: 2, measureCount: 8)
        let bufB = await Task.detached {
            GuideAudioGenerator.shared.generateGuideBuffer(
                sections: [intro1, verseAfterIntro1],
                bpm: 120.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                duration: 18.0,
                voice: .rita,
                fallbackVoice: .zoe,
                countInEnabled: true,
                format: format
            )
        }.value
        let unwrappedB = try #require(bufB)
        #expect(peakAmplitude(in: unwrappedB, from: 0.0, to: 2.0) > 0.01)
        #expect(peakAmplitude(in: unwrappedB, from: 2.25, to: 4.5) == 0.0)

        // Case C: Explicit 2-bar Count In (0..4s) -> Intro (4..20s): Bar 1 and Bar 2 count into Intro strictly before 4.0s;
        // Bar 3 (4.25..6.0s) must stay silent.
        let countIn2 = SongSection(name: "Count In", abbreviation: "Co", startTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let introAfterCount = SongSection(name: "Intro", startTime: 4.0, duration: 16.0, startMeasure: 3, measureCount: 8)
        let bufC = await Task.detached {
            GuideAudioGenerator.shared.generateGuideBuffer(
                sections: [countIn2, introAfterCount],
                bpm: 120.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                duration: 20.0,
                voice: .rita,
                fallbackVoice: .zoe,
                countInEnabled: true,
                format: format
            )
        }.value
        let unwrappedC = try #require(bufC)
        #expect(peakAmplitude(in: unwrappedC, from: 0.0, to: 1.9) > 0.01)
        #expect(peakAmplitude(in: unwrappedC, from: 1.9, to: 4.0) > 0.01)
        #expect(peakAmplitude(in: unwrappedC, from: 4.25, to: 6.5) == 0.0)

        // Case D: Sub-bar Count In (0..1.0s) -> Intro (1.0..17.0s) must not spill count-in speech into Intro.
        let tinyCount = SongSection(name: "Count In", abbreviation: "Co", startTime: 0.0, duration: 1.0, startMeasure: 1, measureCount: 1)
        let introAfterTiny = SongSection(name: "Intro", startTime: 1.0, duration: 16.0, startMeasure: 2, measureCount: 8)
        let bufD = await Task.detached {
            GuideAudioGenerator.shared.generateGuideBuffer(
                sections: [tinyCount, introAfterTiny],
                bpm: 120.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                duration: 17.0,
                voice: .rita,
                fallbackVoice: .zoe,
                countInEnabled: true,
                format: format
            )
        }.value
        let unwrappedD = try #require(bufD)
        #expect(peakAmplitude(in: unwrappedD, from: 0.0, to: 4.0) == 0.0)
    }

    @Test
    @MainActor
    func removeSectionLabelKeepsMergedSectionAndDisplayDuration() throws {
        let defaults = UserDefaults.standard
        let savedLastSession = defaults.object(forKey: "Playback_LastSessionPath")
        defaults.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            if let v = savedLastSession {
                defaults.set(v, forKey: "Playback_LastSessionPath")
            } else {
                defaults.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.clearAllTracks()
        engine.currentSetlist = Setlist(name: "", songs: [])
        engine.currentSongIndex = 0
        defer { engine.cancelAllSessionBackgroundTasks() }

        let s1 = SongSection(name: "Intro", startTime: 0.0, duration: 16.0, startMeasure: 1, measureCount: 8)
        let s2 = SongSection(name: "Verse 1", startTime: 16.0, duration: 16.0, startMeasure: 9, measureCount: 8)
        let s3 = SongSection(name: "Chorus", startTime: 32.0, duration: 16.0, startMeasure: 17, measureCount: 8)
        let song = Song(
            title: "Merge Label Test",
            artist: "Band",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            sections: [s1, s2, s3],
            excludesClickAndGuide: true
        )
        engine.currentSetlist = Setlist(name: "Test Set", songs: [song])
        engine.loadSong(song)

        engine.isEditDrawerOpen = true
        engine.selectEditDrawerItem(.songSections)
        #expect(engine.isEditingArrangement)

        engine.removeSectionLabel(id: s2.id)

        #expect(engine.currentSong.sections.count == 2)
        #expect(engine.currentSong.sections[0].name == "Intro")
        #expect(abs(engine.currentSong.sections[0].duration - 32.0) < 1e-6)
        #expect(abs(engine.currentSong.sections[0].baseDuration - 32.0) < 1e-6)
        #expect(engine.currentSong.sections[0].measureCount == 16)
        #expect(abs(engine.currentSong.sections[1].startTime - 32.0) < 1e-6)

        // While still in Song Sections edit mode, displaySections MUST also retain the full 48s timeline (32s + 16s)
        #expect(engine.displaySections.count == 2)
        #expect(abs(engine.displaySections[0].duration - 32.0) < 1e-6)
        #expect(engine.displaySections[0].measureCount == 16)
        #expect(abs(engine.displaySections[1].startTime - 32.0) < 1e-6)
        #expect(abs((engine.displaySections.last?.endTime ?? 0.0) - 48.0) < 1e-6)

        // Check trim-preserving merge math
        let trimmedPrev = SongSection(
            name: "Intro",
            startTime: 0.0,
            audioStartTime: 2.0,
            duration: 14.0,
            startMeasure: 1,
            measureCount: 7,
            originalAudioStartTime: 0.0,
            originalDuration: 16.0,
            leadingTrimDuration: 2.0,
            trailingTrimDuration: 0.0
        )
        let trimmedNext = SongSection(
            name: "Verse 1",
            startTime: 14.0,
            audioStartTime: 16.0,
            duration: 14.0,
            startMeasure: 8,
            measureCount: 7,
            originalAudioStartTime: 16.0,
            originalDuration: 16.0,
            leadingTrimDuration: 0.0,
            trailingTrimDuration: 2.0
        )
        engine.currentSong.sections = [trimmedPrev, trimmedNext]
        engine.removeSectionLabel(id: trimmedNext.id)
        #expect(engine.currentSong.sections.count == 1)
        let merged = try #require(engine.currentSong.sections.first)
        #expect(abs(merged.duration - 28.0) < 1e-6)
        #expect(abs(merged.leadingTrimDuration - 2.0) < 1e-6)
        #expect(abs(merged.trailingTrimDuration - 2.0) < 1e-6)
        #expect(abs(merged.baseDuration - 32.0) < 1e-6)
    }

    @Test
    @MainActor
    func stemImportWaveformVersionDurationAndAsyncDecode() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_wf_test_\(UUID().uuidString)", isDirectory: true)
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

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.clearAllTracks()
        engine.currentSetlist = Setlist(name: "", songs: [])
        engine.currentSongIndex = 0
        defer { engine.cancelAllSessionBackgroundTasks() }

        // Build a 10.0s stem (< 240s) whose tail (7.5s..10.0s) has strong peaks and first 7.5s is quieter.
        let sr = 48_000.0
        let stemFormat = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let totalFrames = AVAudioFrameCount(10.0 * sr)
        let stemBuf = try #require(AVAudioPCMBuffer(pcmFormat: stemFormat, frameCapacity: totalFrames))
        stemBuf.frameLength = totalFrames
        let ch0 = try #require(stemBuf.floatChannelData?[0])
        let ch1 = try #require(stemBuf.floatChannelData?[1])
        let cutoff = Int(7.5 * sr)
        for i in 0..<Int(totalFrames) {
            let amp: Float = (i >= cutoff) ? 0.8 : 0.15
            let s = amp * sin(2.0 * Float.pi * 220.0 * Float(i) / Float(sr))
            ch0[i] = s
            ch1[i] = s
        }

        let initialVersion = engine.waveformVersion
        let keysTrack = StemTrack(name: "Keys", role: .stem)
        createdTrackIds.append(keysTrack.id)
        engine.addTrack(keysTrack, with: stemBuf)
        engine.ensureClickAndGuideTracksExist()
        engine.recalculateAggregateWaveform(samplesCount: 4000)

        let clickTrack = try #require(engine.tracks.first(where: { $0.role == .click }))
        let guideTrack = try #require(engine.tracks.first(where: { $0.role == .guide }))
        #expect(abs(clickTrack.duration - 10.0) < 0.05)
        #expect(abs(guideTrack.duration - 10.0) < 0.05)
        #expect(abs(engine.currentSongDuration - 10.0) < 0.05)
        #expect(engine.waveformVersion > initialVersion)
        #expect(engine.aggregateWaveform.count == 4000)
        // Tail region must represent the 7.5s..10.0s audio (not zero-padded out to 240s)
        let tailPeak = engine.aggregateWaveform[3500..<3990].max() ?? 0.0
        #expect(tailPeak > 0.7)

        // Verify async file import off main thread
        let wavURL = tempRoot.appendingPathComponent("Electric Guitar.wav")
        do {
            let shortBuf = try makeTestPCMBuffer(frequency: 330.0, amplitude: 0.4, durationSeconds: 2.0, sampleRate: sr)
            let wavSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ]
            let wavFile = try AVAudioFile(forWriting: wavURL, settings: wavSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try wavFile.write(from: shortBuf)
        }

        let engineAsync = MultitrackAudioEngine()
        engineAsync.cancelAllSessionBackgroundTasks()
        engineAsync.clearAllTracks()
        engineAsync.currentSetlist = Setlist(name: "", songs: [])
        engineAsync.currentSongIndex = 0
        defer { engineAsync.cancelAllSessionBackgroundTasks() }
        var progressCalls = 0
        await engineAsync.addTracksConcurrentlyAsync(from: [wavURL]) { _, total in
            if total == 1 {
                progressCalls += 1
            }
        }
        for t in engineAsync.tracks {
            createdTrackIds.append(t.id)
        }
        #expect(progressCalls == 1)
        let guitar = try #require(engineAsync.tracks.first(where: { $0.name == "Electric Guitar" }))
        #expect(!guitar.waveformPeaks.isEmpty)
        #expect(abs(engineAsync.currentSongDuration - 2.0) < 0.05)
    }

    @Test
    @MainActor
    func confirmTempoAndGridUpdatesEngineAndClearsStaleBeatGrid() throws {
        let defaults = UserDefaults.standard
        let savedLastSession = defaults.object(forKey: "Playback_LastSessionPath")
        defaults.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            if let v = savedLastSession {
                defaults.set(v, forKey: "Playback_LastSessionPath")
            } else {
                defaults.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.clearAllTracks()
        engine.currentSetlist = Setlist(name: "", songs: [])
        engine.currentSongIndex = 0
        defer { engine.cancelAllSessionBackgroundTasks() }

        let staleGrid = [
            BeatGridMarker(time: 0.0, bar: 1, beat: 1, instantaneousBPM: 120.0),
            BeatGridMarker(time: 0.5, bar: 1, beat: 2, instantaneousBPM: 120.0),
            BeatGridMarker(time: 1.0, bar: 1, beat: 3, instantaneousBPM: 120.0),
            BeatGridMarker(time: 1.5, bar: 1, beat: 4, instantaneousBPM: 120.0)
        ]
        let s1 = SongSection(name: "Intro", startTime: 0.0, duration: 8.0, startMeasure: 1, measureCount: 4)
        let s2 = SongSection(name: "Verse 1", startTime: 8.0, duration: 8.0, startMeasure: 5, measureCount: 4)
        let song = Song(
            title: "",
            artist: "",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            sections: [s1, s2],
            beatGrid: staleGrid
        )
        engine.currentSetlist = Setlist(name: "Builder Set", songs: [song])
        engine.loadSong(song)

        let buf = try makeTestPCMBuffer(durationSeconds: 4.0)
        engine.addTrack(StemTrack(name: "Drums", role: .stem), with: buf)

        engine.applySongBuilderTempoAndGrid(
            bpm: 75.0,
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8,
            title: "Build From Stems Song",
            artist: "Worship Band",
            musicalKey: "G",
            sections: [s1, s2],
            isCreatingNewSong: true
        )

        #expect(engine.currentSong.title == "Build From Stems Song")
        #expect(engine.currentSong.artist == "Worship Band")
        #expect(engine.currentSong.musicalKey == "G")
        #expect(abs(engine.currentSong.bpm - 75.0) < 1e-6)
        #expect(abs(engine.currentSong.originalBPM - 75.0) < 1e-6)
        #expect(engine.currentSong.timeSignatureNumerator == 6)
        #expect(engine.currentSong.timeSignatureDenominator == 8)
        #expect(engine.currentSong.beatGrid.isEmpty)
        #expect(abs(engine.transportPosition.currentBPM - 75.0) < 1e-6)
        #expect(engine.currentSetlist.songs[0].bpm == 75.0)
        #expect(engine.currentSetlist.songs[0].timeSignatureNumerator == 6)
        #expect(engine.currentSetlist.songs[0].timeSignatureDenominator == 8)

        // 4 bars of 6/8 at 75 BPM = 4 * 6 * (60/75 * 4/8) = 9.6s per section
        #expect(engine.currentSong.sections.count == 2)
        #expect(abs(engine.currentSong.sections[0].duration - 9.6) < 1e-4)
        #expect(abs(engine.currentSong.sections[1].startTime - 9.6) < 1e-4)
        #expect(engine.tracks.contains { $0.role == .click })
        #expect(engine.tracks.contains { $0.role == .guide })
    }

    @Test
    @MainActor
    func remoteControlServerReportsActiveTransposedKeys() throws {
        let suiteName = "pb_remote_keys_\(UUID().uuidString)"
        let testDefaults = try #require(UserDefaults(suiteName: suiteName))
        let savedLastSession = UserDefaults.standard.object(forKey: "Playback_LastSessionPath")
        UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
        defer {
            testDefaults.removePersistentDomain(forName: suiteName)
            if let v = savedLastSession {
                UserDefaults.standard.set(v, forKey: "Playback_LastSessionPath")
            } else {
                UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
            }
        }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.clearAllTracks()
        engine.currentSetlist = Setlist(name: "", songs: [])
        engine.currentSongIndex = 0
        defer { engine.cancelAllSessionBackgroundTasks() }

        let song1 = Song(
            title: "Transposed Up",
            artist: "Artist A",
            bpm: 120.0,
            musicalKey: "D",
            transposeSemitones: 2,
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 4.0)],
            excludesClickAndGuide: true
        )
        let song2 = Song(
            title: "Transposed Down",
            artist: "Artist B",
            bpm: 100.0,
            musicalKey: "G",
            transposeSemitones: -2,
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 4.0)],
            excludesClickAndGuide: true
        )

        let buf = try makeTestPCMBuffer(durationSeconds: 1.0)
        engine.currentSetlist = Setlist(name: "Key Test", songs: [song1, song2])
        engine.songBuffersCache[song1.id] = [(StemTrack(name: "Keys", role: .stem), buf)]
        engine.songBuffersCache[song2.id] = [(StemTrack(name: "Keys", role: .stem), buf)]
        engine.loadSong(song1)

        let server = RemoteControlServer(engine: engine, userDefaults: testDefaults)
        let initialSnapshot = try #require(server.buildStateSnapshot())
        #expect(initialSnapshot.musicalKey == "E")
        #expect(initialSnapshot.setlist.count == 2)
        #expect(initialSnapshot.setlist[0].musicalKey == "E")
        #expect(initialSnapshot.setlist[1].musicalKey == "F")

        // Transpose active song down -1 semitone from D -> Db and verify snapshot updates to Db
        engine.setKeyAndTempo(semitones: -1, forSongIndex: 0)
        let updatedSnapshot = try #require(server.buildStateSnapshot())
        #expect(updatedSnapshot.musicalKey == "Db")
        #expect(updatedSnapshot.setlist[0].musicalKey == "Db")
        #expect(updatedSnapshot.setlist[1].musicalKey == "F")
    }

    @Test
    @MainActor
    func insertSongBetweenExistingSetlistSongsPreservesOrderAndSelectsInsertedSong() throws {
        let engine = MultitrackAudioEngine()
        engine.currentSetlist = Setlist(name: "Insert Test", songs: [])
        engine.currentSong = Song(title: "", artist: "", bpm: 120.0, sections: [])
        engine.currentSongIndex = 0
        engine.songBuffersCache.removeAll()

        let songA = Song(title: "Song A", artist: "Band", bpm: 120.0, musicalKey: "C", sections: [SongSection(name: "V1", startTime: 0, duration: 4.0)])
        let songC = Song(title: "Song C", artist: "Band", bpm: 120.0, musicalKey: "G", sections: [SongSection(name: "V1", startTime: 0, duration: 4.0)])
        let fmt = engine.getCanonicalProcessingFormat()
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096))
        buf.frameLength = 4096

        engine.addSongToSetlist(song: songA, loadedTracks: [(StemTrack(name: "Keys", role: .stem), buf)])
        engine.addSongToSetlist(song: songC, loadedTracks: [(StemTrack(name: "Keys", role: .stem), buf)])
        #expect(engine.currentSetlist.songs.map { $0.title } == ["Song A", "Song C"])
        #expect(engine.currentSongIndex == 1)

        // Insert Song B between Song A (0) and Song C (1) at index 1
        let songB = Song(title: "Song B", artist: "Band", bpm: 120.0, musicalKey: "D", sections: [SongSection(name: "V1", startTime: 0, duration: 4.0)])
        engine.addSongToSetlist(song: songB, loadedTracks: [(StemTrack(name: "Keys", role: .stem), buf)], at: 1)
        #expect(engine.currentSetlist.songs.map { $0.title } == ["Song A", "Song B", "Song C"])
        #expect(engine.currentSongIndex == 1)
        #expect(engine.currentSong.title == "Song B")

        // Insert Click & Pad between Song B (1) and Song C (2) at index 2
        engine.addClickAndPadToSetlist(
            name: "Pad Transition",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            ambientPadEnabled: true,
            padPresetId: PadLibraryManager.shared.activePackId,
            musicalKey: "D",
            infiniteLoop: true,
            measures: 4,
            at: 2
        )
        #expect(engine.currentSetlist.songs.map { $0.title } == ["Song A", "Song B", "Pad Transition", "Song C"])
        #expect(engine.currentSongIndex == 2)
        #expect(engine.currentSong.title == "Pad Transition")
    }

    @Test
    @MainActor
    func overlapTransitionStartsNextSongPadAtCountInStart() {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.clearAllTracks()
        defer {
            engine.stopPadPlayerImmediately()
            engine.clearAllTracks()
        }

        let countdown = Song(
            title: "Pre-Service Countdown",
            bpm: 120.0,
            musicalKey: "C",
            sections: [SongSection(name: "Instrumental", startTime: 0.0, duration: 20.0)],
            transitionType: .overlap,
            startPadWithSong: false
        )
        let angels = Song(
            title: "Angels (Glory To God)",
            bpm: 120.0,
            musicalKey: "G",
            sections: [
                SongSection(name: "Count In", startTime: 0.0, duration: 2.0),
                SongSection(name: "Intro", startTime: 2.0, duration: 8.0)
            ],
            startPadWithSong: true
        )

        engine.currentSetlist = Setlist(name: "Overlap Pad Test", songs: [countdown, angels])
        engine.currentSongIndex = 0
        engine.currentSong = countdown
        engine.currentSongDuration = 20.0
        engine.isPadActive = false
        engine.isPadLinked = true
        engine.hasTriggeredDualTransitionPad = false

        let transitionSec = MultitrackAudioEngine.overlapTransitionStartTime(
            from: countdown,
            currentDuration: 20.0,
            to: angels
        )

        // Before overlap count-in starts, pad stays off
        engine.triggerDualTransitionPadIfNeeded(currentSec: transitionSec - 1.0)
        #expect(!engine.isPadActive)
        #expect(!engine.hasTriggeredDualTransitionPad)

        // While looping, pad does not prematurely trigger
        engine.isLoopActive = true
        engine.triggerDualTransitionPadIfNeeded(currentSec: transitionSec)
        #expect(!engine.isPadActive)
        #expect(!engine.hasTriggeredDualTransitionPad)

        // Right when overlap count-in starts, next song's pad starts fading in
        engine.isLoopActive = false
        engine.triggerDualTransitionPadIfNeeded(currentSec: transitionSec)
        #expect(engine.isPadActive)
        #expect(engine.currentPadKey == "G")
        #expect(engine.hasTriggeredDualTransitionPad)
    }

    @Test
    @MainActor
    func autoSortTracksOrdersAbbreviatedGuitarsBetweenBassAndPiano() throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.clearAllTracks()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }

        let buf = try makeTestPCMBuffer(durationSeconds: 2.0)
        let inputTracks: [(String, TrackRole)] = [
            ("Click Track", .click),
            ("Guide", .guide),
            ("Drums (Live)", .stem),
            ("Bass", .stem),
            ("Piano", .stem),
            ("Keys 1", .stem),
            ("Violin", .stem),
            ("Cello", .stem),
            ("Alto", .stem),
            ("Alto 2", .stem),
            ("Choir", .stem),
            ("AG", .stem),
            ("EG 1", .stem),
            ("EG 2", .stem)
        ]
        for (name, role) in inputTracks {
            if role == .guide && engine.tracks.contains(where: { $0.role == .guide }) {
                continue
            }
            engine.addTrack(StemTrack(name: name, role: role), with: buf)
        }

        engine.autoSortTracks()

        #expect(engine.tracks.map(\.name) == [
            "Click Track",
            "Guide",
            "Drums (Live)",
            "Bass",
            "AG",
            "EG 1",
            "EG 2",
            "Piano",
            "Keys 1",
            "Violin",
            "Cello",
            "Alto",
            "Alto 2",
            "Choir"
        ])
    }

    @Test
    @MainActor
    func minorKeysNormalizeToRelativeMajorPadAndLinkedSongPadKey() {
        let minorCases: [(String, String)] = [
            ("Cm", "Eb"),
            ("C#m", "E"),
            ("Dbm", "E"),
            ("Dm", "F"),
            ("D#m", "Gb"),
            ("Ebm", "Gb"),
            ("Em", "G"),
            ("E minor", "G"),
            ("E min", "G"),
            ("Fm", "Ab"),
            ("F#m", "A"),
            ("Gbm", "A"),
            ("Gm", "Bb"),
            ("G#m", "B"),
            ("Abm", "B"),
            ("Am", "C"),
            ("A#m", "Db"),
            ("Bbm", "Db"),
            ("Bm", "D")
        ]
        for (input, expected) in minorCases {
            #expect(AudioSampleBank.normalizeKeyForPad(input) == expected)
        }

        let majorCases: [(String, String)] = [
            ("E", "E"),
            ("G", "G"),
            ("G major", "G"),
            ("Db", "Db"),
            ("F#", "Gb")
        ]
        for (input, expected) in majorCases {
            #expect(AudioSampleBank.normalizeKeyForPad(input) == expected)
        }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }

        let song = Song(title: "Emmanuel", bpm: 72.0, musicalKey: "Em")
        engine.currentSetlist = Setlist(name: "Minor Test", songs: [song])
        engine.loadSong(song)
        #expect(engine.linkedSongPadKey == "G")

        engine.currentSong.transposeSemitones = 2
        #expect(engine.linkedSongPadKey == "A")
    }

    @Test
    @MainActor
    func libraryMasterSanitizesMixKeyTempoAndPreservesDefaultCues() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("LibExportKey-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.clearAllTracks()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }

        let defaultCue = MIDICue(time: 1.0, messageType: .note, primaryValue: 60, secondaryValue: 100)
        let customCue = MIDICue(time: 2.0, messageType: .note, primaryValue: 64, secondaryValue: 100)
        let defaultSec = SongSection(name: "Intro", startTime: 0.0, duration: 4.0)
        let customSec = SongSection(name: "Bridge", startTime: 0.0, duration: 2.0)
        let arr = SavedArrangement(name: "Acoustic", sections: [customSec], midiCues: [customCue])

        let song = Song(
            title: "Holy Forever",
            bpm: 84.0,
            originalBPM: 72.0,
            musicalKey: "G",
            transposeSemitones: 2,
            sections: [customSec],
            defaultSections: [defaultSec],
            savedArrangements: [arr],
            activeArrangementId: arr.id,
            defaultMidiCues: [defaultCue],
            midiCues: [customCue]
        )
        engine.currentSetlist = Setlist(name: "Lib Export Test", songs: [song])
        engine.loadSong(song)
        let buf = try makeTestPCMBuffer(durationSeconds: 1.0)
        let keys = StemTrack(name: "Keys", role: .stem, volume: 0.45, pan: -0.6, isMuted: true, assignedBusName: "Keys")
        engine.addTrack(keys, with: buf)

        #expect(engine.currentSong.currentTransposedKey == "A")

        let songURL = tempDir.appendingPathComponent("Holy Forever.pbsong", isDirectory: true)
        try engine.exportSongPackage(forSongIndex: 0, to: songURL, sanitizeForLibraryMaster: true)

        let fast = try PlaybackFileManager.shared.loadSongMetadataFast(from: songURL, canonicalFormat: nil)
        let reloaded = fast.song
        #expect(reloaded.musicalKey == "G")
        #expect(reloaded.transposeSemitones == 0)
        #expect(reloaded.currentTransposedKey == "G")
        #expect(abs(reloaded.bpm - 72.0) < 0.01)
        #expect(reloaded.activeArrangementId == nil)
        #expect(reloaded.sections.count == 1)
        #expect(reloaded.sections.first?.name == "Intro")
        #expect(reloaded.midiCues.count == 1)
        #expect(reloaded.midiCues.first?.primaryValue == 60)
        #expect(reloaded.savedArrangements.count == 1)

        let reloadedKeys = try #require(fast.stubTracks.map(\.0).first(where: { $0.name == "Keys" }))
        #expect(reloadedKeys.assignedBusName == "Keys")
        #expect(abs(reloadedKeys.volume - 0.80) < 0.001)
        #expect(abs(reloadedKeys.pan - 0.0) < 0.001)
        #expect(reloadedKeys.isMuted == false)
    }

    @Test
    @MainActor
    func savedArrangementCapturesAndRestoresFullStateAndDefaultResetsClean() throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        engine.clearAllTracks()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }

        let sec1 = SongSection(name: "Verse", startTime: 0.0, duration: 4.0)
        let sec2 = SongSection(name: "Chorus", startTime: 4.0, duration: 4.0)
        let defaultCue = MIDICue(time: 0.5, messageType: .note, primaryValue: 60, secondaryValue: 100)
        let song = Song(
            title: "Build My Life",
            bpm: 72.0,
            originalBPM: 72.0,
            musicalKey: "G",
            sections: [sec1, sec2],
            defaultSections: [sec1, sec2],
            defaultMidiCues: [defaultCue],
            midiCues: [defaultCue]
        )
        engine.currentSetlist = Setlist(name: "Arr Full State", songs: [song])
        engine.loadSong(song)
        let buf = try makeTestPCMBuffer(durationSeconds: 8.0)
        let drums = StemTrack(name: "Drums", role: .stem, volume: 0.80, pan: 0.0, isMuted: false)
        engine.addTrack(drums, with: buf)

        // Customize arrangement state: mute Drums, pan, transpose, change BPM, click & pad settings
        drums.volume = 0.35
        drums.pan = 0.5
        drums.isMuted = true
        engine.currentSong.transposeSemitones = -2
        engine.currentSong.bpm = 68.0
        engine.currentSong.clickEighthEnabled = true
        engine.currentSong.clickEighthVolume = 0.77
        engine.currentSong.startPadWithSong = true
        engine.currentSong.transitionType = .overlap
        engine.currentSong.sections = [sec2]
        let arrCue = MIDICue(time: 4.5, messageType: .note, primaryValue: 72, secondaryValue: 100)
        engine.currentSong.midiCues = [arrCue]

        let arrId = engine.saveAsNewArrangement(name: "Acoustic Short", forSongIndex: 0)
        #expect(engine.currentSong.activeArrangementId == arrId)

        // Switch back to Default: clean Default state is restored
        engine.selectArrangement(id: nil, forSongIndex: 0)
        #expect(engine.currentSong.activeArrangementId == nil)
        #expect(engine.currentSong.sections.count == 2)
        #expect(engine.currentSong.midiCues.first?.primaryValue == 60)
        #expect(engine.currentSong.transposeSemitones == 0)
        #expect(abs(engine.currentSong.bpm - 72.0) < 0.01)
        #expect(drums.isMuted == false)
        #expect(abs(drums.volume - 0.80) < 0.001)
        #expect(abs(drums.pan - 0.0) < 0.001)

        // Switch back to Acoustic Short: full arrangement state is restored
        engine.selectArrangement(id: arrId, forSongIndex: 0)
        #expect(engine.currentSong.activeArrangementId == arrId)
        #expect(engine.currentSong.sections.count == 1)
        #expect(engine.currentSong.midiCues.first?.primaryValue == 72)
        #expect(engine.currentSong.transposeSemitones == -2)
        #expect(abs(engine.currentSong.bpm - 68.0) < 0.01)
        #expect(engine.currentSong.clickEighthEnabled == true)
        #expect(abs(engine.currentSong.clickEighthVolume - 0.77) < 0.001)
        #expect(engine.currentSong.startPadWithSong == true)
        #expect(engine.currentSong.transitionType == .overlap)
        #expect(drums.isMuted == true)
        #expect(abs(drums.volume - 0.35) < 0.001)
        #expect(abs(drums.pan - 0.5) < 0.001)
    }

    @Test
    func playbackArrangementRecoveryScansAllSongRowsAndMergesWithoutOverwritingSongData() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_arr_recovery_\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("AppData.storedata")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schemaSQL = """
        CREATE TABLE ZMETADATASECTION (ZPARTID INTEGER, ZTITLE TEXT, ZABBREVIATION TEXT, ZLOCALE TEXT);
        CREATE TABLE ZSONGARRANGEMENT (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZID INTEGER, ZTITLE TEXT);
        CREATE TABLE ZSONGSECTION (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, Z_FOK_ARRANGEMENT INTEGER, ZEDITEDSECTIONTYPEID INTEGER, ZSTOREDSECTIONTYPE INTEGER, ZSTARTTIMEORIGINAL REAL, ZENDTIMEORIGINAL REAL, ZSTOREDSTARTTIMETRIMOFFSET REAL, ZSTOREDENDTIMETRIMOFFSET REAL, ZSTOREDPLAYGUIDECUE INTEGER, ZSTOREDPLAYCOUNTIN INTEGER);
        CREATE TABLE ZSONG (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT, ZARTISTNAME TEXT, ZCONTENTID INTEGER, ZCONTENTTYPEID INTEGER, ZBPM REAL, ZWORKINGCOPYARRANGEMENTID INTEGER, ZSTOREDARRANGEMENTSNAPSHOTS BLOB, ZSTOREDBEHAVIORTYPE INTEGER);
        """
        #expect(sqlite3_exec(db, schemaSQL, nil, nil, nil) == SQLITE_OK)

        let snapshotsJSON = """
        [
          {
            "id": 0,
            "isDefault": true,
            "title": "Default",
            "endTime": 16.0,
            "sections": [
              { "partID": 1, "startTime": 0.0, "startTimeTrimOffset": 0.0, "endTimeTrimOffset": 0.0 },
              { "partID": 2, "startTime": 8.0, "startTimeTrimOffset": 0.0, "endTimeTrimOffset": 0.0 }
            ]
          },
          {
            "id": 99,
            "isDefault": false,
            "title": "Acoustic Intro",
            "endTime": 16.0,
            "sections": [
              { "partID": 1, "startTime": 0.0, "startTimeTrimOffset": 0.0, "endTimeTrimOffset": 0.0 }
            ]
          }
        ]
        """

        var stmt: OpaquePointer?
        #expect(sqlite3_exec(db, "INSERT INTO ZMETADATASECTION VALUES (1, 'Intro', 'I', 'en'); INSERT INTO ZMETADATASECTION VALUES (2, 'Verse', 'V', 'en'); INSERT INTO ZSONG VALUES (1, 'Test Anthem', 'Test Band', 4242, 1, 120.0, 0, NULL, 0);", nil, nil, nil) == SQLITE_OK)
        #expect(sqlite3_prepare_v2(db, "INSERT INTO ZSONG VALUES (2, 'Test Anthem', 'Test Band', 4242, 1, 120.0, 99, ?, 0);", -1, &stmt, nil) == SQLITE_OK)
        let snapData = try #require(snapshotsJSON.data(using: .utf8))
        _ = snapData.withUnsafeBytes { rawBuf in
            sqlite3_bind_blob(stmt, 1, rawBuf.baseAddress, Int32(snapData.count), nil)
        }
        #expect(sqlite3_step(stmt) == SQLITE_DONE)
        sqlite3_finalize(stmt)

        // Create .pbsong package with empty savedArrangements, 2 defaultSections, and 1 midiCue
        let cloudSongsDir = tempRoot.appendingPathComponent("CloudSongs")
        let songPkgDir = cloudSongsDir.appendingPathComponent("Test Anthem.pbsong")
        try fm.createDirectory(at: songPkgDir, withIntermediateDirectories: true)

        let sec1 = SongSection(name: "Intro", startTime: 0.0, duration: 8.0, startMeasure: 1, measureCount: 4)
        let sec2 = SongSection(name: "Verse", startTime: 8.0, duration: 8.0, startMeasure: 5, measureCount: 4)
        let cue = MIDICue(time: 2.0, messageType: .note, primaryValue: 64, secondaryValue: 100)
        let meta = SongPackageMetadata(
            id: UUID(),
            title: "Test Anthem",
            artist: "Test Band",
            bpm: 120.0,
            originalBPM: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "G",
            transposeSemitones: 0,
            preserveVocalFormants: true,
            sections: [sec1, sec2],
            defaultSections: [sec1, sec2],
            savedArrangements: [],
            activeArrangementId: nil,
            tracks: [],
            midiCues: [cue]
        )
        let encodedMeta = try JSONEncoder().encode(meta)
        try encodedMeta.write(to: songPkgDir.appendingPathComponent("song.json"))

        let candidates = try PlaybackImporter.shared.scanRecoverableArrangements(
            dbURL: dbURL,
            localSongsDir: nil,
            cloudSongsDir: cloudSongsDir
        )
        #expect(candidates.count == 1)
        #expect(candidates[0].recoverableArrangements.map(\.name) == ["Acoustic Intro"])

        let result = PlaybackImporter.shared.applyRecoveredArrangements(candidates)
        #expect(result.updatedSongsCount == 1)
        #expect(result.restoredArrangementsCount == 1)
        #expect(result.failedSongs.isEmpty)

        let updatedData = try Data(contentsOf: songPkgDir.appendingPathComponent("song.json"))
        let updatedMeta = try JSONDecoder().decode(SongPackageMetadata.self, from: updatedData)
        #expect(updatedMeta.savedArrangements.map(\.name) == ["Acoustic Intro"])
        #expect(updatedMeta.savedArrangements.first?.sections.count == 1)
        #expect(updatedMeta.defaultSections.count == 2)
        #expect(updatedMeta.midiCues.count == 1)
        #expect(updatedMeta.midiCues.first?.primaryValue == 64)
        #expect(updatedMeta.activeArrangementId == nil)

        // Idempotent on re-scan
        let secondScan = try PlaybackImporter.shared.scanRecoverableArrangements(
            dbURL: dbURL,
            localSongsDir: nil,
            cloudSongsDir: cloudSongsDir
        )
        #expect(secondScan.isEmpty)
    }

    @Test
    @MainActor
    func playbackRichArrangementBackfillAndSetlistSyncAndLibraryProtection() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_rich_arr_\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Build Playback SQLite DB with ZSONGARRANGEMENT, ZSONGTRACK, ZAUTOMATIONCUE, ZAUTOMATIONITEM
        let dbURL = tempRoot.appendingPathComponent("AppData.storedata")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schemaSQL = """
        CREATE TABLE ZMETADATASECTION (ZPARTID INTEGER, ZTITLE TEXT, ZABBREVIATION TEXT, ZLOCALE TEXT);
        CREATE TABLE ZPAD (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT);
        CREATE TABLE ZSONGARRANGEMENT (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZID INTEGER, ZTITLE TEXT, ZENDFADE INTEGER, ZINCLUDEPAD INTEGER, ZPADINTROOUTROONLY INTEGER, ZTRANSITIONCONTINUEPAD INTEGER, ZSTOREDTRANSITION INTEGER, ZSTOREDPAD INTEGER);
        CREATE TABLE ZSONGSECTION (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, Z_FOK_ARRANGEMENT INTEGER, ZEDITEDSECTIONTYPEID INTEGER, ZSTOREDSECTIONTYPE INTEGER, ZSTARTTIMEORIGINAL REAL, ZENDTIMEORIGINAL REAL, ZSTOREDSTARTTIMETRIMOFFSET REAL, ZSTOREDENDTIMETRIMOFFSET REAL, ZSTOREDPLAYGUIDECUE INTEGER, ZSTOREDPLAYCOUNTIN INTEGER);
        CREATE TABLE ZSONGTRACK (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, ZTITLE TEXT, ZSTOREDABBREVIATION TEXT, ZVOLUME REAL, ZISMUTED INTEGER, ZISCLICKORGUIDE INTEGER, ZFILENAME TEXT, ZORDERBY INTEGER, ZPARTID INTEGER, ZSTOREDUUID TEXT, ZINCLUDED INTEGER);
        CREATE TABLE ZAUTOMATIONCUE (Z_PK INTEGER PRIMARY KEY, ZSONGSECTION INTEGER, ZNAME TEXT, ZDETAILS TEXT, ZTRANSITIONBEATS INTEGER, ZSTOREDSEQUENCETIMECODE REAL, ZSTOREDSAMPLETIMECODE REAL);
        CREATE TABLE ZAUTOMATIONITEM (Z_PK INTEGER PRIMARY KEY, ZCUE INTEGER, ZAUTOMATIONID TEXT, ZSTOREDVALUE REAL);
        CREATE TABLE ZSONG (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT, ZARTISTNAME TEXT, ZCONTENTID INTEGER, ZCONTENTTYPEID INTEGER, ZBPM REAL, ZWORKINGCOPYARRANGEMENTID INTEGER, ZSTOREDARRANGEMENTSNAPSHOTS BLOB, ZSTOREDBEHAVIORTYPE INTEGER);
        """
        #expect(sqlite3_exec(db, schemaSQL, nil, nil, nil) == SQLITE_OK)

        let seedSQL = """
        INSERT INTO ZMETADATASECTION VALUES (1, 'Intro', 'I', 'en');
        INSERT INTO ZMETADATASECTION VALUES (2, 'Chorus', 'C', 'en');
        INSERT INTO ZSONG VALUES (1, 'Grace Song', 'Worship Co', 7777, 1, 120.0, 55, NULL, 0);
        INSERT INTO ZSONGARRANGEMENT VALUES (10, 1, 55, 'Stripped Mix', 0, 1, 0, 1, 2, 0);
        INSERT INTO ZSONGSECTION VALUES (100, 10, 1, 1, 1, 0.0, 8.0, 0.0, 0.0, 1, 1);
        INSERT INTO ZSONGTRACK VALUES (200, 10, 'EG 1', 'EG1', 0.42, 1, 0, 'eg1.m4a', 1, 15, 'pb-eg1-uuid', 1);
        INSERT INTO ZSONGTRACK VALUES (201, 10, 'Keys', 'K', 0.91, 0, 0, 'keys.m4a', 2, 20, 'pb-keys-uuid', 1);
        INSERT INTO ZAUTOMATIONCUE VALUES (300, 100, 'Drop EG', '', 0, 2.0, 2.0);
        INSERT INTO ZAUTOMATIONITEM VALUES (400, 300, 'TrackVolume_SongTrack_15', 0.25);
        INSERT INTO ZAUTOMATIONITEM VALUES (401, 300, 'TrackMute_SongTrack_15', 1.0);
        """
        #expect(sqlite3_exec(db, seedSQL, nil, nil, nil) == SQLITE_OK)

        // 2. Create .pbsong package that ALREADY has 'Stripped Mix' as section-only (no trackMixStates, no automationPoints)
        let cloudSongsDir = tempRoot.appendingPathComponent("CloudSongs")
        let songPkgDir = cloudSongsDir.appendingPathComponent("Grace Song.pbsong")
        try fm.createDirectory(at: songPkgDir, withIntermediateDirectories: true)

        let egTrackId = UUID()
        let keysTrackId = UUID()
        let secIntro = SongSection(name: "Intro", startTime: 0.0, duration: 8.0, startMeasure: 1, measureCount: 4)
        let secChorus = SongSection(name: "Chorus", startTime: 8.0, duration: 8.0, startMeasure: 5, measureCount: 4)
        let existingSectionOnlyArr = SavedArrangement(name: "Stripped Mix", sections: [secIntro])

        let meta = SongPackageMetadata(
            id: UUID(),
            title: "Grace Song",
            artist: "Worship Co",
            bpm: 120.0,
            originalBPM: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            transposeSemitones: 0,
            preserveVocalFormants: true,
            sections: [secIntro, secChorus],
            defaultSections: [secIntro, secChorus],
            savedArrangements: [existingSectionOnlyArr],
            activeArrangementId: nil,
            tracks: [
                TrackFileMetadata(id: egTrackId, name: "EG 1", role: .stem, relativeAudioPath: ""),
                TrackFileMetadata(id: keysTrackId, name: "Keys", role: .stem, relativeAudioPath: "")
            ]
        )
        try JSONEncoder().encode(meta).write(to: songPkgDir.appendingPathComponent("song.json"))

        // 3. Scan & apply recovery: should detect enrichment for 'Stripped Mix' and backfill mix + automation remapped to egTrackId/keysTrackId
        let candidates = try PlaybackImporter.shared.scanRecoverableArrangements(
            dbURL: dbURL,
            localSongsDir: nil,
            cloudSongsDir: cloudSongsDir
        )
        #expect(candidates.count == 1)
        #expect(candidates[0].enrichedArrangementNames == ["Stripped Mix"])
        #expect(candidates[0].newArrangementNames.isEmpty)

        let recoveryRes = PlaybackImporter.shared.applyRecoveredArrangements(candidates)
        #expect(recoveryRes.updatedSongsCount == 1)
        #expect(recoveryRes.restoredArrangementsCount == 1)

        let updatedMeta = try JSONDecoder().decode(
            SongPackageMetadata.self,
            from: Data(contentsOf: songPkgDir.appendingPathComponent("song.json"))
        )
        #expect(updatedMeta.savedArrangements.count == 1)
        let restoredArr = try #require(updatedMeta.savedArrangements.first)
        #expect(restoredArr.id == existingSectionOnlyArr.id)
        let egMix = try #require(restoredArr.trackMixStates?.first(where: { $0.trackId == egTrackId }))
        #expect(egMix.isMuted == true)
        #expect(abs(egMix.volume - 0.42) < 0.001)
        let keysMix = try #require(restoredArr.trackMixStates?.first(where: { $0.trackId == keysTrackId }))
        #expect(abs(keysMix.volume - 0.91) < 0.001)
        #expect(restoredArr.automationPoints.count == 1)
        #expect(abs((restoredArr.automationPoints[0].trackFaders[egTrackId] ?? -1) - 0.25) < 0.001)
        #expect(restoredArr.automationPoints[0].trackMutes[egTrackId] == true)

        // 4. Test syncLibraryArrangements into an already-loaded setlist song without disturbing active edits
        let engine = MultitrackAudioEngine()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }
        let setlistSong = Song(
            title: "Grace Song",
            artist: "Worship Co",
            bpm: 120.0,
            originalBPM: 120.0,
            musicalKey: "C",
            transposeSemitones: 2,
            sections: [secIntro, secChorus],
            defaultSections: [secIntro, secChorus],
            savedArrangements: []
        )
        engine.currentSetlist = Setlist(name: "Sync Test", songs: [setlistSong])
        engine.selectSongInSetlist(at: 0)
        engine.syncLibraryArrangements(forSongIndex: 0, cloudSongsDirOverride: cloudSongsDir, localSongsDirOverride: nil)

        #expect(engine.currentSetlist.songs[0].savedArrangements.map(\.name) == ["Stripped Mix"])
        #expect(engine.currentSong.savedArrangements.map(\.name) == ["Stripped Mix"])
        #expect(engine.currentSong.transposeSemitones == 2)
        #expect(engine.currentSong.activeArrangementId == nil)

        // 5. Test Library protection: saving from an older setlist copy with empty savedArrangements preserves 'Stripped Mix' on disk,
        //    whereas preserveExistingLibraryArrangements: false (explicit deletion) removes it.
        var olderSetlistSong = setlistSong
        olderSetlistSong.id = UUID()
        olderSetlistSong.savedArrangements = []
        engine.currentSetlist = Setlist(name: "Older Setlist", songs: [olderSetlistSong])
        engine.selectSongInSetlist(at: 0)
        try engine.exportSongPackage(
            forSongIndex: 0,
            to: songPkgDir,
            asDirectoryPackage: true,
            sanitizeForLibraryMaster: true,
            preserveExistingLibraryArrangements: true
        )
        let afterProtectedSave = try JSONDecoder().decode(
            SongPackageMetadata.self,
            from: Data(contentsOf: songPkgDir.appendingPathComponent("song.json"))
        )
        #expect(afterProtectedSave.savedArrangements.map(\.name) == ["Stripped Mix"])

        try engine.exportSongPackage(
            forSongIndex: 0,
            to: songPkgDir,
            asDirectoryPackage: true,
            sanitizeForLibraryMaster: true,
            preserveExistingLibraryArrangements: false
        )
        let afterExplicitDeleteSave = try JSONDecoder().decode(
            SongPackageMetadata.self,
            from: Data(contentsOf: songPkgDir.appendingPathComponent("song.json"))
        )
        #expect(afterExplicitDeleteSave.savedArrangements.isEmpty)

        // 6. Verify applyTrackMixStates handles duplicate trackIds without crashing
        let dupTrack = StemTrack(name: "Click", role: .click)
        engine.addTrack(dupTrack, with: try makeTestPCMBuffer(durationSeconds: 1.0))
        let dupStates = [
            ArrangementTrackMixState(trackId: dupTrack.id, trackName: "Click", volume: 0.45, pan: 0.0, isMuted: true),
            ArrangementTrackMixState(trackId: dupTrack.id, trackName: "Click", volume: 0.90, pan: 0.0, isMuted: false)
        ]
        engine.applyTrackMixStates(dupStates, to: engine.currentSong, isActiveSong: true, resetToDefaultIfNil: false)
        #expect(abs(dupTrack.volume - 0.45) < 0.001)
        #expect(dupTrack.isMuted == true)
    }

    @Test
    @MainActor
    func arrangementSwitchUpdatesBaseMixSnapshotForEditModeExitAndClearsCarryOverMutes() throws {
        let engine = MultitrackAudioEngine()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }

        let buf = try makeTestPCMBuffer(durationSeconds: 4.0)
        let drums = StemTrack(name: "Drums", role: .stem, volume: 0.80, isMuted: false)
        let keys = StemTrack(name: "Keys", role: .stem, volume: 0.80, isMuted: false)
        engine.addTrack(drums, with: buf)
        engine.addTrack(keys, with: buf)

        let sec1 = SongSection(name: "Intro", startTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let arrA = SavedArrangement(
            name: "Arrangement A",
            sections: [sec1],
            trackMixStates: [
                ArrangementTrackMixState(trackId: drums.id, trackName: "Drums", volume: 0.35, pan: 0.0, isMuted: true),
                ArrangementTrackMixState(trackId: keys.id, trackName: "Keys", volume: 0.70, pan: 0.0, isMuted: false)
            ]
        )
        let arrB = SavedArrangement(
            name: "Arrangement B",
            sections: [sec1],
            trackMixStates: nil
        )

        let song = Song(
            title: "Mix Reset Test",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            musicalKey: "C",
            sections: [sec1],
            defaultSections: [sec1],
            savedArrangements: [arrA, arrB]
        )
        engine.currentSetlist = Setlist(name: "Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song
        engine.captureBaseMixSnapshot()

        // 1. Enter non-automation Edit Mode, switch to Arrangement A, then exit Edit Mode
        engine.isEditDrawerOpen = true
        engine.isEditSectionsMode = true
        engine.selectArrangement(id: arrA.id, forSongIndex: 0)
        #expect(drums.isMuted == true)
        #expect(abs(drums.volume - 0.35) < 0.001)
        #expect(abs(keys.volume - 0.70) < 0.001)

        engine.closeEditMode()
        #expect(drums.isMuted == true)
        #expect(abs(drums.volume - 0.35) < 0.001)
        #expect(abs(keys.volume - 0.70) < 0.001)

        // 2. Enter Automation Edit Mode, tweak Drums volume, then exit -> restores Arrangement A's 0.35 muted baseline (not Default 0.80)
        engine.isEditDrawerOpen = true
        engine.isEditAutomationMode = true
        drums.volume = 0.10
        engine.closeEditMode()
        #expect(drums.isMuted == true)
        #expect(abs(drums.volume - 0.35) < 0.001)

        // 3. Switch from Arrangement A to section-only Arrangement B -> clears carry-over mute and resets to 0.80
        engine.selectArrangement(id: arrB.id, forSongIndex: 0)
        #expect(drums.isMuted == false)
        #expect(abs(drums.volume - 0.80) < 0.001)
        #expect(abs(keys.volume - 0.80) < 0.001)
    }

    @Test
    func playbackImporterSkipsUnmodifiedDefaultRowNamedPlaybackArrangement() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_skip_default_arr_\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("AppData.storedata")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schemaSQL = """
        CREATE TABLE ZMETADATASECTION (ZPARTID INTEGER, ZTITLE TEXT, ZABBREVIATION TEXT, ZLOCALE TEXT);
        CREATE TABLE ZPAD (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT);
        CREATE TABLE ZSONGARRANGEMENT (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZID INTEGER, ZTITLE TEXT, ZENDFADE INTEGER, ZINCLUDEPAD INTEGER, ZPADINTROOUTROONLY INTEGER, ZTRANSITIONCONTINUEPAD INTEGER, ZSTOREDTRANSITION INTEGER, ZSTOREDPAD INTEGER);
        CREATE TABLE ZSONGSECTION (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, Z_FOK_ARRANGEMENT INTEGER, ZEDITEDSECTIONTYPEID INTEGER, ZSTOREDSECTIONTYPE INTEGER, ZSTARTTIMEORIGINAL REAL, ZENDTIMEORIGINAL REAL, ZSTOREDSTARTTIMETRIMOFFSET REAL, ZSTOREDENDTIMETRIMOFFSET REAL, ZSTOREDPLAYGUIDECUE INTEGER, ZSTOREDPLAYCOUNTIN INTEGER);
        CREATE TABLE ZSONGTRACK (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, ZTITLE TEXT, ZSTOREDABBREVIATION TEXT, ZVOLUME REAL, ZISMUTED INTEGER, ZISCLICKORGUIDE INTEGER, ZFILENAME TEXT, ZORDERBY INTEGER, ZPARTID INTEGER, ZSTOREDUUID TEXT, ZINCLUDED INTEGER);
        CREATE TABLE ZAUTOMATIONCUE (Z_PK INTEGER PRIMARY KEY, ZSONGSECTION INTEGER, ZNAME TEXT, ZDETAILS TEXT, ZTRANSITIONBEATS INTEGER, ZSTOREDSEQUENCETIMECODE REAL, ZSTOREDSAMPLETIMECODE REAL);
        CREATE TABLE ZAUTOMATIONITEM (Z_PK INTEGER PRIMARY KEY, ZCUE INTEGER, ZAUTOMATIONID TEXT, ZSTOREDVALUE REAL);
        CREATE TABLE ZSONG (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT, ZARTISTNAME TEXT, ZCONTENTID INTEGER, ZCONTENTTYPEID INTEGER, ZBPM REAL, ZWORKINGCOPYARRANGEMENTID INTEGER, ZSTOREDARRANGEMENTSNAPSHOTS BLOB, ZSTOREDBEHAVIORTYPE INTEGER);
        """
        #expect(sqlite3_exec(db, schemaSQL, nil, nil, nil) == SQLITE_OK)

        let seedSQL = """
        INSERT INTO ZMETADATASECTION VALUES (1, 'Intro', 'I', 'en');
        INSERT INTO ZSONG VALUES (1, 'Unmodified Song', 'Band', 9090, 1, 120.0, 77, NULL, 0);
        INSERT INTO ZSONGARRANGEMENT VALUES (1, 1, 0, 'Default', 0, 0, 0, 0, 0, 0);
        INSERT INTO ZSONGSECTION VALUES (10, 1, 1, 1, 1, 0.0, 8.0, 0.0, 0.0, 1, 1);
        INSERT INTO ZSONGARRANGEMENT VALUES (2, 1, 77, 'Default', 0, 0, 0, 0, 0, 0);
        INSERT INTO ZSONGSECTION VALUES (11, 2, 1, 1, 1, 0.0, 8.0, 0.0, 0.0, 1, 1);
        INSERT INTO ZSONGTRACK VALUES (20, 2, 'Keys', 'K', 0.80, 0, 0, 'keys.m4a', 1, 20, 'pb-keys', 1);
        """
        #expect(sqlite3_exec(db, seedSQL, nil, nil, nil) == SQLITE_OK)

        let cloudSongsDir = tempRoot.appendingPathComponent("CloudSongs")
        let songPkgDir = cloudSongsDir.appendingPathComponent("Unmodified Song.pbsong")
        try fm.createDirectory(at: songPkgDir, withIntermediateDirectories: true)

        let sec1 = SongSection(name: "Intro", startTime: 0.0, duration: 8.0, startMeasure: 1, measureCount: 4)
        let meta = SongPackageMetadata(
            id: UUID(),
            title: "Unmodified Song",
            artist: "Band",
            bpm: 120.0,
            originalBPM: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            transposeSemitones: 0,
            preserveVocalFormants: true,
            sections: [sec1],
            defaultSections: [sec1],
            savedArrangements: [],
            activeArrangementId: nil,
            tracks: [TrackFileMetadata(id: UUID(), name: "Keys", role: .stem, relativeAudioPath: "")]
        )
        try JSONEncoder().encode(meta).write(to: songPkgDir.appendingPathComponent("song.json"))

        let candidates = try PlaybackImporter.shared.scanRecoverableArrangements(
            dbURL: dbURL,
            localSongsDir: nil,
            cloudSongsDir: cloudSongsDir
        )
        #expect(candidates.isEmpty)
    }

    @Test
    func playbackImporterNormalizesDefaultFadersAndClickSubdivisionsAndSkipsUniform100PercentDefault() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_norm_import_\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("AppData.storedata")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schemaSQL = """
        CREATE TABLE ZMETADATAKEY (ZSTOREDID INTEGER, ZSTOREDNAME TEXT, ZSTOREDACCIDENTAL INTEGER);
        CREATE TABLE ZMETADATASECTION (ZPARTID INTEGER, ZTITLE TEXT, ZABBREVIATION TEXT, ZLOCALE TEXT);
        CREATE TABLE ZMETADATATIMESIGNATURE (ZSTOREDID INTEGER, ZBEATSPERBAR INTEGER, ZBEATUNIT INTEGER);
        CREATE TABLE ZPAD (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT);
        CREATE TABLE ZSONGARRANGEMENT (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZID INTEGER, ZTITLE TEXT, ZENDFADE INTEGER, ZINCLUDEPAD INTEGER, ZPADINTROOUTROONLY INTEGER, ZTRANSITIONCONTINUEPAD INTEGER, ZSTOREDTRANSITION INTEGER, ZSTOREDPAD INTEGER);
        CREATE TABLE ZSONGSECTION (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, Z_FOK_ARRANGEMENT INTEGER, ZEDITEDSECTIONTYPEID INTEGER, ZSTOREDSECTIONTYPE INTEGER, ZSTARTTIMEORIGINAL REAL, ZENDTIMEORIGINAL REAL, ZSTOREDSTARTTIMETRIMOFFSET REAL, ZSTOREDENDTIMETRIMOFFSET REAL, ZSTOREDPLAYGUIDECUE INTEGER, ZSTOREDPLAYCOUNTIN INTEGER);
        CREATE TABLE ZSONGTRACK (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, ZTITLE TEXT, ZSTOREDABBREVIATION TEXT, ZVOLUME REAL, ZISMUTED INTEGER, ZISCLICKORGUIDE INTEGER, ZFILENAME TEXT, ZORDERBY INTEGER, ZPARTID INTEGER, ZSTOREDUUID TEXT, ZINCLUDED INTEGER);
        CREATE TABLE ZAUTOMATIONCUE (Z_PK INTEGER PRIMARY KEY, ZSONGSECTION INTEGER, ZNAME TEXT, ZDETAILS TEXT, ZTRANSITIONBEATS INTEGER, ZSTOREDSEQUENCETIMECODE REAL, ZSTOREDSAMPLETIMECODE REAL);
        CREATE TABLE ZAUTOMATIONITEM (Z_PK INTEGER PRIMARY KEY, ZCUE INTEGER, ZAUTOMATIONID TEXT, ZSTOREDVALUE REAL);
        CREATE TABLE ZMIDIEVENT (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZARRANGEMENT INTEGER, ZSTOREDSTATUS INTEGER, ZSTOREDDATA1 INTEGER, ZSTOREDDATA2 INTEGER, ZSTOREDTIMECODE REAL, ZSTOREDCHANNEL INTEGER, ZSTOREDBANKID INTEGER);
        CREATE TABLE ZSONGTEMPO (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZBPM REAL, ZSTOREDTIMECODE REAL, ZSTOREDBEAT REAL);
        CREATE TABLE ZSONGCLICKS (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZSTOREDACCENTS BLOB, ZSTOREDQUARTERS BLOB);
        CREATE TABLE ZSONG (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT, ZARTISTNAME TEXT, ZCONTENTID INTEGER, ZCONTENTTYPEID INTEGER, ZBPM REAL, ZBPMORIGINAL REAL, ZKEYID INTEGER, ZKEYIDORIGINAL INTEGER, ZSTOREDOFFICIALKEYID INTEGER, ZWORKINGCOPYARRANGEMENTID INTEGER, ZARTWORKDATA BLOB, ZTIMESIGNATURESDATA BLOB, ZSTOREDARRANGEMENTSNAPSHOTS BLOB, ZMIDIPROPRESENTERPLAYLIST INTEGER, ZMIDIPROPRESENTERPLAYLISTITEM INTEGER, ZCUSTOMNAME TEXT, ZSTOREDBEHAVIORTYPE INTEGER, ZCLICKSONGMEASURECOUNT INTEGER, ZSTOREDTIMESIGNATUREIDORIGINAL INTEGER);
        """
        #expect(sqlite3_exec(db, schemaSQL, nil, nil, nil) == SQLITE_OK)

        let seedSQL = """
        INSERT INTO ZMETADATAKEY VALUES (1, 'G', 0);
        INSERT INTO ZMETADATASECTION VALUES (1, 'Intro', 'I', 'en');
        INSERT INTO ZMETADATATIMESIGNATURE VALUES (1, 4, 4);
        INSERT INTO ZSONG VALUES (1, 'Full Volume Song', 'Band', 8181, 1, 74.0, 74.0, 1, 1, 1, 77, NULL, NULL, NULL, 0, 0, NULL, 0, -1, 1);
        INSERT INTO ZSONGARRANGEMENT VALUES (1, 1, 0, 'Default', 0, 0, 0, 0, 0, 0);
        INSERT INTO ZSONGSECTION VALUES (10, 1, 1, 1, 1, 0.0, 8.0, 0.0, 0.0, 1, 1);
        INSERT INTO ZSONGARRANGEMENT VALUES (2, 1, 77, 'Default', 0, 0, 0, 0, 0, 0);
        INSERT INTO ZSONGSECTION VALUES (11, 2, 1, 1, 1, 0.0, 8.0, 0.0, 0.0, 1, 1);
        INSERT INTO ZSONGTRACK VALUES (20, 2, 'Keys', 'K', 1.0, 0, 0, 'keys.m4a', 1, 20, 'pb-keys', 1);
        INSERT INTO ZSONGTRACK VALUES (21, 2, 'Quarter', '', 1.0, 0, 1, 'quarter', 2, 44, 'pb-qtr', 1);
        INSERT INTO ZSONGTRACK VALUES (22, 2, 'Accents', '', 0.95, 0, 1, 'accents', 3, 44, 'pb-acc', 1);
        """
        #expect(sqlite3_exec(db, seedSQL, nil, nil, nil) == SQLITE_OK)

        let destSongsDir = tempRoot.appendingPathComponent("Songs")
        let keysURL = tempRoot.appendingPathComponent("keys.wav")
        let keysBuf = try makeTestPCMBuffer(durationSeconds: 1.0)
        let audioFile = try AVAudioFile(forWriting: keysURL, settings: keysBuf.format.settings)
        try audioFile.write(from: keysBuf)

        let keysSlot = PlaybackTrackSlot(
            pk: 20,
            title: "Keys",
            abbreviation: "K",
            volume: 1.0,
            isMuted: false,
            isClickOrGuide: false,
            filename: "keys.wav",
            orderBy: 1,
            partId: 20,
            storedUUID: "pb-keys",
            localM4AURL: keysURL
        )
        let unique = PlaybackUniqueSong(
            id: "1-8181",
            representativeSongPK: 1,
            title: "Full Volume Song",
            artist: "Band",
            contentId: 8181,
            contentTypeId: 1,
            bpm: 74.0,
            musicalKey: "G",
            artworkData: nil,
            tracks: [keysSlot]
        )
        let match = PlaybackSongMatch(
            song: unique,
            matchedFolderURL: tempRoot,
            trackFileMatches: [20: keysURL],
            availableAudioFiles: [keysURL]
        )
        let res = try PlaybackImporter.shared.performSongLibraryImport(
            dbURL: dbURL,
            songsDirURL: tempRoot,
            uniqueSongs: [unique],
            matchByContentKey: ["1-8181": match],
            destinationSongsDir: destSongsDir
        )
        #expect(res.importedSongURLs.count == 1)

        let exportedPkg = try #require(res.importedSongURLs.first)
        let meta = try JSONDecoder().decode(
            SongPackageMetadata.self,
            from: Data(contentsOf: exportedPkg.appendingPathComponent("song.json"))
        )
        // Uniform 1.0 'Default' row is NOT imported as 'Playback Arrangement'
        #expect(meta.savedArrangements.isEmpty)
        #expect(meta.activeArrangementId == nil)
        // Tracks normalized to 0.80 unmuted
        #expect(meta.tracks.allSatisfy { abs($0.volume - 0.80) < 0.001 && !$0.isMuted })
        // Click subdivisions normalized to PeanutButter defaults for 74 BPM (/4)
        #expect(meta.clickAccentEnabled == false)
        #expect(abs((meta.clickAccentVolume ?? -1) - 0.16) < 0.001)
        #expect(meta.clickQuarterEnabled == true)
        #expect(abs((meta.clickQuarterVolume ?? -1) - 0.80) < 0.001)
        #expect(meta.clickEighthEnabled == true)
        #expect(abs((meta.clickEighthVolume ?? -1) - 0.68) < 0.001)
        #expect(meta.clickSixteenthEnabled == false)
        #expect(abs((meta.clickSixteenthVolume ?? -1) - 0.0) < 0.001)
    }

    @Test
    @MainActor
    func projectCuesOntoSectionsPreservesOneBarLeadInCuesWhenPrecedingSectionIsCut() {
        let engine = MultitrackAudioEngine()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }

        // At 120 BPM 4/4, 1 bar = 2.0s.
        let secCount = SongSection(name: "Count Off", startTime: 0.0, audioStartTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let secIntro = SongSection(name: "Intro", startTime: 4.0, audioStartTime: 4.0, duration: 8.0, startMeasure: 3, measureCount: 4)
        let secVerse = SongSection(name: "Verse 1", startTime: 12.0, audioStartTime: 12.0, duration: 8.0, startMeasure: 7, measureCount: 4)

        // Cue at 11.0s (1.0s before Verse 1 = within 1 bar) and cue at 8.0s (4.0s before Verse 1 = outside 1 bar)
        let leadInCue = MIDICue(time: 11.0, sectionId: secIntro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 2)
        let earlyCue = MIDICue(time: 8.0, sectionId: secIntro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 1)
        let verseCue = MIDICue(time: 14.0, sectionId: secVerse.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 3)

        // Arrangement cuts Intro so Verse 1 follows Count Off directly at 4.0s -> leadInCue should land at 3.0s
        let cutCount = SongSection(name: "Count Off", startTime: 0.0, audioStartTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let cutVerse = SongSection(name: "Verse 1", startTime: 4.0, audioStartTime: 12.0, duration: 8.0, startMeasure: 3, measureCount: 4)

        let (projectedCut, _, _) = engine.projectCuesOntoSections(
            sourceSections: [secCount, secIntro, secVerse],
            sourceMidi: [earlyCue, leadInCue, verseCue],
            sourceDirectional: [],
            sourceAutomation: [],
            targetSections: [cutCount, cutVerse],
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4
        )
        #expect(projectedCut.count == 2)
        #expect(abs(projectedCut[0].time - 3.0) < 0.01)
        #expect(projectedCut[0].secondaryValue == 2)
        #expect(projectedCut[0].sectionId == cutCount.id)
        #expect(abs(projectedCut[1].time - 6.0) < 0.01)
        #expect(projectedCut[1].secondaryValue == 3)

        // When Intro is NOT cut, leadInCue is projected normally without duplication
        let keptCount = SongSection(name: "Count Off", startTime: 0.0, audioStartTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let keptIntro = SongSection(name: "Intro", startTime: 4.0, audioStartTime: 4.0, duration: 8.0, startMeasure: 3, measureCount: 4)
        let keptVerse = SongSection(name: "Verse 1", startTime: 12.0, audioStartTime: 12.0, duration: 8.0, startMeasure: 7, measureCount: 4)
        let (projectedKept, _, _) = engine.projectCuesOntoSections(
            sourceSections: [secCount, secIntro, secVerse],
            sourceMidi: [earlyCue, leadInCue, verseCue],
            sourceDirectional: [],
            sourceAutomation: [],
            targetSections: [keptCount, keptIntro, keptVerse],
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4
        )
        #expect(projectedKept.count == 3)
    }

    @Test
    func playbackImporterImportsAndBackfillsArrangementMIDIBankCues() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_midibank_\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("AppData.storedata")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schemaSQL = """
        CREATE TABLE ZMETADATASECTION (ZPARTID INTEGER, ZTITLE TEXT, ZABBREVIATION TEXT, ZLOCALE TEXT);
        CREATE TABLE ZPAD (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT);
        CREATE TABLE ZSONGARRANGEMENT (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZID INTEGER, ZTITLE TEXT, ZMIDIBANKID INTEGER, ZENDFADE INTEGER, ZINCLUDEPAD INTEGER, ZPADINTROOUTROONLY INTEGER, ZTRANSITIONCONTINUEPAD INTEGER, ZSTOREDTRANSITION INTEGER, ZSTOREDPAD INTEGER);
        CREATE TABLE ZSONGSECTION (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, Z_FOK_ARRANGEMENT INTEGER, ZEDITEDSECTIONTYPEID INTEGER, ZSTOREDSECTIONTYPE INTEGER, ZSTARTTIMEORIGINAL REAL, ZENDTIMEORIGINAL REAL, ZSTOREDSTARTTIMETRIMOFFSET REAL, ZSTOREDENDTIMETRIMOFFSET REAL, ZSTOREDPLAYGUIDECUE INTEGER, ZSTOREDPLAYCOUNTIN INTEGER);
        CREATE TABLE ZSONGTRACK (Z_PK INTEGER PRIMARY KEY, ZARRANGEMENT INTEGER, ZTITLE TEXT, ZSTOREDABBREVIATION TEXT, ZVOLUME REAL, ZISMUTED INTEGER, ZISCLICKORGUIDE INTEGER, ZFILENAME TEXT, ZORDERBY INTEGER, ZPARTID INTEGER, ZSTOREDUUID TEXT, ZINCLUDED INTEGER);
        CREATE TABLE ZAUTOMATIONCUE (Z_PK INTEGER PRIMARY KEY, ZSONGSECTION INTEGER, ZNAME TEXT, ZDETAILS TEXT, ZTRANSITIONBEATS INTEGER, ZSTOREDSEQUENCETIMECODE REAL, ZSTOREDSAMPLETIMECODE REAL);
        CREATE TABLE ZAUTOMATIONITEM (Z_PK INTEGER PRIMARY KEY, ZCUE INTEGER, ZAUTOMATIONID TEXT, ZSTOREDVALUE REAL);
        CREATE TABLE ZMIDIBANK (Z_PK INTEGER PRIMARY KEY, ZID INTEGER, ZTITLE TEXT);
        CREATE TABLE ZMIDIEVENT (Z_PK INTEGER PRIMARY KEY, ZSONG INTEGER, ZBANK INTEGER, ZBANKID INTEGER, ZSTOREDTYPE INTEGER, ZNOTE INTEGER, ZVELOCITY INTEGER, ZDISABLELOOP INTEGER, ZBUSID INTEGER, ZSEQUENCETIMECODE REAL, ZSAMPLETIMECODE REAL, ZEVENTDESCRIPTION TEXT);
        CREATE TABLE ZSONG (Z_PK INTEGER PRIMARY KEY, ZTITLE TEXT, ZARTISTNAME TEXT, ZCONTENTID INTEGER, ZCONTENTTYPEID INTEGER, ZBPM REAL, ZWORKINGCOPYARRANGEMENTID INTEGER, ZSTOREDARRANGEMENTSNAPSHOTS BLOB, ZSTOREDBEHAVIORTYPE INTEGER);
        """
        #expect(sqlite3_exec(db, schemaSQL, nil, nil, nil) == SQLITE_OK)

        let seedSQL = """
        INSERT INTO ZMETADATASECTION VALUES (1, 'Count Off', 'CO', 'en');
        INSERT INTO ZMETADATASECTION VALUES (2, 'Intro', 'I', 'en');
        INSERT INTO ZMETADATASECTION VALUES (3, 'Interlude', 'INT', 'en');
        INSERT INTO ZSONG VALUES (1, 'Bank Test Song', 'Artist', 5151, 1, 70.0, 55, NULL, 0);
        INSERT INTO ZSONGARRANGEMENT VALUES (10, 1, 55, 'Camp Arrangement', 901, 0, 0, 0, 0, 0, 0);
        INSERT INTO ZSONGSECTION VALUES (100, 10, 1, 0, 1, 0.0, 6.857, 0.0, 0.0, 1, 1);
        INSERT INTO ZSONGSECTION VALUES (101, 10, 2, 2, 3, 325.714, 339.428, 0.0, 0.0, 1, 1);
        INSERT INTO ZSONGTRACK VALUES (200, 10, 'Keys', 'K', 0.80, 0, 0, 'keys.m4a', 1, 20, 'pb-keys', 1);
        INSERT INTO ZMIDIBANK VALUES (1, 901, 'Camp Bank');
        INSERT INTO ZMIDIEVENT VALUES (1, NULL, 1, 901, 0, 79, 1, 0, 2, 1.714, 1.714, 'Lights Bar 2');
        """
        #expect(sqlite3_exec(db, seedSQL, nil, nil, nil) == SQLITE_OK)

        // Existing .pbsong has 'Camp Arrangement' with old 'Interlude' label and missing the MIDI bank cue
        let cloudSongsDir = tempRoot.appendingPathComponent("CloudSongs")
        let songPkgDir = cloudSongsDir.appendingPathComponent("Bank Test Song.pbsong")
        try fm.createDirectory(at: songPkgDir, withIntermediateDirectories: true)

        let secCO = SongSection(name: "Count Off", startTime: 0.0, audioStartTime: 0.0, duration: 6.857, startMeasure: 1, measureCount: 2)
        let secOldLabel = SongSection(name: "Interlude", startTime: 6.857, audioStartTime: 325.714, duration: 13.714, startMeasure: 3, measureCount: 4)
        let existingArr = SavedArrangement(name: "Camp Arrangement", sections: [secCO, secOldLabel])

        let meta = SongPackageMetadata(
            id: UUID(),
            title: "Bank Test Song",
            artist: "Artist",
            bpm: 70.0,
            originalBPM: 70.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "G",
            transposeSemitones: 0,
            preserveVocalFormants: true,
            sections: [secCO, secOldLabel],
            defaultSections: [secCO, secOldLabel],
            savedArrangements: [existingArr],
            activeArrangementId: nil,
            tracks: [TrackFileMetadata(id: UUID(), name: "Keys", role: .stem, relativeAudioPath: "")]
        )
        try JSONEncoder().encode(meta).write(to: songPkgDir.appendingPathComponent("song.json"))

        let candidates = try PlaybackImporter.shared.scanRecoverableArrangements(
            dbURL: dbURL,
            localSongsDir: nil,
            cloudSongsDir: cloudSongsDir
        )
        #expect(candidates.count == 1)
        #expect(candidates[0].enrichedArrangementNames == ["Camp Arrangement"])

        let res = PlaybackImporter.shared.applyRecoveredArrangements(candidates)
        #expect(res.updatedSongsCount == 1)

        let updatedMeta = try JSONDecoder().decode(
            SongPackageMetadata.self,
            from: Data(contentsOf: songPkgDir.appendingPathComponent("song.json"))
        )
        let restored = try #require(updatedMeta.savedArrangements.first)
        #expect(restored.midiCues.count == 1)
        #expect(abs(restored.midiCues[0].time - 1.714) < 0.01)
        #expect(restored.midiCues[0].primaryValue == 79)
        #expect(restored.sections[1].name == "Intro")
    }

    @Test
    @MainActor
    func refreshMIDICuesFromLibraryProjectsOntoEditedSectionsAndActiveArrangement() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_refresh_midi_\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let songPkgDir = tempRoot.appendingPathComponent("Refresh Test.pbsong")
        try fm.createDirectory(at: songPkgDir, withIntermediateDirectories: true)

        let secCount = SongSection(name: "Count Off", startTime: 0.0, audioStartTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let secIntro = SongSection(name: "Intro", startTime: 4.0, audioStartTime: 4.0, duration: 8.0, startMeasure: 3, measureCount: 4)
        let secVerse = SongSection(name: "Verse 1", startTime: 12.0, audioStartTime: 12.0, duration: 8.0, startMeasure: 7, measureCount: 4)

        let leadIn = MIDICue(time: 11.0, sectionId: secIntro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 2)
        let verseCue = MIDICue(time: 14.0, sectionId: secVerse.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 3)

        let meta = SongPackageMetadata(
            id: UUID(),
            title: "Refresh Test",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            transposeSemitones: 0,
            preserveVocalFormants: true,
            sections: [secCount, secIntro, secVerse],
            defaultSections: [secCount, secIntro, secVerse],
            savedArrangements: [],
            activeArrangementId: nil,
            tracks: [],
            midiCues: [leadIn, verseCue],
            defaultMidiCues: [leadIn, verseCue]
        )
        try JSONEncoder().encode(meta).write(to: songPkgDir.appendingPathComponent("song.json"))

        let cutCount = SongSection(name: "Count Off", startTime: 0.0, audioStartTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let cutVerse = SongSection(name: "Verse 1", startTime: 4.0, audioStartTime: 12.0, duration: 8.0, startMeasure: 3, measureCount: 4)
        let setlistSong = Song(
            title: "Refresh Test",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            sections: [cutCount, cutVerse],
            defaultSections: [secCount, secIntro, secVerse]
        )

        let engine = MultitrackAudioEngine()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }
        engine.currentSetlist = Setlist(name: "Set", songs: [setlistSong])
        engine.currentSongIndex = 0
        engine.currentSong = setlistSong

        _ = engine.refreshMIDICuesFromLibrary(forSongIndex: 0, libraryPackageURLOverride: songPkgDir)
        #expect(engine.currentSong.midiCues.count == 2)
        #expect(abs(engine.currentSong.midiCues[0].time - 3.0) < 0.01)
        #expect(engine.currentSong.midiCues[0].secondaryValue == 2)
        #expect(abs(engine.currentSong.midiCues[1].time - 6.0) < 0.01)
        #expect(engine.currentSong.midiCues[1].secondaryValue == 3)
        #expect(abs(engine.currentSong.defaultMidiCues[0].time - 11.0) < 0.01)
        #expect(abs(engine.currentSong.defaultMidiCues[1].time - 14.0) < 0.01)
    }

    @Test
    @MainActor
    func inheritingArrangementAutoProjectsDefaultMIDICuesWhileCustomArrangementKeepsUniqueCues() {
        let engine = MultitrackAudioEngine()
        defer {
            engine.cancelAllSessionBackgroundTasks()
            engine.clearAllTracks()
        }

        let secCount = SongSection(name: "Count Off", startTime: 0.0, audioStartTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let secIntro = SongSection(name: "Intro", startTime: 4.0, audioStartTime: 4.0, duration: 8.0, startMeasure: 3, measureCount: 4)
        let secVerse = SongSection(name: "Verse 1", startTime: 12.0, audioStartTime: 12.0, duration: 8.0, startMeasure: 7, measureCount: 4)

        let cutCount = SongSection(name: "Count Off", startTime: 0.0, audioStartTime: 0.0, duration: 4.0, startMeasure: 1, measureCount: 2)
        let cutVerse = SongSection(name: "Verse 1", startTime: 4.0, audioStartTime: 12.0, duration: 8.0, startMeasure: 3, measureCount: 4)

        let oldDefaultCue = MIDICue(time: 14.0, sectionId: secVerse.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 1)
        let staleProjectedCue = MIDICue(time: 6.0, sectionId: cutVerse.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 1)
        let customUniqueCue = MIDICue(time: 1.0, sectionId: cutCount.id, bus: .lights1, messageType: .note, primaryValue: 88, secondaryValue: 127)

        let inheritingArr = SavedArrangement(
            name: "Inheriting Cut",
            sections: [cutCount, cutVerse],
            midiCues: [staleProjectedCue],
            hasCustomMIDICues: false
        )
        let customArr = SavedArrangement(
            name: "Custom Cues",
            sections: [cutCount, cutVerse],
            midiCues: [customUniqueCue],
            hasCustomMIDICues: true
        )

        let newLeadInCue = MIDICue(time: 11.0, sectionId: secIntro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 9)
        let song = Song(
            title: "Inherit vs Custom MIDI",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            sections: [secCount, secIntro, secVerse],
            defaultSections: [secCount, secIntro, secVerse],
            savedArrangements: [inheritingArr, customArr],
            defaultMidiCues: [oldDefaultCue, newLeadInCue],
            midiCues: [oldDefaultCue, newLeadInCue]
        )

        engine.currentSetlist = Setlist(name: "Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        // Switching to inheriting arrangement auto-projects updated Default cues (including new 1-bar lead-in at 3.0s)
        engine.selectArrangement(id: inheritingArr.id, forSongIndex: 0)
        #expect(engine.currentSong.midiCues.count == 2)
        #expect(abs(engine.currentSong.midiCues[0].time - 3.0) < 0.01)
        #expect(engine.currentSong.midiCues[0].secondaryValue == 9)
        #expect(abs(engine.currentSong.midiCues[1].time - 6.0) < 0.01)

        // Switching to custom arrangement preserves its unique MIDI cue untouched
        engine.selectArrangement(id: customArr.id, forSongIndex: 0)
        #expect(engine.currentSong.midiCues.count == 1)
        #expect(engine.currentSong.midiCues[0].primaryValue == 88)
        #expect(abs(engine.currentSong.midiCues[0].time - 1.0) < 0.01)

        // Verify projectCuesOntoSections falls back to time-range matching when cue.sectionId is a stale/unrecognized UUID
        let staleUUID = UUID()
        let staleTaggedCue = MIDICue(time: 14.0, sectionId: staleUUID, bus: .lyrics, messageType: .note, primaryValue: 22, secondaryValue: 5)
        let (projectedStale, _, _) = engine.projectCuesOntoSections(
            sourceSections: [secCount, secIntro, secVerse],
            sourceMidi: [staleTaggedCue],
            sourceDirectional: [],
            sourceAutomation: [],
            targetSections: [cutCount, cutVerse],
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4
        )
        #expect(projectedStale.count == 1)
        #expect(abs(projectedStale[0].time - 6.0) < 0.01)
        #expect(projectedStale[0].primaryValue == 22)
        #expect(projectedStale[0].sectionId == cutVerse.id)
    }

    @MainActor
    @Test func automationDoesNotBleedAcrossArrangementsOrDefault() {
        let engine = MultitrackAudioEngine()
        let trackId = UUID()
        let secIntro = SongSection(name: "Intro", startTime: 0.0, audioStartTime: 0.0, duration: 8.0)
        let secVerse = SongSection(name: "Verse 1", startTime: 8.0, audioStartTime: 8.0, duration: 8.0)

        let autoPoint = AutomationPoint(
            time: 4.0,
            sectionId: secIntro.id,
            trackFaders: [trackId: 0.35],
            trackMutes: [trackId: true]
        )

        let withAutoArr = SavedArrangement(
            name: "WithAuto",
            sections: [secIntro, secVerse],
            automationPoints: [autoPoint]
        )
        let noAutoArr = SavedArrangement(
            name: "NoAuto",
            sections: [secIntro, secVerse],
            automationPoints: []
        )

        let song = Song(
            title: "Automation Isolation Test",
            bpm: 120.0,
            musicalKey: "G",
            sections: [secIntro, secVerse],
            defaultSections: [secIntro, secVerse],
            savedArrangements: [withAutoArr, noAutoArr]
        )

        engine.currentSetlist = Setlist(name: "Test Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        // 1. Select WithAuto -> automation is active
        engine.selectArrangement(id: withAutoArr.id, forSongIndex: 0)
        #expect(engine.currentSong.automationPoints.count == 1)

        // 2. Select NoAuto -> automation is empty and NoAuto arrangement is not polluted
        engine.selectArrangement(id: noAutoArr.id, forSongIndex: 0)
        #expect(engine.currentSong.automationPoints.isEmpty)
        let storedNoAuto = engine.currentSong.savedArrangements.first(where: { $0.id == noAutoArr.id })
        #expect(storedNoAuto?.automationPoints.isEmpty == true)

        // 3. Switch back to WithAuto -> its automation is preserved
        engine.selectArrangement(id: withAutoArr.id, forSongIndex: 0)
        #expect(engine.currentSong.automationPoints.count == 1)

        // 4. Switch to Default -> Default stays clean with no leaked automation
        engine.selectArrangement(id: nil, forSongIndex: 0)
        #expect(engine.currentSong.automationPoints.isEmpty)
        #expect(engine.currentSong.defaultAutomationPoints.isEmpty)

        // 5. Switch back to WithAuto -> its automation is still intact
        engine.selectArrangement(id: withAutoArr.id, forSongIndex: 0)
        #expect(engine.currentSong.automationPoints.count == 1)
    }

    @MainActor
    @Test func renameSavedArrangementUpdatesSongSetlistRejectsDuplicatesAndSyncsFromLibrary() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("RenameArrTest-\(UUID().uuidString)", isDirectory: true)
        let localSongsDir = tempRoot.appendingPathComponent("LocalSongs", isDirectory: true)
        try fm.createDirectory(at: localSongsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let secIntro = SongSection(name: "Intro", startTime: 0.0, audioStartTime: 0.0, duration: 8.0)
        let arrA = SavedArrangement(name: "1 Guitar Main", sections: [secIntro])
        let arrB = SavedArrangement(name: "Simplified", sections: [secIntro])

        let song = Song(
            title: "Rename Test Song",
            bpm: 128.0,
            musicalKey: "G",
            sections: [secIntro],
            defaultSections: [secIntro],
            savedArrangements: [arrA, arrB],
            activeArrangementId: arrA.id
        )

        let engine = MultitrackAudioEngine()
        engine.currentSetlist = Setlist(name: "Test Set", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        // Rejects empty, "Default", and case-insensitive duplicates
        #expect(engine.renameSavedArrangement(id: arrA.id, to: "   ", forSongIndex: 0) == false)
        #expect(engine.renameSavedArrangement(id: arrA.id, to: "default", forSongIndex: 0) == false)
        #expect(engine.renameSavedArrangement(id: arrA.id, to: "simplified", forSongIndex: 0) == false)
        #expect(engine.currentSong.savedArrangements.first(where: { $0.id == arrA.id })?.name == "1 Guitar Main")

        // Valid rename updates currentSong & currentSetlist while keeping UUID and activeArrangementId
        #expect(engine.renameSavedArrangement(id: arrA.id, to: "  Acoustic Main  ", forSongIndex: 0) == true)
        #expect(engine.currentSong.savedArrangements.first(where: { $0.id == arrA.id })?.name == "Acoustic Main")
        #expect(engine.currentSetlist.songs[0].savedArrangements.first(where: { $0.id == arrA.id })?.name == "Acoustic Main")
        #expect(engine.currentSong.activeArrangementId == arrA.id)

        // Library sync propagates a renamed arrangement (matching UUID) to an older setlist copy
        let pkgDir = localSongsDir.appendingPathComponent("Rename Test Song.pbsong", isDirectory: true)
        try fm.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        var libArrA = arrA
        libArrA.name = "Acoustic Updated In Library"
        let libMeta = SongPackageMetadata(
            id: song.id,
            title: song.title,
            artist: song.artist,
            bpm: song.bpm,
            originalBPM: song.bpm,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: song.musicalKey,
            sections: [secIntro],
            savedArrangements: [libArrA, arrB],
            tracks: []
        )
        let encoder = JSONEncoder()
        try encoder.encode(libMeta).write(to: pkgDir.appendingPathComponent("song.json"))

        // Reset setlist song back to old name and sync from library
        engine.currentSetlist.songs[0].savedArrangements[0].name = "1 Guitar Main"
        engine.currentSong.savedArrangements[0].name = "1 Guitar Main"
        engine.syncLibraryArrangements(forSongIndex: 0, localSongsDirOverride: localSongsDir)

        let syncedArr = engine.currentSetlist.songs[0].savedArrangements.filter { $0.id == arrA.id }
        #expect(syncedArr.count == 1)
        #expect(syncedArr[0].name == "Acoustic Updated In Library")
    }

    @Test func playbackImporterSnapshotTempoScaleNormalizesShiftedArrangementTimestamps() {
        // Simulates How Great Thou Art (Live): original 67.5 BPM vs snapshot stored at 70 BPM
        let defaultPairs: [(start: TimeInterval, duration: TimeInterval, name: String)] = [
            (0.0, 7.11, "Count Off"),
            (7.11, 14.22, "Intro"),
            (21.33, 28.44, "Verse 1"),
            (49.78, 28.44, "Verse 2"),
            (78.22, 28.44, "Chorus"),
            (501.57, 7.11, "Ending")
        ]
        let durationMap = Dictionary(
            defaultPairs.map { (Int(($0.start * 100.0).rounded()), $0.duration) },
            uniquingKeysWith: { first, _ in first }
        )

        // Snapshot stored at 70 BPM (67.5 / 70.0 = 0.9642857x) with Intro cut
        let ratio = 67.5 / 70.0
        let rawStartsAndNames: [(start: TimeInterval, name: String)] = [
            (0.0, "Count Off"),
            (21.33 * ratio, "Verse 1"),
            (49.78 * ratio, "Verse 2"),
            (78.22 * ratio, "Chorus"),
            (501.57 * ratio, "Ending")
        ]

        // Even when snap["tempo"] is absent, ratio is inferred from matching section timestamps
        let inferredScale = PlaybackImporter.snapshotTempoScaleToOriginal(
            rawStartsAndNames: rawStartsAndNames,
            defaultStartDurationPairs: defaultPairs,
            snapshotBPM: nil,
            originalBPM: 67.5
        )
        #expect(abs(inferredScale - (70.0 / 67.5)) < 0.01)

        // Scaled Ending snaps cleanly to 501.57 with its full 7.11s duration (not 0.10s)
        let scaledEnding = rawStartsAndNames.last!.start * inferredScale
        let matchedEnding = PlaybackImporter.lookupSnapshotDefaultMatch(
            forAudioStart: scaledEnding,
            durationByAudioStart: durationMap,
            defaultPairs: defaultPairs
        )
        #expect(matchedEnding != nil)
        #expect(abs((matchedEnding?.snappedStart ?? 0) - 501.57) < 0.01)
        #expect(abs((matchedEnding?.duration ?? 0) - 7.11) < 0.01)
    }
}
