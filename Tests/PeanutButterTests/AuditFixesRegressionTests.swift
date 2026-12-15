import AVFoundation
import Foundation
import JellyChartKit
import Testing
@testable import PeanutButter

@Suite("Audit Fixes Regression Tests", .serialized)
struct AuditFixesRegressionTests {

    @Test func songSourceSongIdPersistsAcrossCodableAndCustomAbbreviationPreserved() throws {
        let canonicalId = UUID()
        var song = Song(title: "Praise", bpm: 127.0, musicalKey: "A")
        song.sourceSongId = canonicalId
        let customSec = SongSection(
            name: "Instrumental Break",
            abbreviation: "IBk",
            startTime: 0.0,
            duration: 8.0
        )
        #expect(customSec.abbreviation == "IBk")
        song.sections = [customSec]

        let encoded = try JSONEncoder().encode(song)
        let decoded = try JSONDecoder().decode(Song.self, from: encoded)
        #expect(decoded.sourceSongId == canonicalId)
        #expect(decoded.sections.first?.abbreviation == "IBk")
    }

    @MainActor
    @Test func compactInt16BuffersExtractPeaksCorrectly() throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100.0, channels: 2)!
        let frameCount: AVAudioFrameCount = 4410
        let floatBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        floatBuf.frameLength = frameCount
        let ch0 = try #require(floatBuf.floatChannelData?[0])
        let ch1 = try #require(floatBuf.floatChannelData?[1])
        for i in 0..<Int(frameCount) {
            let sample = Float(sin(2.0 * Double.pi * 440.0 * Double(i) / 44100.0)) * 0.75
            ch0[i] = sample
            ch1[i] = sample
        }

        let compactBuf = CompactPCMBuffer.compressToCompactInt16(floatBuf)
        #expect(CompactPCMBuffer.isCompactInt16(compactBuf))

        let peaks = engine.extractWaveformPeaks(from: compactBuf, samplesCount: 64)
        #expect(peaks.count == 64)
        let maxPeak = peaks.max() ?? 0.0
        #expect(maxPeak > 0.70 && maxPeak < 0.80)
    }

    @MainActor
    @Test func rawTimeAndSectionMapsTrimmedSectionAccuratelyInLiveAndTrimEditModes() {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()

        var song = Song(title: "Trimmed Cue Test", bpm: 120.0, musicalKey: "G")
        // Original 16s section with 4s leading trim -> active duration 12s starting at display t=0
        let sec = SongSection(
            name: "Verse 1",
            abbreviation: "V1",
            startTime: 0.0,
            audioStartTime: 4.0,
            duration: 12.0,
            startMeasure: 1,
            measureCount: 6,
            originalAudioStartTime: 0.0,
            originalDuration: 16.0,
            leadingTrimDuration: 4.0,
            trailingTrimDuration: 0.0
        )
        song.sections = [sec]
        engine.currentSetlist = Setlist(name: "Test", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        // Live / normal mode: display time == arrangement time
        engine.isEditDrawerOpen = false
        engine.isEditSectionsMode = false
        engine.isEditSongMapMode = false
        engine.trimmingSection = nil
        #expect(!engine.isEditingArrangement)
        let liveMapped = engine.rawTimeAndSection(forDisplayTime: 2.0)
        #expect(abs(liveMapped.rawTime - 2.0) < 1e-6)
        #expect(liveMapped.sectionId == sec.id)

        // Expanded trim-edit mode: display timeline spans full 16s (0..4s is leading trimmed region, 4s is active section start t=0)
        engine.isEditSongMapMode = true
        #expect(engine.isEditingArrangement)
        let editMapped = engine.rawTimeAndSection(forDisplayTime: 6.0)
        #expect(abs(editMapped.rawTime - 2.0) < 1e-6)
        #expect(editMapped.sectionId == sec.id)
    }

    @MainActor
    @Test func midiMappingSupportsProgramChangeAndMomentaryCCThresholdAndInfiniteLoop() throws {
        let engine = MultitrackAudioEngine()
        engine.cancelAllSessionBackgroundTasks()
        var song = Song(title: "MIDI Map Test", bpm: 120.0, musicalKey: "C")
        song.sections = [
            SongSection(name: "Chorus", abbreviation: "C", startTime: 0.0, duration: 8.0)
        ]
        engine.currentSetlist = Setlist(name: "Test", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        let mgr = MIDIMappingManager.shared
        let prevEngine = mgr.engine
        let prevMappings = mgr.mappings
        defer {
            mgr.setLearningModeActive(false)
            mgr.setMappingsInMemoryForTesting(prevMappings)
            mgr.engine = prevEngine
        }

        mgr.engine = engine
        mgr.setMappingsInMemoryForTesting([:])

        // 1. Learn a Program Change (0xC0) onto mute_midi
        engine.isEditMIDIMappingMode = true
        mgr.suppressPersistenceForTesting = true
        defer { mgr.suppressPersistenceForTesting = false }
        mgr.selectTarget("mute_midi")
        mgr.handleIncomingMIDI(channel: 3, number: 12, isNote: false, isProgramChange: true, value: 127)
        let learnedPC = try #require(mgr.mapping(for: "mute_midi"))
        #expect(learnedPC.isProgramChange)
        #expect(!learnedPC.isNote)
        #expect(learnedPC.displayString == "3/PC12")
        engine.isEditMIDIMappingMode = false
        mgr.setLearningModeActive(false)
        #expect(MIDIMappingManager.shouldForwardForTesting(channel: 3, number: 12, isNote: false, isProgramChange: true))
        #expect(!MIDIMappingManager.shouldForwardForTesting(channel: 3, number: 12, isNote: false, isProgramChange: false))

        // Codable backwards-compatibility & roundtrip
        let pcData = try JSONEncoder().encode(learnedPC)
        let decodedPC = try JSONDecoder().decode(MIDIMappingItem.self, from: pcData)
        #expect(decodedPC.isProgramChange)
        #expect(decodedPC.displayString == "3/PC12")

        // 2. Momentary CC footswitch (press 127 toggles once; release 0 does NOT undo toggle)
        mgr.setMappingsInMemoryForTesting([
            "mute_midi": MIDIMappingItem(targetId: "mute_midi", channel: 1, noteOrCC: 64, isNote: false),
            "master_fader": MIDIMappingItem(targetId: "master_fader", channel: 1, noteOrCC: 7, isNote: false),
            "toggle_infinite_loop": MIDIMappingItem(targetId: "toggle_infinite_loop", channel: 3, noteOrCC: 12, isNote: false, isProgramChange: true)
        ])
        engine.isEditMIDIMappingMode = false
        engine.isMIDIMuted = false

        mgr.handleIncomingMIDI(channel: 1, number: 64, isNote: false, value: 127)
        #expect(engine.isMIDIMuted == true)
        mgr.handleIncomingMIDI(channel: 1, number: 64, isNote: false, value: 0)
        #expect(engine.isMIDIMuted == true)

        // Continuous fader still responds to value == 0
        mgr.handleIncomingMIDI(channel: 1, number: 7, isNote: false, value: 0)
        #expect(engine.masterVolume < 0.01)

        // Program Change triggers toggleInfiniteLoop() cleanly
        #expect(engine.loopMode == .none)
        mgr.handleIncomingMIDI(channel: 3, number: 12, isNote: false, isProgramChange: true, value: 127)
        #expect(engine.loopMode == .infinite)
    }

    @Test func offlineBounceConsoleTaperAndTransposedPracticeFileName() {
        #expect(abs(OfflineBounceEngine.consoleLinearGain(for: 0.80) - 1.0) < 1e-5)
        #expect(OfflineBounceEngine.consoleLinearGain(for: 1.0) > 1.95)
        #expect(abs(OfflineBounceEngine.consoleLinearGain(for: 0.40) - 0.25) < 1e-5)

        var song = Song(title: "Holy Forever", bpm: 72.0, musicalKey: "B")
        song.transposeSemitones = 2
        let fileName = OfflineBounceEngine.practiceTrackFileName(song: song, instrument: .electricGuitars, fileExtension: "m4a")
        #expect(fileName.contains("Key of Db"))
    }

    @Test func jellyCloudMirrorRemovesDeletedChartVariantsWithoutPhantomSongs() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuditJellyVariantCleanup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let songId = UUID()
        let v1Id = UUID()
        let v2Id = UUID()
        var chart1 = SongChart(title: "Worthy", artist: "Elevation", baseKey: "D", sections: [])
        chart1.refreshRevisionHash()
        var chart2 = SongChart(title: "Worthy (Piano)", artist: "Elevation", baseKey: "D", sections: [])
        chart2.refreshRevisionHash()

        var song = Song(id: songId, title: "Worthy", artist: "Elevation", bpm: 68.0, musicalKey: "D")
        song.chartVariants = [
            SongChartVariant(id: v1Id, name: "Chord Chart", instrumentRole: .chordChart, chart: chart1, isDefault: true),
            SongChartVariant(id: v2Id, name: "Piano Score", instrumentRole: .piano, chart: chart2, isDefault: false)
        ]

        try JellyCloudMirror.shared.mirrorSongSync(song, cloudRoot: root)
        let chartsDir = root.appendingPathComponent("Jelly/Charts", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: chartsDir.appendingPathComponent("\(v2Id.uuidString).jellychart").path))

        // Delete the second variant and re-mirror
        song.chartVariants = [
            SongChartVariant(id: v1Id, name: "Chord Chart", instrumentRole: .chordChart, chart: chart1, isDefault: true)
        ]
        try JellyCloudMirror.shared.mirrorSongSync(song, cloudRoot: root)

        #expect(!FileManager.default.fileExists(atPath: chartsDir.appendingPathComponent("\(v2Id.uuidString).jellychart").path))

        let indexData = try Data(contentsOf: root.appendingPathComponent("Jelly/index.json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let index = try decoder.decode(JellyCloudIndex.self, from: indexData)
        #expect(index.charts.count == 1)
        #expect(index.charts.first?.songId == songId)
    }

    @Test func practiceBouncerRevisionHashIgnoresFaderMovesAndFolderAndSpeechNormalizationHandleEdgeCases() {
        let song = Song(title: "Re-Align", bpm: 74.0, musicalKey: "B")
        let trackA = StemTrack(name: "Drums", role: .stem, volume: 0.80, pan: 0.0)
        let trackB = StemTrack(id: trackA.id, name: "Drums", role: .stem, volume: 0.35, pan: -0.5)

        let hash1 = PracticeAudioBouncer.revisionHash(for: song, tracks: [trackA])
        let hash2 = PracticeAudioBouncer.revisionHash(for: song, tracks: [trackB])
        #expect(hash1 == hash2)

        // Hyphenated song folder names without trailing metadata keep full hyphenated title
        let bareHyphen = SongFolderImporter.parseMetadata(fromFolderName: "Re-Align")
        #expect(bareHyphen.title == "Re-Align")
        #expect(bareHyphen.musicalKey == nil)
        #expect(bareHyphen.bpm == nil)

        let spacedHyphen = SongFolderImporter.parseMetadata(fromFolderName: "Re-Align - Red Rocks Worship - B - 74 BPM")
        #expect(spacedHyphen.title == "Re-Align")
        #expect(spacedHyphen.musicalKey == "B")
        #expect(spacedHyphen.bpm == 74.0)

        let unspacedMetadata = SongFolderImporter.parseMetadata(fromFolderName: "Gratitude-House of Miracles-B-78.00bpm")
        #expect(unspacedMetadata.title == "Gratitude")
        #expect(unspacedMetadata.musicalKey == "B")
        #expect(unspacedMetadata.bpm == 78.0)

        // Spoken announcement expands ft. / feat. to featuring instead of "fort"
        let spoken1 = GuideAudioGenerator.songAnnouncementPhrase(title: "Praise (ft. Brandon Lake)", key: "A")
        #expect(spoken1 == "Praise (featuring Brandon Lake), Key of A")
        let spoken2 = GuideAudioGenerator.songAnnouncementPhrase(title: "PRAISE (FEAT. BRANDON LAKE)", key: "A")
        #expect(spoken2 == "Praise (featuring Brandon Lake), Key of A")
        let normTts = LuxTtsEnglishNormalizer.normalize("Praise ft. Brandon Lake")
        #expect(normTts.lowercased().contains("featuring"))
        #expect(!normTts.lowercased().contains("fort"))
    }

    @MainActor
    @Test func persistSongArrangementsToExistingLibrariesAsyncUpdatesJsonWithoutTouchingStems() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("AuditAsyncArrangementSave-\(UUID().uuidString)", isDirectory: true)
        let localSongsDir = tempRoot.appendingPathComponent("LocalSongs", isDirectory: true)
        let pkgURL = localSongsDir.appendingPathComponent("Async Arrangement Song.pbsong", isDirectory: true)
        let stemsDir = pkgURL.appendingPathComponent("stems", isDirectory: true)
        try fm.createDirectory(at: stemsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let dummyStemURL = stemsDir.appendingPathComponent("drums.m4a")
        let sentinelStemData = Data("sentinel-stem-bytes".utf8)
        try sentinelStemData.write(to: dummyStemURL)
        let stemModBefore = try fm.attributesOfItem(atPath: dummyStemURL.path)[.modificationDate] as? Date

        let sec1 = SongSection(name: "Intro", startTime: 0.0, duration: 8.0, startMeasure: 1, measureCount: 4)
        let existingDiskArr = SavedArrangement(name: "Existing Library Arr", sections: [sec1])
        let meta = SongPackageMetadata(
            id: UUID(),
            title: "Async Arrangement Song",
            artist: "Test",
            bpm: 120.0,
            originalBPM: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "G",
            sections: [sec1],
            defaultSections: [sec1],
            savedArrangements: [existingDiskArr],
            tracks: []
        )
        let encodedMeta = try JSONEncoder().encode(meta)
        try encodedMeta.write(to: pkgURL.appendingPathComponent("song.json"))

        var song = Song(id: meta.id, title: meta.title, artist: meta.artist, bpm: 120.0, musicalKey: "G")
        song.defaultSections = [sec1]
        let newArr = SavedArrangement(name: "Camp 2026", sections: [sec1])
        song.savedArrangements = [newArr]

        // 1. preserveExistingLibraryArrangements: true keeps existingDiskArr alongside newArr
        LibraryBrowserManager.shared.persistSongArrangementsToExistingLibrariesAsync(
            song: song,
            preserveExistingLibraryArrangements: true,
            localSongsDirOverride: localSongsDir
        )
        LibraryBrowserManager.shared.flushMetadataWritesForTesting()

        let afterPreserveData = try Data(contentsOf: pkgURL.appendingPathComponent("song.json"))
        let afterPreserveMeta = try JSONDecoder().decode(SongPackageMetadata.self, from: afterPreserveData)
        let namesAfterPreserve = Set(afterPreserveMeta.savedArrangements.map(\.name))
        #expect(namesAfterPreserve == Set(["Camp 2026", "Existing Library Arr"]))
        #expect(try Data(contentsOf: dummyStemURL) == sentinelStemData)
        let stemModAfter = try fm.attributesOfItem(atPath: dummyStemURL.path)[.modificationDate] as? Date
        #expect(stemModBefore == stemModAfter)

        // 2. preserveExistingLibraryArrangements: false removes deleted arrangements from disk
        LibraryBrowserManager.shared.persistSongArrangementsToExistingLibrariesAsync(
            song: song,
            preserveExistingLibraryArrangements: false,
            localSongsDirOverride: localSongsDir
        )
        LibraryBrowserManager.shared.flushMetadataWritesForTesting()

        let afterDeleteData = try Data(contentsOf: pkgURL.appendingPathComponent("song.json"))
        let afterDeleteMeta = try JSONDecoder().decode(SongPackageMetadata.self, from: afterDeleteData)
        #expect(afterDeleteMeta.savedArrangements.map(\.name) == ["Camp 2026"])
        #expect(try Data(contentsOf: dummyStemURL) == sentinelStemData)
    }
}
