import Foundation
import AVFoundation
import Testing
import JellyChartKit
@testable import PeanutButter

@Suite("Practice Mode Export")
struct PracticeModeExportTests {

    private func makeToneBuffer(sampleRate: Double = 44100.0, duration: Double = 1.0, freq: Double = 440.0) throws -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let frameCount = AVAudioFrameCount((duration * sampleRate).rounded())
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        if let ch = buffer.floatChannelData {
            for i in 0..<Int(frameCount) {
                let sample = Float(sin(2.0 * Double.pi * freq * Double(i) / sampleRate)) * 0.25
                ch[0][i] = sample
                ch[1][i] = sample
            }
        }
        return buffer
    }

    @Test
    func practiceManifestSchemaAndStemOrdering() throws {
        let fm = FileManager.default
        let cacheRoot = fm.temporaryDirectory.appendingPathComponent("PracticeExportTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: cacheRoot) }

        let song = Song(
            title: "All Hail King Jesus",
            artist: "Jeremy Riddle",
            bpm: 74.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "G",
            transposeSemitones: 2,
            sections: [
                SongSection(name: "Intro", startTime: 0.0, audioStartTime: 0.0, duration: 1.0),
                SongSection(name: "Verse", startTime: 1.0, audioStartTime: 2.0, duration: 1.0)
            ],
            timeSignatureChanges: [TimeSignatureChange(audioTime: 0.5, numerator: 2, denominator: 4)],
            keyChanges: [KeyChangeEvent(audioTime: 2.25, targetKey: "A")]
        )

        let drums = StemTrack(name: "Drums", role: .stem)
        drums.volume = 0.80
        drums.pan = -0.25

        let mutedKeys = StemTrack(name: "Keys", role: .stem)
        mutedKeys.volume = 0.65
        mutedKeys.pan = 0.35
        mutedKeys.isMuted = true

        let guide = StemTrack(name: "Guide", role: .guide)
        guide.volume = 0.75

        let click = StemTrack(name: "Click", role: .click)
        click.volume = 0.80

        let buf = try makeToneBuffer(sampleRate: 44100.0, duration: 3.5)
        // Deliberately pass tracks out of Click/Guide-first order
        let trackBuffers: [(track: StemTrack, buffer: AVAudioPCMBuffer)] = [
            (drums, buf),
            (guide, buf),
            (mutedKeys, buf),
            (click, buf)
        ]

        let (entry, stemURLs) = try PracticeAudioBouncer.bakeSongStems(
            song: song,
            trackBuffers: trackBuffers,
            sampleRate: 44100.0,
            cacheRootURL: cacheRoot
        )

        #expect(entry.songId == song.id)
        #expect(abs(entry.duration - 2.0) < 0.01)
        #expect(entry.originalKey == "G")
        #expect(entry.effectiveKey == "A")
        #expect(entry.stems.count == 4)

        // Click & Guide first, then remaining stems in mixer order (Drums, Keys)
        #expect(entry.stems[0].id == "click")
        #expect(entry.stems[0].isClick == true)
        #expect(entry.stems[0].isGuide == false)
        #expect(entry.stems[1].id == "guide")
        #expect(entry.stems[1].isGuide == true)
        #expect(entry.stems[2].name == "Drums")
        #expect(abs(entry.stems[2].defaultVolume - 0.80) < 0.001)
        #expect(abs(entry.stems[2].defaultPan - (-0.25)) < 0.001)
        // Muted stem is still included with its fader volume preserved
        #expect(entry.stems[3].name == "Keys")
        #expect(abs(entry.stems[3].defaultVolume - 0.65) < 0.001)

        // Mapped arrangement times: source 2.25 inside Verse (sourceStart 2.0 -> destStart 1.0) => 1.25
        #expect(entry.keyChanges.count == 1)
        #expect(abs(entry.keyChanges[0].time - 1.25) < 0.01)
        #expect(entry.keyChanges[0].effectiveKey == "B")

        #expect(entry.timeSignatureChanges.count == 1)
        #expect(abs(entry.timeSignatureChanges[0].time - 0.5) < 0.01)
        #expect(entry.timeSignatureChanges[0].numerator == 2)
        #expect(entry.timeSignatureChanges[0].denominator == 4)

        for stem in entry.stems {
            #expect(stem.fileSizeBytes > 0)
            let url = try #require(stemURLs[stem.id.lowercased()])
            #expect(fm.fileExists(atPath: url.path))
        }

        let manifest = PracticeSetManifest(
            setlistId: UUID(),
            setlistName: "Sunday 12.13.26",
            generatedAt: Date(timeIntervalSince1970: 1_765_233_600),
            songs: [entry]
        )
        let encoded = try PracticeManifestJSON.encoder.encode(manifest)
        let jsonStr = String(decoding: encoded, as: UTF8.self)
        #expect(jsonStr.contains("\"schemaVersion\" : 1"))
        let decoded = try PracticeManifestJSON.decoder.decode(PracticeSetManifest.self, from: encoded)
        #expect(decoded == manifest)
    }

    @Test
    func practiceAudioBouncerCachesByRevisionHashAndInvalidatesOnTranspose() throws {
        let fm = FileManager.default
        let cacheRoot = fm.temporaryDirectory.appendingPathComponent("PracticeCacheTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: cacheRoot) }

        var song = Song(
            title: "Goodness of God",
            bpm: 120.0,
            musicalKey: "A",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 1.0)]
        )
        let click = StemTrack(name: "Click", role: .click)
        let buf = try makeToneBuffer(sampleRate: 44100.0, duration: 1.0)

        let (entry1, urls1) = try PracticeAudioBouncer.bakeSongStems(
            song: song,
            trackBuffers: [(click, buf)],
            sampleRate: 44100.0,
            cacheRootURL: cacheRoot
        )
        let clickURL1 = try #require(urls1["click"])
        let mtime1 = try fm.attributesOfItem(atPath: clickURL1.path)[.modificationDate] as? Date

        // Second bake with identical song/tracks hits cache without rewriting
        let (entry2, urls2) = try PracticeAudioBouncer.bakeSongStems(
            song: song,
            trackBuffers: [(click, buf)],
            sampleRate: 44100.0,
            cacheRootURL: cacheRoot
        )
        let clickURL2 = try #require(urls2["click"])
        let mtime2 = try fm.attributesOfItem(atPath: clickURL2.path)[.modificationDate] as? Date
        #expect(entry1.revisionHash == entry2.revisionHash)
        #expect(clickURL1 == clickURL2)
        #expect(mtime1 == mtime2)

        // Changing transposeSemitones produces a new revisionHash and new cached file
        song.transposeSemitones = -2
        let (entry3, urls3) = try PracticeAudioBouncer.bakeSongStems(
            song: song,
            trackBuffers: [(click, buf)],
            sampleRate: 44100.0,
            cacheRootURL: cacheRoot
        )
        let clickURL3 = try #require(urls3["click"])
        #expect(entry3.revisionHash != entry1.revisionHash)
        #expect(clickURL3 != clickURL1)
        #expect(fm.fileExists(atPath: clickURL3.path))
    }

    @Test
    func writePracticeBundleCreatesStoreModeZipWithExpectedLayout() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("PracticeZipTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let cacheRoot = tempRoot.appendingPathComponent("cache", isDirectory: true)
        let song = Song(
            title: "Praise",
            bpm: 127.0,
            musicalKey: "A",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 1.0)]
        )
        let click = StemTrack(name: "Click", role: .click)
        let buf = try makeToneBuffer(sampleRate: 44100.0, duration: 1.0)
        let (entry, stemURLs) = try PracticeAudioBouncer.bakeSongStems(
            song: song,
            trackBuffers: [(click, buf)],
            sampleRate: 44100.0,
            cacheRootURL: cacheRoot
        )

        let setlist = Setlist(name: "Sunday Practice", songs: [song])
        let manifest = PracticeSetManifest(setlistId: setlist.id, setlistName: setlist.name, songs: [entry])
        let archiveURL = tempRoot.appendingPathComponent("Sunday Practice.jellypractice")

        try PracticeAudioBouncer.writePracticeBundle(
            setlist: setlist,
            manifest: manifest,
            stemURLsBySong: [song.id: stemURLs],
            to: archiveURL
        )
        #expect(fm.fileExists(atPath: archiveURL.path))

        try PlaybackFileManager.validateZipArchive(at: archiveURL)
        let songFolder = song.id.uuidString.lowercased()

        // Verify expected layout and Store mode (compression method 0)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-lv", archiveURL.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
        let listing = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(listing.contains("setlist.jellyset"))
        #expect(listing.contains("practice_manifest.json"))
        #expect(listing.contains("stems/\(songFolder)/click.m4a"))
        #expect(listing.contains("Stored"))
        #expect(!listing.contains("pdfs/"))
        #expect(!listing.contains("variant_pdfs/"))
    }

    @Test
    func revisionHashInvalidatesWhenDirectionalCueAddedOrEdited() {
        var song = Song(
            title: "Build My Life",
            bpm: 72.0,
            musicalKey: "G",
            sections: [SongSection(name: "Chorus", startTime: 0.0, duration: 8.0)]
        )
        let guide = StemTrack(name: "Guide", role: .guide)
        let hashInitial = PracticeAudioBouncer.revisionHash(for: song, tracks: [guide])

        let cueId = UUID()
        song.directionalCues.append(DirectionalCue(id: cueId, time: 4.0, label: "All In"))
        let hashWithCue = PracticeAudioBouncer.revisionHash(for: song, tracks: [guide])
        #expect(hashWithCue != hashInitial)

        song.directionalCues[0] = DirectionalCue(id: cueId, time: 4.0, label: "Softly")
        let hashEditedCue = PracticeAudioBouncer.revisionHash(for: song, tracks: [guide])
        #expect(hashEditedCue != hashWithCue)
    }

    @Test
    func writePracticeBundleIncludesSongAndVariantPDFs() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("PracticePdfZipTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let defaultPdfData = Data("%PDF-1.4 default chart".utf8)
        let pianoPdfData = Data("%PDF-1.4 piano chart".utf8)

        let defaultVariant = SongChartVariant(
            name: "Lead Sheet (PDF)",
            instrumentRole: .chordChart,
            chart: SongChart(title: "Holy Forever", artist: "Chris Tomlin", baseKey: "Bb", sourceFormat: .pdf, sections: []),
            pdfData: defaultPdfData,
            isDefault: true
        )
        let pianoVariant = SongChartVariant(
            name: "Piano (PDF)",
            instrumentRole: .piano,
            chart: SongChart(title: "Holy Forever", artist: "Chris Tomlin", baseKey: "Bb", sourceFormat: .pdf, sections: []),
            pdfData: pianoPdfData,
            isDefault: false
        )
        let chordProVariant = SongChartVariant(
            name: "ChordPro",
            instrumentRole: .acousticGuitar,
            chart: SongChart(title: "Holy Forever", artist: "Chris Tomlin", baseKey: "Bb", sourceFormat: .structured, sections: []),
            pdfData: nil,
            isDefault: false
        )

        let song = Song(
            title: "Holy Forever",
            artist: "Chris Tomlin",
            bpm: 72.0,
            musicalKey: "Bb",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 1.0)],
            chart: defaultVariant.chart,
            chartPdfData: defaultPdfData,
            chartVariants: [defaultVariant, pianoVariant, chordProVariant]
        )

        let click = StemTrack(name: "Click", role: .click)
        let buf = try makeToneBuffer(sampleRate: 44100.0, duration: 1.0)
        let cacheRoot = tempRoot.appendingPathComponent("cache", isDirectory: true)
        let (entry, stemURLs) = try PracticeAudioBouncer.bakeSongStems(
            song: song,
            trackBuffers: [(click, buf)],
            sampleRate: 44100.0,
            cacheRootURL: cacheRoot
        )

        let setlist = Setlist(name: "Sunday PDF Practice", songs: [song])
        let manifest = PracticeSetManifest(setlistId: setlist.id, setlistName: setlist.name, songs: [entry])
        let archiveURL = tempRoot.appendingPathComponent("Sunday PDF Practice.jellypractice")

        try PracticeAudioBouncer.writePracticeBundle(
            setlist: setlist,
            manifest: manifest,
            stemURLsBySong: [song.id: stemURLs],
            to: archiveURL
        )
        try PlaybackFileManager.validateZipArchive(at: archiveURL)

        let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-q", archiveURL.path, "-d", extractDir.path]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        let primaryPdfURL = extractDir.appendingPathComponent("pdfs/\(song.id.uuidString).pdf")
        let defaultVariantPdfURL = extractDir.appendingPathComponent("variant_pdfs/\(defaultVariant.id.uuidString).pdf")
        let pianoVariantPdfURL = extractDir.appendingPathComponent("variant_pdfs/\(pianoVariant.id.uuidString).pdf")
        let chordProVariantPdfURL = extractDir.appendingPathComponent("variant_pdfs/\(chordProVariant.id.uuidString).pdf")

        #expect(fm.fileExists(atPath: primaryPdfURL.path))
        #expect(try Data(contentsOf: primaryPdfURL) == defaultPdfData)
        #expect(fm.fileExists(atPath: defaultVariantPdfURL.path))
        #expect(try Data(contentsOf: defaultVariantPdfURL) == defaultPdfData)
        #expect(fm.fileExists(atPath: pianoVariantPdfURL.path))
        #expect(try Data(contentsOf: pianoVariantPdfURL) == pianoPdfData)
        #expect(!fm.fileExists(atPath: chordProVariantPdfURL.path))
    }

    @Test func testPracticeBouncerEncodesMonoAndStereoTrueVBR() throws {
        #expect(PracticeAudioBouncer.practiceAACVBRQuality == 73)

        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb_practice_vbr_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let sampleRate = 48_000.0
        let frameCount = AVAudioFrameCount(sampleRate * 1.0)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!

        let monoBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        monoBuf.frameLength = frameCount
        let stereoBuf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        stereoBuf.frameLength = frameCount

        for i in 0..<Int(frameCount) {
            let sL = 0.25 * sin(2.0 * Float.pi * 440.0 * Float(i) / Float(sampleRate))
            let sR = 0.25 * sin(2.0 * Float.pi * 660.0 * Float(i) / Float(sampleRate))
            monoBuf.floatChannelData?[0][i] = sL
            monoBuf.floatChannelData?[1][i] = sL
            stereoBuf.floatChannelData?[0][i] = sL
            stereoBuf.floatChannelData?[1][i] = sR
        }

        let song = Song(
            title: "VBR Test Song",
            artist: "Test Artist",
            bpm: 120.0,
            musicalKey: "C",
            sections: [SongSection(name: "Intro", startTime: 0.0, duration: 1.0)]
        )
        let monoTrack = StemTrack(name: "Click", role: .click)
        let stereoTrack = StemTrack(name: "Keys", role: .stem)
        let cacheRoot = tempRoot.appendingPathComponent("cache", isDirectory: true)

        let (entry, stemURLs) = try PracticeAudioBouncer.bakeSongStems(
            song: song,
            trackBuffers: [(monoTrack, monoBuf), (stereoTrack, stereoBuf)],
            sampleRate: sampleRate,
            cacheRootURL: cacheRoot
        )

        #expect(entry.stems.count == 2)
        let monoURL = try #require(stemURLs[entry.stems[0].id.lowercased()])
        let stereoURL = try #require(stemURLs[entry.stems[1].id.lowercased()])

        let monoFile = try AVAudioFile(forReading: monoURL)
        let stereoFile = try AVAudioFile(forReading: stereoURL)

        #expect(monoFile.fileFormat.channelCount == 1)
        #expect(stereoFile.fileFormat.channelCount == 2)
        #expect(monoFile.fileFormat.sampleRate == sampleRate)
        #expect(stereoFile.fileFormat.sampleRate == sampleRate)

        let monoDur = Double(monoFile.length) / monoFile.fileFormat.sampleRate
        let stereoDur = Double(stereoFile.length) / stereoFile.fileFormat.sampleRate
        #expect(abs(monoDur - stereoDur) < 0.02)
        #expect(abs(monoDur - 1.0) < 0.05)
    }
}
