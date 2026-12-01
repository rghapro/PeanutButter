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
}
