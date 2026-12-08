import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Cloud Save & Song Map", .serialized)
struct CloudSaveAndSongMapTests {

    private func makeTestPCMBuffer(sampleRate: Double = 48_000.0) throws -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let frameCount: AVAudioFrameCount = 2400
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buf.frameLength = frameCount
        let ch0 = try #require(buf.floatChannelData?[0])
        let ch1 = try #require(buf.floatChannelData?[1])
        for i in 0..<Int(frameCount) {
            let s = 0.2 * sin(2.0 * Float.pi * 440.0 * Float(i) / Float(sampleRate))
            ch0[i] = s
            ch1[i] = s
        }
        return buf
    }

    @Test
    @MainActor
    func songMapSourceSectionsMergesLabeledSectionsWhenDefaultSectionsOnlyHasCountOff() {
        let countOff = SongSection(
            name: "Count Off",
            abbreviation: "CO",
            startTime: 0.0,
            audioStartTime: 0.0,
            duration: 2.0,
            startMeasure: 1,
            measureCount: 1
        )
        let verse = SongSection(
            name: "Verse 1",
            abbreviation: "V1",
            startTime: 2.0,
            audioStartTime: 2.0,
            duration: 8.0,
            startMeasure: 2,
            measureCount: 4
        )
        let chorus = SongSection(
            name: "Chorus 1",
            abbreviation: "C1",
            startTime: 10.0,
            audioStartTime: 10.0,
            duration: 8.0,
            startMeasure: 6,
            measureCount: 4
        )
        let clickSec = SongSection(
            name: "Click Section",
            abbreviation: "CLK",
            startTime: 18.0,
            audioStartTime: 18.0,
            duration: 4.0,
            startMeasure: 10,
            measureCount: 2,
            isClickSection: true
        )

        let song = Song(
            title: "Remember the Manger",
            bpm: 120.0,
            sections: [countOff, verse, chorus, clickSec],
            defaultSections: [countOff]
        )

        let mergedNames = song.songMapSourceSections.map(\.name)
        #expect(mergedNames == ["Count Off", "Verse 1", "Chorus 1"])

        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        defer { engine.cancelAllSessionBackgroundTasks() }

        var freshSong = Song(title: "Label Sync", bpm: 120.0, sections: [countOff], defaultSections: [countOff])
        freshSong.excludesClickAndGuide = true
        engine.currentSetlist = Setlist(name: "Test", songs: [freshSong])
        engine.currentSongIndex = 0
        engine.currentSong = freshSong
        engine.currentSongDuration = 24.0

        engine.addSectionAt(time: 4.0, name: "Verse 1")
        #expect(engine.currentSong.defaultSections.map(\.name).contains("Verse 1"))
        #expect(engine.currentSetlist.songs[0].defaultSections.map(\.name).contains("Verse 1"))
    }

    @Test
    func songMapSourceSectionsExcludesStaleUnsplitPlaceholderWhilePreservingDeletedSections() {
        let staleFullSongIntro = SongSection(
            name: "Intro",
            abbreviation: "I",
            startTime: 0.0,
            audioStartTime: 0.0,
            duration: 240.0,
            startMeasure: 1,
            measureCount: 120
        )
        let deletedChorus2 = SongSection(
            name: "Chorus 2",
            abbreviation: "C2",
            startTime: 50.0,
            audioStartTime: 50.0,
            duration: 16.0,
            startMeasure: 26,
            measureCount: 8
        )
        let countOff = SongSection(
            name: "Count Off",
            abbreviation: "CO",
            startTime: 0.0,
            audioStartTime: 0.0,
            duration: 4.0,
            startMeasure: 1,
            measureCount: 2
        )
        let realIntro = SongSection(
            name: "Intro",
            abbreviation: "I",
            startTime: 4.0,
            audioStartTime: 4.0,
            duration: 16.0,
            startMeasure: 3,
            measureCount: 8
        )
        let verse1 = SongSection(
            name: "Verse 1",
            abbreviation: "V1",
            startTime: 20.0,
            audioStartTime: 20.0,
            duration: 30.0,
            startMeasure: 11,
            measureCount: 15
        )
        let duplicatedVerse1 = SongSection(
            name: "Verse 1",
            abbreviation: "V1",
            startTime: 50.0,
            audioStartTime: 20.0,
            duration: 30.0,
            startMeasure: 26,
            measureCount: 15
        )

        let song = Song(
            title: "Remember the Manger",
            bpm: 120.0,
            sections: [countOff, realIntro, verse1, duplicatedVerse1],
            defaultSections: [staleFullSongIntro, deletedChorus2]
        )

        let source = song.songMapSourceSections
        let names = source.map(\.name)
        #expect(names == ["Chorus 2", "Count Off", "Intro", "Verse 1"])
        #expect(source.first(where: { $0.name == "Intro" })?.duration == 16.0)
    }

    @Test
    func writeCloudStemPackFastPathSkipsRepackWhenAllTracksPresentAndOnlyUpdatesManifestOnRename() throws {
        let pfm = PlaybackFileManager.shared
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_cloud_pack_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let songId = UUID()
        let trackId = UUID()
        let cachedURL = pfm.cachedStemURL(for: trackId)
        defer { try? FileManager.default.removeItem(at: cachedURL) }

        let buf = try makeTestPCMBuffer()
        try pfm.writeCompressedStem(buf, to: cachedURL)

        let initialMeta = TrackFileMetadata(
            id: trackId,
            name: "Drums",
            role: .stem,
            relativeAudioPath: "cloudstems/\(songId.uuidString)/\(trackId.uuidString).m4a",
            volume: 0.8,
            pan: 0.0,
            isMuted: false,
            isSoloed: false
        )

        pfm.writeCloudStemPack(cloudStemsDir: tempDir, songId: songId, tracks: [initialMeta])

        let packURL = pfm.resolveCloudStemPackURL(cloudStemsDir: tempDir, songId: songId)
        let sidecarURL = pfm.resolveCloudStemPackManifestURL(cloudStemsDir: tempDir, songId: songId)
        #expect(FileManager.default.fileExists(atPath: packURL.path))
        #expect(FileManager.default.fileExists(atPath: sidecarURL.path))

        let initialModDate = try #require(
            (try packURL.resourceValues(forKeys: [.contentModificationDateKey])).contentModificationDate
        )

        // Sleep briefly so any rewrite would produce a newer timestamp
        Thread.sleep(forTimeInterval: 0.05)

        // 1. Unchanged save should skip repack completely
        pfm.writeCloudStemPack(cloudStemsDir: tempDir, songId: songId, tracks: [initialMeta])
        let afterUnchangedModDate = try #require(
            (try packURL.resourceValues(forKeys: [.contentModificationDateKey])).contentModificationDate
        )
        #expect(afterUnchangedModDate == initialModDate)

        // 2. Renamed track should update `.tracks.json` without rewriting `.pbstems`
        let renamedMeta = TrackFileMetadata(
            id: trackId,
            name: "Kit",
            role: .stem,
            relativeAudioPath: initialMeta.relativeAudioPath,
            volume: 0.8,
            pan: 0.0,
            isMuted: false,
            isSoloed: false
        )
        pfm.writeCloudStemPack(cloudStemsDir: tempDir, songId: songId, tracks: [renamedMeta])
        let afterRenameModDate = try #require(
            (try packURL.resourceValues(forKeys: [.contentModificationDateKey])).contentModificationDate
        )
        #expect(afterRenameModDate == initialModDate)

        let sidecarData = try Data(contentsOf: sidecarURL)
        let manifest = try JSONDecoder().decode(PlaybackFileManager.CloudStemPackManifest.self, from: sidecarData)
        #expect(manifest.byName["kit"] == "\(trackId.uuidString).m4a")
    }

    @Test
    func writeCloudStemPackBuildsDirectlyFromLocalCacheWhenStemsReplaced() throws {
        let pfm = PlaybackFileManager.shared
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pb_cloud_replace_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let songId = UUID()
        let oldTrackId = UUID()
        let newTrackId = UUID()
        let oldCachedURL = pfm.cachedStemURL(for: oldTrackId)
        let newCachedURL = pfm.cachedStemURL(for: newTrackId)
        defer {
            try? FileManager.default.removeItem(at: oldCachedURL)
            try? FileManager.default.removeItem(at: newCachedURL)
        }

        let buf = try makeTestPCMBuffer()
        try pfm.writeCompressedStem(buf, to: oldCachedURL)
        let oldMeta = TrackFileMetadata(
            id: oldTrackId,
            name: "Old Bass",
            role: .stem,
            relativeAudioPath: "cloudstems/\(songId.uuidString)/\(oldTrackId.uuidString).m4a",
            volume: 0.8,
            pan: 0.0,
            isMuted: false,
            isSoloed: false
        )
        pfm.writeCloudStemPack(cloudStemsDir: tempDir, songId: songId, tracks: [oldMeta])

        // Replace with brand-new stem cached locally
        try pfm.writeCompressedStem(buf, to: newCachedURL)
        let newMeta = TrackFileMetadata(
            id: newTrackId,
            name: "New Bass",
            role: .stem,
            relativeAudioPath: "cloudstems/\(songId.uuidString)/\(newTrackId.uuidString).m4a",
            volume: 0.8,
            pan: 0.0,
            isMuted: false,
            isSoloed: false
        )
        pfm.writeCloudStemPack(cloudStemsDir: tempDir, songId: songId, tracks: [newMeta])

        let sidecarURL = pfm.resolveCloudStemPackManifestURL(cloudStemsDir: tempDir, songId: songId)
        let manifest = try JSONDecoder().decode(
            PlaybackFileManager.CloudStemPackManifest.self,
            from: Data(contentsOf: sidecarURL)
        )
        #expect(manifest.byId[newTrackId.uuidString] == "\(newTrackId.uuidString).m4a")
        #expect(manifest.byId[oldTrackId.uuidString] == nil)
    }

    @Test
    func restoredDefaultSectionsPreservesUserLabelsWhileRestoringTrimmedAudio() {
        let defaultCountOff = SongSection(
            name: "Count Off",
            abbreviation: "Co",
            startTime: 0.0,
            audioStartTime: 0.0,
            duration: 134.5,
            startMeasure: 1,
            measureCount: 54,
            originalAudioStartTime: 0.0,
            originalDuration: 134.5
        )
        let currentSections: [SongSection] = [
            SongSection(name: "Count Off", abbreviation: "Co", startTime: 0.0, audioStartTime: 5.0, duration: 2.5, startMeasure: 1, measureCount: 1, originalAudioStartTime: 5.0, originalDuration: 5.0, leadingTrimDuration: 0.0, trailingTrimDuration: 2.5),
            SongSection(name: "Intro", abbreviation: "I", startTime: 2.5, audioStartTime: 25.0, duration: 5.0, startMeasure: 2, measureCount: 2, originalAudioStartTime: 25.0, originalDuration: 5.0),
            SongSection(name: "Verse", abbreviation: "V", startTime: 7.5, audioStartTime: 30.0, duration: 20.0, startMeasure: 4, measureCount: 8, originalAudioStartTime: 30.0, originalDuration: 20.0),
            SongSection(name: "Chorus", abbreviation: "C", startTime: 27.5, audioStartTime: 50.0, duration: 20.0, startMeasure: 12, measureCount: 8, originalAudioStartTime: 50.0, originalDuration: 20.0),
            SongSection(name: "Outro", abbreviation: "O", startTime: 47.5, audioStartTime: 125.0, duration: 5.0, startMeasure: 20, measureCount: 2, originalAudioStartTime: 125.0, originalDuration: 5.0),
            SongSection(name: "Ending", abbreviation: "E", startTime: 52.5, audioStartTime: 130.0, duration: 4.5, startMeasure: 22, measureCount: 2, originalAudioStartTime: 130.0, originalDuration: 4.5),
        ]

        let restored = Song.restoredDefaultSectionsPreservingLabels(
            defaultSections: [defaultCountOff],
            currentSections: currentSections
        )

        #expect(restored.map(\.name) == ["Count Off", "Intro", "Verse", "Chorus", "Outro", "Ending"])
        #expect(restored.map(\.sourceAudioStartTime) == [0.0, 25.0, 30.0, 50.0, 125.0, 130.0])
        #expect(restored.map(\.duration) == [25.0, 5.0, 20.0, 75.0, 5.0, 4.5])
        #expect(restored.allSatisfy { !$0.isTrimmed && abs($0.startTime - $0.sourceAudioStartTime) < 0.001 })
    }

    @Test
    @MainActor
    func editModeBeatGridAndTimeSignatureBadgeAlignWithExpandedSections() {
        let bpm = 67.5
        // In 6/8 at 67.5 BPM: beat duration = (60 / 67.5) * (4 / 8) = 4/9 s, bar = 6 * 4/9 = 8/3 s
        let bar68 = (60.0 / bpm) * (4.0 / 8.0) * 6.0
        let bar44 = (60.0 / bpm) * 4.0

        // Section 1 has 4 original bars of 6/8, trimmed at the trailing end by 2 bars
        let sec1OrigDur = bar68 * 4.0
        let sec1TrimDur = bar68 * 2.0
        let sec2OrigStart = sec1OrigDur
        let sec2Dur = bar44 * 2.0

        let sec1 = SongSection(
            name: "Verse",
            abbreviation: "V",
            startTime: 0.0,
            audioStartTime: 0.0,
            duration: sec1TrimDur,
            startMeasure: 1,
            measureCount: 2,
            originalAudioStartTime: 0.0,
            originalDuration: sec1OrigDur,
            leadingTrimDuration: 0.0,
            trailingTrimDuration: sec1OrigDur - sec1TrimDur
        )
        let sec2 = SongSection(
            name: "Intro",
            abbreviation: "I",
            startTime: sec1TrimDur,
            audioStartTime: sec2OrigStart,
            duration: sec2Dur,
            startMeasure: 3,
            measureCount: 2,
            originalAudioStartTime: sec2OrigStart,
            originalDuration: sec2Dur
        )

        var song = Song(
            title: "RTM Closing Test",
            bpm: bpm,
            timeSignatureNumerator: 6,
            timeSignatureDenominator: 8,
            sections: [sec1, sec2]
        )
        song.timeSignatureChanges = [
            TimeSignatureChange(audioTime: sec2OrigStart, numerator: 4, denominator: 4)
        ]

        let engine = MultitrackAudioEngine()
        engine.currentSong = song
        engine.currentSongDuration = sec1TrimDur + sec2Dur
        engine.rebuildPrecomputedBeatGrid()

        // Normal (trimmed) mode: 4/4 downbeat and badge at sec2.startTime (sec1TrimDur)
        engine.isEditDrawerOpen = false
        let trimmedGrid = engine.timelineBeatGrid(forEditMode: false, totalDuration: engine.currentSongDuration).all
        let trimmedDownbeat = trimmedGrid.first(where: { $0.isDownbeat && $0.timeSignatureNumerator == 4 })
        #expect(trimmedDownbeat != nil)
        #expect(abs((trimmedDownbeat?.time ?? -1) - sec1TrimDur) < 0.01)
        #expect(abs(engine.displayTime(forSourceAudioTime: sec2OrigStart) - sec1TrimDur) < 0.01)

        // Edit mode (Setlist / Song Map): 4/4 downbeat and badge expand to sec2OrigStart
        engine.selectedEditDrawerItem = .setlistSongMap
        engine.isEditDrawerOpen = true
        let editGrid = engine.timelineBeatGrid(forEditMode: true, totalDuration: engine.currentSongDuration).all
        let editDownbeat = editGrid.first(where: { $0.isDownbeat && $0.timeSignatureNumerator == 4 })
        #expect(editDownbeat != nil)
        #expect(abs((editDownbeat?.time ?? -1) - sec2OrigStart) < 0.01)
        #expect(abs(engine.displayTime(forSourceAudioTime: sec2OrigStart) - sec2OrigStart) < 0.01)
    }

    @Test
    @MainActor
    func editModeBeatGridAndTempoRampAlignWithExpandedSections() {
        let bpm = 87.0
        // In 3/4 at 87 BPM: beat duration = 60 / 87 s, bar = 180 / 87 s
        let bar34 = (60.0 / bpm) * 3.0
        let sec1OrigDur = bar34 * 3.0
        let sec1TrimDur = bar34 * 2.0
        let taOrigStart = sec1OrigDur
        let taDur = bar34 * 3.0
        let endOrigStart = taOrigStart + taDur

        let sec1 = SongSection(
            name: "Verse",
            abbreviation: "V",
            startTime: 0.0,
            audioStartTime: 0.0,
            duration: sec1TrimDur,
            startMeasure: 1,
            measureCount: 2,
            originalAudioStartTime: 0.0,
            originalDuration: sec1OrigDur,
            leadingTrimDuration: 0.0,
            trailingTrimDuration: sec1OrigDur - sec1TrimDur
        )
        let secTa = SongSection(
            name: "Turnaround",
            abbreviation: "Ta",
            startTime: sec1TrimDur,
            audioStartTime: taOrigStart,
            duration: taDur,
            startMeasure: 3,
            measureCount: 3,
            originalAudioStartTime: taOrigStart,
            originalDuration: taDur
        )
        let secE = SongSection(
            name: "Ending",
            abbreviation: "E",
            startTime: sec1TrimDur + taDur,
            audioStartTime: endOrigStart,
            duration: bar34 * 2.0,
            startMeasure: 6,
            measureCount: 2,
            originalAudioStartTime: endOrigStart,
            originalDuration: bar34 * 2.0
        )

        var song = Song(
            title: "Christmas Time Test",
            bpm: bpm,
            timeSignatureNumerator: 3,
            timeSignatureDenominator: 4,
            sections: [sec1, secTa, secE]
        )
        song.tempoEvents = [
            TempoChangeEvent(
                audioTime: taOrigStart,
                targetBPM: 80.0,
                isRamp: true,
                endAudioTime: endOrigStart,
                spanMode: .audioAnchor
            )
        ]

        let engine = MultitrackAudioEngine()
        engine.currentSong = song
        engine.currentSongDuration = sec1TrimDur + taDur + bar34 * 2.0
        engine.rebuildPrecomputedBeatGrid()

        // Normal (trimmed) mode: ramp start maps to sec1TrimDur
        engine.isEditDrawerOpen = false
        #expect(abs(engine.displayTime(forSourceAudioTime: taOrigStart) - sec1TrimDur) < 0.01)

        // Edit mode: ramp start maps to taOrigStart, and edit beat grid places the Ta downbeat at taOrigStart
        engine.selectedEditDrawerItem = .setlistSongMap
        engine.isEditDrawerOpen = true
        #expect(abs(engine.displayTime(forSourceAudioTime: taOrigStart) - taOrigStart) < 0.01)
        let editGrid = engine.timelineBeatGrid(forEditMode: true, totalDuration: engine.currentSongDuration).all
        let taDownbeat = editGrid.first(where: { $0.isDownbeat && abs($0.time - taOrigStart) < 0.02 })
        #expect(taDownbeat != nil)
        let eDownbeat = editGrid.first(where: { $0.isDownbeat && $0.time > taOrigStart + 0.5 && abs($0.instantaneousBPM - 80.0) < 0.5 })
        #expect(eDownbeat != nil)
    }

    @Test
    func seamlessOverlapAndCrossfadePromoteAtExactBufferBoundaryWithoutRestarting() throws {
        let sampleRate = 48_000.0
        let totalFrames: Int64 = 2048 // exact multiple of 512
        let transitionStartFrame: Int64 = 1024
        let nextTotalFrames: Int64 = 4096
        let fmt = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let bufA = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(totalFrames)))
        bufA.frameLength = AVAudioFrameCount(totalFrames)
        let bufB = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(nextTotalFrames)))
        bufB.frameLength = AVAudioFrameCount(nextTotalFrames)

        for mode in [SongTransitionType.overlap, SongTransitionType.crossfade] {
            let mixState = RealTimeMixEngineState()
            let entryA = RenderTrackEntry(
                trackId: UUID(),
                leftPtr: UnsafePointer(bufA.floatChannelData![0]),
                rightPtr: UnsafePointer(bufA.floatChannelData![1]),
                frameLength: totalFrames,
                gainL: 1.0,
                gainR: 1.0,
                isClickOrGuide: false,
                isTimelineAligned: false,
                outChannelL: 0,
                outChannelR: 1
            )
            let entryB = RenderTrackEntry(
                trackId: UUID(),
                leftPtr: UnsafePointer(bufB.floatChannelData![0]),
                rightPtr: UnsafePointer(bufB.floatChannelData![1]),
                frameLength: nextTotalFrames,
                gainL: 1.0,
                gainR: 1.0,
                isClickOrGuide: false,
                isTimelineAligned: false,
                outChannelL: 0,
                outChannelR: 1
            )
            mixState.configure(
                sampleRate: sampleRate,
                totalDuration: Double(totalFrames) / sampleRate,
                slices: [RenderTimelineSlice(timelineStartFrame: 0, timelineEndFrame: totalFrames, sourceStartFrame: 0)],
                tracks: [entryA],
                retainedBuffers: [bufA, bufB],
                loopActive: false,
                loopIsSingle: false,
                loopStart: 0.0,
                loopEnd: 0.0,
                masterGain: 1.0,
                transitionMode: mode,
                transitionStartFrame: transitionStartFrame,
                nextTotalTimelineFrames: nextTotalFrames,
                nextSlices: [RenderTimelineSlice(timelineStartFrame: 0, timelineEndFrame: nextTotalFrames, sourceStartFrame: 0)],
                nextTracks: [entryB]
            )
            mixState.setPlaying(true)

            let frameCount = 512
            var c0 = [Float](repeating: 0.0, count: frameCount)
            var c1 = [Float](repeating: 0.0, count: frameCount)
            let ablSize = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
            let rawABL = UnsafeMutableRawPointer.allocate(byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { rawABL.deallocate() }
            let abl = rawABL.bindMemory(to: AudioBufferList.self, capacity: 1)

            // Render 4 blocks of 512 frames = 2048 frames (exact end of Song A)
            for _ in 0..<4 {
                abl.pointee.mNumberBuffers = 2
                c0.withUnsafeMutableBufferPointer { p0 in
                    c1.withUnsafeMutableBufferPointer { p1 in
                        let ablPtr = UnsafeMutableAudioBufferListPointer(abl)
                        ablPtr[0].mNumberChannels = 1
                        ablPtr[0].mDataByteSize = UInt32(frameCount * MemoryLayout<Float>.size)
                        ablPtr[0].mData = UnsafeMutableRawPointer(p0.baseAddress!)
                        ablPtr[1].mNumberChannels = 1
                        ablPtr[1].mDataByteSize = UInt32(frameCount * MemoryLayout<Float>.size)
                        ablPtr[1].mData = UnsafeMutableRawPointer(p1.baseAddress!)
                        var isSil: ObjCBool = false
                        _ = mixState.render(isSilence: &isSil, frameCount: frameCount, audioBufferList: abl)
                    }
                }
            }

            let status = mixState.pollStatus()
            let expectedSeconds = Double(totalFrames - transitionStartFrame) / sampleRate
            #expect(status.transitionedToNextSong)
            #expect(!status.reachedEnd)
            #expect(!status.atOrPastEnd)
            #expect(abs(status.currentSeconds - expectedSeconds) < 1e-6)
        }
    }

    @Test
    func compositeWaveformPreviewRoundTripAndBackwardsCompat() throws {
        let t1 = StemTrack(name: "Drums", role: .stem)
        t1.waveformPeaks = [0.0, 0.25, 0.5, 0.75, 1.0]
        let t2 = StemTrack(name: "Muted Pad", role: .stem, isMuted: true)
        t2.waveformPeaks = [0.0, 0.25, 0.5, 0.75, 1.0]

        let encoded = SongPackageMetadata.encodeCompositePreview(from: [t1, t2], peaksByTrackId: [:])
        #expect(encoded?.count == 4000)

        let decoded = SongPackageMetadata.decodeCompositePreview(encoded)
        #expect(decoded.count == 4000)
        #expect(abs(decoded[0] - 0.0) < 0.01)
        // Midpoint is 0.5 normalized -> pow(0.5, 0.72) ~= 0.607
        let expectedMid = pow(Float(0.5), Float(0.72))
        #expect(abs(decoded[2000] - expectedMid) < 0.02)
        #expect(abs(decoded[3999] - 1.0) < 0.01)

        // Verify JSON backwards compatibility when compositeWaveformPreviewData is nil
        let meta = SongPackageMetadata(
            id: UUID(),
            title: "Preview Song",
            artist: "Band",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            sections: [],
            tracks: [],
            compositeWaveformPreviewData: encoded
        )
        let data = try JSONEncoder().encode(meta)
        let decodedMeta = try JSONDecoder().decode(SongPackageMetadata.self, from: data)
        #expect(decodedMeta.compositeWaveformPreviewData == encoded)
    }

    @Test
    func hasMeaningfulSetlistChangesDetectsDifferencesAndIgnoresIdentical() {
        let rev1 = UUID()
        let rev2 = UUID()
        let now = Date()
        let url = URL(fileURLWithPath: "/tmp/Sunday.pbsession")
        let base = SetlistLibraryItem(
            id: url,
            url: url,
            name: "Sunday",
            songCount: 4,
            formattedDate: "Dec 7, 2026",
            formattedDuration: "20:00",
            artworks: [],
            modifiedDate: now,
            source: .cloud,
            isDownloaded: true,
            hasCloudUpdate: false,
            changeDescription: nil,
            hasUnresolvedServerUpdate: false,
            lastSavedRevisionId: rev1,
            lastSavedByDeviceId: "dev-a"
        )
        let identical = SetlistLibraryItem(
            id: url,
            url: url,
            name: "Sunday",
            songCount: 4,
            formattedDate: "Dec 7, 2026",
            formattedDuration: "20:00",
            artworks: [],
            modifiedDate: now,
            source: .cloud,
            isDownloaded: true,
            hasCloudUpdate: false,
            changeDescription: nil,
            hasUnresolvedServerUpdate: false,
            lastSavedRevisionId: rev1,
            lastSavedByDeviceId: "dev-a"
        )
        #expect(LibraryBrowserManager.hasMeaningfulSetlistChanges(old: [base], new: [identical]) == false)

        let updatedFlag = SetlistLibraryItem(
            id: url,
            url: url,
            name: "Sunday",
            songCount: 4,
            formattedDate: "Dec 7, 2026",
            formattedDuration: "20:00",
            artworks: [],
            modifiedDate: now,
            source: .cloud,
            isDownloaded: true,
            hasCloudUpdate: true,
            changeDescription: nil,
            hasUnresolvedServerUpdate: true,
            lastSavedRevisionId: rev1,
            lastSavedByDeviceId: "dev-a"
        )
        #expect(LibraryBrowserManager.hasMeaningfulSetlistChanges(old: [base], new: [updatedFlag]) == true)

        let updatedRev = SetlistLibraryItem(
            id: url,
            url: url,
            name: "Sunday",
            songCount: 4,
            formattedDate: "Dec 7, 2026",
            formattedDuration: "20:00",
            artworks: [],
            modifiedDate: now,
            source: .cloud,
            isDownloaded: true,
            hasCloudUpdate: false,
            changeDescription: nil,
            hasUnresolvedServerUpdate: false,
            lastSavedRevisionId: rev2,
            lastSavedByDeviceId: "dev-b"
        )
        #expect(LibraryBrowserManager.hasMeaningfulSetlistChanges(old: [base], new: [updatedRev]) == true)

        let updatedCount = SetlistLibraryItem(
            id: url,
            url: url,
            name: "Sunday",
            songCount: 5,
            formattedDate: "Dec 7, 2026",
            formattedDuration: "20:00",
            artworks: [],
            modifiedDate: now,
            source: .cloud,
            isDownloaded: true,
            hasCloudUpdate: false,
            changeDescription: nil,
            hasUnresolvedServerUpdate: false,
            lastSavedRevisionId: rev1,
            lastSavedByDeviceId: "dev-a"
        )
        #expect(LibraryBrowserManager.hasMeaningfulSetlistChanges(old: [base], new: [updatedCount]) == true)
    }

    @Test
    func packageModificationDateReflectsImmediateSessionJsonUpdate() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_moddate_test_\(UUID().uuidString)", isDirectory: true)
        let pkgURL = tempRoot.appendingPathComponent("TestSet.pbsession", isDirectory: true)
        try fm.createDirectory(at: pkgURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let jsonURL = pkgURL.appendingPathComponent("session.json")
        try Data("{\"v\":1}".utf8).write(to: jsonURL)
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        try fm.setAttributes([.modificationDate: t1], ofItemAtPath: pkgURL.path)
        try fm.setAttributes([.modificationDate: t1], ofItemAtPath: jsonURL.path)
        let firstDate = LibraryBrowserManager.packageModificationDate(at: pkgURL)
        #expect(abs(firstDate.timeIntervalSince(t1)) < 1.0)

        let t2 = Date(timeIntervalSince1970: 1_700_000_120)
        try Data("{\"v\":2}".utf8).write(to: jsonURL)
        try fm.setAttributes([.modificationDate: t2], ofItemAtPath: jsonURL.path)
        let secondDate = LibraryBrowserManager.packageModificationDate(at: pkgURL)
        #expect(secondDate > firstDate)
        #expect(abs(secondDate.timeIntervalSince(t2)) < 1.0)
    }

    @Test
    func recursiveFSEventWatcherDetectsNestedSessionJsonWrite() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_fsevents_test_\(UUID().uuidString)", isDirectory: true)
        let pkgURL = tempRoot.appendingPathComponent("NestedSet.pbsession", isDirectory: true)
        try fm.createDirectory(at: pkgURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        final class FlagBox: @unchecked Sendable {
            private let lock = NSLock()
            private var paths: [String] = []
            func append(_ newPaths: [String]) {
                lock.lock()
                paths.append(contentsOf: newPaths)
                lock.unlock()
            }
            func sawSessionJson() -> Bool {
                lock.lock()
                defer { lock.unlock() }
                return paths.contains { $0.hasSuffix("session.json") || $0.contains("NestedSet.pbsession") }
            }
        }

        let box = FlagBox()
        let watcher = RecursiveDirectoryFSEventWatcher(rootURL: tempRoot, latency: 0.05) { paths in
            box.append(paths)
        }
        #expect(watcher != nil)
        defer { watcher?.stop() }

        try await Task.sleep(nanoseconds: 150_000_000)
        let jsonURL = pkgURL.appendingPathComponent("session.json")
        try Data("{\"updated\":true}".utf8).write(to: jsonURL)

        var detected = false
        for _ in 0..<40 {
            if box.sawSessionJson() {
                detected = true
                break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(detected == true)
    }

    @Test
    @MainActor
    func previewWaveformIsSkippedWhenRealPeaksExistAndReplacedWhenHydrated() throws {
        let engine = MultitrackAudioEngine()
        let fmt = engine.getCanonicalProcessingFormat()
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096))
        buf.frameLength = 4096

        let songWithRealPeaks = Song(title: "Real Peaks", artist: "Band", bpm: 120.0, sections: [SongSection(name: "V1", startTime: 0, duration: 4.0)])
        let trackReal = StemTrack(name: "Drums", role: .stem)
        trackReal.duration = 4.0
        trackReal.waveformPeaks = [Float](repeating: 0.75, count: 100)

        let songWithoutPeaks = Song(title: "Preview Only", artist: "Band", bpm: 120.0, sections: [SongSection(name: "V1", startTime: 0, duration: 4.0)])
        let trackEmpty = StemTrack(name: "Keys", role: .stem)
        trackEmpty.duration = 4.0

        let stalePreview = [Float](repeating: 0.1, count: 100)
        let hydrated = PlaybackFileManager.HydratedSessionMetadata(
            setlist: Setlist(name: "Preview Test", songs: [songWithRealPeaks, songWithoutPeaks]),
            currentSongIndex: 0,
            songEntries: [],
            songsPlaceholderData: [
                (song: songWithRealPeaks, tracks: [(trackReal, buf)]),
                (song: songWithoutPeaks, tracks: [(trackEmpty, buf)])
            ],
            sourceURL: URL(fileURLWithPath: "/tmp/PreviewTest.pbsession"),
            isDirectorySource: true,
            needsArchiveExtractionForStems: false,
            metadataRootFolder: URL(fileURLWithPath: "/tmp/PreviewTest.pbsession"),
            cleanupFolder: nil,
            lastSavedRevisionId: nil,
            lastSavedByDeviceId: nil,
            previewWaveformsBySongId: [
                songWithRealPeaks.id: stalePreview,
                songWithoutPeaks.id: stalePreview
            ]
        )

        engine.applyHydratedSessionMetadata(
            hydrated: hydrated,
            canonicalFormat: fmt,
            recordAsLastSession: false,
            generation: engine.sessionHydrationGeneration
        )

        // Song 0 had real peaks -> stale preview must NOT be cached or marked as preview
        #expect(!engine.previewWaveformSongIds.contains(songWithRealPeaks.id))
        // Song 1 had empty peaks -> temporary preview is cached until real peaks arrive
        #expect(engine.previewWaveformSongIds.contains(songWithoutPeaks.id))
        #expect(engine.songWaveformCache[songWithoutPeaks.id]?.peaks == stalePreview)

        // When preloaded peaks arrive for Song 1, preview is evicted from both previewWaveformSongIds and songWaveformCache
        engine.applyPreloadedPeaksToSong(songId: songWithoutPeaks.id, peaksByTrackId: [trackEmpty.id: [Float](repeating: 0.9, count: 100)])
        #expect(!engine.previewWaveformSongIds.contains(songWithoutPeaks.id))
        #expect(engine.songWaveformCache[songWithoutPeaks.id] == nil)
    }
}
