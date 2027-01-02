import Foundation
import AVFoundation
import Accelerate
import AppKit
import Darwin
import ObjectiveC
import zlib
import JellyChartKit

/// File fingerprint recording that an uncompressed Float32 `AVAudioPCMBuffer` in RAM
/// was decoded directly from a specific lossless audio file on disk.
public struct LosslessBufferProvenance: Equatable, Sendable {
    public let standardizedSourcePath: String
    public let fileSize: UInt64
    public let modTime: TimeInterval

    public init(standardizedSourcePath: String, fileSize: UInt64, modTime: TimeInterval) {
        self.standardizedSourcePath = standardizedSourcePath
        self.fileSize = fileSize
        self.modTime = modTime
    }
}

private final class LosslessBufferProvenanceBox: NSObject {
    let provenance: LosslessBufferProvenance
    init(_ provenance: LosslessBufferProvenance) {
        self.provenance = provenance
    }
}

private var losslessBufferProvenanceAssocKey: UInt8 = 0

/// Serialized track metadata inside a .pbsong or .pbsession package
public struct TrackFileMetadata: Codable, Sendable {
    public var id: UUID
    public var name: String
    public var role: TrackRole
    public var relativeAudioPath: String
    public var volume: Float
    public var pan: Float
    public var isMuted: Bool
    public var isSoloed: Bool
    public var isSoloSafe: Bool
    public var isIncluded: Bool
    public var routing: OutputRoutingOption
    public var assignedBusName: String
    public var includeInWaveform: Bool
    public var duration: TimeInterval?
    public var waveformPeaksData: Data?
    public var relativeTransposedAudioPath: String?
    public var transposedSemitones: Int?
    public var sourceFilePath: String?
    
    public init(
        id: UUID = UUID(),
        name: String,
        role: TrackRole,
        relativeAudioPath: String,
        volume: Float = 0.80,
        pan: Float = 0.0,
        isMuted: Bool = false,
        isSoloed: Bool = false,
        isSoloSafe: Bool = false,
        isIncluded: Bool = true,
        routing: OutputRoutingOption = .mainOut,
        assignedBusName: String = "Tracks",
        includeInWaveform: Bool = true,
        duration: TimeInterval? = nil,
        waveformPeaksData: Data? = nil,
        relativeTransposedAudioPath: String? = nil,
        transposedSemitones: Int? = nil,
        sourceFilePath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.relativeAudioPath = relativeAudioPath
        self.volume = volume
        self.pan = pan
        self.isMuted = isMuted
        self.isSoloed = isSoloed
        self.isSoloSafe = isSoloSafe
        self.isIncluded = isIncluded
        self.routing = routing
        self.assignedBusName = assignedBusName
        self.includeInWaveform = includeInWaveform
        self.duration = duration
        self.waveformPeaksData = waveformPeaksData
        self.relativeTransposedAudioPath = relativeTransposedAudioPath
        self.transposedSemitones = transposedSemitones
        self.sourceFilePath = sourceFilePath
    }
    
    enum CodingKeys: String, CodingKey {
        case id, name, role, relativeAudioPath, volume, pan, isMuted, isSoloed
        case isSoloSafe, isIncluded, routing, assignedBusName, includeInWaveform, duration
        case waveformPeaksData, relativeTransposedAudioPath, transposedSemitones
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.role = try container.decode(TrackRole.self, forKey: .role)
        self.relativeAudioPath = (try container.decodeIfPresent(String.self, forKey: .relativeAudioPath)) ?? ""
        self.volume = (try container.decodeIfPresent(Float.self, forKey: .volume)) ?? 0.80
        self.pan = (try container.decodeIfPresent(Float.self, forKey: .pan)) ?? 0.0
        self.isMuted = (try container.decodeIfPresent(Bool.self, forKey: .isMuted)) ?? false
        self.isSoloed = (try container.decodeIfPresent(Bool.self, forKey: .isSoloed)) ?? false
        self.isSoloSafe = (try container.decodeIfPresent(Bool.self, forKey: .isSoloSafe)) ?? false
        self.isIncluded = (try container.decodeIfPresent(Bool.self, forKey: .isIncluded)) ?? true
        self.routing = (try container.decodeIfPresent(OutputRoutingOption.self, forKey: .routing)) ?? .mainOut
        self.assignedBusName = (try container.decodeIfPresent(String.self, forKey: .assignedBusName)) ?? "Tracks"
        self.includeInWaveform = (try container.decodeIfPresent(Bool.self, forKey: .includeInWaveform)) ?? true
        self.duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration)
        self.waveformPeaksData = try container.decodeIfPresent(Data.self, forKey: .waveformPeaksData)
        self.relativeTransposedAudioPath = try container.decodeIfPresent(String.self, forKey: .relativeTransposedAudioPath)
        self.transposedSemitones = try container.decodeIfPresent(Int.self, forKey: .transposedSemitones)
    }
    
    public static func encodePeaks(_ peaks: [Float]) -> Data? {
        guard !peaks.isEmpty else { return nil }
        return peaks.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return nil }
            return Data(bytes: base, count: ptr.count * MemoryLayout<Float>.size)
        }
    }
    
    public static func decodePeaks(_ data: Data?) -> [Float] {
        guard let data = data, data.count >= MemoryLayout<Float>.size else { return [] }
        let count = data.count / MemoryLayout<Float>.size
        var result = [Float](repeating: 0.0, count: count)
        _ = result.withUnsafeMutableBytes { dst in
            data.copyBytes(to: dst)
        }
        return result
    }
}

/// Lightweight metadata for a single chart variant stored under `charts/<variantId>.*` in `.pbsong` / `.pbsession`.
public struct SongChartVariantMetadata: Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    public var instrumentRole: ChartInstrumentRole
    public var sourceFormat: ChartSourceFormat
    public var isDefault: Bool
    public var musicXmlFilename: String?
    public var partNames: [String]
    public var revisionHash: String
    public var hasPdf: Bool
    public var hasMusicXml: Bool

    public init(
        id: UUID,
        name: String,
        instrumentRole: ChartInstrumentRole = .chordChart,
        sourceFormat: ChartSourceFormat = .structured,
        isDefault: Bool = false,
        musicXmlFilename: String? = nil,
        partNames: [String] = [],
        revisionHash: String = "",
        hasPdf: Bool = false,
        hasMusicXml: Bool = false
    ) {
        self.id = id
        self.name = name
        self.instrumentRole = instrumentRole
        self.sourceFormat = sourceFormat
        self.isDefault = isDefault
        self.musicXmlFilename = musicXmlFilename
        self.partNames = partNames
        self.revisionHash = revisionHash
        self.hasPdf = hasPdf
        self.hasMusicXml = hasMusicXml
    }
}

/// Metadata specification for a standalone song package (.pbsong or .multitrack)
public struct SongPackageMetadata: Codable, Sendable {
    public var version: Int = 3
    public var id: UUID
    public var title: String
    public var artist: String
    public var bpm: Double
    public var originalBPM: Double
    public var timeSignatureNumerator: Int
    public var timeSignatureDenominator: Int
    public var musicalKey: String
    public var transposeSemitones: Int = 0
    public var effectiveMusicalKey: String {
        let trimmed = musicalKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "—" {
            return transposeSemitones == 0 ? "C" : MusicalKeyHelper.transposedKey(originalKey: "C", semitones: transposeSemitones)
        }
        guard transposeSemitones != 0 else { return trimmed }
        return MusicalKeyHelper.transposedKey(originalKey: trimmed, semitones: transposeSemitones)
    }
    public var preserveVocalFormants: Bool = true
    public var sections: [SongSection]
    public var defaultSections: [SongSection] = []
    public var savedArrangements: [SavedArrangement] = []
    public var activeArrangementId: UUID? = nil
    public var tracks: [TrackFileMetadata]
    public var beatGrid: [BeatGridMarker] = []
    public var timeSignatureChanges: [TimeSignatureChange] = []
    public var tempoEvents: [TempoChangeEvent] = []
    public var keyChanges: [KeyChangeEvent] = []
    public var midiCues: [MIDICue] = []
    public var directionalCues: [DirectionalCue] = []
    public var automationPoints: [AutomationPoint] = []
    public var smpteCue: SMPTECue? = nil
    public var defaultMidiCues: [MIDICue]? = nil
    public var defaultDirectionalCues: [DirectionalCue]? = nil
    public var defaultAutomationPoints: [AutomationPoint]? = nil
    public var defaultSmpteCue: SMPTECue? = nil
    public var proPresenterPlaylist: Int? = nil
    public var proPresenterPlaylistItem: Int? = nil
    public var transitionType: SongTransitionType = .cueNextSong
    public var continuePad: Bool = false
    public var continueClick: Bool = false
    public var autoLinkDelaySeconds: TimeInterval = 0.0
    public var autoLinkDelayMeasures: Int = 2
    public var continuePadKeySource: TransitionTargetSource = .nextSong
    public var autoLinkClickTempoSource: TransitionTargetSource = .currentSong
    public var cueNextSongSection: Bool = false
    public var announceSongEnabled: Bool = false
    public var endFadeOutEnabled: Bool = false
    public var fadeEndSectionEnabled: Bool = false
    public var startPadWithSong: Bool = false
    public var padPresetId: String? = nil
    public var padIntroOutroOnly: Bool = false
    public var artworkData: Data? = nil
    public var compositeWaveformPreviewData: Data? = nil

    public static func encodeCompositePreview(_ peaks: [Float]) -> Data? {
        guard !peaks.isEmpty else { return nil }
        let targetCount = min(4000, peaks.count)
        var bytes = [UInt8](repeating: 0, count: targetCount)
        let denom = max(1, targetCount - 1)
        for i in 0..<targetCount {
            let srcIdx = (peaks.count == targetCount) ? i : (i * (peaks.count - 1)) / denom
            let v = max(0.0, min(1.0, peaks[srcIdx]))
            bytes[i] = UInt8((v * 255.0).rounded())
        }
        return Data(bytes)
    }

    public static func encodeCompositePreview(from tracks: [StemTrack], peaksByTrackId: [UUID: [Float]]) -> Data? {
        let tracksWithPeaks: [(track: StemTrack, peaks: [Float])] = tracks.compactMap { track in
            guard track.includeInWaveform else { return nil }
            let p = peaksByTrackId[track.id] ?? track.waveformPeaks
            return p.isEmpty ? nil : (track, p)
        }
        guard !tracksWithPeaks.isEmpty else { return nil }
        let targetCount = 4000
        let masterDuration = tracksWithPeaks.map { $0.track.duration }.max() ?? 0.0
        var sum = [Float](repeating: 0.0, count: targetCount)
        let denom = Double(max(1, targetCount - 1))

        for (track, peaks) in tracksWithPeaks {
            let maxPeakIndex = peaks.count - 1
            let durationRatio: Double = {
                guard masterDuration > 0.01 else { return 1.0 }
                let stemDuration = track.duration > 0.01 ? track.duration : masterDuration
                return masterDuration / stemDuration
            }()
            for i in 0..<targetCount {
                let songProgress = Double(i) / denom
                let stemProgress = songProgress * durationRatio
                if stemProgress <= 1.0 {
                    let srcIdx = min(maxPeakIndex, max(0, Int(round(stemProgress * Double(maxPeakIndex)))))
                    sum[i] += max(0.0, peaks[srcIdx])
                }
            }
        }
        let maxVal = sum.max() ?? 0.0
        guard maxVal > 0.0001 else { return nil }
        var bytes = [UInt8](repeating: 0, count: targetCount)
        for i in 0..<targetCount {
            let v: Float
            if maxVal > 0.01 {
                v = min(1.0, pow(sum[i] / maxVal, 0.72))
            } else {
                v = min(1.0, sum[i])
            }
            bytes[i] = UInt8((max(0.0, v) * 255.0).rounded())
        }
        return Data(bytes)
    }

    public static func decodeCompositePreview(_ data: Data?) -> [Float] {
        guard let data, !data.isEmpty else { return [] }
        return data.map { Float($0) / 255.0 }
    }
    
    // Click & Guide settings
    public var clickSource: ClickSource? = nil
    public var guideSource: GuideSource? = nil
    public var guideVoice: GuideVoice? = nil
    public var guideFallbackVoice: GuideVoice? = nil
    public var clickSound: ClickSoundType? = nil
    public var usesDefaultClickSound: Bool? = nil
    public var usesDefaultGuideVoice: Bool? = nil
    public var usesDefaultGuideFallback: Bool? = nil
    public var clickAccentEnabled: Bool? = nil
    public var clickQuarterEnabled: Bool? = nil
    public var clickEighthEnabled: Bool? = nil
    public var clickSixteenthEnabled: Bool? = nil
    public var clickAccentVolume: Float? = nil
    public var clickQuarterVolume: Float? = nil
    public var clickEighthVolume: Float? = nil
    public var clickSixteenthVolume: Float? = nil
    public var guideCountInEnabled: Bool? = nil
    public var speakDirectionalCuesOnUploadedGuide: Bool? = nil
    public var guideSectionsVolume: Float? = nil
    public var guideSectionsEnabled: Bool? = nil
    public var guideDirectionsVolume: Float? = nil
    public var guideDirectionsEnabled: Bool? = nil
    public var guideFallbackVolume: Float? = nil
    public var guideFallbackEnabled: Bool? = nil
    public var autoInfiniteLoop: Bool? = nil
    public var excludesClickAndGuide: Bool? = nil
    public var chart: SongChart? = nil
    public var chartPdfData: Data? = nil
    public var chartVariants: [SongChartVariantMetadata]? = nil
    public var skipInJellyCharts: Bool? = nil
    public var chartsUpdatedAt: Date? = nil
    public var playbackContentKey: String? = nil
    public var sourceSongId: UUID? = nil
    
    public init(
        version: Int = 3,
        id: UUID = UUID(),
        title: String,
        artist: String,
        bpm: Double,
        originalBPM: Double? = nil,
        timeSignatureNumerator: Int = 4,
        timeSignatureDenominator: Int = 4,
        musicalKey: String = "D",
        transposeSemitones: Int = 0,
        preserveVocalFormants: Bool = true,
        sections: [SongSection] = [],
        defaultSections: [SongSection] = [],
        savedArrangements: [SavedArrangement] = [],
        activeArrangementId: UUID? = nil,
        tracks: [TrackFileMetadata] = [],
        beatGrid: [BeatGridMarker] = [],
        timeSignatureChanges: [TimeSignatureChange] = [],
        tempoEvents: [TempoChangeEvent] = [],
        keyChanges: [KeyChangeEvent] = [],
        midiCues: [MIDICue] = [],
        directionalCues: [DirectionalCue] = [],
        automationPoints: [AutomationPoint] = [],
        smpteCue: SMPTECue? = nil,
        defaultMidiCues: [MIDICue]? = nil,
        defaultDirectionalCues: [DirectionalCue]? = nil,
        defaultAutomationPoints: [AutomationPoint]? = nil,
        defaultSmpteCue: SMPTECue? = nil,
        proPresenterPlaylist: Int? = nil,
        proPresenterPlaylistItem: Int? = nil,
        transitionType: SongTransitionType = .cueNextSong,
        continuePad: Bool = false,
        continueClick: Bool = false,
        autoLinkDelaySeconds: TimeInterval = 0.0,
        autoLinkDelayMeasures: Int = 2,
        continuePadKeySource: TransitionTargetSource? = nil,
        autoLinkClickTempoSource: TransitionTargetSource = .currentSong,
        cueNextSongSection: Bool = false,
        announceSongEnabled: Bool = false,
        endFadeOutEnabled: Bool = false,
        fadeEndSectionEnabled: Bool = false,
        startPadWithSong: Bool = false,
        padPresetId: String? = nil,
        padIntroOutroOnly: Bool = false,
        artworkData: Data? = nil,
        compositeWaveformPreviewData: Data? = nil,
        clickSource: ClickSource? = nil,
        guideSource: GuideSource? = nil,
        guideVoice: GuideVoice? = nil,
        guideFallbackVoice: GuideVoice? = nil,
        clickSound: ClickSoundType? = nil,
        usesDefaultClickSound: Bool? = nil,
        usesDefaultGuideVoice: Bool? = nil,
        usesDefaultGuideFallback: Bool? = nil,
        clickAccentEnabled: Bool? = nil,
        clickQuarterEnabled: Bool? = nil,
        clickEighthEnabled: Bool? = nil,
        clickSixteenthEnabled: Bool? = nil,
        clickAccentVolume: Float? = nil,
        clickQuarterVolume: Float? = nil,
        clickEighthVolume: Float? = nil,
        clickSixteenthVolume: Float? = nil,
        guideCountInEnabled: Bool? = nil,
        speakDirectionalCuesOnUploadedGuide: Bool? = nil,
        guideSectionsVolume: Float? = nil,
        guideSectionsEnabled: Bool? = nil,
        guideDirectionsVolume: Float? = nil,
        guideDirectionsEnabled: Bool? = nil,
        guideFallbackVolume: Float? = nil,
        guideFallbackEnabled: Bool? = nil,
        autoInfiniteLoop: Bool? = nil,
        excludesClickAndGuide: Bool? = nil,
        chart: SongChart? = nil,
        chartPdfData: Data? = nil,
        chartVariants: [SongChartVariantMetadata]? = nil,
        skipInJellyCharts: Bool? = nil,
        chartsUpdatedAt: Date? = nil,
        playbackContentKey: String? = nil,
        sourceSongId: UUID? = nil
    ) {
        self.version = version
        self.id = id
        self.title = title
        self.artist = artist
        self.bpm = bpm
        self.originalBPM = originalBPM ?? bpm
        self.timeSignatureNumerator = timeSignatureNumerator
        self.timeSignatureDenominator = timeSignatureDenominator
        self.musicalKey = musicalKey
        self.transposeSemitones = transposeSemitones
        self.preserveVocalFormants = preserveVocalFormants
        self.sections = sections
        self.defaultSections = defaultSections.isEmpty ? sections : defaultSections
        self.savedArrangements = savedArrangements
        self.activeArrangementId = activeArrangementId
        self.tracks = tracks
        self.beatGrid = beatGrid
        self.timeSignatureChanges = timeSignatureChanges
        self.tempoEvents = tempoEvents
        self.keyChanges = keyChanges
        self.midiCues = midiCues
        self.directionalCues = directionalCues
        self.automationPoints = automationPoints
        self.smpteCue = smpteCue
        self.defaultMidiCues = defaultMidiCues
        self.defaultDirectionalCues = defaultDirectionalCues
        self.defaultAutomationPoints = defaultAutomationPoints
        self.defaultSmpteCue = defaultSmpteCue
        self.proPresenterPlaylist = proPresenterPlaylist
        self.proPresenterPlaylistItem = proPresenterPlaylistItem
        self.transitionType = transitionType
        self.continuePad = continuePad
        self.continueClick = continueClick
        self.autoLinkDelaySeconds = max(0.0, autoLinkDelaySeconds)
        self.autoLinkDelayMeasures = max(1, autoLinkDelayMeasures)
        self.continuePadKeySource = continuePadKeySource ?? transitionType.defaultContinuePadKeySource
        self.autoLinkClickTempoSource = autoLinkClickTempoSource
        self.cueNextSongSection = cueNextSongSection
        self.announceSongEnabled = announceSongEnabled
        self.endFadeOutEnabled = endFadeOutEnabled
        self.fadeEndSectionEnabled = fadeEndSectionEnabled
        self.startPadWithSong = startPadWithSong
        self.padPresetId = padPresetId
        self.padIntroOutroOnly = padIntroOutroOnly
        self.artworkData = artworkData
        self.compositeWaveformPreviewData = compositeWaveformPreviewData
        self.clickSource = clickSource
        self.guideSource = guideSource
        self.guideVoice = guideVoice
        self.guideFallbackVoice = guideFallbackVoice
        self.clickSound = clickSound
        self.usesDefaultClickSound = usesDefaultClickSound
        self.usesDefaultGuideVoice = usesDefaultGuideVoice
        self.usesDefaultGuideFallback = usesDefaultGuideFallback
        self.clickAccentEnabled = clickAccentEnabled
        self.clickQuarterEnabled = clickQuarterEnabled
        self.clickEighthEnabled = clickEighthEnabled
        self.clickSixteenthEnabled = clickSixteenthEnabled
        self.clickAccentVolume = clickAccentVolume
        self.clickQuarterVolume = clickQuarterVolume
        self.clickEighthVolume = clickEighthVolume
        self.clickSixteenthVolume = clickSixteenthVolume
        self.guideCountInEnabled = guideCountInEnabled
        self.speakDirectionalCuesOnUploadedGuide = speakDirectionalCuesOnUploadedGuide
        self.guideSectionsVolume = guideSectionsVolume
        self.guideSectionsEnabled = guideSectionsEnabled
        self.guideDirectionsVolume = guideDirectionsVolume
        self.guideDirectionsEnabled = guideDirectionsEnabled
        self.guideFallbackVolume = guideFallbackVolume
        self.guideFallbackEnabled = guideFallbackEnabled
        self.autoInfiniteLoop = autoInfiniteLoop
        self.excludesClickAndGuide = excludesClickAndGuide
        self.chart = chart
        self.chartPdfData = chartPdfData
        self.chartVariants = chartVariants
        self.skipInJellyCharts = skipInJellyCharts
        self.chartsUpdatedAt = chartsUpdatedAt
        self.playbackContentKey = playbackContentKey
        self.sourceSongId = sourceSongId
    }
    
    enum CodingKeys: String, CodingKey {
        case version, id, title, artist, bpm, originalBPM, timeSignatureNumerator, timeSignatureDenominator
        case musicalKey, transposeSemitones, preserveVocalFormants, sections, defaultSections, savedArrangements, activeArrangementId, tracks
        case beatGrid, timeSignatureChanges, tempoEvents, keyChanges, midiCues, directionalCues, automationPoints, smpteCue
        case defaultMidiCues, defaultDirectionalCues, defaultAutomationPoints, defaultSmpteCue
        case proPresenterPlaylist, proPresenterPlaylistItem, transitionType, continuePad, continueClick, autoLinkDelaySeconds, autoLinkDelayMeasures, continuePadKeySource, autoLinkClickTempoSource, cueNextSongSection, announceSongEnabled, endFadeOutEnabled, fadeEndSectionEnabled, startPadWithSong, padPresetId, padIntroOutroOnly, artworkData, compositeWaveformPreviewData
        case clickSource, guideSource, guideVoice, guideFallbackVoice, clickSound, usesDefaultClickSound, usesDefaultGuideVoice, usesDefaultGuideFallback
        case clickAccentEnabled, clickQuarterEnabled, clickEighthEnabled, clickSixteenthEnabled
        case clickAccentVolume, clickQuarterVolume, clickEighthVolume, clickSixteenthVolume
        case guideCountInEnabled, speakDirectionalCuesOnUploadedGuide, guideSectionsVolume, guideSectionsEnabled, guideDirectionsVolume, guideDirectionsEnabled, guideFallbackVolume, guideFallbackEnabled, autoInfiniteLoop, excludesClickAndGuide, chart, chartPdfData, chartVariants, skipInJellyCharts, chartsUpdatedAt, playbackContentKey, sourceSongId
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.id = try container.decode(UUID.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.artist = try container.decode(String.self, forKey: .artist)
        self.bpm = try container.decode(Double.self, forKey: .bpm)
        self.originalBPM = try container.decodeIfPresent(Double.self, forKey: .originalBPM) ?? self.bpm
        self.timeSignatureNumerator = try container.decode(Int.self, forKey: .timeSignatureNumerator)
        self.timeSignatureDenominator = try container.decode(Int.self, forKey: .timeSignatureDenominator)
        self.musicalKey = try container.decode(String.self, forKey: .musicalKey)
        self.transposeSemitones = try container.decodeIfPresent(Int.self, forKey: .transposeSemitones) ?? 0
        self.preserveVocalFormants = try container.decodeIfPresent(Bool.self, forKey: .preserveVocalFormants) ?? true
        let secs = try container.decodeIfPresent([SongSection].self, forKey: .sections) ?? []
        self.sections = secs
        let defSecs = try container.decodeIfPresent([SongSection].self, forKey: .defaultSections) ?? []
        self.defaultSections = defSecs.isEmpty ? secs : defSecs
        self.savedArrangements = try container.decodeIfPresent([SavedArrangement].self, forKey: .savedArrangements) ?? []
        self.activeArrangementId = try container.decodeIfPresent(UUID.self, forKey: .activeArrangementId)
        self.tracks = try container.decodeIfPresent([TrackFileMetadata].self, forKey: .tracks) ?? []
        self.beatGrid = try container.decodeIfPresent([BeatGridMarker].self, forKey: .beatGrid) ?? []
        self.timeSignatureChanges = try container.decodeIfPresent([TimeSignatureChange].self, forKey: .timeSignatureChanges) ?? []
        self.tempoEvents = try container.decodeIfPresent([TempoChangeEvent].self, forKey: .tempoEvents) ?? []
        self.keyChanges = try container.decodeIfPresent([KeyChangeEvent].self, forKey: .keyChanges) ?? []
        self.midiCues = try container.decodeIfPresent([MIDICue].self, forKey: .midiCues) ?? []
        self.directionalCues = try container.decodeIfPresent([DirectionalCue].self, forKey: .directionalCues) ?? []
        self.automationPoints = try container.decodeIfPresent([AutomationPoint].self, forKey: .automationPoints) ?? []
        self.smpteCue = try container.decodeIfPresent(SMPTECue.self, forKey: .smpteCue)
        self.defaultMidiCues = try container.decodeIfPresent([MIDICue].self, forKey: .defaultMidiCues)
        self.defaultDirectionalCues = try container.decodeIfPresent([DirectionalCue].self, forKey: .defaultDirectionalCues)
        self.defaultAutomationPoints = try container.decodeIfPresent([AutomationPoint].self, forKey: .defaultAutomationPoints)
        self.defaultSmpteCue = try container.decodeIfPresent(SMPTECue.self, forKey: .defaultSmpteCue)
        self.proPresenterPlaylist = try container.decodeIfPresent(Int.self, forKey: .proPresenterPlaylist)
        self.proPresenterPlaylistItem = try container.decodeIfPresent(Int.self, forKey: .proPresenterPlaylistItem)
        self.transitionType = try container.decodeIfPresent(SongTransitionType.self, forKey: .transitionType) ?? .cueNextSong
        self.continuePad = try container.decodeIfPresent(Bool.self, forKey: .continuePad) ?? false
        self.continueClick = try container.decodeIfPresent(Bool.self, forKey: .continueClick) ?? false
        self.autoLinkDelaySeconds = max(0.0, try container.decodeIfPresent(TimeInterval.self, forKey: .autoLinkDelaySeconds) ?? 0.0)
        self.autoLinkDelayMeasures = max(1, try container.decodeIfPresent(Int.self, forKey: .autoLinkDelayMeasures) ?? 2)
        self.continuePadKeySource = try container.decodeIfPresent(TransitionTargetSource.self, forKey: .continuePadKeySource) ?? self.transitionType.defaultContinuePadKeySource
        self.autoLinkClickTempoSource = try container.decodeIfPresent(TransitionTargetSource.self, forKey: .autoLinkClickTempoSource) ?? .currentSong
        self.cueNextSongSection = try container.decodeIfPresent(Bool.self, forKey: .cueNextSongSection) ?? false
        self.announceSongEnabled = try container.decodeIfPresent(Bool.self, forKey: .announceSongEnabled) ?? false
        self.endFadeOutEnabled = try container.decodeIfPresent(Bool.self, forKey: .endFadeOutEnabled) ?? false
        self.fadeEndSectionEnabled = try container.decodeIfPresent(Bool.self, forKey: .fadeEndSectionEnabled) ?? false
        self.startPadWithSong = try container.decodeIfPresent(Bool.self, forKey: .startPadWithSong) ?? false
        self.padPresetId = try container.decodeIfPresent(String.self, forKey: .padPresetId)
        self.padIntroOutroOnly = try container.decodeIfPresent(Bool.self, forKey: .padIntroOutroOnly) ?? false
        self.artworkData = try container.decodeIfPresent(Data.self, forKey: .artworkData)
        self.compositeWaveformPreviewData = try container.decodeIfPresent(Data.self, forKey: .compositeWaveformPreviewData)
        self.clickSource = try container.decodeIfPresent(ClickSource.self, forKey: .clickSource)
        self.guideSource = try container.decodeIfPresent(GuideSource.self, forKey: .guideSource)
        self.guideVoice = try container.decodeIfPresent(GuideVoice.self, forKey: .guideVoice)
        self.guideFallbackVoice = try container.decodeIfPresent(GuideVoice.self, forKey: .guideFallbackVoice)
        self.clickSound = try container.decodeIfPresent(ClickSoundType.self, forKey: .clickSound)
        self.usesDefaultClickSound = try container.decodeIfPresent(Bool.self, forKey: .usesDefaultClickSound)
        self.usesDefaultGuideVoice = try container.decodeIfPresent(Bool.self, forKey: .usesDefaultGuideVoice)
        self.usesDefaultGuideFallback = try container.decodeIfPresent(Bool.self, forKey: .usesDefaultGuideFallback)
        self.clickAccentEnabled = try container.decodeIfPresent(Bool.self, forKey: .clickAccentEnabled)
        self.clickQuarterEnabled = try container.decodeIfPresent(Bool.self, forKey: .clickQuarterEnabled)
        self.clickEighthEnabled = try container.decodeIfPresent(Bool.self, forKey: .clickEighthEnabled)
        self.clickSixteenthEnabled = try container.decodeIfPresent(Bool.self, forKey: .clickSixteenthEnabled)
        self.clickAccentVolume = try container.decodeIfPresent(Float.self, forKey: .clickAccentVolume)
        self.clickQuarterVolume = try container.decodeIfPresent(Float.self, forKey: .clickQuarterVolume)
        self.clickEighthVolume = try container.decodeIfPresent(Float.self, forKey: .clickEighthVolume)
        self.clickSixteenthVolume = try container.decodeIfPresent(Float.self, forKey: .clickSixteenthVolume)
        self.guideCountInEnabled = try container.decodeIfPresent(Bool.self, forKey: .guideCountInEnabled)
        self.speakDirectionalCuesOnUploadedGuide = try container.decodeIfPresent(Bool.self, forKey: .speakDirectionalCuesOnUploadedGuide)
        self.guideSectionsVolume = try container.decodeIfPresent(Float.self, forKey: .guideSectionsVolume)
        self.guideSectionsEnabled = try container.decodeIfPresent(Bool.self, forKey: .guideSectionsEnabled)
        self.guideDirectionsVolume = try container.decodeIfPresent(Float.self, forKey: .guideDirectionsVolume)
        self.guideDirectionsEnabled = try container.decodeIfPresent(Bool.self, forKey: .guideDirectionsEnabled)
        self.guideFallbackVolume = try container.decodeIfPresent(Float.self, forKey: .guideFallbackVolume)
        self.guideFallbackEnabled = try container.decodeIfPresent(Bool.self, forKey: .guideFallbackEnabled)
        self.autoInfiniteLoop = try container.decodeIfPresent(Bool.self, forKey: .autoInfiniteLoop)
        self.excludesClickAndGuide = try container.decodeIfPresent(Bool.self, forKey: .excludesClickAndGuide)
        self.chart = try container.decodeIfPresent(SongChart.self, forKey: .chart)
        self.chartPdfData = try container.decodeIfPresent(Data.self, forKey: .chartPdfData)
        self.chartVariants = try container.decodeIfPresent([SongChartVariantMetadata].self, forKey: .chartVariants)
        self.skipInJellyCharts = try container.decodeIfPresent(Bool.self, forKey: .skipInJellyCharts)
        self.chartsUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .chartsUpdatedAt)
        self.playbackContentKey = try container.decodeIfPresent(String.self, forKey: .playbackContentKey)
        self.sourceSongId = try container.decodeIfPresent(UUID.self, forKey: .sourceSongId)
    }

    /// Deterministic cache key matching `Song.pitchKeyChangeSignature` for session-hydration disk-cache lookups.
    public var pitchKeyChangeSignature: String {
        Song.computePitchKeyChangeSignature(musicalKey: musicalKey, keyChanges: keyChanges)
    }
}

/// Metadata specification for a complete session package (.pbsession) containing ordered songs
public struct SessionPackageMetadata: Codable, Sendable {
    public var version: Int = 3
    public var id: UUID
    public var name: String
    public var date: Date
    public var serviceType: String?
    public var serviceTypeId: UUID? = nil
    public var serviceTime: String?
    public var serviceTimes: [String]? = nil
    public var scheduledDate: Date?
    public var currentSongIndex: Int
    public var associatedSessionPath: String?
    public var changeDescription: String?
    public var lastSavedRevisionId: UUID?
    public var lastSavedByDeviceId: String?
    public var songEntries: [SongPackageMetadata]
    
    public init(
        version: Int = 3,
        id: UUID = UUID(),
        name: String = "Sunday Morning Set",
        date: Date = Date(),
        serviceType: String? = nil,
        serviceTypeId: UUID? = nil,
        serviceTime: String? = nil,
        serviceTimes: [String]? = nil,
        scheduledDate: Date? = nil,
        currentSongIndex: Int = 0,
        associatedSessionPath: String? = nil,
        changeDescription: String? = nil,
        lastSavedRevisionId: UUID? = nil,
        lastSavedByDeviceId: String? = nil,
        songEntries: [SongPackageMetadata] = []
    ) {
        self.version = version
        self.id = id
        self.name = name
        self.date = date
        self.serviceType = serviceType
        self.serviceTypeId = serviceTypeId
        self.serviceTime = serviceTime
        self.serviceTimes = serviceTimes
        self.scheduledDate = scheduledDate
        self.currentSongIndex = currentSongIndex
        self.associatedSessionPath = associatedSessionPath
        self.changeDescription = changeDescription
        self.lastSavedRevisionId = lastSavedRevisionId
        self.lastSavedByDeviceId = lastSavedByDeviceId
        self.songEntries = songEntries
    }
}

/// Lightweight metadata patch applied in-place to a `.pbsession` package's `session.json`
/// without rewriting audio stems or renaming the package on disk.
public struct SessionMetadataUpdate: Sendable {
    public let name: String
    public let date: Date
    public let scheduledDate: Date
    public let serviceType: String?
    public let serviceTypeId: UUID?
    public let serviceTime: String?
    public let serviceTimes: [String]?
    public let changeDescription: String?
    public let revisionId: UUID
    public let authorDeviceId: String

    public init(
        name: String,
        date: Date,
        scheduledDate: Date,
        serviceType: String? = nil,
        serviceTypeId: UUID? = nil,
        serviceTime: String? = nil,
        serviceTimes: [String]? = nil,
        changeDescription: String? = nil,
        revisionId: UUID = UUID(),
        authorDeviceId: String = PlaybackFileManager.currentDeviceInstanceId
    ) {
        self.name = name
        self.date = date
        self.scheduledDate = scheduledDate
        self.serviceType = serviceType
        self.serviceTypeId = serviceTypeId
        self.serviceTime = serviceTime
        self.serviceTimes = serviceTimes
        self.changeDescription = changeDescription
        self.revisionId = revisionId
        self.authorDeviceId = authorDeviceId
    }
}

/// Security & validation errors raised while inspecting archives or package paths.
public enum ArchiveSecurityError: LocalizedError, Equatable {
    case invalidArchive
    case unsafeEntryPath(String)
    case symlinkEntry(String)
    case tooManyEntries(Int)
    case uncompressedSizeExceeded(UInt64)
    case pathTraversal(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "The archive is corrupted or not a valid zip package."
        case .unsafeEntryPath(let path):
            return "Rejected archive containing unsafe entry path: \(path)"
        case .symlinkEntry(let path):
            return "Rejected archive containing symbolic link entry: \(path)"
        case .tooManyEntries(let count):
            return "Rejected archive exceeding maximum entry limit (\(count))."
        case .uncompressedSizeExceeded(let bytes):
            return "Rejected archive exceeding maximum uncompressed size limit (\(bytes) bytes)."
        case .pathTraversal(let path):
            return "Rejected path escaping package directory: \(path)"
        }
    }
}

/// Robust, high-speed file management for saving & loading self-contained .pbsong and .pbsession packages
public final class PlaybackFileManager: @unchecked Sendable {
    public static let shared = PlaybackFileManager()

    private static let deviceInstanceDefaultsKey = "PeanutButter_DeviceInstanceID"
    private static let deviceInstanceLock = NSLock()
    private nonisolated(unsafe) static var cachedDeviceInstanceId: String?
    public nonisolated(unsafe) static var overrideDeviceInstanceIdForTesting: String?

    /// Persistent per-Mac instance identifier stored only in local UserDefaults (never synced to Cloud).
    public nonisolated static var currentDeviceInstanceId: String {
        deviceInstanceLock.lock()
        defer { deviceInstanceLock.unlock() }
        if let override = overrideDeviceInstanceIdForTesting, !override.isEmpty {
            return override
        }
        if let cached = cachedDeviceInstanceId {
            return cached
        }
        if let existing = UserDefaults.standard.string(forKey: deviceInstanceDefaultsKey), !existing.isEmpty {
            cachedDeviceInstanceId = existing
            return existing
        }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: deviceInstanceDefaultsKey)
        cachedDeviceInstanceId = generated
        return generated
    }
    
    private let cacheQueue = DispatchQueue(label: "com.peanutbutter.stemcache", qos: .utility, attributes: .concurrent)
    private let cacheLock = NSLock()
    private var inFlightCacheIds: Set<UUID> = []

    private static let losslessAudioExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "flac", "caf"]
    private let localStemSourcesLock = NSLock()
    private var localStemSourcesCache: [String: String]?
    public var localStemSourcesFileURLOverride: URL?

    private var activeLocalStemSourcesURL: URL {
        if let override = localStemSourcesFileURLOverride {
            return override
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("PeanutButter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("local_stem_sources.json")
    }

    private func loadLocalStemSourcesMapLocked() -> [String: String] {
        if let cached = localStemSourcesCache {
            return cached
        }
        let url = activeLocalStemSourcesURL
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            localStemSourcesCache = decoded
            return decoded
        }
        localStemSourcesCache = [:]
        return [:]
    }

    public func reloadLocalStemSourcesForTesting() {
        localStemSourcesLock.lock()
        localStemSourcesCache = nil
        _ = loadLocalStemSourcesMapLocked()
        localStemSourcesLock.unlock()
    }

    public func recordLocalLosslessSources(_ entries: [(UUID, URL?)]) {
        guard !entries.isEmpty else { return }
        let fm = FileManager.default
        localStemSourcesLock.lock()
        var map = loadLocalStemSourcesMapLocked()
        var changed = false
        for (trackId, candidateURL) in entries {
            guard let url = candidateURL,
                  url.isFileURL,
                  Self.losslessAudioExtensions.contains(url.pathExtension.lowercased()),
                  fm.fileExists(atPath: url.path) else {
                continue
            }
            let path = url.standardizedFileURL.path
            let key = trackId.uuidString
            if map[key] != path {
                map[key] = path
                changed = true
            }
        }
        if changed {
            localStemSourcesCache = map
            let dest = activeLocalStemSourcesURL
            if let data = try? JSONEncoder().encode(map) {
                try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: dest, options: .atomic)
            }
        }
        localStemSourcesLock.unlock()
    }

    public func lookupLocalLosslessSourceURL(for trackId: UUID) -> URL? {
        localStemSourcesLock.lock()
        let map = loadLocalStemSourcesMapLocked()
        let path = map[trackId.uuidString]
        localStemSourcesLock.unlock()
        guard let path, !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        return URL(fileURLWithPath: path)
    }
    
    public let contentTransposedCache: ContentAddressedTransposedCache
    let transposedDiskWriter = BoundedTransposedDiskWriter(maxInFlight: 2)

    public func flushPendingTransposedDiskWrites() async {
        await transposedDiskWriter.flushAll(cache: contentTransposedCache)
    }

    public var stemCacheDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("PeanutButter/StemCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public nonisolated static func contentTransposedCache(for stemCacheDir: URL) -> ContentAddressedTransposedCache {
        if stemCacheDir.standardizedFileURL == shared.stemCacheDirectory.standardizedFileURL {
            return shared.contentTransposedCache
        }
        return ContentAddressedTransposedCache(stemCacheDirectory: stemCacheDir)
    }

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("PeanutButter/StemCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.contentTransposedCache = ContentAddressedTransposedCache(stemCacheDirectory: dir)
        cleanupStaleTempDirectoriesAsync()
    }
    
    /// Cleans up any leftover temporary import/export directories in the system temp folder
    /// and stale `tmp_*` files in `StemCache`.
    private func cleanupStaleTempDirectoriesAsync() {
        let stemCacheDir = self.stemCacheDirectory
        DispatchQueue.global(qos: .background).async {
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory
            let stalePrefixes = [
                "pbsession_import_",
                "pbsession_export_",
                "pbsong_import_",
                "pbsong_export_",
                "pbstems_",
                "pb_scan_",
                "pbsession_meta_",
                "pbsong_meta_",
                "pb_copy_src_",
                "pb_meta_read_",
                "pb_stage_"
            ]
            if let items = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
                for item in items {
                    let name = item.lastPathComponent
                    if stalePrefixes.contains(where: { name.hasPrefix($0) }) {
                        try? fm.removeItem(at: item)
                    }
                }
            }
            if let cacheItems = try? fm.contentsOfDirectory(at: stemCacheDir, includingPropertiesForKeys: [.contentModificationDateKey]) {
                let cutoff = Date().addingTimeInterval(-300.0)
                for item in cacheItems where item.lastPathComponent.hasPrefix("tmp_") {
                    let mtime = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                    if mtime < cutoff {
                        try? fm.removeItem(at: item)
                    }
                }
            }
        }
    }
    
    public func cachedStemURL(for trackId: UUID) -> URL {
        stemCacheDirectory.appendingPathComponent("\(trackId.uuidString).m4a")
    }
    
    public func hasValidCachedStem(for trackId: UUID) -> Bool {
        let url = cachedStemURL(for: trackId)
        guard FileManager.default.fileExists(atPath: url.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int,
              size > 256 else {
            return false
        }
        return true
    }
    
    private static func allocateReplacementStagingDirectory(appropriateFor destinationDir: URL) throws -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: destinationDir.path) {
            try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        }
        if let replacementDir = try? fm.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: destinationDir,
            create: true
        ) {
            return replacementDir
        }
        let fallbackDir = fm.temporaryDirectory.appendingPathComponent("pb_stage_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: fallbackDir, withIntermediateDirectories: true)
        return fallbackDir
    }

    /// Commits a staged local file into `destinationURL` atomically using `FileManager.replaceItemAt`,
    /// wrapping Cloud Storage destinations in `NSFileCoordinator(.forReplacing)` so cloud sync daemons
    /// never observe partially written `.pb_tmp_*` files or split writes.
    public func coordinatedReplaceFile(stagedFileURL: URL, destinationURL: URL) throws {
        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        func performReplace(at targetURL: URL) throws {
            if fm.fileExists(atPath: targetURL.path) {
                if isSameFile(stagedFileURL, targetURL) {
                    try? fm.removeItem(at: stagedFileURL)
                    Self.stripCloudExtendedAttributes(at: targetURL)
                    return
                }
                do {
                    _ = try fm.replaceItemAt(
                        targetURL,
                        withItemAt: stagedFileURL,
                        backupItemName: nil,
                        options: [.usingNewMetadataOnly]
                    )
                    Self.stripCloudExtendedAttributes(at: targetURL)
                    return
                } catch {
                    let nsErr = error as NSError
                    let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError
                    let isCrossDevice = (nsErr.domain == NSPOSIXErrorDomain && nsErr.code == Int(EXDEV))
                        || (underlying?.domain == NSPOSIXErrorDomain && underlying?.code == Int(EXDEV))
                    guard isCrossDevice else {
                        throw error
                    }
                    try fm.removeItem(at: targetURL)
                }
            }

            do {
                try fm.moveItem(at: stagedFileURL, to: targetURL)
                Self.stripCloudExtendedAttributes(at: targetURL)
            } catch {
                let rc = Darwin.copyfile(stagedFileURL.path, targetURL.path, nil, copyfile_flags_t(COPYFILE_DATA))
                if rc != 0 {
                    try fm.copyItem(at: stagedFileURL, to: targetURL)
                }
                Self.stripCloudExtendedAttributes(at: targetURL)
                try? fm.removeItem(at: stagedFileURL)
            }
        }

        if LibraryBrowserManager.isCloudStorageURL(destinationURL) {
            var coordError: NSError?
            var innerError: Error?
            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(writingItemAt: destinationURL, options: .forReplacing, error: &coordError) { coordinatedURL in
                do {
                    try performReplace(at: coordinatedURL)
                } catch {
                    innerError = error
                }
            }
            if let coordErr = coordError {
                throw coordErr
            }
            if let inner = innerError {
                throw inner
            }
        } else {
            try performReplace(at: destinationURL)
        }
    }

    /// Commits a staged package directory atomically into `destinationURL` via `replaceItemAt`,
    /// preserving the prior package if replacement fails or runs inside a Cloud Storage folder.
    public func coordinatedReplaceDirectory(stagedDirectoryURL: URL, destinationURL: URL) throws {
        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        func performReplace(at targetURL: URL) throws {
            if fm.fileExists(atPath: targetURL.path) {
                do {
                    _ = try fm.replaceItemAt(
                        targetURL,
                        withItemAt: stagedDirectoryURL,
                        backupItemName: nil,
                        options: [.usingNewMetadataOnly]
                    )
                    return
                } catch {
                    let nsErr = error as NSError
                    let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? NSError
                    let isCrossDevice = (nsErr.domain == NSPOSIXErrorDomain && nsErr.code == Int(EXDEV))
                        || (underlying?.domain == NSPOSIXErrorDomain && underlying?.code == Int(EXDEV))
                    guard isCrossDevice else {
                        throw error
                    }
                    let backupURL = parentDir.appendingPathComponent(".pb_bak_\(UUID().uuidString)")
                    try fm.moveItem(at: targetURL, to: backupURL)
                    do {
                        try fm.moveItem(at: stagedDirectoryURL, to: targetURL)
                        try? fm.removeItem(at: backupURL)
                    } catch {
                        try? fm.moveItem(at: backupURL, to: targetURL)
                        throw error
                    }
                    return
                }
            }
            try fm.moveItem(at: stagedDirectoryURL, to: targetURL)
        }

        if LibraryBrowserManager.isCloudStorageURL(destinationURL) {
            var coordError: NSError?
            var innerError: Error?
            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(writingItemAt: destinationURL, options: .forReplacing, error: &coordError) { coordinatedURL in
                do {
                    try performReplace(at: coordinatedURL)
                } catch {
                    innerError = error
                }
            }
            if let coordErr = coordError { throw coordErr }
            if let inner = innerError { throw inner }
        } else {
            try performReplace(at: destinationURL)
        }
    }

    /// Writes `data` to an out-of-folder `itemReplacementDirectory` staging file and commits it
    /// into `destinationURL` using `coordinatedReplaceFile`.
    public func coordinatedWriteData(_ data: Data, to destinationURL: URL) throws {
        let fm = FileManager.default
        let stagingDir = try Self.allocateReplacementStagingDirectory(appropriateFor: destinationURL.deletingLastPathComponent())
        defer { try? fm.removeItem(at: stagingDir) }

        let stagedURL = stagingDir.appendingPathComponent(destinationURL.lastPathComponent)
        try data.write(to: stagedURL, options: .atomic)
        Self.stripCloudExtendedAttributes(at: stagedURL)
        try coordinatedReplaceFile(stagedFileURL: stagedURL, destinationURL: destinationURL)
    }

    public static func encodeSongPeaksSidecar(_ peaksByTrackId: [UUID: [Float]]) -> Data {
        let nonEmpty = peaksByTrackId
            .filter { !$0.value.isEmpty }
            .sorted { $0.key.uuidString < $1.key.uuidString }

        var data = Data()
        data.append(contentsOf: [0x50, 0x42, 0x50, 0x4B]) // "PBPK"

        func appendUInt32LE(_ val: UInt32) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        appendUInt32LE(1) // sidecar format version 1
        appendUInt32LE(UInt32(nonEmpty.count))

        for (trackId, peaks) in nonEmpty {
            var uuidBytes = trackId.uuid
            withUnsafeBytes(of: &uuidBytes) { data.append(contentsOf: $0) }
            appendUInt32LE(UInt32(peaks.count))
            for sample in peaks {
                appendUInt32LE(sample.bitPattern)
            }
        }
        return data
    }

    public static func decodeSongPeaksSidecar(_ data: Data) -> [UUID: [Float]] {
        guard data.count >= 12 else { return [:] }
        let base = data.startIndex
        guard data[base] == 0x50,
              data[base + 1] == 0x42,
              data[base + 2] == 0x50,
              data[base + 3] == 0x4B else {
            return [:]
        }

        let version = readUInt32LE(data, at: 4)
        guard version == 1 else { return [:] }
        let entryCount = Int(min(readUInt32LE(data, at: 8), 10_000))

        var result: [UUID: [Float]] = [:]
        result.reserveCapacity(entryCount)
        var cursor = 12

        for _ in 0..<entryCount {
            guard cursor + 20 <= data.count else { break }
            var rawUUID: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
            _ = withUnsafeMutableBytes(of: &rawUUID) { dst in
                data.copyBytes(to: dst, from: (base + cursor)..<(base + cursor + 16))
            }
            let trackId = UUID(uuid: rawUUID)
            let floatCount = Int(readUInt32LE(data, at: cursor + 16))
            cursor += 20

            guard floatCount >= 0, floatCount <= 1_000_000 else { break }
            let byteCount = floatCount * MemoryLayout<UInt32>.size
            guard cursor + byteCount <= data.count else { break }

            var peaks = [Float]()
            peaks.reserveCapacity(floatCount)
            for i in 0..<floatCount {
                let bits = readUInt32LE(data, at: cursor + i * 4)
                peaks.append(Float(bitPattern: bits))
            }
            cursor += byteCount
            if !peaks.isEmpty {
                result[trackId] = peaks
            }
        }
        return result
    }

    public static func sessionSongFolderName(for songId: UUID, usedNames: inout Set<String>, fallbackIndex: Int) -> String {
        let primary = songId.uuidString
        if !usedNames.contains(primary) {
            usedNames.insert(primary)
            return primary
        }
        let disambiguated = "\(primary)_\(fallbackIndex)"
        usedNames.insert(disambiguated)
        return disambiguated
    }

    public static func resolveSessionSongDirectory(rootFolder: URL, songId: UUID, fallbackIndex: Int) -> URL {
        let fm = FileManager.default
        let uuidDir = rootFolder.appendingPathComponent("songs/\(songId.uuidString)", isDirectory: true)
        if fm.fileExists(atPath: uuidDir.path) {
            return uuidDir
        }
        let disambigDir = rootFolder.appendingPathComponent("songs/\(songId.uuidString)_\(fallbackIndex)", isDirectory: true)
        if fm.fileExists(atPath: disambigDir.path) {
            return disambigDir
        }
        return rootFolder.appendingPathComponent("songs/song_\(fallbackIndex)", isDirectory: true)
    }

    private func writePeaksSidecarIfNeeded(_ peaksByTrackId: [UUID: [Float]], to peaksURL: URL) {
        let nonEmpty = peaksByTrackId.filter { !$0.value.isEmpty }
        let fm = FileManager.default
        if nonEmpty.isEmpty {
            if fm.fileExists(atPath: peaksURL.path) {
                try? fm.removeItem(at: peaksURL)
            }
            return
        }
        let newData = Self.encodeSongPeaksSidecar(nonEmpty)
        if fm.fileExists(atPath: peaksURL.path),
           let existing = try? Data(contentsOf: peaksURL),
           existing == newData {
            return
        }
        do {
            try coordinatedWriteData(newData, to: peaksURL)
        } catch {
            PeanutButterLog.storage.error("Failed writing peaks.bin at \(peaksURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    public func loadPeaksSidecarMap(
        from directoryURL: URL,
        triggerDownload: Bool = false,
        timeout: TimeInterval = 10.0,
        isCancelled: (() -> Bool)? = nil
    ) -> [UUID: [Float]] {
        let fm = FileManager.default
        let peaksURL = directoryURL.appendingPathComponent("peaks.bin")
        let placeholderURL = directoryURL.appendingPathComponent(".peaks.bin.icloud")
        guard fm.fileExists(atPath: peaksURL.path) || fm.fileExists(atPath: placeholderURL.path) else {
            return [:]
        }
        if !LibraryBrowserManager.checkIsDownloaded(at: peaksURL) {
            if triggerDownload {
                guard isCancelled?() != true,
                      let data = LibraryBrowserManager.coordinateReadSmallCloudFile(at: peaksURL, timeout: timeout) else {
                    return [:]
                }
                return Self.decodeSongPeaksSidecar(data)
            } else {
                return [:]
            }
        }
        guard let data = try? Data(contentsOf: peaksURL) else { return [:] }
        return Self.decodeSongPeaksSidecar(data)
    }

    /// Zero-copy APFS hardlink for purely local files, or data-only copy (staged outside synced
    /// cloud folders via `itemReplacementDirectory` and committed with `NSFileCoordinator` +
    /// `replaceItemAt`) whenever either endpoint touches Cloud Storage or carries cloud xattrs.
    public func linkOrCopyFile(from sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        if sourceURL.standardizedFileURL == destinationURL.standardizedFileURL { return }

        let srcIsCloud = LibraryBrowserManager.isCloudStorageURL(sourceURL)
        let dstIsCloud = LibraryBrowserManager.isCloudStorageURL(destinationURL)

        if !srcIsCloud && !dstIsCloud && !Self.hasCloudExtendedAttributes(at: sourceURL) && isSameFile(sourceURL, destinationURL) {
            return
        }

        if srcIsCloud && !LibraryBrowserManager.checkIsDownloaded(at: sourceURL) {
            LibraryBrowserManager.ensureCloudItemDownloaded(at: sourceURL, timeout: 120.0)
        }

        let destParent = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: destParent, withIntermediateDirectories: true)

        let stagingDir = try Self.allocateReplacementStagingDirectory(appropriateFor: destParent)
        defer { try? fm.removeItem(at: stagingDir) }
        let stagedURL = stagingDir.appendingPathComponent(destinationURL.lastPathComponent)

        if srcIsCloud || dstIsCloud || Self.hasCloudExtendedAttributes(at: sourceURL) {
            let rc = Darwin.copyfile(sourceURL.path, stagedURL.path, nil, copyfile_flags_t(COPYFILE_DATA))
            if rc != 0 {
                let data = try Data(contentsOf: sourceURL)
                try data.write(to: stagedURL, options: .atomic)
            }
            Self.stripCloudExtendedAttributes(at: stagedURL)
            try coordinatedReplaceFile(stagedFileURL: stagedURL, destinationURL: destinationURL)
            return
        }

        do {
            try fm.linkItem(at: sourceURL, to: stagedURL)
        } catch {
            let rc = Darwin.copyfile(sourceURL.path, stagedURL.path, nil, copyfile_flags_t(COPYFILE_DATA))
            if rc != 0 {
                try fm.copyItem(at: sourceURL, to: stagedURL)
                Self.stripCloudExtendedAttributes(at: stagedURL)
            }
        }
        try coordinatedReplaceFile(stagedFileURL: stagedURL, destinationURL: destinationURL)
    }

    private static func hasCloudExtendedAttributes(at url: URL) -> Bool {
        let path = url.path
        if getxattr(path, "com.google.drivefs.item-id#S", nil, 0, 0, 0) >= 0 { return true }
        if getxattr(path, "com.apple.fileprovider.before-bounce#P", nil, 0, 0, 0) >= 0 { return true }
        return false
    }

    private static func stripCloudExtendedAttributes(at url: URL) {
        let path = url.path
        _ = removexattr(path, "com.google.drivefs.item-id#S", 0)
        _ = removexattr(path, "com.apple.fileprovider.before-bounce#P", 0)
    }

    /// Checks that a stem file exists on disk, is non-empty (> 1 KB), and has not been bounced by FileProvider.
    private func hasValidStemFile(at url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return false }
        let path = url.path
        if getxattr(path, "com.apple.fileprovider.before-bounce#P", nil, 0, 0, 0) >= 0 {
            return false
        }
        if let vals = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let size = vals.fileSize {
            return size > 1024
        }
        if let attrs = try? fm.attributesOfItem(atPath: path),
           let size = attrs[.size] as? Int {
            return size > 1024
        }
        return false
    }

    private func isSameFile(_ urlA: URL, _ urlB: URL) -> Bool {
        let fm = FileManager.default
        guard let attrA = try? fm.attributesOfItem(atPath: urlA.path),
              let attrB = try? fm.attributesOfItem(atPath: urlB.path),
              let inoA = attrA[.systemFileNumber] as? NSNumber,
              let inoB = attrB[.systemFileNumber] as? NSNumber,
              let devA = attrA[.systemNumber] as? NSNumber,
              let devB = attrB[.systemNumber] as? NSNumber else {
            return false
        }
        return inoA == inoB && devA == devB
    }
    
    /// Pre-encodes a stem buffer into the persistent `.m4a` StemCache in the background so future saves/exports are instantaneous
    public func cacheStemInBackground(trackId: UUID, buffer: AVAudioPCMBuffer, sourceURL: URL? = nil) {
        if hasValidCachedStem(for: trackId) { return }
        
        cacheLock.lock()
        if inFlightCacheIds.contains(trackId) {
            cacheLock.unlock()
            return
        }
        inFlightCacheIds.insert(trackId)
        cacheLock.unlock()
        
        let targetCacheURL = cachedStemURL(for: trackId)
        if let src = sourceURL, src.pathExtension.lowercased() == "m4a", FileManager.default.fileExists(atPath: src.path) {
            try? linkOrCopyFile(from: src, to: targetCacheURL)
            cacheLock.lock()
            inFlightCacheIds.remove(trackId)
            cacheLock.unlock()
            return
        }
        
        cacheQueue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.cacheLock.lock()
                self.inFlightCacheIds.remove(trackId)
                self.cacheLock.unlock()
            }
            guard !self.hasValidCachedStem(for: trackId) else { return }
            let tempFile = self.stemCacheDirectory.appendingPathComponent("tmp_\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: tempFile) }
            do {
                try self.writeCompressedStem(buffer, to: tempFile)
                if FileManager.default.fileExists(atPath: targetCacheURL.path) {
                    try? FileManager.default.removeItem(at: targetCacheURL)
                }
                try FileManager.default.moveItem(at: tempFile, to: targetCacheURL)
            } catch {
                // Ignore background cache errors
            }
        }
    }
    
    // MARK: - Persistent Transposed & Tempo-Stretched Audio Cache
    
    public static func cacheBPMHundredths(_ bpm: Double) -> Int {
        Int((bpm * 100.0).rounded())
    }
    
    private static func keyChangeHash(_ signature: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in signature.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(format: "%016llx", hash)
    }

    public func transposedStemCacheDirectory(
        songId: UUID,
        semitones: Int,
        preserveVocalFormants: Bool = true,
        bpm: Double? = nil,
        originalBPM: Double? = nil,
        keyChangeSignature: String = ""
    ) -> URL {
        let formantTag = preserveVocalFormants ? "vf1" : "vf0"
        let tempoChanged: Bool = {
            guard let bpm = bpm, let orig = originalBPM else { return false }
            return abs(bpm - orig) > 0.005
        }()
        let enginePrefix = "rb3"
        let kcSuffix = keyChangeSignature.isEmpty ? "" : "_kc\(Self.keyChangeHash(keyChangeSignature))"
        let folderName: String
        if tempoChanged, let bpm = bpm {
            // Versioned directory isolates combined engine+key+formant+tempo caches cleanly
            folderName = "transposed_\(enginePrefix)3_\(songId.uuidString)_st\(semitones)_\(formantTag)_bpm\(Self.cacheBPMHundredths(bpm))\(kcSuffix)"
        } else {
            folderName = "transposed_\(enginePrefix)2_\(songId.uuidString)_\(semitones)_\(formantTag)\(kcSuffix)"
        }
        let dir = stemCacheDirectory.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    public func saveTransposedBuffersToDisk(
        songId: UUID,
        semitones: Int,
        preserveVocalFormants: Bool = true,
        bpm: Double? = nil,
        originalBPM: Double? = nil,
        keyChangeSignature: String = "",
        buffers: [UUID: AVAudioPCMBuffer],
        overwrite: Bool = false
    ) {
        let tempoChanged = (bpm != nil && originalBPM != nil && abs(bpm! - originalBPM!) > 0.005)
        guard semitones != 0 || tempoChanged || !keyChangeSignature.isEmpty else { return }
        let validBuffers = buffers.filter { $0.value.frameLength > 100 }
        guard !validBuffers.isEmpty else { return }
        let dir = transposedStemCacheDirectory(
            songId: songId,
            semitones: semitones,
            preserveVocalFormants: preserveVocalFormants,
            bpm: bpm,
            originalBPM: originalBPM,
            keyChangeSignature: keyChangeSignature
        )
        cacheQueue.async { [weak self] in
            guard let self = self else { return }
            let fm = FileManager.default
            for (trackId, buf) in validBuffers {
                let targetURL = dir.appendingPathComponent("\(trackId.uuidString).wav")
                if !overwrite && fm.fileExists(atPath: targetURL.path) {
                    let existingSize = (try? fm.attributesOfItem(atPath: targetURL.path)[.size] as? Int64) ?? 0
                    if existingSize > 8192 {
                        continue
                    }
                }
                let tmp = dir.appendingPathComponent("tmp_\(UUID().uuidString).wav")
                defer { try? fm.removeItem(at: tmp) }
                do {
                    try self.writeWAVBuffer(buf, to: tmp)
                    if fm.fileExists(atPath: targetURL.path) {
                        try? fm.removeItem(at: targetURL)
                    }
                    try fm.moveItem(at: tmp, to: targetURL)
                } catch {}
            }
        }
    }

    public func writeWAVBuffer(_ buffer: AVAudioPCMBuffer, to url: URL) throws {
        let floatBuffer = CompactPCMBuffer.expandToFloat32(buffer)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: floatBuffer.format.sampleRate,
            AVNumberOfChannelsKey: floatBuffer.format.channelCount,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: floatBuffer)
    }

    public func clearTransposedBuffersFromDisk(songId: UUID) {
        let fm = FileManager.default
        let root = stemCacheDirectory
        if let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            let token = "_\(songId.uuidString)"
            for item in items where item.lastPathComponent.hasPrefix("transposed_") && item.lastPathComponent.contains(token) {
                try? fm.removeItem(at: item)
            }
        }
        contentTransposedCache.detachOwners([songId], deleteUnreferenced: true)
    }

    /// Resolves the exact on-disk source URL whose audio is fed into Rubber Band for `track`
    /// (`losslessURL` / verified lossless RAM provenance when lossless is used; otherwise local `.m4a`).
    public func resolvedRenderedSourceURL(
        trackId: UUID,
        trackFileURL: URL?,
        trackSourceFileURL: URL?,
        ramBuffer: AVAudioPCMBuffer?,
        losslessURL: URL?
    ) -> URL? {
        if let wavURL = losslessURL {
            return wavURL
        }
        if let ramBuffer,
           let prov = Self.losslessProvenance(for: ramBuffer),
           FileManager.default.fileExists(atPath: prov.standardizedSourcePath) {
            return URL(fileURLWithPath: prov.standardizedSourcePath)
        }
        let fm = FileManager.default
        let cachedM4a = cachedStemURL(for: trackId)
        for candidate in [trackFileURL, cachedM4a, trackSourceFileURL].compactMap({ $0 }) {
            let target = Self.unwrappedCloudTargetURL(for: candidate)
            if fm.fileExists(atPath: target.path) {
                return target
            }
        }
        return nil
    }

    /// Builds a complete content-addressed per-stem cache descriptor off `@MainActor`.
    public func makeContentStemCacheDescriptor(
        sourceFileURL: URL,
        canonicalFormat: AVAudioFormat,
        inputFrames: Int,
        semitones: Int,
        isVocal: Bool,
        isClickOrGuide: Bool,
        preserveVocalFormants: Bool,
        tempoScale: Double,
        hasPitchKeyChanges: Bool,
        keyChangeSignature: String
    ) -> ContentAddressedTransposedCache.StemCacheDescriptor? {
        guard inputFrames > 0,
              let sha = contentTransposedCache.sha256Hex(forFileAt: sourceFileURL) else {
            return nil
        }
        let safeTempoScale = (tempoScale.isFinite && tempoScale > 0.0) ? max(0.1, min(4.0, tempoScale)) : 1.0
        let outputFrames = abs(safeTempoScale - 1.0) > 1e-6
            ? max(1, Int((Double(inputFrames) / safeTempoScale).rounded()))
            : inputFrames
        let effectiveSemitones = isClickOrGuide ? 0 : semitones
        let effectiveFormant = (!isClickOrGuide && isVocal && preserveVocalFormants && effectiveSemitones != 0)
        let effectiveKeyChangeSig = (!hasPitchKeyChanges || isClickOrGuide) ? "" : keyChangeSignature
        return ContentAddressedTransposedCache.StemCacheDescriptor(
            stemSHA256: sha,
            canonicalSampleRate: Int(canonicalFormat.sampleRate.rounded()),
            effectiveSemitones: effectiveSemitones,
            effectiveFormant: effectiveFormant,
            inputFrames: inputFrames,
            outputFrames: outputFrames,
            tempoScale: safeTempoScale,
            keyChangeSignature: effectiveKeyChangeSig
        )
    }

    /// Loads a single stem from the legacy `transposed_*_<songId>_.../<trackId>.{wav,m4a}` cache directory.
    public func loadLegacyTransposedStemFromDisk(
        songId: UUID,
        trackId: UUID,
        semitones: Int,
        preserveVocalFormants: Bool,
        bpm: Double?,
        originalBPM: Double?,
        keyChangeSignature: String,
        canonicalFormat: AVAudioFormat,
        compactInt16: Bool
    ) -> AVAudioPCMBuffer? {
        let tempoChanged = (bpm != nil && originalBPM != nil && abs(bpm! - originalBPM!) > 0.005)
        guard semitones != 0 || tempoChanged || !keyChangeSignature.isEmpty else { return nil }
        let dir = transposedStemCacheDirectory(
            songId: songId,
            semitones: semitones,
            preserveVocalFormants: preserveVocalFormants,
            bpm: bpm,
            originalBPM: originalBPM,
            keyChangeSignature: keyChangeSignature
        )
        let fm = FileManager.default
        let wavURL = dir.appendingPathComponent("\(trackId.uuidString).wav")
        let m4aURL = dir.appendingPathComponent("\(trackId.uuidString).m4a")
        let targetURL = fm.fileExists(atPath: wavURL.path) ? wavURL : m4aURL
        guard fm.fileExists(atPath: targetURL.path) else { return nil }
        guard let raw = try? readPCMBuffer(from: targetURL), raw.frameLength > 100 else {
            try? fm.removeItem(at: targetURL)
            return nil
        }
        return Self.normalizeBuffer(raw, to: canonicalFormat, compactInt16: compactInt16)
    }

    /// Runs an asynchronous low-priority unified LRU + 20 GB disk quota sweep over transposed WAV caches.
    public func scheduleTransposedCacheQuotaPrune(
        activeSetlistSongIds: Set<UUID>,
        maxAgeDays: Double = 30.0,
        maxTotalBytes: Int64 = ContentAddressedTransposedCache.defaultMaxTransposedCacheBytes
    ) {
        let stemDir = self.stemCacheDirectory
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let localSetlistsDir = appSupport.appendingPathComponent("PeanutButter/Setlists", isDirectory: true)
        let localSongsDir = appSupport.appendingPathComponent("PeanutButter/Songs", isDirectory: true)
        DispatchQueue.global(qos: .background).async {
            _ = LibraryBrowserManager.pruneStaleCloudTransposedCaches(
                stemCacheDir: stemDir,
                localSetlistsDir: localSetlistsDir,
                localSongsDir: localSongsDir,
                activeSetlistSongIds: activeSetlistSongIds,
                maxAgeDays: maxAgeDays,
                maxTotalBytes: maxTotalBytes
            )
        }
    }
    
    public func hasTransposedBuffersOnDisk(
        songId: UUID,
        semitones: Int,
        preserveVocalFormants: Bool = true,
        bpm: Double? = nil,
        originalBPM: Double? = nil,
        keyChangeSignature: String = "",
        trackIds: [UUID],
        sampleRateHz: Int? = nil
    ) -> Bool {
        let tempoChanged = (bpm != nil && originalBPM != nil && abs(bpm! - originalBPM!) > 0.005)
        guard (semitones != 0 || tempoChanged || !keyChangeSignature.isEmpty), !trackIds.isEmpty else { return false }
        // 1. O(1) content-addressed song-transform manifest check (zero synchronous file hashing)
        if let sr = sampleRateHz {
            let manifestKey = ContentAddressedTransposedCache.songTransformManifestKey(
                songId: songId,
                sampleRateHz: sr,
                semitones: semitones,
                preserveVocalFormants: preserveVocalFormants,
                bpm: bpm,
                originalBPM: originalBPM,
                keyChangeSignature: keyChangeSignature
            )
            if contentTransposedCache.hasManifestStemsOnDisk(manifestKey: manifestKey, trackIds: trackIds) {
                return true
            }
        }
        // 2. Fallback to legacy per-song transposed_* directory
        let dir = transposedStemCacheDirectory(
            songId: songId,
            semitones: semitones,
            preserveVocalFormants: preserveVocalFormants,
            bpm: bpm,
            originalBPM: originalBPM,
            keyChangeSignature: keyChangeSignature
        )
        let fm = FileManager.default
        for trackId in trackIds {
            let wavURL = dir.appendingPathComponent("\(trackId.uuidString).wav")
            let m4aURL = dir.appendingPathComponent("\(trackId.uuidString).m4a")
            if !fm.fileExists(atPath: wavURL.path) && !fm.fileExists(atPath: m4aURL.path) {
                return false
            }
        }
        return true
    }

    public func loadTransposedBuffersFromDisk(
        songId: UUID,
        semitones: Int,
        preserveVocalFormants: Bool = true,
        bpm: Double? = nil,
        originalBPM: Double? = nil,
        keyChangeSignature: String = "",
        trackIds: [UUID],
        canonicalFormat: AVAudioFormat,
        isCancelled: (() -> Bool)? = nil,
        compactInt16: Bool = false
    ) -> [UUID: AVAudioPCMBuffer]? {
        if isCancelled?() == true { return nil }
        let tempoChanged = (bpm != nil && originalBPM != nil && abs(bpm! - originalBPM!) > 0.005)
        guard (semitones != 0 || tempoChanged || !keyChangeSignature.isEmpty), !trackIds.isEmpty else { return nil }
        // 1. Check content-addressed song-transform manifest first (parallel load + ownership + 24h LRU touch)
        let srHz = Int(canonicalFormat.sampleRate.rounded())
        let manifestKey = ContentAddressedTransposedCache.songTransformManifestKey(
            songId: songId,
            sampleRateHz: srHz,
            semitones: semitones,
            preserveVocalFormants: preserveVocalFormants,
            bpm: bpm,
            originalBPM: originalBPM,
            keyChangeSignature: keyChangeSignature
        )
        if let contentLoaded = contentTransposedCache.loadManifestStems(
            manifestKey: manifestKey,
            trackIds: trackIds,
            canonicalFormat: canonicalFormat,
            compactInt16: compactInt16,
            ownerSongIds: [songId],
            isCancelled: isCancelled
        ) {
            return contentLoaded
        }
        if isCancelled?() == true { return nil }
        // 2. Fallback to legacy per-song transposed_* directory
        let dir = transposedStemCacheDirectory(
            songId: songId,
            semitones: semitones,
            preserveVocalFormants: preserveVocalFormants,
            bpm: bpm,
            originalBPM: originalBPM,
            keyChangeSignature: keyChangeSignature
        )
        let fm = FileManager.default
        let count = trackIds.count
        var resolvedURLs: [URL] = []
        resolvedURLs.reserveCapacity(count)
        for trackId in trackIds {
            if isCancelled?() == true { return nil }
            let wavURL = dir.appendingPathComponent("\(trackId.uuidString).wav")
            let m4aURL = dir.appendingPathComponent("\(trackId.uuidString).m4a")
            if fm.fileExists(atPath: wavURL.path) {
                resolvedURLs.append(wavURL)
            } else if fm.fileExists(atPath: m4aURL.path) {
                resolvedURLs.append(m4aURL)
            } else {
                return nil
            }
        }
        let box = UnsafeMutableBufferPointer<AVAudioPCMBuffer?>.allocate(capacity: count)
        box.initialize(repeating: nil)
        defer {
            box.deinitialize()
            box.deallocate()
        }
        DispatchQueue.concurrentPerform(iterations: count) { idx in
            if isCancelled?() == true { return }
            let fileURL = resolvedURLs[idx]
            guard let raw = try? self.readPCMBuffer(from: fileURL), raw.frameLength > 100 else {
                try? FileManager.default.removeItem(at: fileURL)
                return
            }
            if isCancelled?() == true { return }
            box[idx] = Self.normalizeBuffer(raw, to: canonicalFormat, compactInt16: compactInt16)
        }
        if isCancelled?() == true { return nil }
        var result: [UUID: AVAudioPCMBuffer] = [:]
        result.reserveCapacity(count)
        for idx in 0..<count {
            guard let buf = box[idx] else { return nil }
            result[trackIds[idx]] = buf
        }
        if !result.isEmpty {
            // 24h-throttled True-LRU mtime touch so rapid song switching avoids filesystem metadata churn
            let now = Date()
            let mtime = try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if mtime == nil || now.timeIntervalSince(mtime!) >= 86_400.0 {
                try? fm.setAttributes([.modificationDate: now], ofItemAtPath: dir.path)
            }
        }
        return result.isEmpty ? nil : result
    }
    
    /// Ensures a compressed `.m4a` file for `track` is written to `destinationStemURL` and cached in `StemCache`
    private func writeOrLinkStem(
        track: StemTrack,
        buffer: AVAudioPCMBuffer?,
        to destinationStemURL: URL
    ) throws {
        let fm = FileManager.default
        let cacheURL = cachedStemURL(for: track.id)
        let isTargetingCache = (destinationStemURL.standardizedFileURL == cacheURL.standardizedFileURL)
        let candidateFileURLs = [track.fileURL, track.sourceFileURL].compactMap { $0 }
        
        // 1. Fast path: already in StemCache
        if hasValidCachedStem(for: track.id) {
            if isTargetingCache { return }
            try linkOrCopyFile(from: cacheURL, to: destinationStemURL)
            return
        }
        
        // 2. Fast path: track's fileURL or sourceFileURL is already an .m4a file on disk
        for origURL in candidateFileURLs where origURL.pathExtension.lowercased() == "m4a" {
            if LibraryBrowserManager.isCloudStorageURL(origURL) && !LibraryBrowserManager.checkIsDownloaded(at: origURL) {
                LibraryBrowserManager.ensureCloudItemDownloaded(at: origURL, timeout: 120.0)
            }
            if fm.fileExists(atPath: origURL.path) {
                if isTargetingCache {
                    try fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)
                    try linkOrCopyFile(from: origURL, to: cacheURL)
                } else {
                    try? fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)
                    try? linkOrCopyFile(from: origURL, to: cacheURL)
                    try linkOrCopyFile(from: origURL, to: destinationStemURL)
                }
                return
            }
        }
        
        // 3. Encode from RAM buffer into the target staging directory, then populate StemCache best-effort
        if let buf = buffer, buf.frameLength > 100 {
            let destDir = destinationStemURL.deletingLastPathComponent()
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            let tmpDestURL = destDir.appendingPathComponent(".enc_\(UUID().uuidString).m4a")
            defer { try? fm.removeItem(at: tmpDestURL) }
            try writeCompressedStem(buf, to: tmpDestURL)
            try linkOrCopyFile(from: tmpDestURL, to: destinationStemURL)
            if !isTargetingCache && !hasValidCachedStem(for: track.id) {
                try? fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)
                try? linkOrCopyFile(from: destinationStemURL, to: cacheURL)
            }
            return
        }
        
        // 4. Fallback: read from original non-M4A fileURL or sourceFileURL, encode to M4A in target staging directory
        for origURL in candidateFileURLs {
            if LibraryBrowserManager.isCloudStorageURL(origURL) && !LibraryBrowserManager.checkIsDownloaded(at: origURL) {
                LibraryBrowserManager.ensureCloudItemDownloaded(at: origURL, timeout: 120.0)
            }
            guard fm.fileExists(atPath: origURL.path) else { continue }
            if let fileBuf = try? readPCMBuffer(from: origURL), fileBuf.frameLength > 10 {
                let destDir = destinationStemURL.deletingLastPathComponent()
                try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
                let tmpDestURL = destDir.appendingPathComponent(".enc_\(UUID().uuidString).m4a")
                defer { try? fm.removeItem(at: tmpDestURL) }
                try writeCompressedStem(fileBuf, to: tmpDestURL)
                try linkOrCopyFile(from: tmpDestURL, to: destinationStemURL)
                if !isTargetingCache && !hasValidCachedStem(for: track.id) {
                    try? fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)
                    try? linkOrCopyFile(from: destinationStemURL, to: cacheURL)
                }
                return
            } else {
                try linkOrCopyFile(from: origURL, to: destinationStemURL)
                return
            }
        }

        if !fm.fileExists(atPath: destinationStemURL.path) {
            throw NSError(
                domain: "PlaybackFileManager",
                code: -10,
                userInfo: [NSLocalizedDescriptionKey: "Missing audio source for track \(track.name) (\(track.id))"]
            )
        }
    }
    
    // MARK: - BYOC Cloud Stem & Incremental Package Helpers

    public struct CloudStemPackManifest: Codable, Sendable {
        public let songId: UUID
        public var byId: [String: String]
        public var byName: [String: String]
    }

    private let cloudPackLockMapMutex = NSLock()
    private var cloudPackLocksBySong: [UUID: NSLock] = [:]

    private func lockForCloudPack(songId: UUID) -> NSLock {
        cloudPackLockMapMutex.lock()
        defer { cloudPackLockMapMutex.unlock() }
        if let existing = cloudPackLocksBySong[songId] {
            return existing
        }
        let created = NSLock()
        cloudPackLocksBySong[songId] = created
        return created
    }

    private func cloudStemRelativePath(songId: UUID, trackId: UUID) -> String {
        "cloudstems/\(songId.uuidString)/\(trackId.uuidString).m4a"
    }

    private func resolveCloudStemDestination(cloudStemsDir: URL, songId: UUID, trackId: UUID) -> URL {
        cloudStemsDir
            .appendingPathComponent(songId.uuidString, isDirectory: true)
            .appendingPathComponent("\(trackId.uuidString).m4a")
    }

    public func resolveCloudStemPackURL(cloudStemsDir: URL, songId: UUID) -> URL {
        cloudStemsDir.appendingPathComponent("\(songId.uuidString).pbstems")
    }

    public func resolveCloudStemPackManifestURL(cloudStemsDir: URL, songId: UUID) -> URL {
        cloudStemsDir.appendingPathComponent("\(songId.uuidString).tracks.json")
    }

    /// Normalizes a `.<name>.icloud` placeholder URL back to the real target URL `<name>`.
    public static func unwrappedCloudTargetURL(for url: URL) -> URL {
        let name = url.lastPathComponent
        if name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 {
            let start = name.index(after: name.startIndex)
            let end = name.index(name.endIndex, offsetBy: -7)
            let unwrapped = String(name[start..<end])
            if !unwrapped.isEmpty {
                return url.deletingLastPathComponent().appendingPathComponent(unwrapped)
            }
        }
        return url
    }

    /// Returns the `.<name>.icloud` placeholder URL corresponding to `url`.
    public static func cloudPlaceholderURL(for url: URL) -> URL {
        let target = unwrappedCloudTargetURL(for: url)
        return target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).icloud")
    }

    /// Returns `true` if `url` itself or its `.<name>.icloud` placeholder exists on disk.
    public static func cloudItemOrPlaceholderExists(at url: URL) -> Bool {
        let fm = FileManager.default
        let target = unwrappedCloudTargetURL(for: url)
        return fm.fileExists(atPath: target.path) || fm.fileExists(atPath: cloudPlaceholderURL(for: target).path)
    }

    /// Reads `<songId>.tracks.json` when `<songId>.pbstems` (or its `.icloud` placeholder) exists.
    /// Only enforces `packSize > 1024` when the `.pbstems` file itself is materialized on disk.
    func readCloudPackManifest(cloudStemsDir: URL, songId: UUID) -> CloudStemPackManifest? {
        let fm = FileManager.default
        let packURL = resolveCloudStemPackURL(cloudStemsDir: cloudStemsDir, songId: songId)
        guard Self.cloudItemOrPlaceholderExists(at: packURL) else { return nil }
        if fm.fileExists(atPath: packURL.path),
           let packSize = (try? packURL.resourceValues(forKeys: [.fileSizeKey]).fileSize),
           packSize <= 1024 {
            return nil
        }
        let sidecarURL = resolveCloudStemPackManifestURL(cloudStemsDir: cloudStemsDir, songId: songId)
        let sidecarData: Data?
        if fm.fileExists(atPath: sidecarURL.path) && LibraryBrowserManager.checkIsDownloaded(at: sidecarURL) {
            sidecarData = try? Data(contentsOf: sidecarURL)
        } else if Self.cloudItemOrPlaceholderExists(at: sidecarURL) {
            sidecarData = LibraryBrowserManager.coordinateReadSmallCloudFile(at: sidecarURL, timeout: 6.0)
        } else {
            return nil
        }
        guard let data = sidecarData else { return nil }
        return try? JSONDecoder().decode(CloudStemPackManifest.self, from: data)
    }

    private func candidateCloudStemsRoots(for rootFolder: URL) -> [URL] {
        let inferredStemsRoot = rootFolder
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Stems", isDirectory: true)
        var roots: [URL] = []
        if let configured = LibraryBrowserManager.cloudStemsDirectoryURL {
            roots.append(configured)
        }
        let inferredStd = inferredStemsRoot.standardizedFileURL
        if !roots.contains(where: { $0.standardizedFileURL == inferredStd }) {
            roots.append(inferredStemsRoot)
        }
        return roots
    }

    private func candidatePackSongIds(for songEntry: SongPackageMetadata) -> [UUID] {
        var ids: [UUID] = [songEntry.id]
        if let srcId = songEntry.sourceSongId, !ids.contains(srcId) {
            ids.append(srcId)
        }
        for tm in songEntry.tracks where tm.relativeAudioPath.hasPrefix("cloudstems/") {
            let comps = tm.relativeAudioPath.split(separator: "/")
            if comps.count >= 3, let parsedId = UUID(uuidString: String(comps[1])), !ids.contains(parsedId) {
                ids.append(parsedId)
            }
        }
        return ids
    }

    /// Returns `true` if a `<sId>.pbstems` pack (or its `.icloud` placeholder) exists for any candidate ID.
    public func hasCloudStemPack(for songEntry: SongPackageMetadata, rootFolder: URL) -> Bool {
        let roots = candidateCloudStemsRoots(for: rootFolder)
        let ids = candidatePackSongIds(for: songEntry)
        for root in roots {
            for sId in ids {
                if Self.cloudItemOrPlaceholderExists(at: resolveCloudStemPackURL(cloudStemsDir: root, songId: sId)) {
                    return true
                }
            }
        }
        return false
    }

    public enum CloudUnpackProgress: Sendable {
        case downloading(Double?)
        case unpacking(Double)
    }

    /// Reference-counted coalescer so multiple songs sharing a single `<songId>.pbstems` pack
    /// (e.g. duplicated setlist songs) share one download/unpack and cancel only when all waiters cancel.
    private final class CloudPackCoalescer: @unchecked Sendable {
        private struct Waiter {
            let isCancelled: (() -> Bool)?
            let progressHandler: ((CloudUnpackProgress) -> Void)?
        }
        private final class Entry {
            let group = DispatchGroup()
            var waiters: [UUID: Waiter] = [:]
            var latestProgress: CloudUnpackProgress? = nil
            var result: Bool = false
        }
        private let lock = NSLock()
        private var entries: [String: Entry] = [:]

        func run(
            key: String,
            isCancelled: (() -> Bool)?,
            progressHandler: ((CloudUnpackProgress) -> Void)?,
            work: (_ isAllCancelled: @escaping () -> Bool, _ reportProgress: @escaping (CloudUnpackProgress) -> Void) -> Bool
        ) -> Bool {
            let waiterId = UUID()
            lock.lock()
            if let existing = entries[key] {
                existing.waiters[waiterId] = Waiter(isCancelled: isCancelled, progressHandler: progressHandler)
                let snapshotProgress = existing.latestProgress
                let group = existing.group
                lock.unlock()
                if let snap = snapshotProgress {
                    progressHandler?(snap)
                }
                while group.wait(timeout: .now() + 0.1) == .timedOut {
                    if isCancelled?() == true {
                        lock.lock()
                        existing.waiters.removeValue(forKey: waiterId)
                        lock.unlock()
                        return false
                    }
                }
                lock.lock()
                existing.waiters.removeValue(forKey: waiterId)
                let out = existing.result
                lock.unlock()
                return (isCancelled?() == true) ? false : out
            }

            let entry = Entry()
            entry.group.enter()
            entry.waiters[waiterId] = Waiter(isCancelled: isCancelled, progressHandler: progressHandler)
            entries[key] = entry
            lock.unlock()

            let isAllCancelled: () -> Bool = { [weak self] in
                guard let self = self else { return true }
                self.lock.lock()
                defer { self.lock.unlock() }
                if entry.waiters.isEmpty { return true }
                return entry.waiters.values.allSatisfy { $0.isCancelled?() == true }
            }

            let reportProgress: (CloudUnpackProgress) -> Void = { [weak self] state in
                guard let self = self else { return }
                self.lock.lock()
                entry.latestProgress = state
                let handlers = entry.waiters.values.compactMap { $0.progressHandler }
                self.lock.unlock()
                for handler in handlers {
                    handler(state)
                }
            }

            let ok = work(isAllCancelled, reportProgress)

            lock.lock()
            entry.result = ok
            entry.waiters.removeValue(forKey: waiterId)
            entries.removeValue(forKey: key)
            lock.unlock()
            entry.group.leave()

            return (isCancelled?() == true) ? false : ok
        }
    }
    private let cloudPackCoalescer = CloudPackCoalescer()

    /// Packs all `.m4a` stems + a `tracks.json` manifest (`byId` & `byName`) for `songId` into a single
    /// uncompressed archive (`<CloudRoot>/Stems/<songId>.pbstems`) so Google Drive / iCloud / Dropbox
    /// syncs one atomic file per song instead of 20–40 loose files.
    public func writeCloudStemPack(cloudStemsDir: URL, songId: UUID, tracks: [TrackFileMetadata]) {
        let fm = FileManager.default
        let audioTracks = tracks.filter { !$0.relativeAudioPath.isEmpty }
        guard !audioTracks.isEmpty else { return }

        let songLock = lockForCloudPack(songId: songId)
        songLock.lock()
        defer { songLock.unlock() }

        try? fm.createDirectory(at: cloudStemsDir, withIntermediateDirectories: true)
        let packURL = resolveCloudStemPackURL(cloudStemsDir: cloudStemsDir, songId: songId)
        let sidecarURL = resolveCloudStemPackManifestURL(cloudStemsDir: cloudStemsDir, songId: songId)
        let looseDir = cloudStemsDir.appendingPathComponent(songId.uuidString, isDirectory: true)

        let looseFiles = (try? fm.contentsOfDirectory(at: looseDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let hasLooseM4As = looseFiles.contains { $0.pathExtension.lowercased() == "m4a" && hasValidStemFile(at: $0) }
        if !hasLooseM4As && fm.fileExists(atPath: looseDir.path) {
            try? fm.removeItem(at: looseDir)
        }

        // Fast-path 1: if `<songId>.pbstems` (or its `.icloud` placeholder) and `<songId>.tracks.json` exist and contain all track IDs, skip repack
        let packExistsOrPlaceholder = Self.cloudItemOrPlaceholderExists(at: packURL)
        let existingSidecarManifest = readCloudPackManifest(cloudStemsDir: cloudStemsDir, songId: songId)
        if packExistsOrPlaceholder,
           var existingManifest = existingSidecarManifest,
           !hasLooseM4As {
            let allIdsPresent = audioTracks.allSatisfy { existingManifest.byId[$0.id.uuidString] != nil }
            if allIdsPresent {
                var namesChanged = false
                for tm in audioTracks {
                    if let fileName = existingManifest.byId[tm.id.uuidString] {
                        let key = tm.name.lowercased()
                        if existingManifest.byName[key] != fileName {
                            existingManifest.byName[key] = fileName
                            namesChanged = true
                        }
                    }
                }
                if namesChanged, let updatedData = try? JSONEncoder().encode(existingManifest) {
                    try? coordinatedWriteData(updatedData, to: sidecarURL)
                }
                return
            }
        }

        let stagingDir = fm.temporaryDirectory.appendingPathComponent("pbstems_stage_\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        // Seed stagingDir with any existing stems inside `<songId>.pbstems` only if any track is missing locally
        var byId: [String: String] = [:]
        var byName: [String: String] = [:]
        var existingPackManifestIds: Set<String> = Set(existingSidecarManifest?.byId.keys ?? [:].keys)

        let allTracksAvailableLocally = audioTracks.allSatisfy { tm in
            let fileName = "\(tm.id.uuidString).m4a"
            return hasValidCachedStem(for: tm.id) || hasValidStemFile(at: looseDir.appendingPathComponent(fileName))
        }

        if !allTracksAvailableLocally && packExistsOrPlaceholder {
            if !LibraryBrowserManager.checkIsDownloaded(at: packURL) {
                LibraryBrowserManager.ensureCloudItemDownloaded(at: packURL, timeout: 120.0)
            }
            guard fm.fileExists(atPath: packURL.path) else {
                PeanutButterLog.storage.error("Refusing to overwrite cloud stem pack \(packURL.lastPathComponent, privacy: .public): existing pack could not be downloaded.")
                return
            }
            do {
                try unzipArchive(archiveURL: packURL, toFolderURL: stagingDir)
            } catch {
                PeanutButterLog.storage.error("Refusing to overwrite cloud stem pack \(packURL.lastPathComponent, privacy: .public): failed to unzip existing pack (\(error.localizedDescription, privacy: .public)).")
                return
            }
            let oldManifestURL = stagingDir.appendingPathComponent("tracks.json")
            if let data = try? Data(contentsOf: oldManifestURL),
               let oldManifest = try? JSONDecoder().decode(CloudStemPackManifest.self, from: data) {
                byId = oldManifest.byId
                byName = oldManifest.byName
                existingPackManifestIds.formUnion(oldManifest.byId.keys)
            }
        }

        if hasLooseM4As {
            for lf in looseFiles where lf.pathExtension.lowercased() == "m4a" {
                let dst = stagingDir.appendingPathComponent(lf.lastPathComponent)
                if !hasValidStemFile(at: dst) && hasValidStemFile(at: lf) {
                    try? linkOrCopyFile(from: lf, to: dst)
                }
            }
        }

        // Overlay current tracks from StemCache or looseDir
        for tm in audioTracks {
            let fileName = "\(tm.id.uuidString).m4a"
            let stagedFile = stagingDir.appendingPathComponent(fileName)
            if !hasValidStemFile(at: stagedFile) {
                let cached = cachedStemURL(for: tm.id)
                let loose = looseDir.appendingPathComponent(fileName)
                if hasValidCachedStem(for: tm.id) {
                    try? linkOrCopyFile(from: cached, to: stagedFile)
                } else if hasValidStemFile(at: loose) {
                    try? linkOrCopyFile(from: loose, to: stagedFile)
                    if !hasValidCachedStem(for: tm.id) {
                        try? linkOrCopyFile(from: loose, to: cached)
                    }
                } else if let existByName = byName[tm.name.lowercased()],
                          let altStaged = Self.containedFileURL(baseDirectory: stagingDir, relativePath: existByName) {
                    if hasValidStemFile(at: altStaged) {
                        try? linkOrCopyFile(from: altStaged, to: stagedFile)
                    }
                }
            }
            if hasValidStemFile(at: stagedFile) {
                byId[tm.id.uuidString] = fileName
                byName[tm.name.lowercased()] = fileName
            }
        }

        guard !byId.isEmpty else { return }

        // Partial-overwrite guard: refuse to replace an existing cloud pack if any expected track
        // (or any previously recorded manifest track when not fully hydrated locally) is missing.
        if packExistsOrPlaceholder {
            let missingRequested = audioTracks.filter { tm in
                let stagedFile = stagingDir.appendingPathComponent("\(tm.id.uuidString).m4a")
                return !hasValidStemFile(at: stagedFile)
            }
            if !missingRequested.isEmpty {
                PeanutButterLog.storage.error("Refusing to overwrite cloud stem pack \(packURL.lastPathComponent, privacy: .public): \(missingRequested.count) expected track(s) missing from staging.")
                return
            }
            if !allTracksAvailableLocally {
                let missingPrior = existingPackManifestIds.filter { priorId in
                    guard let fileName = byId[priorId] ?? existingSidecarManifest?.byId[priorId],
                          let stagedURL = Self.containedFileURL(baseDirectory: stagingDir, relativePath: fileName) else {
                        return true
                    }
                    return !hasValidStemFile(at: stagedURL)
                }
                if !missingPrior.isEmpty {
                    PeanutButterLog.storage.error("Refusing to overwrite cloud stem pack \(packURL.lastPathComponent, privacy: .public): \(missingPrior.count) existing manifest track(s) missing from staging.")
                    return
                }
            }
        }

        let manifest = CloudStemPackManifest(songId: songId, byId: byId, byName: byName)
        guard let manifestData = try? JSONEncoder().encode(manifest) else { return }
        try? manifestData.write(to: stagingDir.appendingPathComponent("tracks.json"), options: .atomic)

        let replacementDir = try? Self.allocateReplacementStagingDirectory(appropriateFor: cloudStemsDir)
        defer {
            if let dir = replacementDir {
                try? fm.removeItem(at: dir)
            }
        }
        let tempZip = (replacementDir ?? fm.temporaryDirectory)
            .appendingPathComponent("pbstems_out_\(UUID().uuidString).pbstems")
        defer { try? fm.removeItem(at: tempZip) }

        let process = Process()
        process.currentDirectoryURL = stagingDir
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-0", "-r", "-q", tempZip.path, "."]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0, fm.fileExists(atPath: tempZip.path) else { return }

        // Commit `.pbstems` pack FIRST via coordinated atomic replacement, then commit `.tracks.json` sidecar.
        do {
            try coordinatedReplaceFile(stagedFileURL: tempZip, destinationURL: packURL)
            try coordinatedWriteData(manifestData, to: sidecarURL)
            if fm.fileExists(atPath: looseDir.path) {
                try? fm.removeItem(at: looseDir)
            }
        } catch {
            PeanutButterLog.storage.error("Failed to commit coordinated cloud stem pack \(packURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Ensures that if `songEntry` references cloud stems not yet in `StemCache`, its atomic `<songId>.pbstems`
    /// pack is downloaded and extracted directly into `StemCache` (including track-name fallback mapping).
    @discardableResult
    public func unpackCloudStemPackIfNeeded(
        for songEntry: SongPackageMetadata,
        rootFolder: URL,
        satisfiedTrackIds: Set<UUID> = [],
        isCancelled: (() -> Bool)? = nil,
        progressHandler: ((Double) -> Void)? = nil,
        stageProgressHandler: ((CloudUnpackProgress) -> Void)? = nil
    ) -> Bool {
        let fm = FileManager.default
        let missingTracks = songEntry.tracks.filter {
            !$0.relativeAudioPath.isEmpty && !hasValidCachedStem(for: $0.id) && !satisfiedTrackIds.contains($0.id)
        }
        guard !missingTracks.isEmpty else { return true }

        // Deduplicated cloud Stems root directories and candidate pack song IDs (`id`, `sourceSongId`, `cloudstems/<uuid>`)
        let stemsRoots = candidateCloudStemsRoots(for: rootFolder)
        let candidateSongIds = candidatePackSongIds(for: songEntry)

        func allMissingSatisfied() -> Bool {
            songEntry.tracks.allSatisfy {
                $0.relativeAudioPath.isEmpty || hasValidCachedStem(for: $0.id) || satisfiedTrackIds.contains($0.id)
            }
        }

        let combinedHandler: ((CloudUnpackProgress) -> Void)? = (progressHandler != nil || stageProgressHandler != nil) ? { state in
            stageProgressHandler?(state)
            if let legacy = progressHandler {
                switch state {
                case .downloading(let frac):
                    if let f = frac {
                        legacy(f * 0.85)
                    }
                case .unpacking(let frac):
                    legacy(0.85 + frac * 0.15)
                }
            }
        } : nil

        for stemsRoot in stemsRoots {
            if allMissingSatisfied() { break }
            for sId in candidateSongIds {
                if allMissingSatisfied() { break }
                if isCancelled?() == true { return false }
                let packURL = resolveCloudStemPackURL(cloudStemsDir: stemsRoot, songId: sId)
                guard Self.cloudItemOrPlaceholderExists(at: packURL) else { continue }

                let coalescedKey = "\(stemsRoot.standardizedFileURL.path)::\(sId.uuidString)"
                let unpackedOK = cloudPackCoalescer.run(
                    key: coalescedKey,
                    isCancelled: isCancelled,
                    progressHandler: combinedHandler
                ) { isAllCancelled, reportProgress in
                    // Never hold lockForCloudPack while calling NSFileCoordinator (avoids lock-order inversion)
                    let mat = LibraryBrowserManager.materializeCloudFilePinned(
                        at: packURL,
                        stallTimeout: 60.0,
                        maxTotalTimeout: 600.0,
                        openPinnedFD: true,
                        isCancelled: isAllCancelled
                    ) { dlFrac in
                        reportProgress(.downloading(dlFrac))
                    }
                    defer {
                        if let fd = mat.pinnedFD, fd >= 0 {
                            Darwin.close(fd)
                        }
                    }
                    guard mat.success else {
                        if !mat.wasCancelled, let errMsg = mat.errorMessage {
                            PeanutButterLog.storage.error("Failed to materialize cloud stem pack \(packURL.lastPathComponent, privacy: .public): \(errMsg, privacy: .public)")
                        }
                        return false
                    }
                    if isAllCancelled() { return false }

                    reportProgress(.unpacking(0.0))
                    if let fd = mat.pinnedFD, fd >= 0 {
                        do {
                            try extractCloudStemPackParallel(
                                fromFileDescriptor: fd,
                                songEntry: songEntry,
                                stemsRoot: stemsRoot,
                                songId: sId,
                                satisfiedTrackIds: satisfiedTrackIds,
                                isCancelled: isAllCancelled
                            ) { extractFrac in
                                reportProgress(.unpacking(extractFrac))
                            }
                            reportProgress(.unpacking(1.0))
                            return true
                        } catch {
                            PeanutButterLog.storage.error("Failed parallel pread extract of cloud stem pack \(packURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                            return false
                        }
                    }

                    let unpackDir = fm.temporaryDirectory.appendingPathComponent("pbstems_unpack_\(UUID().uuidString)", isDirectory: true)
                    try? fm.createDirectory(at: unpackDir, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: unpackDir) }

                    do {
                        try unzipArchive(archiveURL: packURL, toFolderURL: unpackDir)
                    } catch {
                        PeanutButterLog.storage.error("Failed to unzip cloud stem pack \(packURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                        return false
                    }
                    reportProgress(.unpacking(0.5))

                    var manifest: CloudStemPackManifest? = nil
                    let manifestURL = unpackDir.appendingPathComponent("tracks.json")
                    if let data = try? Data(contentsOf: manifestURL) {
                        manifest = try? JSONDecoder().decode(CloudStemPackManifest.self, from: data)
                    } else {
                        manifest = readCloudPackManifest(cloudStemsDir: stemsRoot, songId: sId)
                    }

                    // 1. Copy every <uuid>.m4a directly into StemCache
                    if let unpackedFiles = try? fm.contentsOfDirectory(at: unpackDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for file in unpackedFiles where file.pathExtension.lowercased() == "m4a" {
                            let baseName = file.deletingPathExtension().lastPathComponent
                            if let trackUUID = UUID(uuidString: baseName), !hasValidCachedStem(for: trackUUID) {
                                try? linkOrCopyFile(from: file, to: cachedStemURL(for: trackUUID))
                            }
                        }
                    }

                    // 2. Track-Name Fallback inside the shared pack
                    if let manifest = manifest {
                        for (idStr, matchedFileName) in manifest.byId {
                            if let tId = UUID(uuidString: idStr),
                               !hasValidCachedStem(for: tId),
                               let srcFile = Self.containedFileURL(baseDirectory: unpackDir, relativePath: matchedFileName),
                               hasValidStemFile(at: srcFile) {
                                try? linkOrCopyFile(from: srcFile, to: cachedStemURL(for: tId))
                            }
                        }
                    }
                    reportProgress(.unpacking(1.0))
                    return true
                }

                // Caller-specific track-name fallback if `songEntry` has remapped track UUIDs
                if unpackedOK, let manifest = readCloudPackManifest(cloudStemsDir: stemsRoot, songId: sId) {
                    let stillMissing = songEntry.tracks.filter { !$0.relativeAudioPath.isEmpty && !hasValidCachedStem(for: $0.id) }
                    if !stillMissing.isEmpty {
                        for tm in stillMissing {
                            if let matchedFileName = manifest.byId[tm.id.uuidString] ?? manifest.byName[tm.name.lowercased()],
                               let mappedStemId = UUID(uuidString: URL(fileURLWithPath: matchedFileName).deletingPathExtension().lastPathComponent),
                               hasValidCachedStem(for: mappedStemId) {
                                try? linkOrCopyFile(from: cachedStemURL(for: mappedStemId), to: cachedStemURL(for: tm.id))
                            }
                        }
                    }
                }
            }
        }

        return songEntry.tracks.allSatisfy { $0.relativeAudioPath.isEmpty || hasValidCachedStem(for: $0.id) || satisfiedTrackIds.contains($0.id) }
    }

    func resolvePackageStemURL(
        relativePath: String,
        rootFolder: URL,
        triggerDownload: Bool = false,
        skipCloudExistenceCheck: Bool = false
    ) -> URL? {
        guard !relativePath.isEmpty else { return nil }
        let fm = FileManager.default
        if relativePath.hasPrefix("cloudstems/") {
            let subPath = String(relativePath.dropFirst("cloudstems/".count))
            var candidates: [URL] = []
            if let configured = LibraryBrowserManager.cloudStemsDirectoryURL,
               let containedConfigured = Self.containedFileURL(baseDirectory: configured, relativePath: subPath) {
                candidates.append(containedConfigured)
            }
            // Also resolve relative to `<CloudRoot>/{Songs|Setlists}/Package` -> `<CloudRoot>/Stems`
            let inferredStemsRoot = rootFolder
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Stems", isDirectory: true)
            if let inferredStems = Self.containedFileURL(baseDirectory: inferredStemsRoot, relativePath: subPath),
               !candidates.contains(where: { $0.standardizedFileURL == inferredStems.standardizedFileURL }) {
                candidates.append(inferredStems)
            }
            guard !candidates.isEmpty else { return nil }

            // Fast non-blocking path for Stage 1 metadata loading (avoids 200+ FileProvider stat() IPC calls)
            if !triggerDownload {
                if skipCloudExistenceCheck {
                    return candidates.first
                }
                return candidates.first(where: { fm.fileExists(atPath: $0.path) }) ?? candidates.first
            }

            for candidate in candidates {
                let placeholder = candidate.deletingLastPathComponent()
                    .appendingPathComponent(".\(candidate.lastPathComponent).icloud")
                if fm.fileExists(atPath: candidate.path) || fm.fileExists(atPath: placeholder.path) {
                    if !LibraryBrowserManager.checkIsDownloaded(at: candidate) {
                        LibraryBrowserManager.ensureCloudItemDownloaded(at: candidate, timeout: 90.0)
                    }
                    if fm.fileExists(atPath: candidate.path) {
                        return candidate
                    }
                }

                // Heal FileProvider-bounced sibling (`<trackId> 2.m4a`) if Google Drive renamed a hardlinked file
                let parentDir = candidate.deletingLastPathComponent()
                let baseUUID = candidate.deletingPathExtension().lastPathComponent
                if let siblings = try? fm.contentsOfDirectory(at: parentDir, includingPropertiesForKeys: nil) {
                    if let bounced = siblings.first(where: {
                        $0.pathExtension.lowercased() == "m4a" && $0.deletingPathExtension().lastPathComponent.hasPrefix(baseUUID + " ")
                    }) {
                        if !LibraryBrowserManager.checkIsDownloaded(at: bounced) {
                            LibraryBrowserManager.ensureCloudItemDownloaded(at: bounced, timeout: 90.0)
                        }
                        try? linkOrCopyFile(from: bounced, to: candidate)
                        if fm.fileExists(atPath: candidate.path) {
                            try? fm.removeItem(at: bounced)
                            return candidate
                        }
                        return bounced
                    }
                }
            }

            // Cross-song-folder fallback: search `<CloudRoot>/Stems/*/<trackId>.m4a` only if no `.pbstems` pack exists for this song
            let subComps = subPath.split(separator: "/")
            let parsedPackId = subComps.count >= 2 ? UUID(uuidString: String(subComps[0])) : nil
            let stemsRoots = candidateCloudStemsRoots(for: rootFolder)
            let hasPack = parsedPackId.map { pId in
                stemsRoots.contains { Self.cloudItemOrPlaceholderExists(at: resolveCloudStemPackURL(cloudStemsDir: $0, songId: pId)) }
            } ?? false
            if !hasPack,
               let targetFileName = subComps.last.map(String.init),
               !targetFileName.isEmpty && targetFileName != "." && targetFileName != ".." {
                for stemsRoot in stemsRoots {
                    guard let songDirs = try? fm.contentsOfDirectory(at: stemsRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
                    for sDir in songDirs {
                        if let altCandidate = Self.containedFileURL(baseDirectory: sDir, relativePath: targetFileName),
                           fm.fileExists(atPath: altCandidate.path) {
                            if !LibraryBrowserManager.checkIsDownloaded(at: altCandidate) {
                                LibraryBrowserManager.ensureCloudItemDownloaded(at: altCandidate, timeout: 90.0)
                            }
                            return altCandidate
                        }
                    }
                }
            }

            return candidates.first
        }

        guard let localURL = Self.containedFileURL(baseDirectory: rootFolder, relativePath: relativePath) else {
            return nil
        }
        if triggerDownload && !LibraryBrowserManager.checkIsDownloaded(at: localURL) {
            LibraryBrowserManager.ensureCloudItemDownloaded(at: localURL, timeout: 90.0)
        }
        return localURL
    }

    private func writeArtworkIfNeeded(_ artworkData: Data?, to artURL: URL) {
        let fm = FileManager.default
        if let newData = artworkData {
            if fm.fileExists(atPath: artURL.path),
               let existing = try? Data(contentsOf: artURL),
               existing == newData {
                return
            }
            try? coordinatedWriteData(newData, to: artURL)
        } else if fm.fileExists(atPath: artURL.path) {
            try? fm.removeItem(at: artURL)
        }
    }

    /// Copies a `.pbsong` or `.pbsession` package between Local and Cloud libraries without decoding PCM stems into CoreAudio.
    /// When targeting Cloud, heavy `.m4a` stems are deduplicated into `<CloudRoot>/Stems/<songId>/<trackId>.m4a`;
    /// when targeting Local, stems are materialized back inside the package so local exports stay 100% self-contained.
    public func copyLibraryPackage(
        from sourceURL: URL,
        to destinationURL: URL,
        isSong: Bool,
        overrideSetlistName: String? = nil,
        progressHandler: ((Double, String) -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        LibraryBrowserManager.ensureCloudItemDownloaded(at: sourceURL)

        var srcIsDir: ObjCBool = false
        let isDirSource = fm.fileExists(atPath: sourceURL.path, isDirectory: &srcIsDir) && srcIsDir.boolValue
        let tempExtract = fm.temporaryDirectory.appendingPathComponent("pb_copy_src_\(UUID().uuidString)")
        let rootFolder: URL
        if isDirSource {
            rootFolder = sourceURL
        } else {
            try fm.createDirectory(at: tempExtract, withIntermediateDirectories: true)
            try unzipArchive(archiveURL: sourceURL, toFolderURL: tempExtract)
            rootFolder = tempExtract
        }
        defer {
            if !isDirSource {
                try? fm.removeItem(at: tempExtract)
            }
        }

        let isCloudDest = LibraryBrowserManager.isURLInCloudLibrary(destinationURL)
        let cloudStemsDir = isCloudDest ? LibraryBrowserManager.cloudStemsDirectoryURL : nil

        let stagingRoot = try Self.allocateReplacementStagingDirectory(appropriateFor: destinationURL.deletingLastPathComponent())
        let stagingDir = stagingRoot.appendingPathComponent(destinationURL.lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer {
            if fm.fileExists(atPath: stagingRoot.path) {
                try? fm.removeItem(at: stagingRoot)
            }
        }

        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        if isSong {
            let srcJSON = rootFolder.appendingPathComponent("song.json")
            var meta = try decoder.decode(SongPackageMetadata.self, from: try Data(contentsOf: srcJSON))
            let stemSongId = meta.sourceSongId ?? meta.id
            let packedCloudTrackIds: Set<String> = {
                guard let csDir = cloudStemsDir,
                      let manifest = readCloudPackManifest(cloudStemsDir: csDir, songId: stemSongId) else {
                    return []
                }
                return Set(manifest.byId.keys)
            }()
            if cloudStemsDir == nil || !meta.tracks.allSatisfy({ $0.relativeAudioPath.isEmpty || packedCloudTrackIds.contains($0.id.uuidString) || hasValidCachedStem(for: $0.id) }) {
                _ = unpackCloudStemPackIfNeeded(
                    for: meta,
                    rootFolder: rootFolder,
                    progressHandler: { frac in
                        progressHandler?(frac * 0.6, "Preparing \(meta.title)...")
                    }
                )
            }
            let srcPeaks = loadPeaksSidecarMap(from: rootFolder, triggerDownload: true)
            let srcArt = rootFolder.appendingPathComponent("artwork.png")
            if fm.fileExists(atPath: srcArt.path) {
                try? fm.copyItem(at: srcArt, to: stagingDir.appendingPathComponent("artwork.png"))
            }
            let stemsDir = stagingDir.appendingPathComponent("stems", isDirectory: true)
            if cloudStemsDir == nil {
                try fm.createDirectory(at: stemsDir, withIntermediateDirectories: true)
            }

            var updatedTracks: [TrackFileMetadata] = []
            var copiedPeaksByTrackId: [UUID: [Float]] = [:]
            for var tm in meta.tracks {
                let existingTrackPeaks = srcPeaks[tm.id] ?? TrackFileMetadata.decodePeaks(tm.waveformPeaksData)
                if !existingTrackPeaks.isEmpty {
                    copiedPeaksByTrackId[tm.id] = existingTrackPeaks
                }
                let alreadyInCloudPack = (cloudStemsDir != nil) && packedCloudTrackIds.contains(tm.id.uuidString)
                if alreadyInCloudPack {
                    tm = TrackFileMetadata(
                        id: tm.id, name: tm.name, role: tm.role,
                        relativeAudioPath: cloudStemRelativePath(songId: stemSongId, trackId: tm.id),
                        volume: tm.volume, pan: tm.pan, isMuted: tm.isMuted, isSoloed: tm.isSoloed, isSoloSafe: tm.isSoloSafe, isIncluded: tm.isIncluded,
                        routing: tm.routing, assignedBusName: tm.assignedBusName, includeInWaveform: tm.includeInWaveform,
                        duration: tm.duration, waveformPeaksData: nil,
                        relativeTransposedAudioPath: nil, transposedSemitones: tm.transposedSemitones,
                        sourceFilePath: tm.sourceFilePath
                    )
                    updatedTracks.append(tm)
                    continue
                }
                let resolvedAudioURL: URL? = {
                    if hasValidCachedStem(for: tm.id) {
                        return cachedStemURL(for: tm.id)
                    }
                    if !tm.relativeAudioPath.isEmpty,
                       let pkgAudio = resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: true),
                       fm.fileExists(atPath: pkgAudio.path) {
                        return pkgAudio
                    }
                    if let srcPath = tm.sourceFilePath {
                        let srcURL = URL(fileURLWithPath: srcPath)
                        if fm.fileExists(atPath: srcURL.path) {
                            return srcURL
                        }
                    }
                    return nil
                }()
                if let srcAudio = resolvedAudioURL, fm.fileExists(atPath: srcAudio.path) {
                    if !hasValidCachedStem(for: tm.id) && srcAudio.pathExtension.lowercased() == "m4a" {
                        try? fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)
                        try? linkOrCopyFile(from: srcAudio, to: cachedStemURL(for: tm.id))
                    }
                    if cloudStemsDir != nil {
                        if !hasValidCachedStem(for: tm.id), let buf = try? readPCMBuffer(from: srcAudio) {
                            try? fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)
                            try? writeCompressedStem(buf, to: cachedStemURL(for: tm.id))
                        }
                        tm = TrackFileMetadata(
                            id: tm.id, name: tm.name, role: tm.role,
                            relativeAudioPath: cloudStemRelativePath(songId: stemSongId, trackId: tm.id),
                            volume: tm.volume, pan: tm.pan, isMuted: tm.isMuted, isSoloed: tm.isSoloed, isSoloSafe: tm.isSoloSafe, isIncluded: tm.isIncluded,
                            routing: tm.routing, assignedBusName: tm.assignedBusName, includeInWaveform: tm.includeInWaveform,
                            duration: tm.duration, waveformPeaksData: nil,
                            relativeTransposedAudioPath: nil, transposedSemitones: tm.transposedSemitones,
                            sourceFilePath: tm.sourceFilePath
                        )
                    } else {
                        let filename = srcAudio.lastPathComponent
                        let dstStem = stemsDir.appendingPathComponent(filename)
                        try linkOrCopyFile(from: srcAudio, to: dstStem)
                        tm = TrackFileMetadata(
                            id: tm.id, name: tm.name, role: tm.role,
                            relativeAudioPath: "stems/\(filename)",
                            volume: tm.volume, pan: tm.pan, isMuted: tm.isMuted, isSoloed: tm.isSoloed, isSoloSafe: tm.isSoloSafe, isIncluded: tm.isIncluded,
                            routing: tm.routing, assignedBusName: tm.assignedBusName, includeInWaveform: tm.includeInWaveform,
                            duration: tm.duration, waveformPeaksData: nil,
                            relativeTransposedAudioPath: nil, transposedSemitones: tm.transposedSemitones,
                            sourceFilePath: tm.sourceFilePath
                        )
                    }
                } else {
                    tm.waveformPeaksData = nil
                }
                updatedTracks.append(tm)
            }

            meta.tracks = updatedTracks
            writePeaksSidecarIfNeeded(copiedPeaksByTrackId, to: stagingDir.appendingPathComponent("peaks.bin"))
            try encoder.encode(meta).write(to: stagingDir.appendingPathComponent("song.json"), options: .atomic)
            if let csDir = cloudStemsDir {
                writeCloudStemPack(cloudStemsDir: csDir, songId: stemSongId, tracks: updatedTracks)
            }
        } else {
            let srcJSON = rootFolder.appendingPathComponent("session.json")
            var meta = try decoder.decode(SessionPackageMetadata.self, from: try Data(contentsOf: srcJSON))
            let songsDir = stagingDir.appendingPathComponent("songs", isDirectory: true)
            try fm.createDirectory(at: songsDir, withIntermediateDirectories: true)

            var updatedEntries: [SongPackageMetadata] = []
            var usedDestSongFolders = Set<String>()
            let localLibraryIndex = buildLocalLibraryStemIndex()
            let totalSongs = max(1, meta.songEntries.count)
            for (songIndex, songEntry) in meta.songEntries.enumerated() {
                progressHandler?(Double(songIndex) / Double(totalSongs), "Song \(songIndex + 1)/\(totalSongs): \(songEntry.title)")
                let stemSongId = songEntry.sourceSongId ?? songEntry.id
                let packedCloudTrackIds: Set<String> = {
                    guard let csDir = cloudStemsDir,
                          let manifest = readCloudPackManifest(cloudStemsDir: csDir, songId: stemSongId) else {
                        return []
                    }
                    return Set(manifest.byId.keys)
                }()
                let localStems = resolveLocalLibraryStemURLs(for: songEntry, localLibraryIndex: localLibraryIndex)
                let satisfiedTrackIds = locallyAvailableTrackIds(for: songEntry, localLibraryIndex: localLibraryIndex)
                let allAlreadyPackedInCloud = (cloudStemsDir != nil) && songEntry.tracks.allSatisfy {
                    $0.relativeAudioPath.isEmpty || packedCloudTrackIds.contains($0.id.uuidString) || hasValidCachedStem(for: $0.id) || satisfiedTrackIds.contains($0.id)
                }
                if !allAlreadyPackedInCloud {
                    _ = unpackCloudStemPackIfNeeded(
                        for: songEntry,
                        rootFolder: rootFolder,
                        satisfiedTrackIds: satisfiedTrackIds,
                        progressHandler: { subFrac in
                            let overall = (Double(songIndex) + subFrac * 0.8) / Double(totalSongs)
                            progressHandler?(overall, "Song \(songIndex + 1)/\(totalSongs): \(songEntry.title)")
                        }
                    )
                }
                let destFolderName = Self.sessionSongFolderName(for: songEntry.id, usedNames: &usedDestSongFolders, fallbackIndex: songIndex)
                let songSubDir = songsDir.appendingPathComponent(destFolderName, isDirectory: true)
                try fm.createDirectory(at: songSubDir, withIntermediateDirectories: true)
                let srcSongDir = Self.resolveSessionSongDirectory(rootFolder: rootFolder, songId: songEntry.id, fallbackIndex: songIndex)
                let srcArt = srcSongDir.appendingPathComponent("artwork.png")
                if fm.fileExists(atPath: srcArt.path) {
                    try? fm.copyItem(at: srcArt, to: songSubDir.appendingPathComponent("artwork.png"))
                }
                let srcPeaks = loadPeaksSidecarMap(from: srcSongDir, triggerDownload: true)
                let stemsSubDir = songSubDir.appendingPathComponent("stems", isDirectory: true)
                if cloudStemsDir == nil {
                    try fm.createDirectory(at: stemsSubDir, withIntermediateDirectories: true)
                }

                var updatedTracks: [TrackFileMetadata] = []
                var copiedPeaksByTrackId: [UUID: [Float]] = [:]
                for tm in songEntry.tracks {
                    let existingTrackPeaks = srcPeaks[tm.id] ?? TrackFileMetadata.decodePeaks(tm.waveformPeaksData)
                    if !existingTrackPeaks.isEmpty {
                        copiedPeaksByTrackId[tm.id] = existingTrackPeaks
                    }
                    let alreadyInCloudPack = (cloudStemsDir != nil) && packedCloudTrackIds.contains(tm.id.uuidString)
                    if alreadyInCloudPack {
                        updatedTracks.append(TrackFileMetadata(
                            id: tm.id, name: tm.name, role: tm.role,
                            relativeAudioPath: cloudStemRelativePath(songId: stemSongId, trackId: tm.id),
                            volume: tm.volume, pan: tm.pan, isMuted: tm.isMuted, isSoloed: tm.isSoloed, isSoloSafe: tm.isSoloSafe, isIncluded: tm.isIncluded,
                            routing: tm.routing, assignedBusName: tm.assignedBusName, includeInWaveform: tm.includeInWaveform,
                            duration: tm.duration, waveformPeaksData: nil,
                            relativeTransposedAudioPath: nil, transposedSemitones: tm.transposedSemitones,
                            sourceFilePath: tm.sourceFilePath
                        ))
                        continue
                    }
                    let resolvedAudioURL: URL? = {
                        if hasValidCachedStem(for: tm.id) {
                            return cachedStemURL(for: tm.id)
                        }
                        if let localStemURL = localStems.byId[tm.id] ?? localStems.byName[tm.name.lowercased()],
                           hasValidStemFile(at: localStemURL) {
                            return localStemURL
                        }
                        if !tm.relativeAudioPath.isEmpty,
                           let pkgAudio = resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: true),
                           fm.fileExists(atPath: pkgAudio.path) {
                            return pkgAudio
                        }
                        if let srcPath = tm.sourceFilePath {
                            let srcURL = URL(fileURLWithPath: srcPath)
                            if fm.fileExists(atPath: srcURL.path) {
                                return srcURL
                            }
                        }
                        return nil
                    }()
                    if let srcAudio = resolvedAudioURL, fm.fileExists(atPath: srcAudio.path) {
                        if !hasValidCachedStem(for: tm.id) && srcAudio.pathExtension.lowercased() == "m4a" {
                            try? fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)
                            try? linkOrCopyFile(from: srcAudio, to: cachedStemURL(for: tm.id))
                        }
                        if cloudStemsDir != nil {
                            if !hasValidCachedStem(for: tm.id), let buf = try? readPCMBuffer(from: srcAudio) {
                                try? fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)
                                try? writeCompressedStem(buf, to: cachedStemURL(for: tm.id))
                            }
                            updatedTracks.append(TrackFileMetadata(
                                id: tm.id, name: tm.name, role: tm.role,
                                relativeAudioPath: cloudStemRelativePath(songId: stemSongId, trackId: tm.id),
                                volume: tm.volume, pan: tm.pan, isMuted: tm.isMuted, isSoloed: tm.isSoloed, isSoloSafe: tm.isSoloSafe, isIncluded: tm.isIncluded,
                                routing: tm.routing, assignedBusName: tm.assignedBusName, includeInWaveform: tm.includeInWaveform,
                                duration: tm.duration, waveformPeaksData: nil,
                                relativeTransposedAudioPath: nil, transposedSemitones: tm.transposedSemitones,
                                sourceFilePath: tm.sourceFilePath
                            ))
                        } else {
                            let filename = srcAudio.lastPathComponent
                            let dstStem = stemsSubDir.appendingPathComponent(filename)
                            try linkOrCopyFile(from: srcAudio, to: dstStem)
                            updatedTracks.append(TrackFileMetadata(
                                id: tm.id, name: tm.name, role: tm.role,
                                relativeAudioPath: "songs/\(destFolderName)/stems/\(filename)",
                                volume: tm.volume, pan: tm.pan, isMuted: tm.isMuted, isSoloed: tm.isSoloed, isSoloSafe: tm.isSoloSafe, isIncluded: tm.isIncluded,
                                routing: tm.routing, assignedBusName: tm.assignedBusName, includeInWaveform: tm.includeInWaveform,
                                duration: tm.duration, waveformPeaksData: nil,
                                relativeTransposedAudioPath: nil, transposedSemitones: tm.transposedSemitones,
                                sourceFilePath: tm.sourceFilePath
                            ))
                        }
                    } else {
                        var strippedTrack = tm
                        strippedTrack.waveformPeaksData = nil
                        updatedTracks.append(strippedTrack)
                    }
                }

                writePeaksSidecarIfNeeded(copiedPeaksByTrackId, to: songSubDir.appendingPathComponent("peaks.bin"))
                var updatedEntry = songEntry
                updatedEntry.tracks = updatedTracks
                updatedEntries.append(updatedEntry)
                if let csDir = cloudStemsDir {
                    writeCloudStemPack(cloudStemsDir: csDir, songId: stemSongId, tracks: updatedTracks)
                }
            }

            if let overrideName = overrideSetlistName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !overrideName.isEmpty {
                meta.name = overrideName
            }
            meta.associatedSessionPath = nil
            if isCloudDest {
                if meta.lastSavedRevisionId == nil {
                    meta.lastSavedRevisionId = UUID()
                }
                meta.lastSavedByDeviceId = Self.currentDeviceInstanceId
            }
            meta.songEntries = updatedEntries
            try encoder.encode(meta).write(to: stagingDir.appendingPathComponent("session.json"), options: .atomic)
        }

        progressHandler?(1.0, "Finalizing...")
        try coordinatedReplaceDirectory(stagedDirectoryURL: stagingDir, destinationURL: destinationURL)
        if isSong {
            LibraryBrowserManager.invalidateSongPackageCache(for: destinationURL)
        } else {
            LibraryBrowserManager.invalidateSetlistPackageCache(for: destinationURL)
        }
    }

    // MARK: - Song Package Export (.pbsong / .multitrack)
    
    /// Exports a song with all stems, sections, tempo, and metadata into a portable, compact .pbsong package
    public func exportSongPackage(
        song: Song,
        tracks: [StemTrack],
        buffers: [UUID: AVAudioPCMBuffer],
        transposedBuffers: [UUID: AVAudioPCMBuffer]? = nil,
        to destinationURL: URL,
        asDirectoryPackage: Bool = true
    ) throws {
        let fileManager = FileManager.default
        let isCloudDest = LibraryBrowserManager.isURLInCloudLibrary(destinationURL)
        let cloudStemsDir = isCloudDest ? LibraryBrowserManager.cloudStemsDirectoryURL : nil

        var existingIsDir: ObjCBool = false
        let canUpdateInPlace = asDirectoryPackage &&
            fileManager.fileExists(atPath: destinationURL.path, isDirectory: &existingIsDir) &&
            existingIsDir.boolValue

        let stagingRoot: URL?
        let tempDir: URL
        let targetRoot: URL
        if canUpdateInPlace {
            stagingRoot = nil
            tempDir = destinationURL
            targetRoot = destinationURL
        } else if asDirectoryPackage {
            let allocRoot = try Self.allocateReplacementStagingDirectory(appropriateFor: destinationURL.deletingLastPathComponent())
            let dir = allocRoot.appendingPathComponent(destinationURL.lastPathComponent, isDirectory: true)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            stagingRoot = allocRoot
            tempDir = dir
            targetRoot = dir
        } else {
            let dir = fileManager.temporaryDirectory.appendingPathComponent("pbsong_export_\(UUID().uuidString)")
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            stagingRoot = dir
            tempDir = dir
            targetRoot = dir
        }
        
        defer {
            if let root = stagingRoot, fileManager.fileExists(atPath: root.path) {
                try? fileManager.removeItem(at: root)
            }
        }
        
        let stemsDir = targetRoot.appendingPathComponent("stems")
        if cloudStemsDir == nil {
            try fileManager.createDirectory(at: stemsDir, withIntermediateDirectories: true)
        }
        
        let stemFileNames = buildUniqueStemFileNames(for: tracks, ext: "m4a")
        let metaBox = UnsafeMutableBufferPointer<TrackFileMetadata?>.allocate(capacity: tracks.count)
        metaBox.initialize(repeating: nil)
        defer {
            metaBox.deinitialize()
            metaBox.deallocate()
        }
        
        let stemSongId = song.sourceSongId ?? song.id
        let packedCloudTrackIds: Set<String> = {
            guard let csDir = cloudStemsDir,
                  let manifest = readCloudPackManifest(cloudStemsDir: csDir, songId: stemSongId) else {
                return []
            }
            return Set(manifest.byId.keys)
        }()

        // Safe-Save Guard: Read existing song.json and peaks.bin (if updating an existing package)
        // so an unhydrated track in RAM never overwrites valid metadata or peaks.
        var existingRelPathById: [UUID: String] = [:]
        var existingRelPathByName: [String: String] = [:]
        var existingPeaksById: [UUID: [Float]] = loadPeaksSidecarMap(from: destinationURL, triggerDownload: false)
        let existingSongJSONURL = destinationURL.appendingPathComponent("song.json")
        if let oldData = try? Data(contentsOf: existingSongJSONURL),
           let oldMeta = try? JSONDecoder().decode(SongPackageMetadata.self, from: oldData) {
            for ot in oldMeta.tracks {
                if !ot.relativeAudioPath.isEmpty {
                    existingRelPathById[ot.id] = ot.relativeAudioPath
                    existingRelPathByName[ot.name.lowercased()] = ot.relativeAudioPath
                }
                if existingPeaksById[ot.id] == nil {
                    let legacyPeaks = TrackFileMetadata.decodePeaks(ot.waveformPeaksData)
                    if !legacyPeaks.isEmpty {
                        existingPeaksById[ot.id] = legacyPeaks
                    }
                }
            }
        }

        let peaksBox = UnsafeMutableBufferPointer<[Float]?>.allocate(capacity: max(1, tracks.count))
        peaksBox.initialize(repeating: nil)
        defer {
            peaksBox.deinitialize()
            peaksBox.deallocate()
        }
        
        let exportErrorLock = NSLock()
        var firstExportError: Error? = nil
        func recordExportError(_ error: Error) {
            exportErrorLock.lock()
            if firstExportError == nil { firstExportError = error }
            exportErrorLock.unlock()
        }

        // Encode/link all stems concurrently across all CPU cores (skipping existing files on in-place/cloud updates)
        DispatchQueue.concurrentPerform(iterations: tracks.count) { idx in
            let track = tracks[idx]
            let cat = StemCategory.category(for: track.name, role: track.role)
            let isGeneratedClick = (track.role == .click || cat == .click) && song.clickSource == .generated
            let isGeneratedGuide = (track.role == .guide || cat == .guide) && song.guideSource == .generated
            let hasBackingAudio = self.hasValidCachedStem(for: track.id)
                || (track.fileURL != nil && fileManager.fileExists(atPath: track.fileURL!.path))
                || (track.sourceFileURL != nil && fileManager.fileExists(atPath: track.sourceFileURL!.path))
            let shouldSkipAudioExport = (isGeneratedClick || isGeneratedGuide) && !hasBackingAudio
            let stemFileName = stemFileNames[idx]
            let isUnhydratedPlaceholder = (buffers[track.id]?.frameLength ?? 0) <= 100
            
            var relativePath = ""
            if !shouldSkipAudioExport {
                if cloudStemsDir != nil {
                    let alreadyInCloudPack = packedCloudTrackIds.contains(track.id.uuidString)
                    if alreadyInCloudPack {
                        relativePath = self.cloudStemRelativePath(songId: stemSongId, trackId: track.id)
                    } else if self.hasValidCachedStem(for: track.id) {
                        relativePath = self.cloudStemRelativePath(songId: stemSongId, trackId: track.id)
                    } else {
                        do {
                            try self.writeOrLinkStem(track: track, buffer: buffers[track.id], to: self.cachedStemURL(for: track.id))
                            relativePath = self.cloudStemRelativePath(songId: stemSongId, trackId: track.id)
                        } catch {
                            if isUnhydratedPlaceholder,
                               let preserved = existingRelPathById[track.id] ?? existingRelPathByName[track.name.lowercased()],
                               !preserved.isEmpty {
                                relativePath = preserved
                            } else {
                                recordExportError(error)
                            }
                            PeanutButterLog.storage.error("Failed to stage cloud stem \(track.name, privacy: .public) (preserved \(relativePath, privacy: .public)): \(error.localizedDescription, privacy: .public)")
                        }
                    }
                } else {
                    let stemURL = stemsDir.appendingPathComponent(stemFileName)
                    do {
                        if !canUpdateInPlace || !self.hasValidStemFile(at: stemURL) {
                            try self.writeOrLinkStem(track: track, buffer: buffers[track.id], to: stemURL)
                        }
                        relativePath = "stems/\(stemFileName)"
                    } catch {
                        if canUpdateInPlace,
                           isUnhydratedPlaceholder,
                           let preserved = existingRelPathById[track.id] ?? existingRelPathByName[track.name.lowercased()],
                           let oldLocal = Self.containedFileURL(baseDirectory: destinationURL, relativePath: preserved),
                           fileManager.fileExists(atPath: oldLocal.path) {
                            relativePath = preserved
                        } else {
                            recordExportError(error)
                        }
                        PeanutButterLog.storage.error("Failed to write stem \(track.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
            
            let relTransPath: String? = nil
            
            var peaks = track.waveformPeaks
            if peaks.isEmpty, let preservedPeaks = existingPeaksById[track.id] {
                peaks = preservedPeaks
            } else if peaks.isEmpty && track.includeInWaveform, let buf = buffers[track.id], buf.frameLength > 100 {
                peaks = Self.extractPeaks(from: buf, samplesCount: 4000)
            }
            if !peaks.isEmpty {
                peaksBox[idx] = peaks
            }
            
            metaBox[idx] = TrackFileMetadata(
                id: track.id,
                name: track.name,
                role: track.role,
                relativeAudioPath: relativePath,
                volume: track.volume,
                pan: track.pan,
                isMuted: track.isMuted,
                isSoloed: track.isSoloed,
                isSoloSafe: track.isSoloSafe,
                isIncluded: track.isIncluded,
                routing: track.routing,
                assignedBusName: track.assignedBusName,
                includeInWaveform: track.includeInWaveform,
                duration: track.duration > 0 ? track.duration : nil,
                waveformPeaksData: nil,
                relativeTransposedAudioPath: relTransPath,
                transposedSemitones: (relTransPath != nil) ? song.transposeSemitones : nil,
                sourceFilePath: (track.sourceFileURL ?? track.fileURL)?.path
            )
        }
        
        let trackEntries = (0..<tracks.count).compactMap { metaBox[$0] }
        if let err = firstExportError {
            throw err
        }
        var peaksByTrackId: [UUID: [Float]] = [:]
        for idx in 0..<tracks.count {
            if let p = peaksBox[idx], !p.isEmpty {
                peaksByTrackId[tracks[idx].id] = p
            }
        }
        
        if let csDir = cloudStemsDir {
            writeCloudStemPack(cloudStemsDir: csDir, songId: stemSongId, tracks: trackEntries)
        }
        
        if canUpdateInPlace {
            if cloudStemsDir != nil {
                if fileManager.fileExists(atPath: stemsDir.path) {
                    try? fileManager.removeItem(at: stemsDir)
                }
            } else if let existingStems = try? fileManager.contentsOfDirectory(at: stemsDir, includingPropertiesForKeys: nil) {
                let validRelPaths = Set(trackEntries.map { $0.relativeAudioPath })
                for file in existingStems {
                    if !validRelPaths.contains("stems/\(file.lastPathComponent)") {
                        try? fileManager.removeItem(at: file)
                    }
                }
            }
        }
        
        writeArtworkIfNeeded(song.artworkData, to: targetRoot.appendingPathComponent("artwork.png"))
        writePeaksSidecarIfNeeded(peaksByTrackId, to: targetRoot.appendingPathComponent("peaks.bin"))
        try writeChartVariantSidecars(for: song, into: targetRoot)
        
        let songMeta = makeSongPackageMetadata(song: song, tracks: trackEntries, embedArtworkInJSON: false)
        
        let encoder = JSONEncoder()
        let metaData = try encoder.encode(songMeta)
        try coordinatedWriteData(metaData, to: targetRoot.appendingPathComponent("song.json"))
        recordLocalLosslessSources(tracks.map { ($0.id, $0.sourceFileURL ?? $0.fileURL) })
        
        if !canUpdateInPlace {
            if asDirectoryPackage {
                try coordinatedReplaceDirectory(stagedDirectoryURL: tempDir, destinationURL: destinationURL)
            } else {
                let archiveStageDir = try Self.allocateReplacementStagingDirectory(appropriateFor: destinationURL.deletingLastPathComponent())
                defer { try? fileManager.removeItem(at: archiveStageDir) }
                let stagedZip = archiveStageDir.appendingPathComponent(destinationURL.lastPathComponent)
                try zipFolder(folderURL: tempDir, toArchiveURL: stagedZip)
                try coordinatedReplaceFile(stagedFileURL: stagedZip, destinationURL: destinationURL)
            }
        }
        LibraryBrowserManager.invalidateSongPackageCache(for: destinationURL)
    }
    
    /// Loads a .pbsong or .multitrack package, restoring all stem buffers, sections, tempo, and key in parallel
    public func loadSongPackage(
        from sourceURL: URL,
        canonicalFormat: AVAudioFormat? = nil
    ) throws -> (song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)], transposedBuffers: [UUID: AVAudioPCMBuffer]) {
        LibraryBrowserManager.ensureCloudItemDownloaded(at: sourceURL)
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent("pbsong_import_\(UUID().uuidString)")
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        defer {
            try? fileManager.removeItem(at: tempDir)
        }
        
        var isDir: ObjCBool = false
        if fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir), isDir.boolValue {
            return try parseSongDirectory(folderURL: sourceURL, canonicalFormat: canonicalFormat)
        } else {
            try unzipArchive(archiveURL: sourceURL, toFolderURL: tempDir)
            return try parseSongDirectory(folderURL: tempDir, canonicalFormat: canonicalFormat)
        }
    }
    
    private func parseSongDirectory(
        folderURL: URL,
        canonicalFormat: AVAudioFormat?
    ) throws -> (song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)], transposedBuffers: [UUID: AVAudioPCMBuffer]) {
        let metaURL = folderURL.appendingPathComponent("song.json")
        guard FileManager.default.fileExists(atPath: metaURL.path) else {
            throw NSError(domain: "PlaybackFileManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "Corrupted song package: missing song.json"])
        }
        
        let data = try Data(contentsOf: metaURL)
        let songMeta = try JSONDecoder().decode(SongPackageMetadata.self, from: data)
        
        var loadedArtwork = songMeta.artworkData
        if loadedArtwork == nil {
            let artURL = folderURL.appendingPathComponent("artwork.png")
            if FileManager.default.fileExists(atPath: artURL.path) {
                loadedArtwork = try? Data(contentsOf: artURL)
            }
        }
        
        let sidecarPeaks = loadPeaksSidecarMap(from: folderURL, triggerDownload: true)
        return decodeSongEntry(
            songEntry: songMeta,
            rootFolder: folderURL,
            artworkOverride: loadedArtwork,
            canonicalFormat: canonicalFormat,
            preloadedPeaksByTrackId: sidecarPeaks
        )
    }

    public struct FastHydratedSong: @unchecked Sendable {
        public let song: Song
        public let stubTracks: [(StemTrack, AVAudioPCMBuffer)]
        public let metadata: SongPackageMetadata
        public let sourceURL: URL
        public let rootFolder: URL
        public let cleanupFolder: URL?
        public let needsArchiveExtraction: Bool
    }

    /// Reads only `song.json` and `artwork.png` from a `.pbsong` package without downloading or decoding audio stems.
    public func loadSongMetadataOnly(from sourceURL: URL) throws -> Song {
        return try loadSongMetadataFast(from: sourceURL, canonicalFormat: nil, deferCloudSidecars: true).song
    }

    /// Stage 1 fast song loader: reads `song.json` and `artwork.png` and builds lightweight stub tracks
    /// so the song card can appear immediately while audio stems download/decode in the background.
    public func loadSongMetadataFast(
        from sourceURL: URL,
        canonicalFormat: AVAudioFormat?,
        deferCloudSidecars: Bool = false
    ) throws -> FastHydratedSong {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        var exists = fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir)
        if !exists {
            LibraryBrowserManager.ensureCloudItemDownloaded(at: sourceURL)
            exists = fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir)
        }
        guard exists else {
            throw NSError(domain: "PlaybackFileManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "Song package not found"])
        }

        let jsonData: Data
        var loadedArtwork: Data? = nil
        let rootFolder: URL
        var cleanupFolder: URL? = nil
        let needsArchiveExtraction: Bool

        if isDir.boolValue {
            let metaURL = sourceURL.appendingPathComponent("song.json")
            if !LibraryBrowserManager.checkIsDownloaded(at: metaURL) {
                if let coordinated = LibraryBrowserManager.coordinateReadSmallCloudFile(at: metaURL, timeout: 15.0) {
                    jsonData = coordinated
                } else {
                    jsonData = try Data(contentsOf: metaURL)
                }
            } else {
                jsonData = try Data(contentsOf: metaURL)
            }
            let artURL = sourceURL.appendingPathComponent("artwork.png")
            if fm.fileExists(atPath: artURL.path) {
                if LibraryBrowserManager.checkIsDownloaded(at: artURL) {
                    loadedArtwork = try? Data(contentsOf: artURL)
                } else if !deferCloudSidecars {
                    LibraryBrowserManager.triggerCloudDownload(at: artURL)
                }
            }
            rootFolder = sourceURL
            needsArchiveExtraction = false
        } else {
            if !LibraryBrowserManager.checkIsDownloaded(at: sourceURL) {
                LibraryBrowserManager.ensureCloudItemDownloaded(at: sourceURL)
            }
            let tempDir = fm.temporaryDirectory.appendingPathComponent("pbsong_meta_\(UUID().uuidString)")
            do {
                try unzipSelectedEntries(
                    archiveURL: sourceURL,
                    entryPatterns: ["song.json", "artwork.png", "peaks.bin", "charts/*"],
                    toFolderURL: tempDir,
                    requiredRelativeFile: "song.json"
                )
            } catch {
                try? fm.removeItem(at: tempDir)
                throw NSError(domain: "PlaybackFileManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "Corrupted song package: missing song.json (\(error.localizedDescription))"])
            }

            let metaURL = tempDir.appendingPathComponent("song.json")
            guard fm.fileExists(atPath: metaURL.path) else {
                try? fm.removeItem(at: tempDir)
                throw NSError(domain: "PlaybackFileManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "Corrupted song package: missing song.json"])
            }
            jsonData = try Data(contentsOf: metaURL)
            let artURL = tempDir.appendingPathComponent("artwork.png")
            if fm.fileExists(atPath: artURL.path) {
                loadedArtwork = try? Data(contentsOf: artURL)
            }
            rootFolder = tempDir
            cleanupFolder = tempDir
            needsArchiveExtraction = true
        }

        let songMeta = try JSONDecoder().decode(SongPackageMetadata.self, from: jsonData)
        let hasUploadedClickFile = songMeta.tracks.contains { tm in
            let cat = StemCategory.category(for: tm.name, role: tm.role)
            return cat == .click && !tm.relativeAudioPath.isEmpty
        }
        let hasUploadedGuideFile = songMeta.tracks.contains { tm in
            let cat = StemCategory.category(for: tm.name, role: tm.role)
            return cat == .guide && !tm.relativeAudioPath.isEmpty
        }
        let resolvedClickSource: ClickSource = hasUploadedClickFile ? (songMeta.clickSource ?? .uploaded) : .generated
        let resolvedGuideSource: GuideSource = hasUploadedGuideFile ? (songMeta.guideSource ?? .uploaded) : .generated

        let sidecarPeaks = loadPeaksSidecarMap(from: rootFolder, triggerDownload: !deferCloudSidecars)

        let stubFmt = canonicalFormat ?? AVAudioFormat(standardFormatWithSampleRate: 48000.0, channels: 2)!
        var stubTracks: [(StemTrack, AVAudioPCMBuffer)] = []
        stubTracks.reserveCapacity(songMeta.tracks.count)
        var resolvedStemURLs: [URL] = []
        for tm in songMeta.tracks {
            guard let tinyBuf = AVAudioPCMBuffer(pcmFormat: stubFmt, frameCapacity: 1) else { continue }
            tinyBuf.frameLength = 1
            let resolvedURL: URL? = {
                if tm.relativeAudioPath.isEmpty { return nil }
                if self.hasValidCachedStem(for: tm.id) { return self.cachedStemURL(for: tm.id) }
                return self.resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: false)
            }()
            if let u = resolvedURL {
                resolvedStemURLs.append(u)
            }
            let stemTrack = StemTrack(
                id: tm.id,
                name: tm.name,
                role: tm.role,
                fileURL: resolvedURL,
                sourceFileURL: tm.sourceFilePath.map { URL(fileURLWithPath: $0) }
                    ?? self.lookupLocalLosslessSourceURL(for: tm.id)
                    ?? resolvedURL,
                volume: tm.volume,
                pan: tm.pan,
                isMuted: tm.isMuted,
                isSoloed: tm.isSoloed,
                isSoloSafe: tm.isSoloSafe,
                isIncluded: tm.isIncluded,
                routing: tm.routing,
                assignedBusName: tm.assignedBusName,
                includeInWaveform: tm.includeInWaveform
            )
            stemTrack.duration = tm.duration ?? 0.0
            stemTrack.waveformPeaks = sidecarPeaks[tm.id] ?? TrackFileMetadata.decodePeaks(tm.waveformPeaksData)
            stubTracks.append((stemTrack, tinyBuf))
        }

        let loadedVariants = readChartVariantSidecars(meta: songMeta, from: rootFolder, skipEvictedCloudFiles: deferCloudSidecars)
        let builtSong = buildSong(
            from: songMeta,
            artworkOverride: loadedArtwork ?? songMeta.artworkData,
            stemURLs: resolvedStemURLs,
            resolvedClickSource: resolvedClickSource,
            resolvedGuideSource: resolvedGuideSource,
            chartVariantsOverride: loadedVariants
        )
        return FastHydratedSong(
            song: builtSong,
            stubTracks: stubTracks,
            metadata: songMeta,
            sourceURL: sourceURL,
            rootFolder: rootFolder,
            cleanupFolder: cleanupFolder,
            needsArchiveExtraction: needsArchiveExtraction
        )
    }
    
    // MARK: - Session Package Export & Import (.pbsession)
    
    /// Saves an ordered collection of songs, complete with all their audio stems and sections, into a .pbsession file or directory
    public func exportSession(
        setlist: Setlist,
        currentSongIndex: Int,
        allSongsData: [(song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer])],
        transposedBuffersMap: [UUID: (semitones: Int, buffers: [UUID: AVAudioPCMBuffer])] = [:],
        to destinationURL: URL,
        asDirectoryPackage: Bool = true,
        associatedSessionPath: String? = nil,
        changeDescription: String? = nil,
        revisionId: UUID? = nil,
        authorDeviceId: String? = nil
    ) throws {
        let fileManager = FileManager.default
        let isCloudDest = LibraryBrowserManager.isURLInCloudLibrary(destinationURL)
        let cloudStemsDir = isCloudDest ? LibraryBrowserManager.cloudStemsDirectoryURL : nil

        var existingIsDir: ObjCBool = false
        let canUpdateInPlace = asDirectoryPackage &&
            fileManager.fileExists(atPath: destinationURL.path, isDirectory: &existingIsDir) &&
            existingIsDir.boolValue

        let stagingRoot: URL?
        let stagingDir: URL
        let targetRoot: URL
        if canUpdateInPlace {
            stagingRoot = nil
            stagingDir = destinationURL
            targetRoot = destinationURL
        } else if asDirectoryPackage {
            let allocRoot = try Self.allocateReplacementStagingDirectory(appropriateFor: destinationURL.deletingLastPathComponent())
            let dir = allocRoot.appendingPathComponent(destinationURL.lastPathComponent, isDirectory: true)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            stagingRoot = allocRoot
            stagingDir = dir
            targetRoot = dir
        } else {
            let dir = fileManager.temporaryDirectory.appendingPathComponent("pbsession_export_\(UUID().uuidString)")
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            stagingRoot = dir
            stagingDir = dir
            targetRoot = dir
        }
        
        defer {
            if let root = stagingRoot, fileManager.fileExists(atPath: root.path) {
                try? fileManager.removeItem(at: root)
            }
        }
        
        let songsDir = targetRoot.appendingPathComponent("songs")
        try fileManager.createDirectory(at: songsDir, withIntermediateDirectories: true)

        // Safe-Save Guard: Read existing session.json and peaks (if updating an existing session)
        // so unhydrated tracks in RAM never lose previously valid `relativeAudioPath` or `peaks.bin` entries.
        var existingRelPathByTrackId: [UUID: String] = [:]
        var existingRelPathBySongAndName: [String: String] = [:]
        var existingPeaksByTrackId: [UUID: [Float]] = [:]
        let existingSessionJSONURL = destinationURL.appendingPathComponent("session.json")
        if let oldData = try? Data(contentsOf: existingSessionJSONURL),
           let oldSession = try? JSONDecoder().decode(SessionPackageMetadata.self, from: oldData) {
            for (oldIdx, oldSong) in oldSession.songEntries.enumerated() {
                if canUpdateInPlace {
                    let oldSongDir = Self.resolveSessionSongDirectory(rootFolder: destinationURL, songId: oldSong.id, fallbackIndex: oldIdx)
                    let oldSidecarPeaks = loadPeaksSidecarMap(from: oldSongDir, triggerDownload: false)
                    for (tid, p) in oldSidecarPeaks where !p.isEmpty {
                        existingPeaksByTrackId[tid] = p
                    }
                }
                for ot in oldSong.tracks {
                    if !ot.relativeAudioPath.isEmpty {
                        existingRelPathByTrackId[ot.id] = ot.relativeAudioPath
                        existingRelPathBySongAndName["\(oldSong.id.uuidString)::\(ot.name.lowercased())"] = ot.relativeAudioPath
                    }
                    if existingPeaksByTrackId[ot.id] == nil {
                        let legacyPeaks = TrackFileMetadata.decodePeaks(ot.waveformPeaksData)
                        if !legacyPeaks.isEmpty {
                            existingPeaksByTrackId[ot.id] = legacyPeaks
                        }
                    }
                }
            }
        }
        
        // Pre-create song subdirectories and build flat work list for maximum multi-core parallelism
        struct StemExportJob {
            let songIndex: Int
            let trackIndex: Int
            let song: Song
            let track: StemTrack
            let buffer: AVAudioPCMBuffer?
            let transposedBuffer: AVAudioPCMBuffer?
            let stemFileName: String
            let stemURL: URL
            let relativePath: String
            let primaryJobIndex: Int?
            let relativeTransposedPath: String?
            let transposedURL: URL?
        }
        
        var jobs: [StemExportJob] = []
        var songTrackCounts: [Int] = []
        var songFolderNames: [String] = []
        var songSubDirs: [URL] = []
        var usedSongFolders = Set<String>()
        var seenBufferPrimaryJobIndex: [ObjectIdentifier: Int] = [:]
        var packedCloudTrackIdsBySong: [UUID: Set<String>] = [:]
        if let csDir = cloudStemsDir {
            for songData in allSongsData {
                let stemSongId = songData.song.sourceSongId ?? songData.song.id
                if packedCloudTrackIdsBySong[stemSongId] != nil { continue }
                if let existingManifest = readCloudPackManifest(cloudStemsDir: csDir, songId: stemSongId) {
                    packedCloudTrackIdsBySong[stemSongId] = Set(existingManifest.byId.keys)
                } else {
                    packedCloudTrackIdsBySong[stemSongId] = []
                }
            }
        }
        let isAutoSaveMirror = (associatedSessionPath != nil) || (destinationURL.lastPathComponent == "AutoSaveSession.pbsession")
        
        for (songIndex, songData) in allSongsData.enumerated() {
            let songFolderName = Self.sessionSongFolderName(for: songData.song.id, usedNames: &usedSongFolders, fallbackIndex: songIndex)
            let songSubDir = songsDir.appendingPathComponent(songFolderName)
            let stemsSubDir = songSubDir.appendingPathComponent("stems")
            try fileManager.createDirectory(at: songSubDir, withIntermediateDirectories: true)
            if cloudStemsDir == nil {
                try fileManager.createDirectory(at: stemsSubDir, withIntermediateDirectories: true)
            }
            songFolderNames.append(songFolderName)
            songSubDirs.append(songSubDir)
            
            writeArtworkIfNeeded(songData.song.artworkData, to: songSubDir.appendingPathComponent("artwork.png"))
            
            let fileNames = buildUniqueStemFileNames(for: songData.tracks, ext: "m4a")
            songTrackCounts.append(songData.tracks.count)
            
            let stemSongId = songData.song.sourceSongId ?? songData.song.id
            for (tIdx, track) in songData.tracks.enumerated() {
                let stemFileName = fileNames[tIdx]
                let stemURL: URL
                let relativePath: String
                if let csDir = cloudStemsDir {
                    stemURL = self.resolveCloudStemDestination(cloudStemsDir: csDir, songId: stemSongId, trackId: track.id)
                    relativePath = self.cloudStemRelativePath(songId: stemSongId, trackId: track.id)
                } else {
                    stemURL = stemsSubDir.appendingPathComponent(stemFileName)
                    relativePath = "songs/\(songFolderName)/stems/\(stemFileName)"
                }

                let cat = StemCategory.category(for: track.name, role: track.role)
                let isGeneratedClick = (track.role == .click || cat == .click) && songData.song.clickSource == .generated
                let isGeneratedGuide = (track.role == .guide || cat == .guide) && songData.song.guideSource == .generated
                let hasBackingAudio = self.hasValidCachedStem(for: track.id)
                    || (track.fileURL != nil && fileManager.fileExists(atPath: track.fileURL!.path))
                    || (track.sourceFileURL != nil && fileManager.fileExists(atPath: track.sourceFileURL!.path))
                let shouldSkipAudioExport = (isGeneratedClick || isGeneratedGuide) && !hasBackingAudio
                let buf = songData.buffers[track.id]
                let currentJobIndex = jobs.count
                var primaryJobIdx: Int? = nil
                // Deduplicate encoding of identical in-RAM buffers for local embedded packages when buffer is hydrated (> 100 frames)
                if !shouldSkipAudioExport, cloudStemsDir == nil, let b = buf, b.frameLength > 100 {
                    let bufKey = ObjectIdentifier(b)
                    if let existingJobIdx = seenBufferPrimaryJobIndex[bufKey] {
                        primaryJobIdx = existingJobIdx
                    } else {
                        seenBufferPrimaryJobIndex[bufKey] = currentJobIndex
                    }
                }
                
                let transBuf: AVAudioPCMBuffer? = nil
                let transURL: URL? = nil
                let relTransPath: String? = nil
                
                jobs.append(
                    StemExportJob(
                        songIndex: songIndex,
                        trackIndex: tIdx,
                        song: songData.song,
                        track: track,
                        buffer: buf,
                        transposedBuffer: transBuf,
                        stemFileName: stemFileName,
                        stemURL: stemURL,
                        relativePath: relativePath,
                        primaryJobIndex: primaryJobIdx,
                        relativeTransposedPath: relTransPath,
                        transposedURL: transURL
                    )
                )
            }
        }
        
        let resultsBox = UnsafeMutableBufferPointer<TrackFileMetadata?>.allocate(capacity: max(1, jobs.count))
        resultsBox.initialize(repeating: nil)
        let peaksBox = UnsafeMutableBufferPointer<[Float]?>.allocate(capacity: max(1, jobs.count))
        peaksBox.initialize(repeating: nil)
        defer {
            resultsBox.deinitialize()
            resultsBox.deallocate()
            peaksBox.deinitialize()
            peaksBox.deallocate()
        }
        
        let sessionErrorLock = NSLock()
        var firstSessionExportError: Error? = nil
        func recordSessionExportError(_ error: Error) {
            sessionErrorLock.lock()
            if firstSessionExportError == nil { firstSessionExportError = error }
            sessionErrorLock.unlock()
        }

        if !jobs.isEmpty {
            DispatchQueue.concurrentPerform(iterations: jobs.count) { jobIdx in
                let job = jobs[jobIdx]
                let track = job.track
                let song = job.song
                let cat = StemCategory.category(for: track.name, role: track.role)
                let isGeneratedClick = (track.role == .click || cat == .click) && song.clickSource == .generated
                let isGeneratedGuide = (track.role == .guide || cat == .guide) && song.guideSource == .generated
                let hasBackingAudio = self.hasValidCachedStem(for: track.id)
                    || (track.fileURL != nil && fileManager.fileExists(atPath: track.fileURL!.path))
                    || (track.sourceFileURL != nil && fileManager.fileExists(atPath: track.sourceFileURL!.path))
                let shouldSkipAudioExport = (isGeneratedClick || isGeneratedGuide) && !hasBackingAudio
                let isUnhydratedPlaceholder = (job.buffer?.frameLength ?? 0) <= 100
                
                var relPath = ""
                if !shouldSkipAudioExport {
                    if job.primaryJobIndex != nil {
                        // Link after parallel encoding of primary jobs completes so every song owns its own stem file/hardlink.
                        relPath = job.relativePath
                    } else {
                        do {
                            let stemSongId = song.sourceSongId ?? song.id
                            let preserved = existingRelPathByTrackId[track.id]
                                ?? existingRelPathBySongAndName["\(song.id.uuidString)::\(track.name.lowercased())"]
                                ?? existingRelPathBySongAndName["\(stemSongId.uuidString)::\(track.name.lowercased())"]
                            let alreadyInCloudPack = (cloudStemsDir != nil) && (packedCloudTrackIdsBySong[stemSongId]?.contains(track.id.uuidString) == true)
                            if cloudStemsDir != nil {
                                // Never write loose stems into live Cloud Drive directories; stage into local StemCache only.
                                if !alreadyInCloudPack && !self.hasValidCachedStem(for: track.id) {
                                    try self.writeOrLinkStem(track: track, buffer: job.buffer, to: self.cachedStemURL(for: track.id))
                                }
                                relPath = job.relativePath
                            } else if isAutoSaveMirror && isUnhydratedPlaceholder && !hasBackingAudio {
                                let isCloudBacked: Bool = {
                                    if preserved?.hasPrefix("cloudstems/") == true { return true }
                                    if let fu = track.fileURL, LibraryBrowserManager.isCloudStorageURL(fu) { return true }
                                    if let assoc = associatedSessionPath, LibraryBrowserManager.isURLInCloudLibrary(URL(fileURLWithPath: assoc)) { return true }
                                    if let csDir = LibraryBrowserManager.cloudStemsDirectoryURL,
                                       let manifest = self.readCloudPackManifest(cloudStemsDir: csDir, songId: stemSongId),
                                       manifest.byId[track.id.uuidString] != nil {
                                        return true
                                    }
                                    return false
                                }()
                                if isCloudBacked {
                                    relPath = (preserved?.hasPrefix("cloudstems/") == true)
                                        ? preserved!
                                        : self.cloudStemRelativePath(songId: stemSongId, trackId: track.id)
                                } else {
                                    try self.writeOrLinkStem(track: track, buffer: job.buffer, to: job.stemURL)
                                    relPath = job.relativePath
                                }
                            } else {
                                let skipExisting: Bool = {
                                    guard self.hasValidStemFile(at: job.stemURL) else { return false }
                                    if canUpdateInPlace && self.hasValidCachedStem(for: track.id) {
                                        return self.isSameFile(self.cachedStemURL(for: track.id), job.stemURL)
                                    }
                                    return false
                                }()
                                if !skipExisting {
                                    try fileManager.createDirectory(at: job.stemURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                                    if canUpdateInPlace,
                                       !self.hasValidCachedStem(for: track.id),
                                       track.fileURL == nil,
                                       let oldRel = existingRelPathByTrackId[track.id] ?? existingRelPathBySongAndName["\(song.id.uuidString)::\(track.name.lowercased())"],
                                       let oldLocalFile = Self.containedFileURL(baseDirectory: destinationURL, relativePath: oldRel),
                                       fileManager.fileExists(atPath: oldLocalFile.path) {
                                        try self.linkOrCopyFile(from: oldLocalFile, to: job.stemURL)
                                    } else {
                                        try self.writeOrLinkStem(track: track, buffer: job.buffer, to: job.stemURL)
                                    }
                                }
                                relPath = job.relativePath
                            }
                        } catch {
                            let stemSongId = song.sourceSongId ?? song.id
                            let preserved = existingRelPathByTrackId[track.id]
                                ?? existingRelPathBySongAndName["\(song.id.uuidString)::\(track.name.lowercased())"]
                                ?? existingRelPathBySongAndName["\(stemSongId.uuidString)::\(track.name.lowercased())"]
                            if cloudStemsDir != nil {
                                if isUnhydratedPlaceholder, let p = preserved, !p.isEmpty {
                                    relPath = p
                                } else {
                                    recordSessionExportError(error)
                                }
                            } else if canUpdateInPlace,
                                      isUnhydratedPlaceholder,
                                      let p = preserved,
                                      let oldLocal = Self.containedFileURL(baseDirectory: destinationURL, relativePath: p),
                                      fileManager.fileExists(atPath: oldLocal.path) {
                                relPath = p
                            } else {
                                recordSessionExportError(error)
                            }
                            PeanutButterLog.storage.error("Failed to export session stem \(track.name, privacy: .public) (preserved \(relPath, privacy: .public)): \(error.localizedDescription, privacy: .public)")
                        }
                    }
                }
                
                if let transBuf = job.transposedBuffer, let transURL = job.transposedURL {
                    try? self.writeCompressedStem(transBuf, to: transURL)
                }
                
                var peaks = track.waveformPeaks
                var resolvedDuration: TimeInterval? = track.duration > 0 ? track.duration : nil
                if peaks.isEmpty, let preservedPeaks = existingPeaksByTrackId[track.id] {
                    peaks = preservedPeaks
                }
                if peaks.isEmpty && track.includeInWaveform {
                    if let buf = job.buffer, buf.frameLength > 100 {
                        peaks = Self.extractPeaks(from: buf, samplesCount: 4000)
                        if resolvedDuration == nil && buf.frameLength > 0 {
                            resolvedDuration = Double(buf.frameLength) / buf.format.sampleRate
                        }
                    } else if !relPath.isEmpty {
                        let audioSource = fileManager.fileExists(atPath: job.stemURL.path) ? job.stemURL : track.fileURL
                        if let srcURL = audioSource,
                           (!LibraryBrowserManager.isCloudStorageURL(srcURL) || LibraryBrowserManager.checkIsDownloaded(at: srcURL)),
                           let fileBuf = try? self.readPCMBuffer(from: srcURL), fileBuf.frameLength > 10 {
                            peaks = Self.extractPeaks(from: fileBuf, samplesCount: 4000)
                            if resolvedDuration == nil {
                                resolvedDuration = Double(fileBuf.frameLength) / fileBuf.format.sampleRate
                            }
                        }
                    }
                }
                if !peaks.isEmpty {
                    peaksBox[jobIdx] = peaks
                }
                
                resultsBox[jobIdx] = TrackFileMetadata(
                    id: track.id,
                    name: track.name,
                    role: track.role,
                    relativeAudioPath: relPath,
                    volume: track.volume,
                    pan: track.pan,
                    isMuted: track.isMuted,
                    isSoloed: track.isSoloed,
                    isSoloSafe: track.isSoloSafe,
                    isIncluded: track.isIncluded,
                    routing: track.routing,
                    assignedBusName: track.assignedBusName,
                    includeInWaveform: track.includeInWaveform,
                    duration: resolvedDuration,
                    waveformPeaksData: nil,
                    relativeTransposedAudioPath: job.relativeTransposedPath,
                    transposedSemitones: (job.song.transposeSemitones != 0) ? job.song.transposeSemitones : nil,
                    sourceFilePath: (track.sourceFileURL ?? track.fileURL)?.path
                )
            }
        }

        if let err = firstSessionExportError {
            throw err
        }

        // Link/copy duplicated in-RAM song stems per song directory sequentially after primary writes finish
        // so deleting the original song later never deletes another song's stems via shared paths.
        if cloudStemsDir == nil {
            for jobIdx in jobs.indices {
                guard let primaryIdx = jobs[jobIdx].primaryJobIndex else { continue }
                if let primaryRel = resultsBox[primaryIdx]?.relativeAudioPath,
                   primaryRel.hasPrefix("cloudstems/") {
                    if var meta = resultsBox[jobIdx] {
                        meta = TrackFileMetadata(
                            id: meta.id, name: meta.name, role: meta.role,
                            relativeAudioPath: primaryRel,
                            volume: meta.volume, pan: meta.pan, isMuted: meta.isMuted, isSoloed: meta.isSoloed,
                            isSoloSafe: meta.isSoloSafe, isIncluded: meta.isIncluded,
                            routing: meta.routing, assignedBusName: meta.assignedBusName,
                            includeInWaveform: meta.includeInWaveform,
                            duration: meta.duration, waveformPeaksData: meta.waveformPeaksData,
                            relativeTransposedAudioPath: meta.relativeTransposedAudioPath,
                            transposedSemitones: meta.transposedSemitones,
                            sourceFilePath: meta.sourceFilePath
                        )
                        resultsBox[jobIdx] = meta
                    }
                    continue
                }
                let job = jobs[jobIdx]
                let primaryURL = jobs[primaryIdx].stemURL
                try fileManager.createDirectory(at: job.stemURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !self.isSameFile(primaryURL, job.stemURL) {
                    if fileManager.fileExists(atPath: primaryURL.path) {
                        try self.linkOrCopyFile(from: primaryURL, to: job.stemURL)
                    } else {
                        try self.writeOrLinkStem(track: job.track, buffer: job.buffer, to: job.stemURL)
                    }
                }
                if !self.hasValidCachedStem(for: job.track.id), fileManager.fileExists(atPath: job.stemURL.path) {
                    try? self.linkOrCopyFile(from: job.stemURL, to: self.cachedStemURL(for: job.track.id))
                }
            }
        }
        
        var songPackageEntries: [SongPackageMetadata] = []
        var cloudPackTargets: [(songId: UUID, tracks: [TrackFileMetadata])] = []
        var seenCloudPackSongIds = Set<UUID>()
        var cursor = 0
        for (songIndex, songData) in allSongsData.enumerated() {
            let count = songTrackCounts[songIndex]
            var trackEntries: [TrackFileMetadata] = []
            trackEntries.reserveCapacity(count)
            var songPeaksByTrackId: [UUID: [Float]] = [:]
            for i in 0..<count {
                if let m = resultsBox[cursor + i] {
                    trackEntries.append(m)
                }
                if let p = peaksBox[cursor + i], !p.isEmpty {
                    songPeaksByTrackId[songData.tracks[i].id] = p
                }
            }
            cursor += count
            writePeaksSidecarIfNeeded(songPeaksByTrackId, to: songSubDirs[songIndex].appendingPathComponent("peaks.bin"))
            try writeChartVariantSidecars(for: songData.song, into: songSubDirs[songIndex])
            let songMeta = makeSongPackageMetadata(
                song: songData.song,
                tracks: trackEntries,
                embedArtworkInJSON: false,
                compositeWaveformPreviewData: SongPackageMetadata.encodeCompositePreview(from: songData.tracks, peaksByTrackId: songPeaksByTrackId)
            )
            songPackageEntries.append(songMeta)
            if cloudStemsDir != nil {
                let stemSongId = songData.song.sourceSongId ?? songData.song.id
                if seenCloudPackSongIds.insert(stemSongId).inserted {
                    cloudPackTargets.append((songId: stemSongId, tracks: trackEntries))
                }
            }
        }
        if let csDir = cloudStemsDir, !cloudPackTargets.isEmpty {
            DispatchQueue.concurrentPerform(iterations: cloudPackTargets.count) { idx in
                let target = cloudPackTargets[idx]
                self.writeCloudStemPack(cloudStemsDir: csDir, songId: target.songId, tracks: target.tracks)
            }
        }
        
        let effectiveRevisionId = revisionId ?? UUID()
        let effectiveDeviceId = authorDeviceId ?? Self.currentDeviceInstanceId
        let sessionMeta = SessionPackageMetadata(
            id: setlist.id,
            name: setlist.name,
            date: setlist.date,
            serviceType: setlist.serviceType,
            serviceTypeId: setlist.serviceTypeId,
            serviceTime: setlist.serviceTime,
            serviceTimes: setlist.serviceTimes,
            scheduledDate: setlist.scheduledDate,
            currentSongIndex: currentSongIndex,
            associatedSessionPath: associatedSessionPath,
            changeDescription: changeDescription,
            lastSavedRevisionId: effectiveRevisionId,
            lastSavedByDeviceId: effectiveDeviceId,
            songEntries: songPackageEntries
        )
        
        let encoder = JSONEncoder()
        let sessionData = try encoder.encode(sessionMeta)
        try coordinatedWriteData(sessionData, to: targetRoot.appendingPathComponent("session.json"))
        let allLosslessPairs: [(UUID, URL?)] = allSongsData.flatMap { songData in
            songData.tracks.map { ($0.id, $0.sourceFileURL ?? $0.fileURL) }
        }
        recordLocalLosslessSources(allLosslessPairs)
        
        if canUpdateInPlace {
            if let existingSubDirs = try? fileManager.contentsOfDirectory(at: songsDir, includingPropertiesForKeys: nil) {
                let validSongFolderNames = Set(songFolderNames)
                var referencedSongFolders = Set<String>()
                for songMeta in songPackageEntries {
                    for trackMeta in songMeta.tracks where trackMeta.relativeAudioPath.hasPrefix("songs/") {
                        let parts = trackMeta.relativeAudioPath.split(separator: "/", omittingEmptySubsequences: true)
                        if parts.count >= 2 {
                            referencedSongFolders.insert(String(parts[1]))
                        }
                    }
                }
                for subDir in existingSubDirs {
                    let name = subDir.lastPathComponent
                    if !validSongFolderNames.contains(name) && !referencedSongFolders.contains(name) {
                        try? fileManager.removeItem(at: subDir)
                    }
                }
            }
            for (songIndex, songMeta) in songPackageEntries.enumerated() {
                let folderName = songFolderNames[songIndex]
                let stemsSubDir = songsDir.appendingPathComponent("\(folderName)/stems")
                if cloudStemsDir != nil {
                    if fileManager.fileExists(atPath: stemsSubDir.path) {
                        try? fileManager.removeItem(at: stemsSubDir)
                    }
                } else if let existingStems = try? fileManager.contentsOfDirectory(at: stemsSubDir, includingPropertiesForKeys: nil) {
                    let validRelPaths = Set(songMeta.tracks.map { $0.relativeAudioPath })
                    for file in existingStems {
                        let rel = "songs/\(folderName)/stems/\(file.lastPathComponent)"
                        if !validRelPaths.contains(rel) {
                            try? fileManager.removeItem(at: file)
                        }
                    }
                }
            }
        } else {
            if asDirectoryPackage {
                try coordinatedReplaceDirectory(stagedDirectoryURL: stagingDir, destinationURL: destinationURL)
            } else {
                let archiveStageDir = try Self.allocateReplacementStagingDirectory(appropriateFor: destinationURL.deletingLastPathComponent())
                defer { try? fileManager.removeItem(at: archiveStageDir) }
                let stagedZip = archiveStageDir.appendingPathComponent(destinationURL.lastPathComponent)
                try zipFolder(folderURL: stagingDir, toArchiveURL: stagedZip)
                try coordinatedReplaceFile(stagedFileURL: stagedZip, destinationURL: destinationURL)
            }
        }
        LibraryBrowserManager.invalidateSetlistPackageCache(for: destinationURL)
    }
    
    /// Peek at `associatedSessionPath` inside an uncompressed session directory (e.g. AutoSaveSession.pbsession) without loading audio
    public func peekAssociatedSessionPath(at sessionURL: URL) -> String? {
        let jsonURL = sessionURL.appendingPathComponent("session.json")
        guard let data = try? Data(contentsOf: jsonURL),
              let meta = try? JSONDecoder().decode(SessionPackageMetadata.self, from: data) else {
            return nil
        }
        return meta.associatedSessionPath
    }
    
    /// Loads a complete session (.pbsession) from Finder or directory, reconstructing the full ordered setlist and stems in parallel
    public func loadSession(
        from sourceURL: URL,
        canonicalFormat: AVAudioFormat? = nil
    ) throws -> (setlist: Setlist, currentSongIndex: Int, songsData: [(song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)])], transposedBuffersMap: [UUID: (semitones: Int, buffers: [UUID: AVAudioPCMBuffer])]) {
        LibraryBrowserManager.ensureCloudItemDownloaded(at: sourceURL)
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent("pbsession_import_\(UUID().uuidString)")
        
        var isDir: ObjCBool = false
        let isDirectorySource = fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir) && isDir.boolValue
        let rootFolder: URL
        
        if isDirectorySource {
            rootFolder = sourceURL
        } else {
            try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try unzipArchive(archiveURL: sourceURL, toFolderURL: tempDir)
            rootFolder = tempDir
        }
        
        defer {
            if !isDirectorySource {
                try? fileManager.removeItem(at: tempDir)
            }
        }
        
        let sessionJSONURL = rootFolder.appendingPathComponent("session.json")
        guard fileManager.fileExists(atPath: sessionJSONURL.path) else {
            throw NSError(domain: "PlaybackFileManager", code: -3, userInfo: [NSLocalizedDescriptionKey: "Invalid session file: missing session.json"])
        }
        
        let data = try Data(contentsOf: sessionJSONURL)
        let sessionMeta = try JSONDecoder().decode(SessionPackageMetadata.self, from: data)
        
        var restoredSongs: [Song] = []
        var restoredSongsData: [(song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)])] = []
        var restoredTransposed: [UUID: (semitones: Int, buffers: [UUID: AVAudioPCMBuffer])] = [:]
        
        for (songIndex, songEntry) in sessionMeta.songEntries.enumerated() {
            let songDir = Self.resolveSessionSongDirectory(rootFolder: rootFolder, songId: songEntry.id, fallbackIndex: songIndex)
            var loadedArtwork = songEntry.artworkData
            if loadedArtwork == nil {
                let artURL = songDir.appendingPathComponent("artwork.png")
                if fileManager.fileExists(atPath: artURL.path) {
                    loadedArtwork = try? Data(contentsOf: artURL)
                }
            }
            let sidecarPeaks = loadPeaksSidecarMap(from: songDir, triggerDownload: true)
            
            let (song, loadedTracks, loadedTransposed) = decodeSongEntry(
                songEntry: songEntry,
                rootFolder: rootFolder,
                chartSidecarFolder: songDir,
                artworkOverride: loadedArtwork,
                canonicalFormat: canonicalFormat,
                preloadedPeaksByTrackId: sidecarPeaks
            )
            
            restoredSongs.append(song)
            restoredSongsData.append((song: song, tracks: loadedTracks))
            if song.transposeSemitones != 0 && !loadedTransposed.isEmpty {
                restoredTransposed[song.id] = (song.transposeSemitones, loadedTransposed)
            }
        }
        
        let setlist = Setlist(
            id: sessionMeta.id,
            name: sessionMeta.name,
            date: sessionMeta.date,
            serviceType: sessionMeta.serviceType,
            serviceTypeId: sessionMeta.serviceTypeId,
            serviceTime: sessionMeta.serviceTime,
            serviceTimes: sessionMeta.serviceTimes,
            scheduledDate: sessionMeta.scheduledDate,
            songs: restoredSongs
        )
        
        return (setlist, sessionMeta.currentSongIndex, restoredSongsData, restoredTransposed)
    }
    
    // MARK: - Two-Stage Instant Session Metadata + Lazy Audio Hydration
    
    public struct HydratedSessionMetadata: @unchecked Sendable {
        public let setlist: Setlist
        public let currentSongIndex: Int
        public let songEntries: [SongPackageMetadata]
        public let songsPlaceholderData: [(song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)])]
        public let sourceURL: URL
        public let isDirectorySource: Bool
        public let needsArchiveExtractionForStems: Bool
        public let metadataRootFolder: URL
        public let cleanupFolder: URL?
        public let lastSavedRevisionId: UUID?
        public let lastSavedByDeviceId: String?
        public let previewWaveformsBySongId: [UUID: [Float]]
    }
    
    /// Stage 1: Reads `session.json` and artwork in a few milliseconds without decoding audio stems,
    /// constructing all `Song` and `StemTrack` models (including cached `waveformPeaks` and `duration`)
    /// so the entire UI renders immediately on launch with zero pop-in.
    public func loadSessionMetadataFast(
        from sourceURL: URL,
        canonicalFormat: AVAudioFormat? = nil
    ) throws -> HydratedSessionMetadata {
        let fileManager = FileManager.default
        var isDir: ObjCBool = false
        var exists = fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir)
        if !exists {
            LibraryBrowserManager.triggerCloudDownload(at: sourceURL)
            let deadline = Date().addingTimeInterval(15.0)
            while Date() < deadline && !exists {
                Thread.sleep(forTimeInterval: 0.1)
                exists = fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir)
            }
        }
        let isDirectorySource = exists && isDir.boolValue
        
        let rootFolder: URL
        let cleanupFolder: URL?
        
        if isDirectorySource {
            rootFolder = sourceURL
            cleanupFolder = nil
        } else {
            if !LibraryBrowserManager.checkIsDownloaded(at: sourceURL) {
                LibraryBrowserManager.ensureCloudItemDownloaded(at: sourceURL, timeout: 30.0)
            }
            let tempDir = fileManager.temporaryDirectory.appendingPathComponent("pbsession_meta_\(UUID().uuidString)")
            try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try unzipMetadataOnly(archiveURL: sourceURL, toFolderURL: tempDir)
            rootFolder = tempDir
            cleanupFolder = tempDir
        }
        
        let sessionJSONURL = rootFolder.appendingPathComponent("session.json")
        let data: Data
        if isDirectorySource {
            if let coordData = LibraryBrowserManager.coordinateReadSmallCloudFile(at: sessionJSONURL, timeout: 15.0) {
                data = coordData
            } else {
                if !LibraryBrowserManager.checkIsDownloaded(at: sessionJSONURL) {
                    LibraryBrowserManager.ensureCloudItemDownloaded(at: sessionJSONURL, timeout: 15.0)
                }
                guard fileManager.fileExists(atPath: sessionJSONURL.path) else {
                    throw NSError(domain: "PlaybackFileManager", code: -3, userInfo: [NSLocalizedDescriptionKey: "Invalid session file: missing session.json"])
                }
                data = try Data(contentsOf: sessionJSONURL)
            }
        } else {
            guard fileManager.fileExists(atPath: sessionJSONURL.path) else {
                if let cleanup = cleanupFolder {
                    try? fileManager.removeItem(at: cleanup)
                }
                throw NSError(domain: "PlaybackFileManager", code: -3, userInfo: [NSLocalizedDescriptionKey: "Invalid session file: missing session.json"])
            }
            data = try Data(contentsOf: sessionJSONURL)
        }
        let sessionMeta = try JSONDecoder().decode(SessionPackageMetadata.self, from: data)
        
        let fallbackFormat = canonicalFormat ?? AVAudioFormat(standardFormatWithSampleRate: 44100.0, channels: 2)!
        let sharedPlaceholderBuffer = AVAudioPCMBuffer(pcmFormat: fallbackFormat, frameCapacity: 1)!
        sharedPlaceholderBuffer.frameLength = 1
        
        var restoredSongs: [Song] = []
        var songsPlaceholderData: [(song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)])] = []
        var previewWaveformsBySongId: [UUID: [Float]] = [:]
        var anyMissingFromStemCache = false
        
        for (songIndex, songEntry) in sessionMeta.songEntries.enumerated() {
            let songDir = Self.resolveSessionSongDirectory(rootFolder: rootFolder, songId: songEntry.id, fallbackIndex: songIndex)
            var loadedArtwork = songEntry.artworkData
            if loadedArtwork == nil {
                let artURL = songDir.appendingPathComponent("artwork.png")
                if fileManager.fileExists(atPath: artURL.path) {
                    if LibraryBrowserManager.checkIsDownloaded(at: artURL) {
                        loadedArtwork = try? Data(contentsOf: artURL)
                    } else {
                        LibraryBrowserManager.triggerCloudDownload(at: artURL)
                    }
                }
            }
            let songSidecarPeaks = loadPeaksSidecarMap(from: songDir, triggerDownload: false)
            
            let fallbackSongDur = songEntry.sections.map { $0.endTime }.max() ?? 240.0
            var placeholderTracks: [(StemTrack, AVAudioPCMBuffer)] = []
            placeholderTracks.reserveCapacity(songEntry.tracks.count)
            var stemURLs: [URL] = []
            var hasUploadedClickFile = false
            var hasUploadedGuideFile = false
            
            for tm in songEntry.tracks {
                let cat = StemCategory.category(for: tm.name, role: tm.role)
                let cachedURL = self.cachedStemURL(for: tm.id)
                let inCache = self.hasValidCachedStem(for: tm.id)
                
                let resolvedURL: URL?
                if tm.relativeAudioPath.isEmpty {
                    resolvedURL = nil
                } else if inCache {
                    resolvedURL = cachedURL
                } else {
                    if !isDirectorySource && !tm.relativeAudioPath.hasPrefix("cloudstems/") {
                        anyMissingFromStemCache = true
                    }
                    resolvedURL = self.resolvePackageStemURL(
                        relativePath: tm.relativeAudioPath,
                        rootFolder: rootFolder,
                        triggerDownload: false,
                        skipCloudExistenceCheck: true
                    )
                }
                
                if cat == .click && resolvedURL != nil {
                    hasUploadedClickFile = true
                } else if cat == .guide && resolvedURL != nil {
                    hasUploadedGuideFile = true
                }
                if let u = resolvedURL {
                    stemURLs.append(u)
                }
                
                let stemTrack = StemTrack(
                    id: tm.id,
                    name: tm.name,
                    role: tm.role,
                    fileURL: resolvedURL,
                    sourceFileURL: tm.sourceFilePath.map { URL(fileURLWithPath: $0) }
                        ?? self.lookupLocalLosslessSourceURL(for: tm.id),
                    volume: tm.volume,
                    pan: tm.pan,
                    isMuted: tm.isMuted,
                    isSoloed: tm.isSoloed,
                    isSoloSafe: tm.isSoloSafe,
                    isIncluded: tm.isIncluded,
                    routing: tm.routing,
                    assignedBusName: tm.assignedBusName,
                    includeInWaveform: tm.includeInWaveform
                )
                stemTrack.duration = (tm.duration ?? 0.0) > 0 ? (tm.duration ?? fallbackSongDur) : fallbackSongDur
                stemTrack.waveformPeaks = songSidecarPeaks[tm.id] ?? TrackFileMetadata.decodePeaks(tm.waveformPeaksData)
                placeholderTracks.append((stemTrack, sharedPlaceholderBuffer))
            }
            
            placeholderTracks.sort { (a, b) -> Bool in
                let ord1 = StemCategory.playbackOrder(for: a.0.name, role: a.0.role)
                let ord2 = StemCategory.playbackOrder(for: b.0.name, role: b.0.role)
                if ord1 != ord2 { return ord1 < ord2 }
                return a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending
            }
            
            let resolvedClickSource: ClickSource = hasUploadedClickFile ? (songEntry.clickSource ?? .uploaded) : .generated
            let resolvedGuideSource: GuideSource = hasUploadedGuideFile ? (songEntry.guideSource ?? .uploaded) : .generated
            let resolvedGuide = Self.resolvedGuideVoiceSettings(for: songEntry)
            let resolvedFallback = Self.resolvedFallbackSettings(for: songEntry)
            
            var song = Song(
                id: songEntry.id,
                title: songEntry.title,
                artist: songEntry.artist,
                bpm: songEntry.bpm,
                originalBPM: songEntry.originalBPM,
                timeSignatureNumerator: songEntry.timeSignatureNumerator,
                timeSignatureDenominator: songEntry.timeSignatureDenominator,
                musicalKey: songEntry.musicalKey,
                transposeSemitones: songEntry.transposeSemitones,
                preserveVocalFormants: songEntry.preserveVocalFormants,
                sections: songEntry.sections,
                defaultSections: songEntry.defaultSections,
                savedArrangements: songEntry.savedArrangements,
                activeArrangementId: songEntry.activeArrangementId,
                defaultMidiCues: songEntry.defaultMidiCues,
                defaultDirectionalCues: songEntry.defaultDirectionalCues,
                defaultAutomationPoints: songEntry.defaultAutomationPoints,
                defaultSmpteCue: songEntry.defaultSmpteCue,
                stemURLs: stemURLs,
                timeSignatureChanges: songEntry.timeSignatureChanges,
                tempoEvents: songEntry.tempoEvents,
                keyChanges: songEntry.keyChanges,
                beatGrid: songEntry.beatGrid,
                midiCues: songEntry.midiCues,
                directionalCues: songEntry.directionalCues,
                automationPoints: songEntry.automationPoints,
                smpteCue: songEntry.smpteCue,
                proPresenterPlaylist: songEntry.proPresenterPlaylist,
                proPresenterPlaylistItem: songEntry.proPresenterPlaylistItem,
                transitionType: songEntry.transitionType,
                continuePad: songEntry.continuePad,
                continueClick: songEntry.continueClick,
                autoLinkDelaySeconds: songEntry.autoLinkDelaySeconds,
                autoLinkDelayMeasures: songEntry.autoLinkDelayMeasures,
                continuePadKeySource: songEntry.continuePadKeySource,
                autoLinkClickTempoSource: songEntry.autoLinkClickTempoSource,
                cueNextSongSection: songEntry.cueNextSongSection,
                announceSongEnabled: songEntry.announceSongEnabled,
                endFadeOutEnabled: songEntry.endFadeOutEnabled,
                fadeEndSectionEnabled: songEntry.fadeEndSectionEnabled,
                startPadWithSong: songEntry.startPadWithSong,
                padPresetId: songEntry.padPresetId,
                padIntroOutroOnly: songEntry.padIntroOutroOnly,
                artworkData: loadedArtwork,
                clickSource: resolvedClickSource,
                guideSource: resolvedGuideSource,
                guideVoice: resolvedGuide.voice,
                guideFallbackVoice: resolvedFallback.voice,
                clickSound: (songEntry.usesDefaultClickSound == true) ? ClickSoundType.defaultSound : (songEntry.clickSound ?? ClickSoundType.defaultSound),
                usesDefaultClickSound: songEntry.usesDefaultClickSound ?? (songEntry.clickSound == nil),
                usesDefaultGuideVoice: resolvedGuide.usesDefault,
                usesDefaultGuideFallback: resolvedFallback.usesDefault,
                clickAccentEnabled: songEntry.clickAccentEnabled ?? true,
                clickQuarterEnabled: songEntry.clickQuarterEnabled ?? true,
                clickEighthEnabled: songEntry.clickEighthEnabled ?? true,
                clickSixteenthEnabled: songEntry.clickSixteenthEnabled ?? false,
                clickAccentVolume: songEntry.clickAccentVolume ?? 0.80,
                clickQuarterVolume: songEntry.clickQuarterVolume ?? 0.80,
                clickEighthVolume: songEntry.clickEighthVolume ?? 0.70,
                clickSixteenthVolume: songEntry.clickSixteenthVolume ?? 0.0,
                guideCountInEnabled: songEntry.guideCountInEnabled ?? true,
                speakDirectionalCuesOnUploadedGuide: songEntry.speakDirectionalCuesOnUploadedGuide ?? true,
                guideSectionsVolume: songEntry.guideSectionsVolume ?? 0.80,
                guideSectionsEnabled: songEntry.guideSectionsEnabled ?? true,
                guideDirectionsVolume: songEntry.guideDirectionsVolume ?? 0.80,
                guideDirectionsEnabled: songEntry.guideDirectionsEnabled ?? true,
                guideFallbackVolume: songEntry.guideFallbackVolume ?? 0.80,
                guideFallbackEnabled: songEntry.guideFallbackEnabled ?? true,
                autoInfiniteLoop: songEntry.autoInfiniteLoop ?? false,
                excludesClickAndGuide: songEntry.excludesClickAndGuide ?? false,
                chart: songEntry.chart,
                chartPdfData: songEntry.chartPdfData,
                chartVariants: readChartVariantSidecars(meta: songEntry, from: songDir),
                skipInJellyCharts: songEntry.skipInJellyCharts ?? false,
                chartsUpdatedAt: songEntry.chartsUpdatedAt,
                playbackContentKey: songEntry.playbackContentKey
            )
            song.timeSignatureChanges = songEntry.timeSignatureChanges
            song.tempoEvents = songEntry.tempoEvents
            song.keyChanges = songEntry.keyChanges
            song.sourceSongId = songEntry.sourceSongId
            
            restoredSongs.append(song)
            songsPlaceholderData.append((song: song, tracks: placeholderTracks))
            let previewPeaks = SongPackageMetadata.decodeCompositePreview(songEntry.compositeWaveformPreviewData)
            if !previewPeaks.isEmpty {
                previewWaveformsBySongId[song.id] = previewPeaks
            }
        }
        
        let setlist = Setlist(
            id: sessionMeta.id,
            name: sessionMeta.name,
            date: sessionMeta.date,
            serviceType: sessionMeta.serviceType,
            serviceTypeId: sessionMeta.serviceTypeId,
            serviceTime: sessionMeta.serviceTime,
            serviceTimes: sessionMeta.serviceTimes,
            scheduledDate: sessionMeta.scheduledDate,
            songs: restoredSongs
        )
        
        return HydratedSessionMetadata(
            setlist: setlist,
            currentSongIndex: sessionMeta.currentSongIndex,
            songEntries: sessionMeta.songEntries,
            songsPlaceholderData: songsPlaceholderData,
            sourceURL: sourceURL,
            isDirectorySource: isDirectorySource,
            needsArchiveExtractionForStems: !isDirectorySource && anyMissingFromStemCache,
            metadataRootFolder: rootFolder,
            cleanupFolder: cleanupFolder,
            lastSavedRevisionId: sessionMeta.lastSavedRevisionId,
            lastSavedByDeviceId: sessionMeta.lastSavedByDeviceId,
            previewWaveformsBySongId: previewWaveformsBySongId
        )
    }

    public func loadSongTrackMetadataFromSession(songId: UUID, sessionURL: URL) -> [TrackFileMetadata]? {
        let jsonURL = sessionURL.appendingPathComponent("session.json")
        guard FileManager.default.fileExists(atPath: jsonURL.path) else { return nil }
        if LibraryBrowserManager.isCloudStorageURL(jsonURL) && !LibraryBrowserManager.checkIsDownloaded(at: jsonURL) {
            return nil
        }
        guard let data = try? Data(contentsOf: jsonURL),
              let sessionMeta = try? JSONDecoder().decode(SessionPackageMetadata.self, from: data),
              let idx = sessionMeta.songEntries.firstIndex(where: { $0.id == songId }) else {
            return nil
        }
        let songEntry = sessionMeta.songEntries[idx]
        let songDir = Self.resolveSessionSongDirectory(rootFolder: sessionURL, songId: songEntry.id, fallbackIndex: idx)
        let sidecarPeaks = loadPeaksSidecarMap(from: songDir, triggerDownload: false)
        guard !sidecarPeaks.isEmpty else {
            return songEntry.tracks
        }
        return songEntry.tracks.map { tm in
            guard tm.waveformPeaksData == nil, let p = sidecarPeaks[tm.id], !p.isEmpty else {
                return tm
            }
            var copy = tm
            copy.waveformPeaksData = TrackFileMetadata.encodePeaks(p)
            return copy
        }
    }
    
    public struct LocalLibrarySongEntry: @unchecked Sendable {
        public let meta: SongPackageMetadata
        public let packageURL: URL
    }

    public func buildLocalLibraryStemIndex(in songsDirectoryOverride: URL? = nil) -> [LocalLibrarySongEntry] {
        let fm = FileManager.default
        let localSongsDir: URL
        if let override = songsDirectoryOverride {
            localSongsDir = override
        } else {
            guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                return []
            }
            localSongsDir = appSupport.appendingPathComponent("PeanutButter/Songs", isDirectory: true)
        }
        guard let entries = try? fm.contentsOfDirectory(
            at: localSongsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let decoder = JSONDecoder()
        var index: [LocalLibrarySongEntry] = []
        for pkgURL in entries where pkgURL.pathExtension.lowercased() == "pbsong" {
            let metaURL = pkgURL.appendingPathComponent("song.json")
            guard let data = try? Data(contentsOf: metaURL),
                  let localMeta = try? decoder.decode(SongPackageMetadata.self, from: data) else {
                continue
            }
            index.append(LocalLibrarySongEntry(meta: localMeta, packageURL: pkgURL))
        }
        return index
    }

    /// Returns the set of track IDs for `songEntry` already available locally in `StemCache`
    /// or inside a matching local `.pbsong` package in the user's Local Songs library.
    public func locallyAvailableTrackIds(
        for songEntry: SongPackageMetadata,
        localLibraryIndex: [LocalLibrarySongEntry]? = nil
    ) -> Set<UUID> {
        let localStems = resolveLocalLibraryStemURLs(for: songEntry, localLibraryIndex: localLibraryIndex)
        var satisfied = Set<UUID>()
        for tm in songEntry.tracks where !tm.relativeAudioPath.isEmpty {
            if hasValidCachedStem(for: tm.id) {
                satisfied.insert(tm.id)
            } else if let localURL = localStems.byId[tm.id] ?? localStems.byName[tm.name.lowercased()],
                      hasValidStemFile(at: localURL) {
                satisfied.insert(tm.id)
            }
        }
        return satisfied
    }

    /// Fires non-blocking iCloud download requests for all uncached stems across the ordered song entries
    /// so macOS FileProvider / bird pipelines downloads in the background while earlier songs decode.
    /// Tracks already satisfied by a local `.pbsong` or `StemCache` are skipped completely.
    public func prefetchCloudStems(
        for songEntries: [SongPackageMetadata],
        rootFolder: URL,
        localLibraryIndex: [LocalLibrarySongEntry]? = nil
    ) {
        let resolvedLocalIndex = localLibraryIndex ?? buildLocalLibraryStemIndex()
        let stemsRoots = candidateCloudStemsRoots(for: rootFolder)

        for entry in songEntries {
            let satisfied = locallyAvailableTrackIds(for: entry, localLibraryIndex: resolvedLocalIndex)
            let hasUncached = entry.tracks.contains {
                !$0.relativeAudioPath.isEmpty && !hasValidCachedStem(for: $0.id) && !satisfied.contains($0.id)
            }
            guard hasUncached else { continue }

            // 1. Trigger download of the single atomic `<sId>.pbstems` pack if present for any candidate ID
            var foundPackForSong = false
            let candidateIds = candidatePackSongIds(for: entry)
            for stemsRoot in stemsRoots {
                for sId in candidateIds {
                    let packURL = resolveCloudStemPackURL(cloudStemsDir: stemsRoot, songId: sId)
                    if Self.cloudItemOrPlaceholderExists(at: packURL) {
                        foundPackForSong = true
                        if !LibraryBrowserManager.checkIsDownloaded(at: packURL) {
                            LibraryBrowserManager.triggerCloudDownload(at: packURL)
                        }
                    }
                }
            }

            // 2. Only trigger legacy loose stem files when no atomic `.pbstems` pack exists
            guard !foundPackForSong else { continue }
            for tm in entry.tracks where !tm.relativeAudioPath.isEmpty && !hasValidCachedStem(for: tm.id) && !satisfied.contains(tm.id) {
                if let url = resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: false) {
                    if !LibraryBrowserManager.checkIsDownloaded(at: url) {
                        LibraryBrowserManager.triggerCloudDownload(at: url)
                    }
                }
            }
        }
    }

    public struct SongAudioDecodeResult: @unchecked Sendable {
        public let tracks: [(StemTrack, AVAudioPCMBuffer)]
        public let transposedBuffers: [UUID: AVAudioPCMBuffer]
        public let hydratedAudioTrackIds: Set<UUID>
    }

    /// Stage 2 helper: Ensures archive stems are extracted if needed and decodes a single song's audio buffers in parallel.
    public func decodeSongEntryAudio(
        songEntry: SongPackageMetadata,
        songIndex: Int = 0,
        rootFolder: URL,
        canonicalFormat: AVAudioFormat?,
        localLibraryIndex: [LocalLibrarySongEntry]? = nil,
        keepPCMInMemory: Bool = true,
        compactInt16: Bool = false,
        maxTrackConcurrency: Int? = nil,
        isCancelled: (() -> Bool)? = nil,
        progressHandler: ((Int, Int) -> Void)? = nil
    ) -> (tracks: [(StemTrack, AVAudioPCMBuffer)], transposedBuffers: [UUID: AVAudioPCMBuffer]) {
        let res = decodeSongEntryAudioWithStatus(
            songEntry: songEntry,
            songIndex: songIndex,
            rootFolder: rootFolder,
            canonicalFormat: canonicalFormat,
            localLibraryIndex: localLibraryIndex,
            keepPCMInMemory: keepPCMInMemory,
            compactInt16: compactInt16,
            maxTrackConcurrency: maxTrackConcurrency,
            isCancelled: isCancelled,
            progressHandler: progressHandler
        )
        return (res.tracks, res.transposedBuffers)
    }

    /// Stage 2 helper that preserves all Stage-1 `StemTrack` entries (emitting 1-frame silent stubs on failure/cancel)
    /// and reports exactly which audio track IDs successfully hydrated. Supports incremental retries via `alreadyHydratedTrackIds`.
    public func decodeSongEntryAudioWithStatus(
        songEntry: SongPackageMetadata,
        songIndex: Int = 0,
        rootFolder: URL,
        canonicalFormat: AVAudioFormat?,
        localLibraryIndex: [LocalLibrarySongEntry]? = nil,
        keepPCMInMemory: Bool = true,
        compactInt16: Bool = false,
        alreadyHydratedTrackIds: Set<UUID> = [],
        maxTrackConcurrency: Int? = nil,
        isCancelled: (() -> Bool)? = nil,
        progressHandler: ((Int, Int) -> Void)? = nil,
        stageProgressHandler: ((CloudUnpackProgress) -> Void)? = nil
    ) -> SongAudioDecodeResult {
        let songDir = Self.resolveSessionSongDirectory(rootFolder: rootFolder, songId: songEntry.id, fallbackIndex: songIndex)
        let preloadedPeaks = loadPeaksSidecarMap(from: songDir, triggerDownload: true, timeout: 6.0, isCancelled: isCancelled)
        let result = decodeSongEntryInternal(
            songEntry: songEntry,
            rootFolder: rootFolder,
            chartSidecarFolder: songDir,
            artworkOverride: songEntry.artworkData,
            canonicalFormat: canonicalFormat,
            preloadedPeaksByTrackId: preloadedPeaks,
            localLibraryIndex: localLibraryIndex,
            keepPCMInMemory: keepPCMInMemory,
            compactInt16: compactInt16,
            alreadyHydratedTrackIds: alreadyHydratedTrackIds,
            maxTrackConcurrency: maxTrackConcurrency,
            isCancelled: isCancelled,
            progressHandler: progressHandler,
            stageProgressHandler: stageProgressHandler
        )
        return SongAudioDecodeResult(
            tracks: result.tracks,
            transposedBuffers: result.transposedBuffers,
            hydratedAudioTrackIds: result.hydratedAudioTrackIds
        )
    }
    
    public func extractFullArchiveForHydration(archiveURL: URL, toFolderURL: URL) throws {
        try unzipArchive(archiveURL: archiveURL, toFolderURL: toFolderURL)
    }
    
    // MARK: - Parallel Song & Track Decoding Helper

    /// Checks the local Songs library (`~/Library/Application Support/PeanutButter/Songs`) for a
    /// matching `.pbsong` package (by song ID, or by title + artist + BPM) and returns stem file
    /// URLs indexed by track ID and lowercased track name so cloud setlists can reuse local stems
    /// without re-downloading them.
    private func resolveLocalLibraryStemURLs(
        for songEntry: SongPackageMetadata,
        localLibraryIndex: [LocalLibrarySongEntry]? = nil
    ) -> (byId: [UUID: URL], byName: [String: URL]) {
        let fm = FileManager.default
        let entries = localLibraryIndex ?? buildLocalLibraryStemIndex()
        let exactSongIds = Set(candidatePackSongIds(for: songEntry))
        let targetMaxDuration = songEntry.tracks.compactMap { $0.duration }.filter { $0 > 1.0 }.max()

        for entry in entries {
            let localMeta = entry.meta
            let pkgURL = entry.packageURL

            let idMatches = exactSongIds.contains(localMeta.id) || (localMeta.sourceSongId.map { exactSongIds.contains($0) } ?? false)
            let titleMatches = localMeta.title.localizedCaseInsensitiveCompare(songEntry.title) == .orderedSame
            let artistMatches = localMeta.artist.isEmpty || songEntry.artist.isEmpty ||
                localMeta.artist.localizedCaseInsensitiveCompare(songEntry.artist) == .orderedSame
            let bpmMatches = abs(localMeta.originalBPM - songEntry.originalBPM) < 0.5
            let contentKeyConflicts: Bool = {
                guard let a = localMeta.playbackContentKey, !a.isEmpty,
                      let b = songEntry.playbackContentKey, !b.isEmpty else {
                    return false
                }
                return a != b
            }()
            let contentKeyMatches: Bool = {
                guard let a = localMeta.playbackContentKey, !a.isEmpty,
                      let b = songEntry.playbackContentKey, !b.isEmpty else {
                    return false
                }
                return a == b
            }()
            let durationMatches: Bool = {
                guard let targetDur = targetMaxDuration,
                      let localDur = localMeta.tracks.compactMap({ $0.duration }).filter({ $0 > 1.0 }).max() else {
                    return false
                }
                return abs(localDur - targetDur) <= 1.0
            }()

            if idMatches || (titleMatches && artistMatches && bpmMatches && !contentKeyConflicts && (contentKeyMatches || durationMatches)) {
                var byId: [UUID: URL] = [:]
                var byName: [String: URL] = [:]
                for lt in localMeta.tracks where !lt.relativeAudioPath.isEmpty {
                    guard let stemURL = Self.containedFileURL(baseDirectory: pkgURL, relativePath: lt.relativeAudioPath) else {
                        continue
                    }
                    if fm.fileExists(atPath: stemURL.path) {
                        byId[lt.id] = stemURL
                        byName[lt.name.lowercased()] = stemURL
                    }
                }
                if !byId.isEmpty {
                    return (byId, byName)
                }
            }
        }
        return ([:], [:])
    }

    private func decodeSongEntry(
        songEntry: SongPackageMetadata,
        rootFolder: URL,
        chartSidecarFolder: URL? = nil,
        artworkOverride: Data?,
        canonicalFormat: AVAudioFormat?,
        preloadedPeaksByTrackId: [UUID: [Float]] = [:],
        localLibraryIndex: [LocalLibrarySongEntry]? = nil,
        keepPCMInMemory: Bool = true,
        maxTrackConcurrency: Int? = nil,
        isCancelled: (() -> Bool)? = nil,
        progressHandler: ((Int, Int) -> Void)? = nil
    ) -> (song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)], transposedBuffers: [UUID: AVAudioPCMBuffer]) {
        let res = decodeSongEntryInternal(
            songEntry: songEntry,
            rootFolder: rootFolder,
            chartSidecarFolder: chartSidecarFolder,
            artworkOverride: artworkOverride,
            canonicalFormat: canonicalFormat,
            preloadedPeaksByTrackId: preloadedPeaksByTrackId,
            localLibraryIndex: localLibraryIndex,
            keepPCMInMemory: keepPCMInMemory,
            alreadyHydratedTrackIds: [],
            maxTrackConcurrency: maxTrackConcurrency,
            isCancelled: isCancelled,
            progressHandler: progressHandler
        )
        return (res.song, res.tracks, res.transposedBuffers)
    }

    private func decodeSongEntryInternal(
        songEntry: SongPackageMetadata,
        rootFolder: URL,
        chartSidecarFolder: URL? = nil,
        artworkOverride: Data?,
        canonicalFormat: AVAudioFormat?,
        preloadedPeaksByTrackId: [UUID: [Float]] = [:],
        localLibraryIndex: [LocalLibrarySongEntry]? = nil,
        keepPCMInMemory: Bool = true,
        compactInt16: Bool = false,
        alreadyHydratedTrackIds: Set<UUID> = [],
        maxTrackConcurrency: Int? = nil,
        isCancelled: (() -> Bool)? = nil,
        progressHandler: ((Int, Int) -> Void)? = nil,
        stageProgressHandler: ((CloudUnpackProgress) -> Void)? = nil
    ) -> (song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)], transposedBuffers: [UUID: AVAudioPCMBuffer], hydratedAudioTrackIds: Set<UUID>) {
        let fm = FileManager.default
        let trackCount = songEntry.tracks.count
        let localStems = resolveLocalLibraryStemURLs(for: songEntry, localLibraryIndex: localLibraryIndex)
        let satisfiedTrackIds = locallyAvailableTrackIds(for: songEntry, localLibraryIndex: localLibraryIndex)
            .union(alreadyHydratedTrackIds)
        
        struct DecodedTrackItem {
            let track: StemTrack
            let buffer: AVAudioPCMBuffer
            let persistentURL: URL?
            let transposedBuffer: AVAudioPCMBuffer?
            let didHydrateAudio: Bool
        }
        
        let fallbackFormat = canonicalFormat ?? AVAudioFormat(standardFormatWithSampleRate: 48000.0, channels: 2)!
        let fallbackSongDur = songEntry.sections.map { $0.endTime }.max() ?? 0.0

        func makeStubItem(for tm: TrackFileMetadata, resolvedURL: URL?, didHydrate: Bool = false) -> DecodedTrackItem {
            let tinyBuf = AVAudioPCMBuffer(pcmFormat: fallbackFormat, frameCapacity: 1)!
            tinyBuf.frameLength = 1
            let stemTrack = StemTrack(
                id: tm.id,
                name: tm.name,
                role: tm.role,
                fileURL: resolvedURL,
                sourceFileURL: tm.sourceFilePath.map { URL(fileURLWithPath: $0) }
                    ?? self.lookupLocalLosslessSourceURL(for: tm.id),
                volume: tm.volume,
                pan: tm.pan,
                isMuted: tm.isMuted,
                isSoloed: tm.isSoloed,
                isSoloSafe: tm.isSoloSafe,
                isIncluded: tm.isIncluded,
                routing: tm.routing,
                assignedBusName: tm.assignedBusName,
                includeInWaveform: tm.includeInWaveform
            )
            stemTrack.duration = (tm.duration ?? 0.0) > 0 ? (tm.duration ?? fallbackSongDur) : fallbackSongDur
            stemTrack.waveformPeaks = preloadedPeaksByTrackId[tm.id] ?? TrackFileMetadata.decodePeaks(tm.waveformPeaksData)
            return DecodedTrackItem(track: stemTrack, buffer: tinyBuf, persistentURL: resolvedURL, transposedBuffer: nil, didHydrateAudio: didHydrate)
        }
        
        let decodedBox = UnsafeMutableBufferPointer<DecodedTrackItem?>.allocate(capacity: max(1, trackCount))
        decodedBox.initialize(repeating: nil)
        defer {
            decodedBox.deinitialize()
            decodedBox.deallocate()
        }
        
        let progressLock = NSLock()
        var completedTracks = alreadyHydratedTrackIds.count
        // Limit active blocking cloud download waits per song so 30+ stems don't expire their timeout while queued behind earlier stems
        let cloudDownloadSemaphore = DispatchSemaphore(value: 4)
        
        if trackCount > 0 {
            var packReportedProgress = false
            let hasMissingUnpackTrack = songEntry.tracks.contains {
                !$0.relativeAudioPath.isEmpty && !alreadyHydratedTrackIds.contains($0.id) && !satisfiedTrackIds.contains($0.id)
            }
            if hasMissingUnpackTrack {
                // Unpack the single atomic `<songId>.pbstems` pack (if present) directly into StemCache first
                // unless all tracks are already satisfied by local .pbsong packages or StemCache.
                _ = self.unpackCloudStemPackIfNeeded(
                    for: songEntry,
                    rootFolder: rootFolder,
                    satisfiedTrackIds: satisfiedTrackIds,
                    isCancelled: isCancelled,
                    progressHandler: { packFrac in
                        packReportedProgress = true
                        if let progressHandler = progressHandler {
                            let scaled = max(0, min(800, Int((packFrac * 800.0).rounded())))
                            progressHandler(scaled, 1000)
                        }
                    },
                    stageProgressHandler: stageProgressHandler
                )
            }

            // Only queue legacy loose uncached cloud stems when no atomic `.pbstems` pack exists (handled per-track via materialize/coordinate)

            let defaultConcurrency = max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))
            let workerCount = max(1, min(trackCount, maxTrackConcurrency ?? defaultConcurrency))
            let nextIndexLock = NSLock()
            var nextIndex = 0

            func processTrack(at idx: Int) {
                let tm = songEntry.tracks[idx]
                if alreadyHydratedTrackIds.contains(tm.id) {
                    let cachedURL = self.cachedStemURL(for: tm.id)
                    let resolvedURL = self.hasValidCachedStem(for: tm.id)
                        ? cachedURL
                        : self.resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: false, skipCloudExistenceCheck: true)
                    decodedBox[idx] = makeStubItem(for: tm, resolvedURL: resolvedURL, didHydrate: true)
                    return
                }
                defer {
                    if let progressHandler = progressHandler {
                        progressLock.lock()
                        completedTracks += 1
                        let done = min(trackCount, completedTracks)
                        progressLock.unlock()
                        if packReportedProgress {
                            let scaled = 800 + (done * 200) / trackCount
                            progressHandler(scaled, 1000)
                        } else {
                            progressHandler(done, trackCount)
                        }
                    }
                }
                if isCancelled?() == true {
                    let resolvedURL = tm.relativeAudioPath.isEmpty ? nil : self.resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: false, skipCloudExistenceCheck: true)
                    decodedBox[idx] = makeStubItem(for: tm, resolvedURL: resolvedURL, didHydrate: false)
                    return
                }
                let cachedURL = self.cachedStemURL(for: tm.id)
                
                // Case 1: Generated Click / Guide track with no audio file on disk
                if tm.relativeAudioPath.isEmpty {
                    decodedBox[idx] = makeStubItem(for: tm, resolvedURL: nil, didHydrate: false)
                    return
                }
                
                let packageAudioURL = self.resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: false)
                let sourceAudioURL: URL
                var usedCachedStem = false
                if self.hasValidCachedStem(for: tm.id) {
                    sourceAudioURL = cachedURL
                    usedCachedStem = true
                } else if let localStemURL = localStems.byId[tm.id] ?? localStems.byName[tm.name.lowercased()],
                          self.hasValidStemFile(at: localStemURL) {
                    sourceAudioURL = localStemURL
                } else if let pkgURL = packageAudioURL {
                    if !LibraryBrowserManager.checkIsDownloaded(at: pkgURL) {
                        cloudDownloadSemaphore.wait()
                        defer { cloudDownloadSemaphore.signal() }
                        if isCancelled?() == true {
                            decodedBox[idx] = makeStubItem(for: tm, resolvedURL: pkgURL, didHydrate: false)
                            return
                        }
                        LibraryBrowserManager.ensureCloudItemDownloaded(at: pkgURL, timeout: 120.0, isCancelled: isCancelled)
                    }
                    if isCancelled?() == true {
                        decodedBox[idx] = makeStubItem(for: tm, resolvedURL: pkgURL, didHydrate: false)
                        return
                    }
                    if fm.fileExists(atPath: pkgURL.path) {
                        sourceAudioURL = pkgURL
                    } else if let fallbackURL = self.resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: true),
                              fm.fileExists(atPath: fallbackURL.path) {
                        sourceAudioURL = fallbackURL
                    } else {
                        decodedBox[idx] = makeStubItem(for: tm, resolvedURL: pkgURL, didHydrate: false)
                        return
                    }
                } else {
                    decodedBox[idx] = makeStubItem(for: tm, resolvedURL: nil, didHydrate: false)
                    return
                }
                
                let tempoChanged = abs(songEntry.bpm - songEntry.originalBPM) > 0.005
                let entryKeyChangeSig = songEntry.pitchKeyChangeSignature
                if !keepPCMInMemory {
                    if !tempoChanged,
                       let transRel = tm.relativeTransposedAudioPath,
                       !transRel.isEmpty,
                       tm.transposedSemitones == songEntry.transposeSemitones,
                       let transAudioURL = self.resolvePackageStemURL(relativePath: transRel, rootFolder: rootFolder),
                       fm.fileExists(atPath: transAudioURL.path) {
                        let ext = transAudioURL.pathExtension.isEmpty ? "m4a" : transAudioURL.pathExtension.lowercased()
                        let cacheDir = self.transposedStemCacheDirectory(
                            songId: songEntry.id,
                            semitones: songEntry.transposeSemitones,
                            preserveVocalFormants: songEntry.preserveVocalFormants,
                            bpm: songEntry.bpm,
                            originalBPM: songEntry.originalBPM,
                            keyChangeSignature: entryKeyChangeSig
                        )
                        let destTransURL = cacheDir.appendingPathComponent("\(tm.id.uuidString).\(ext)")
                        if !fm.fileExists(atPath: destTransURL.path) {
                            try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                            try? self.linkOrCopyFile(from: transAudioURL, to: destTransURL)
                        }
                    }

                    var cacheReady = self.hasValidCachedStem(for: tm.id)
                    if !cacheReady && sourceAudioURL.pathExtension.lowercased() == "m4a" && fm.fileExists(atPath: sourceAudioURL.path) {
                        try? fm.createDirectory(at: self.stemCacheDirectory, withIntermediateDirectories: true)
                        try? self.linkOrCopyFile(from: sourceAudioURL, to: cachedURL)
                        cacheReady = self.hasValidCachedStem(for: tm.id)
                    }
                    if cacheReady {
                        guard let tinyBuf = AVAudioPCMBuffer(pcmFormat: fallbackFormat, frameCapacity: 1) else { return }
                        tinyBuf.frameLength = 1
                        let stemTrack = StemTrack(
                            id: tm.id,
                            name: tm.name,
                            role: tm.role,
                            fileURL: cachedURL,
                            sourceFileURL: tm.sourceFilePath.map { URL(fileURLWithPath: $0) }
                                ?? self.lookupLocalLosslessSourceURL(for: tm.id),
                            volume: tm.volume,
                            pan: tm.pan,
                            isMuted: tm.isMuted,
                            isSoloed: tm.isSoloed,
                            isSoloSafe: tm.isSoloSafe,
                            isIncluded: tm.isIncluded,
                            routing: tm.routing,
                            assignedBusName: tm.assignedBusName,
                            includeInWaveform: tm.includeInWaveform
                        )
                        stemTrack.duration = (tm.duration ?? 0.0) > 0 ? (tm.duration ?? fallbackSongDur) : fallbackSongDur
                        stemTrack.waveformPeaks = preloadedPeaksByTrackId[tm.id] ?? TrackFileMetadata.decodePeaks(tm.waveformPeaksData)
                        decodedBox[idx] = DecodedTrackItem(track: stemTrack, buffer: tinyBuf, persistentURL: cachedURL, transposedBuffer: nil, didHydrateAudio: true)
                        return
                    }
                }

                var decodedRaw = try? self.readPCMBuffer(from: sourceAudioURL)
                if decodedRaw == nil && usedCachedStem {
                    // Evict corrupted/incomplete cached stem and retry from cloud/package source
                    try? fm.removeItem(at: cachedURL)
                    if let pkgURL = packageAudioURL {
                        if !LibraryBrowserManager.checkIsDownloaded(at: pkgURL) {
                            cloudDownloadSemaphore.wait()
                            defer { cloudDownloadSemaphore.signal() }
                            LibraryBrowserManager.ensureCloudItemDownloaded(at: pkgURL, timeout: 120.0, isCancelled: isCancelled)
                        }
                        if isCancelled?() == true {
                            decodedBox[idx] = makeStubItem(for: tm, resolvedURL: pkgURL, didHydrate: false)
                            return
                        }
                        if fm.fileExists(atPath: pkgURL.path) {
                            decodedRaw = try? self.readPCMBuffer(from: pkgURL)
                        }
                    }
                } else if decodedRaw == nil {
                    for _ in 0..<3 {
                        if isCancelled?() == true {
                            decodedBox[idx] = makeStubItem(for: tm, resolvedURL: sourceAudioURL, didHydrate: false)
                            return
                        }
                        if LibraryBrowserManager.isCloudStorageURL(sourceAudioURL) && !LibraryBrowserManager.checkIsDownloaded(at: sourceAudioURL) {
                            cloudDownloadSemaphore.wait()
                            LibraryBrowserManager.ensureCloudItemDownloaded(at: sourceAudioURL, timeout: 60.0, isCancelled: isCancelled)
                            cloudDownloadSemaphore.signal()
                        }
                        Thread.sleep(forTimeInterval: 0.4)
                        if let retryBuf = try? self.readPCMBuffer(from: sourceAudioURL) {
                            decodedRaw = retryBuf
                            break
                        }
                    }
                }
                guard let rawBuffer = decodedRaw else {
                    decodedBox[idx] = makeStubItem(for: tm, resolvedURL: packageAudioURL ?? sourceAudioURL, didHydrate: false)
                    return
                }
                let finalBuffer: AVAudioPCMBuffer
                if let targetFmt = canonicalFormat {
                    finalBuffer = Self.normalizeBuffer(rawBuffer, to: targetFmt, compactInt16: keepPCMInMemory && compactInt16)
                } else {
                    finalBuffer = (keepPCMInMemory && compactInt16) ? CompactPCMBuffer.compressToCompactInt16(rawBuffer) : rawBuffer
                }
                
                // Read optional pre-rendered transposed/time-stretched buffer if saved in package or disk cache
                var transposedBuffer: AVAudioPCMBuffer? = nil
                if keepPCMInMemory {
                    if !tempoChanged, entryKeyChangeSig.isEmpty, let transRel = tm.relativeTransposedAudioPath, !transRel.isEmpty, tm.transposedSemitones == songEntry.transposeSemitones {
                        if let transAudioURL = self.resolvePackageStemURL(relativePath: transRel, rootFolder: rootFolder),
                           fm.fileExists(atPath: transAudioURL.path),
                           let rawTrans = try? self.readPCMBuffer(from: transAudioURL),
                           rawTrans.frameLength > 100 {
                            transposedBuffer = canonicalFormat != nil
                                ? Self.normalizeBuffer(rawTrans, to: canonicalFormat!, compactInt16: compactInt16)
                                : (compactInt16 ? CompactPCMBuffer.compressToCompactInt16(rawTrans) : rawTrans)
                        }
                    }
                    if transposedBuffer == nil && (songEntry.transposeSemitones != 0 || tempoChanged || !entryKeyChangeSig.isEmpty) {
                        let cat = StemCategory.category(for: tm.name, role: tm.role)
                        let isClickOrGuideRole = (cat == .click || cat == .guide || tm.role == .click || tm.role == .guide)
                        let isGeneratedClickOrGuide = (cat == .click && songEntry.clickSource == .generated)
                            || (cat == .guide && songEntry.guideSource == .generated)
                            || (isClickOrGuideRole && tm.relativeAudioPath.isEmpty)
                        let shouldCheckCache = tempoChanged ? !isGeneratedClickOrGuide : !isClickOrGuideRole
                        if shouldCheckCache {
                            // 1. Check content-addressed per-stem cache first (recording ownership on hit)
                            if let targetFmt = canonicalFormat {
                                let origBPM = songEntry.originalBPM > 0 ? songEntry.originalBPM : songEntry.bpm
                                let tempoScale = songEntry.bpm / max(20.0, origBPM)
                                let isVocal = (!isClickOrGuideRole && (cat == .vocals || tm.assignedBusName.lowercased() == "vocals"))
                                let losslessCandidate: URL? = {
                                    let candidates: [URL?] = [
                                        tm.sourceFilePath.map { URL(fileURLWithPath: $0) },
                                        self.lookupLocalLosslessSourceURL(for: tm.id),
                                        MultitrackAudioEngine.isLosslessAudioURL(sourceAudioURL) ? sourceAudioURL : nil
                                    ]
                                    for c in candidates {
                                        if let u = c, MultitrackAudioEngine.isLosslessAudioURL(u), fm.fileExists(atPath: u.path) {
                                            return u
                                        }
                                    }
                                    return nil
                                }()
                                let hashSourceURL = losslessCandidate ?? sourceAudioURL
                                if let desc = self.makeContentStemCacheDescriptor(
                                    sourceFileURL: hashSourceURL,
                                    canonicalFormat: targetFmt,
                                    inputFrames: Int(finalBuffer.frameLength),
                                    semitones: songEntry.transposeSemitones,
                                    isVocal: isVocal,
                                    isClickOrGuide: isClickOrGuideRole,
                                    preserveVocalFormants: songEntry.preserveVocalFormants,
                                    tempoScale: tempoScale,
                                    hasPitchKeyChanges: !entryKeyChangeSig.isEmpty,
                                    keyChangeSignature: entryKeyChangeSig
                                ) {
                                    let owners = ContentAddressedTransposedCache.ownerSongIds(for: songEntry)
                                    if let loaded = self.contentTransposedCache.loadStem(
                                        forCacheKey: desc.cacheKey,
                                        canonicalFormat: targetFmt,
                                        compactInt16: compactInt16,
                                        ownerSongIds: owners
                                    ) {
                                        let mKey = ContentAddressedTransposedCache.songTransformManifestKey(
                                            songId: songEntry.id,
                                            sampleRateHz: Int(targetFmt.sampleRate.rounded()),
                                            semitones: songEntry.transposeSemitones,
                                            preserveVocalFormants: songEntry.preserveVocalFormants,
                                            bpm: songEntry.bpm,
                                            originalBPM: songEntry.originalBPM,
                                            keyChangeSignature: entryKeyChangeSig
                                        )
                                        self.contentTransposedCache.recordSongTrackMapping(
                                            manifestKey: mKey,
                                            trackId: tm.id,
                                            cacheKey: desc.cacheKey
                                        )
                                        transposedBuffer = loaded
                                    }
                                }
                            }
                            // 2. Fallback to legacy per-song transposed_* directory
                            if transposedBuffer == nil {
                                let cacheDir = self.transposedStemCacheDirectory(
                                    songId: songEntry.id,
                                    semitones: songEntry.transposeSemitones,
                                    preserveVocalFormants: songEntry.preserveVocalFormants,
                                    bpm: songEntry.bpm,
                                    originalBPM: songEntry.originalBPM,
                                    keyChangeSignature: entryKeyChangeSig
                                )
                                let diskWavURL = cacheDir.appendingPathComponent("\(tm.id.uuidString).wav")
                                let diskM4aURL = cacheDir.appendingPathComponent("\(tm.id.uuidString).m4a")
                                let diskTransURL = fm.fileExists(atPath: diskWavURL.path) ? diskWavURL : diskM4aURL
                                if fm.fileExists(atPath: diskTransURL.path) {
                                    if let rawTrans = try? self.readPCMBuffer(from: diskTransURL), rawTrans.frameLength > 100 {
                                        transposedBuffer = canonicalFormat != nil
                                            ? Self.normalizeBuffer(rawTrans, to: canonicalFormat!, compactInt16: compactInt16)
                                            : (compactInt16 ? CompactPCMBuffer.compressToCompactInt16(rawTrans) : rawTrans)
                                    } else {
                                        try? fm.removeItem(at: diskTransURL)
                                    }
                                }
                            }
                        }
                    }
                }
                
                // Ensure StemCache holds the compressed .m4a so tempDir can be safely deleted and future saves are instant
                if sourceAudioURL.pathExtension.lowercased() == "m4a" {
                    if !self.hasValidCachedStem(for: tm.id) {
                        try? fm.createDirectory(at: self.stemCacheDirectory, withIntermediateDirectories: true)
                        try? self.linkOrCopyFile(from: sourceAudioURL, to: cachedURL)
                    }
                } else if !keepPCMInMemory {
                    if !self.hasValidCachedStem(for: tm.id) {
                        try? fm.createDirectory(at: self.stemCacheDirectory, withIntermediateDirectories: true)
                        let tempFile = self.stemCacheDirectory.appendingPathComponent("tmp_sync_\(UUID().uuidString).m4a")
                        defer { try? fm.removeItem(at: tempFile) }
                        if (try? self.writeCompressedStem(finalBuffer, to: tempFile)) != nil {
                            if fm.fileExists(atPath: cachedURL.path) {
                                try? fm.removeItem(at: cachedURL)
                            }
                            try? fm.moveItem(at: tempFile, to: cachedURL)
                        }
                    }
                } else {
                    self.cacheStemInBackground(trackId: tm.id, buffer: finalBuffer)
                }
                
                let persistentURL = self.hasValidCachedStem(for: tm.id) ? cachedURL : sourceAudioURL
                let stemTrack = StemTrack(
                    id: tm.id,
                    name: tm.name,
                    role: tm.role,
                    fileURL: persistentURL,
                    sourceFileURL: tm.sourceFilePath.map { URL(fileURLWithPath: $0) }
                        ?? self.lookupLocalLosslessSourceURL(for: tm.id),
                    volume: tm.volume,
                    pan: tm.pan,
                    isMuted: tm.isMuted,
                    isSoloed: tm.isSoloed,
                    isSoloSafe: tm.isSoloSafe,
                    isIncluded: tm.isIncluded,
                    routing: tm.routing,
                    assignedBusName: tm.assignedBusName,
                    includeInWaveform: tm.includeInWaveform
                )
                stemTrack.duration = Double((transposedBuffer ?? finalBuffer).frameLength) / (transposedBuffer ?? finalBuffer).format.sampleRate
                
                let cachedPeaks = preloadedPeaksByTrackId[tm.id] ?? TrackFileMetadata.decodePeaks(tm.waveformPeaksData)
                if !cachedPeaks.isEmpty {
                    stemTrack.waveformPeaks = cachedPeaks
                } else if stemTrack.includeInWaveform {
                    stemTrack.waveformPeaks = Self.extractPeaks(from: finalBuffer, samplesCount: 4000)
                }
                
                let bufferToReturn: AVAudioPCMBuffer
                if keepPCMInMemory {
                    bufferToReturn = finalBuffer
                } else if let tinyBuf = AVAudioPCMBuffer(pcmFormat: fallbackFormat, frameCapacity: 1) {
                    tinyBuf.frameLength = 1
                    bufferToReturn = tinyBuf
                } else {
                    bufferToReturn = finalBuffer
                }
                decodedBox[idx] = DecodedTrackItem(track: stemTrack, buffer: bufferToReturn, persistentURL: persistentURL, transposedBuffer: transposedBuffer, didHydrateAudio: true)
            }

            DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
                while true {
                    if isCancelled?() == true { return }
                    nextIndexLock.lock()
                    let idx = nextIndex
                    if idx >= trackCount {
                        nextIndexLock.unlock()
                        return
                    }
                    nextIndex += 1
                    nextIndexLock.unlock()
                    processTrack(at: idx)
                }
            }
        }
        
        var loadedTracks: [(StemTrack, AVAudioPCMBuffer)] = []
        loadedTracks.reserveCapacity(trackCount)
        var loadedTransposed: [UUID: AVAudioPCMBuffer] = [:]
        var hydratedAudioTrackIds = Set<UUID>()
        var stemURLs: [URL] = []
        var hasUploadedClickFile = false
        var hasUploadedGuideFile = false
        
        for idx in 0..<trackCount {
            let tm = songEntry.tracks[idx]
            let item: DecodedTrackItem
            if let decoded = decodedBox[idx] {
                item = decoded
            } else {
                // Non-destructive backfill: cancellation or early exit must never drop Stage-1 StemTracks
                let resolvedURL = tm.relativeAudioPath.isEmpty
                    ? nil
                    : self.resolvePackageStemURL(relativePath: tm.relativeAudioPath, rootFolder: rootFolder, triggerDownload: false, skipCloudExistenceCheck: true)
                item = makeStubItem(for: tm, resolvedURL: resolvedURL, didHydrate: alreadyHydratedTrackIds.contains(tm.id))
            }
            let cat = StemCategory.category(for: item.track.name, role: item.track.role)
            if cat == .click && (item.persistentURL != nil || !tm.relativeAudioPath.isEmpty) {
                hasUploadedClickFile = true
            } else if cat == .guide && (item.persistentURL != nil || !tm.relativeAudioPath.isEmpty) {
                hasUploadedGuideFile = true
            }
            loadedTracks.append((item.track, item.buffer))
            if item.didHydrateAudio && !tm.relativeAudioPath.isEmpty {
                hydratedAudioTrackIds.insert(item.track.id)
            }
            if let trBuf = item.transposedBuffer {
                loadedTransposed[item.track.id] = trBuf
            }
            if let u = item.persistentURL {
                stemURLs.append(u)
            }
        }
        
        let resolvedClickSource: ClickSource = hasUploadedClickFile ? (songEntry.clickSource ?? .uploaded) : .generated
        let resolvedGuideSource: GuideSource = hasUploadedGuideFile ? (songEntry.guideSource ?? .uploaded) : .generated
        
        let loadedVariants = readChartVariantSidecars(meta: songEntry, from: chartSidecarFolder ?? rootFolder)
        let song = buildSong(
            from: songEntry,
            artworkOverride: artworkOverride,
            stemURLs: stemURLs,
            resolvedClickSource: resolvedClickSource,
            resolvedGuideSource: resolvedGuideSource,
            chartVariantsOverride: loadedVariants
        )
        
        return (song, loadedTracks, loadedTransposed, hydratedAudioTrackIds)
    }

    private static func resolvedGuideVoiceSettings(for songEntry: SongPackageMetadata) -> (voice: GuideVoice, usesDefault: Bool) {
        if songEntry.usesDefaultGuideVoice == true || songEntry.guideVoice == nil {
            return (GuideVoice.defaultVoice, true)
        }
        let saved = songEntry.guideVoice!
        if let customId = saved.customPackId,
           CustomSampleLibraryManager.shared.guidePack(forId: customId) == nil {
            return (GuideVoice.defaultVoice, true)
        }
        if (saved == .rita || saved.rawValue.caseInsensitiveCompare("rita") == .orderedSame),
           !AudioSampleBank.shared.hasSampledGuides {
            if CustomSampleLibraryManager.shared.guidePack(forId: "rita") != nil {
                return (.custom(packId: "rita"), false)
            }
            return (GuideVoice.defaultVoice, true)
        }
        return (saved, false)
    }

    private static func resolvedFallbackSettings(for songEntry: SongPackageMetadata) -> (voice: GuideVoice, usesDefault: Bool) {
        let defaultFb = CustomSampleLibraryManager.shared.defaultGuideFallbackVoice
        let resolvedUsesDefaultFallback = songEntry.usesDefaultGuideFallback
            ?? (songEntry.guideFallbackVoice == nil || songEntry.guideFallbackVoice == .zoe || songEntry.guideFallbackVoice == defaultFb)
        var resolvedFallbackVoice = resolvedUsesDefaultFallback ? defaultFb : (songEntry.guideFallbackVoice ?? defaultFb)
        if let clonedId = resolvedFallbackVoice.clonedPackId,
           CustomSampleLibraryManager.shared.guidePack(forId: clonedId) == nil,
           !(clonedId.caseInsensitiveCompare("rita") == .orderedSame && AudioSampleBank.shared.hasSampledGuides) {
            resolvedFallbackVoice = .cloneActive
        }
        return (resolvedFallbackVoice, resolvedUsesDefaultFallback)
    }

    private func buildSong(
        from songEntry: SongPackageMetadata,
        artworkOverride: Data?,
        stemURLs: [URL],
        resolvedClickSource: ClickSource,
        resolvedGuideSource: GuideSource,
        chartVariantsOverride: [SongChartVariant] = []
    ) -> Song {
        let resolvedGuide = Self.resolvedGuideVoiceSettings(for: songEntry)
        let resolvedFallback = Self.resolvedFallbackSettings(for: songEntry)
        var song = Song(
            id: songEntry.id,
            title: songEntry.title,
            artist: songEntry.artist,
            bpm: songEntry.bpm,
            originalBPM: songEntry.originalBPM,
            timeSignatureNumerator: songEntry.timeSignatureNumerator,
            timeSignatureDenominator: songEntry.timeSignatureDenominator,
            musicalKey: songEntry.musicalKey,
            transposeSemitones: songEntry.transposeSemitones,
            preserveVocalFormants: songEntry.preserveVocalFormants,
            sections: songEntry.sections,
            defaultSections: songEntry.defaultSections,
            savedArrangements: songEntry.savedArrangements,
            activeArrangementId: songEntry.activeArrangementId,
            defaultMidiCues: songEntry.defaultMidiCues,
            defaultDirectionalCues: songEntry.defaultDirectionalCues,
            defaultAutomationPoints: songEntry.defaultAutomationPoints,
            defaultSmpteCue: songEntry.defaultSmpteCue,
            stemURLs: stemURLs,
            timeSignatureChanges: songEntry.timeSignatureChanges,
            tempoEvents: songEntry.tempoEvents,
            keyChanges: songEntry.keyChanges,
            beatGrid: songEntry.beatGrid,
            midiCues: songEntry.midiCues,
            directionalCues: songEntry.directionalCues,
            automationPoints: songEntry.automationPoints,
            smpteCue: songEntry.smpteCue,
            proPresenterPlaylist: songEntry.proPresenterPlaylist,
            proPresenterPlaylistItem: songEntry.proPresenterPlaylistItem,
            transitionType: songEntry.transitionType,
            continuePad: songEntry.continuePad,
            continueClick: songEntry.continueClick,
            autoLinkDelaySeconds: songEntry.autoLinkDelaySeconds,
            autoLinkDelayMeasures: songEntry.autoLinkDelayMeasures,
            continuePadKeySource: songEntry.continuePadKeySource,
            autoLinkClickTempoSource: songEntry.autoLinkClickTempoSource,
            cueNextSongSection: songEntry.cueNextSongSection,
            announceSongEnabled: songEntry.announceSongEnabled,
            endFadeOutEnabled: songEntry.endFadeOutEnabled,
            fadeEndSectionEnabled: songEntry.fadeEndSectionEnabled,
            startPadWithSong: songEntry.startPadWithSong,
            padPresetId: songEntry.padPresetId,
            padIntroOutroOnly: songEntry.padIntroOutroOnly,
            artworkData: artworkOverride ?? songEntry.artworkData,
            clickSource: resolvedClickSource,
            guideSource: resolvedGuideSource,
            guideVoice: resolvedGuide.voice,
            guideFallbackVoice: resolvedFallback.voice,
            clickSound: (songEntry.usesDefaultClickSound == true) ? ClickSoundType.defaultSound : (songEntry.clickSound ?? ClickSoundType.defaultSound),
            usesDefaultClickSound: songEntry.usesDefaultClickSound ?? (songEntry.clickSound == nil),
            usesDefaultGuideVoice: resolvedGuide.usesDefault,
            usesDefaultGuideFallback: resolvedFallback.usesDefault,
            clickAccentEnabled: songEntry.clickAccentEnabled ?? true,
            clickQuarterEnabled: songEntry.clickQuarterEnabled ?? true,
            clickEighthEnabled: songEntry.clickEighthEnabled ?? true,
            clickSixteenthEnabled: songEntry.clickSixteenthEnabled ?? false,
            clickAccentVolume: songEntry.clickAccentVolume ?? 0.80,
            clickQuarterVolume: songEntry.clickQuarterVolume ?? 0.80,
            clickEighthVolume: songEntry.clickEighthVolume ?? 0.70,
            clickSixteenthVolume: songEntry.clickSixteenthVolume ?? 0.0,
            guideCountInEnabled: songEntry.guideCountInEnabled ?? true,
            speakDirectionalCuesOnUploadedGuide: songEntry.speakDirectionalCuesOnUploadedGuide ?? true,
            guideSectionsVolume: songEntry.guideSectionsVolume ?? 0.80,
            guideSectionsEnabled: songEntry.guideSectionsEnabled ?? true,
            guideDirectionsVolume: songEntry.guideDirectionsVolume ?? 0.80,
            guideDirectionsEnabled: songEntry.guideDirectionsEnabled ?? true,
            guideFallbackVolume: songEntry.guideFallbackVolume ?? 0.80,
            guideFallbackEnabled: songEntry.guideFallbackEnabled ?? true,
            autoInfiniteLoop: songEntry.autoInfiniteLoop ?? false,
            excludesClickAndGuide: songEntry.excludesClickAndGuide ?? false,
            chart: songEntry.chart,
            chartPdfData: songEntry.chartPdfData,
            chartVariants: chartVariantsOverride,
            skipInJellyCharts: songEntry.skipInJellyCharts ?? false,
            chartsUpdatedAt: songEntry.chartsUpdatedAt,
            playbackContentKey: songEntry.playbackContentKey
        )
        song.sourceSongId = songEntry.sourceSongId
        return song
    }
    
    private func makeSongPackageMetadata(
        song: Song,
        tracks: [TrackFileMetadata],
        embedArtworkInJSON: Bool,
        compositeWaveformPreviewData: Data? = nil
    ) -> SongPackageMetadata {
        SongPackageMetadata(
            version: 3,
            id: song.id,
            title: song.title,
            artist: song.artist,
            bpm: song.bpm,
            originalBPM: song.originalBPM,
            timeSignatureNumerator: song.timeSignatureNumerator,
            timeSignatureDenominator: song.timeSignatureDenominator,
            musicalKey: song.musicalKey,
            transposeSemitones: song.transposeSemitones,
            preserveVocalFormants: song.preserveVocalFormants,
            sections: song.sections,
            defaultSections: song.defaultSections,
            savedArrangements: song.savedArrangements,
            activeArrangementId: song.activeArrangementId,
            tracks: tracks,
            beatGrid: song.beatGrid,
            timeSignatureChanges: song.timeSignatureChanges,
            tempoEvents: song.tempoEvents,
            keyChanges: song.keyChanges,
            midiCues: song.midiCues,
            directionalCues: song.directionalCues,
            automationPoints: song.automationPoints,
            smpteCue: song.smpteCue,
            defaultMidiCues: song.defaultMidiCues,
            defaultDirectionalCues: song.defaultDirectionalCues,
            defaultAutomationPoints: song.defaultAutomationPoints,
            defaultSmpteCue: song.defaultSmpteCue,
            proPresenterPlaylist: song.proPresenterPlaylist,
            proPresenterPlaylistItem: song.proPresenterPlaylistItem,
            transitionType: song.transitionType,
            continuePad: song.continuePad,
            continueClick: song.continueClick,
            autoLinkDelaySeconds: song.autoLinkDelaySeconds,
            autoLinkDelayMeasures: song.autoLinkDelayMeasures,
            continuePadKeySource: song.continuePadKeySource,
            autoLinkClickTempoSource: song.autoLinkClickTempoSource,
            cueNextSongSection: song.cueNextSongSection,
            announceSongEnabled: song.announceSongEnabled,
            endFadeOutEnabled: song.endFadeOutEnabled,
            fadeEndSectionEnabled: song.fadeEndSectionEnabled,
            startPadWithSong: song.startPadWithSong,
            padPresetId: song.padPresetId,
            padIntroOutroOnly: song.padIntroOutroOnly,
            artworkData: embedArtworkInJSON ? song.artworkData : nil,
            compositeWaveformPreviewData: compositeWaveformPreviewData,
            clickSource: song.clickSource,
            guideSource: song.guideSource,
            guideVoice: song.guideVoice,
            guideFallbackVoice: song.guideFallbackVoice,
            clickSound: song.clickSound,
            usesDefaultClickSound: song.usesDefaultClickSound,
            usesDefaultGuideVoice: song.usesDefaultGuideVoice,
            usesDefaultGuideFallback: song.usesDefaultGuideFallback,
            clickAccentEnabled: song.clickAccentEnabled,
            clickQuarterEnabled: song.clickQuarterEnabled,
            clickEighthEnabled: song.clickEighthEnabled,
            clickSixteenthEnabled: song.clickSixteenthEnabled,
            clickAccentVolume: song.clickAccentVolume,
            clickQuarterVolume: song.clickQuarterVolume,
            clickEighthVolume: song.clickEighthVolume,
            clickSixteenthVolume: song.clickSixteenthVolume,
            guideCountInEnabled: song.guideCountInEnabled,
            speakDirectionalCuesOnUploadedGuide: song.speakDirectionalCuesOnUploadedGuide,
            guideSectionsVolume: song.guideSectionsVolume,
            guideSectionsEnabled: song.guideSectionsEnabled,
            guideDirectionsVolume: song.guideDirectionsVolume,
            guideDirectionsEnabled: song.guideDirectionsEnabled,
            guideFallbackVolume: song.guideFallbackVolume,
            guideFallbackEnabled: song.guideFallbackEnabled,
            autoInfiniteLoop: song.autoInfiniteLoop,
            excludesClickAndGuide: song.excludesClickAndGuide ? true : nil,
            chart: song.chart,
            chartPdfData: song.chartPdfData,
            chartVariants: song.resolvedChartVariants.isEmpty ? nil : song.resolvedChartVariants.map { variant in
                var chartCopy = variant.chart
                chartCopy.refreshRevisionHash()
                return SongChartVariantMetadata(
                    id: variant.id,
                    name: variant.name,
                    instrumentRole: variant.instrumentRole,
                    sourceFormat: chartCopy.sourceFormat,
                    isDefault: variant.isDefault,
                    musicXmlFilename: chartCopy.musicXmlFilename,
                    partNames: variant.partNames,
                    revisionHash: chartCopy.revisionHash,
                    hasPdf: variant.pdfData != nil && chartCopy.sourceFormat == .pdf,
                    hasMusicXml: variant.musicXmlData != nil && chartCopy.sourceFormat == .musicXml
                )
            },
            skipInJellyCharts: song.skipInJellyCharts ? true : nil,
            chartsUpdatedAt: song.chartsUpdatedAt,
            playbackContentKey: song.playbackContentKey,
            sourceSongId: song.sourceSongId
        )
    }

    internal func writeChartVariantSidecars(for song: Song, into songFolder: URL) throws {
        let fm = FileManager.default
        let chartsDir = songFolder.appendingPathComponent("charts", isDirectory: true)
        let variants = song.resolvedChartVariants
        if variants.isEmpty {
            if fm.fileExists(atPath: chartsDir.path) {
                try? fm.removeItem(at: chartsDir)
            }
            return
        }
        try fm.createDirectory(at: chartsDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        var expectedFiles = Set<String>()
        for variant in variants {
            var chartCopy = variant.chart
            chartCopy.refreshRevisionHash()

            let chartFile = "\(variant.id.uuidString).jellychart"
            expectedFiles.insert(chartFile)
            let chartURL = chartsDir.appendingPathComponent(chartFile)
            try coordinatedWriteData(try encoder.encode(chartCopy), to: chartURL)

            if chartCopy.sourceFormat == .pdf, let pdfData = variant.pdfData {
                let pdfFile = "\(variant.id.uuidString).pdf"
                expectedFiles.insert(pdfFile)
                try coordinatedWriteData(pdfData, to: chartsDir.appendingPathComponent(pdfFile))
            }
            if chartCopy.sourceFormat == .musicXml, let xmlData = variant.musicXmlData {
                let xmlFile = "\(variant.id.uuidString).musicxml"
                expectedFiles.insert(xmlFile)
                try coordinatedWriteData(xmlData, to: chartsDir.appendingPathComponent(xmlFile))
            }
        }

        if let existing = try? fm.contentsOfDirectory(at: chartsDir, includingPropertiesForKeys: nil) {
            for file in existing where !expectedFiles.contains(file.lastPathComponent) {
                try? fm.removeItem(at: file)
            }
        }
    }

    internal func readChartVariantSidecars(
        meta: SongPackageMetadata,
        from songFolder: URL,
        skipEvictedCloudFiles: Bool = false
    ) -> [SongChartVariant] {
        guard let variantMetas = meta.chartVariants, !variantMetas.isEmpty else {
            return []
        }
        let fm = FileManager.default
        let chartsDir = songFolder.appendingPathComponent("charts", isDirectory: true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        func readSidecarData(_ url: URL) -> Data? {
            let isCloud = LibraryBrowserManager.isCloudStorageURL(url)
            if skipEvictedCloudFiles {
                guard fm.fileExists(atPath: url.path) else { return nil }
                if isCloud && !LibraryBrowserManager.checkIsDownloaded(at: url) {
                    return nil
                }
                return try? Data(contentsOf: url)
            }
            if !isCloud {
                guard fm.fileExists(atPath: url.path) else { return nil }
                return try? Data(contentsOf: url)
            }
            guard Self.cloudItemOrPlaceholderExists(at: url) else { return nil }
            if fm.fileExists(atPath: url.path), LibraryBrowserManager.checkIsDownloaded(at: url),
               let local = try? Data(contentsOf: url) {
                return local
            }
            return LibraryBrowserManager.coordinateReadSmallCloudFile(at: url, timeout: 6.0)
        }

        var loaded: [SongChartVariant] = []
        for vm in variantMetas {
            let chartURL = chartsDir.appendingPathComponent("\(vm.id.uuidString).jellychart")
            var decodedChart: SongChart?
            if let data = readSidecarData(chartURL) {
                decodedChart = try? decoder.decode(SongChart.self, from: data)
            }
            if decodedChart == nil, vm.isDefault, let legacy = meta.chart {
                decodedChart = legacy
            }
            guard var chart = decodedChart else { continue }
            chart.refreshRevisionHash()

            let pdfURL = chartsDir.appendingPathComponent("\(vm.id.uuidString).pdf")
            var pdfData: Data? = nil
            if vm.hasPdf || chart.sourceFormat == .pdf {
                if let data = readSidecarData(pdfURL) {
                    pdfData = data
                } else if vm.isDefault {
                    pdfData = meta.chartPdfData
                }
            }

            let xmlURL = chartsDir.appendingPathComponent("\(vm.id.uuidString).musicxml")
            var xmlData: Data? = nil
            if vm.hasMusicXml || chart.sourceFormat == .musicXml {
                xmlData = readSidecarData(xmlURL)
            }

            loaded.append(
                SongChartVariant(
                    id: vm.id,
                    name: vm.name,
                    instrumentRole: vm.instrumentRole,
                    chart: chart,
                    pdfData: pdfData,
                    musicXmlData: xmlData,
                    partNames: vm.partNames,
                    isDefault: vm.isDefault
                )
            )
        }
        return loaded
    }

    /// Encodes a lightweight `.jellyset` JSON bundle for offline practice in Jelly.
    public func encodeJellySetlistBundleData(setlist: Setlist) throws -> Data {
        var chartsBySongId: [String: SongChart] = [:]
        var variantChartsById: [String: SongChart] = [:]
        var variantMusicXmlById: [String: String] = [:]
        let songs = setlist.songs
        let summaries: [ChartSetlistSongSummary] = songs.enumerated().map { idx, song in
            let variants = song.resolvedChartVariants
            let defaultVariant = variants.first(where: { $0.isDefault }) ?? variants.first
            if var chart = defaultVariant?.chart ?? song.chart {
                chart.refreshRevisionHash()
                chartsBySongId[song.id.uuidString] = chart
            }
            var variantSummaries: [ChartVariantSummary] = []
            for variant in variants {
                var chartCopy = variant.chart
                chartCopy.refreshRevisionHash()
                variantChartsById[variant.id.uuidString] = chartCopy
                let hasPdf = (variant.pdfData != nil && chartCopy.sourceFormat == .pdf)
                let hasMusicXml = (variant.musicXmlData != nil && chartCopy.sourceFormat == .musicXml)
                if hasMusicXml, let xmlData = variant.musicXmlData, let xmlString = String(data: xmlData, encoding: .utf8) {
                    variantMusicXmlById[variant.id.uuidString] = xmlString
                }
                variantSummaries.append(
                    ChartVariantSummary(
                        id: variant.id,
                        name: variant.name,
                        instrumentRole: variant.instrumentRole,
                        sourceFormat: chartCopy.sourceFormat,
                        revisionHash: chartCopy.revisionHash,
                        hasPdf: hasPdf,
                        hasMusicXml: hasMusicXml,
                        partNames: variant.partNames,
                        isDefault: variant.isDefault
                    )
                )
            }

            let nextSong: Song? = (idx + 1 < songs.count) ? songs[idx + 1] : nil
            let transitionTypeStr = RemoteControlServer.chartsTransitionTypeString(song.transitionType)
            let transitionStartTime: TimeInterval? = {
                guard let nextSong = nextSong else { return nil }
                let secMax = song.sections.map(\.endTime).max() ?? 0.0
                let songDuration = secMax > 0 ? secMax : song.totalDuration
                guard songDuration > 0 else { return nil }
                switch song.transitionType {
                case .autoLink:
                    return song.sections.sorted { $0.startTime < $1.startTime }.last?.endTime ?? songDuration
                case .overlap:
                    return MultitrackAudioEngine.overlapTransitionStartTime(
                        from: song,
                        currentDuration: songDuration,
                        to: nextSong
                    )
                case .crossfade:
                    let nextBPM = nextSong.bpm > 20.0 ? nextSong.bpm : 120.0
                    let twoBarsSec = max(0.5, (60.0 / nextBPM) * (4.0 / Double(max(1, nextSong.timeSignatureDenominator))) * Double(max(1, nextSong.timeSignatureNumerator)) * 2.0)
                    return max(0.0, songDuration - min(songDuration, twoBarsSec))
                case .cueNextSong, .stayInSong, .cueFirstSong:
                    return nil
                }
            }()
            let arrSections = song.jellyArrangementSectionRefs()
            let cues = song.directionalCues.map { cue in
                DirectionalCueSummary(
                    id: cue.id,
                    time: cue.time,
                    label: cue.label,
                    sectionId: cue.sectionId
                )
            }
            var defaultChartCopy = defaultVariant?.chart ?? song.chart
            defaultChartCopy?.refreshRevisionHash()
            let defaultHasPdf = ((defaultVariant?.pdfData ?? song.chartPdfData) != nil && defaultChartCopy?.sourceFormat == .pdf)
            return ChartSetlistSongSummary(
                songId: song.id,
                sourceSongId: song.sourceSongId,
                title: song.title,
                artist: song.artist,
                bpm: song.bpm,
                originalKey: song.musicalKey,
                effectiveKey: song.currentTransposedKey,
                transposeSemitones: song.transposeSemitones,
                timeSignatureNumerator: song.timeSignatureNumerator,
                timeSignatureDenominator: song.timeSignatureDenominator,
                sections: arrSections,
                directionalCues: cues,
                chartRevisionHash: defaultChartCopy?.revisionHash,
                hasPdf: defaultHasPdf,
                skipInCharts: song.skipInJellyCharts,
                transitionType: transitionTypeStr,
                transitionStartTime: transitionStartTime,
                chartVariants: variantSummaries
            )
        }
        let bundle = JellySetlistBundle(
            setlistId: setlist.id,
            setlistName: setlist.name,
            songs: summaries,
            charts: chartsBySongId,
            variantCharts: variantChartsById.isEmpty ? nil : variantChartsById,
            variantMusicXml: variantMusicXmlById.isEmpty ? nil : variantMusicXmlById
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    /// Exports a lightweight `.jellyset` JSON bundle for offline practice in Jelly.
    public func exportJellySetlistBundle(setlist: Setlist, to url: URL) throws {
        let data = try encodeJellySetlistBundleData(setlist: setlist)
        try data.write(to: url, options: .atomic)
    }
    
    private func buildUniqueStemFileNames(for tracks: [StemTrack], ext: String) -> [String] {
        var usedNames: Set<String> = []
        var result: [String] = []
        result.reserveCapacity(tracks.count)
        
        for (idx, track) in tracks.enumerated() {
            let base = sanitizeFileName(track.name)
            var candidate = "\(base).\(ext)"
            if usedNames.contains(candidate.lowercased()) {
                candidate = "\(base)_\(idx + 1).\(ext)"
            }
            usedNames.insert(candidate.lowercased())
            result.append(candidate)
        }
        return result
    }
    
    // MARK: - Audio Buffer & Compression Utilities
    
    private func isMonoBuffer(_ buffer: AVAudioPCMBuffer, tolerance: Float = 1.5e-4) -> Bool {
        guard buffer.format.channelCount == 2,
              let ch0 = buffer.floatChannelData?[0],
              let ch1 = buffer.floatChannelData?[1] else {
            return buffer.format.channelCount == 1
        }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return true }
        let step = max(1, frames / 8192)
        for i in stride(from: 0, to: frames, by: step) {
            if abs(ch0[i] - ch1[i]) > tolerance {
                return false
            }
        }
        return true
    }

    /// Allocates a dedicated Float32 staging copy and applies a conservative 16-bit TPDF dither-floor
    /// silence gate (`peak <= 12 / 32768`, 50 ms blocks, ±100 ms hold, 15 ms half-cosine fades)
    /// without ever mutating `source`.
    private func makeGatedStagingBuffer(from source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let totalFrames = Int(source.frameLength)
        let channels = Int(source.format.channelCount)
        guard let srcData = source.floatChannelData,
              channels > 0,
              let staging = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else {
            return nil
        }
        staging.frameLength = source.frameLength
        guard let dstData = staging.floatChannelData else {
            return nil
        }
        let byteCount = totalFrames * MemoryLayout<Float>.size
        if byteCount > 0 {
            for ch in 0..<channels {
                memcpy(dstData[ch], srcData[ch], byteCount)
            }
        }
        guard totalFrames > 0 else {
            return staging
        }

        let sampleRate = max(1.0, staging.format.sampleRate)
        let blockSize = max(1, Int((0.05 * sampleRate).rounded()))
        let numBlocks = (totalFrames + blockSize - 1) / blockSize
        let threshold: Float = 12.0 / 32768.0 // ~-68.7 dBFS peak (above 16-bit TPDF dither)

        var rawActive = [Bool](repeating: false, count: numBlocks)
        for b in 0..<numBlocks {
            let start = b * blockSize
            let count = min(blockSize, totalFrames - start)
            guard count > 0 else { continue }
            for ch in 0..<channels {
                var peak: Float = 0.0
                vDSP_maxmgv(dstData[ch].advanced(by: start), 1, &peak, vDSP_Length(count))
                if peak > threshold {
                    rawActive[b] = true
                    break
                }
            }
        }

        // Dilate active blocks by ±2 blocks (±100 ms pre-attack / post-decay hold)
        var active = [Bool](repeating: false, count: numBlocks)
        for b in 0..<numBlocks where rawActive[b] {
            let lo = max(0, b - 2)
            let hi = min(numBlocks - 1, b + 2)
            for k in lo...hi {
                active[k] = true
            }
        }

        let fadeFrames = max(1, Int((0.015 * sampleRate).rounded()))
        var b = 0
        while b < numBlocks {
            guard !active[b] else {
                b += 1
                continue
            }
            let runStartBlock = b
            while b < numBlocks && !active[b] {
                b += 1
            }
            let runEndBlock = b
            let regionStart = runStartBlock * blockSize
            let regionEnd = min(totalFrames, runEndBlock * blockSize)
            let regionLen = regionEnd - regionStart
            guard regionLen > 0 else { continue }

            let hasLeadingActive = runStartBlock > 0
            let hasTrailingActive = runEndBlock < numBlocks
            let fadeOutLen: Int
            let fadeInLen: Int
            if hasLeadingActive && hasTrailingActive {
                fadeOutLen = min(fadeFrames, regionLen / 2)
                fadeInLen = min(fadeFrames, regionLen - fadeOutLen)
            } else if hasLeadingActive {
                fadeOutLen = min(fadeFrames, regionLen)
                fadeInLen = 0
            } else if hasTrailingActive {
                fadeOutLen = 0
                fadeInLen = min(fadeFrames, regionLen)
            } else {
                fadeOutLen = 0
                fadeInLen = 0
            }

            let zeroStart = regionStart + fadeOutLen
            let zeroEnd = regionEnd - fadeInLen
            let denomOut = Float(fadeOutLen + 1)
            let denomIn = Float(fadeInLen + 1)

            for ch in 0..<channels {
                let ptr = dstData[ch]
                if fadeOutLen > 0 {
                    for i in 0..<fadeOutLen {
                        let t = Float(i + 1) / denomOut
                        ptr[regionStart + i] *= 0.5 * (1.0 + cos(Float.pi * t))
                    }
                }
                if zeroEnd > zeroStart {
                    vDSP_vclr(ptr.advanced(by: zeroStart), 1, vDSP_Length(zeroEnd - zeroStart))
                }
                if fadeInLen > 0 {
                    let fadeInStart = regionEnd - fadeInLen
                    for i in 0..<fadeInLen {
                        let t = Float(i + 1) / denomIn
                        ptr[fadeInStart + i] *= 0.5 * (1.0 - cos(Float.pi * t))
                    }
                }
            }
        }
        return staging
    }
    
    /// Writes a high-efficiency True VBR AAC (`q118`) `.m4a` file using a non-mutating dither-floor
    /// silence gate and post-gate dither-tolerant mono detection, flushing the `moov` atom and
    /// priming/remainder trim metadata to disk before returning.
    /// Falls back to Apple Lossless (`kAudioFormatAppleLossless`) for `.m4a` destinations if AAC fails.
    public func writeCompressedStem(_ inputBuffer: AVAudioPCMBuffer, to fileURL: URL) throws {
        let buffer = CompactPCMBuffer.expandToFloat32(inputBuffer)
        let sampleRate = buffer.format.sampleRate
        let isM4A = fileURL.pathExtension.lowercased() == "m4a"
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            try? fm.removeItem(at: fileURL)
        }

        if sampleRate >= 44100.0 && sampleRate <= 48000.0 {
            do {
                let stagingBuffer = makeGatedStagingBuffer(from: buffer) ?? buffer
                let writeMono = isMonoBuffer(stagingBuffer)
                if writeMono, stagingBuffer.format.channelCount > 1,
                   let monoFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
                   let monoBuffer = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: stagingBuffer.frameLength) {
                    monoBuffer.frameLength = stagingBuffer.frameLength
                    if let src = stagingBuffer.floatChannelData?[0], let dst = monoBuffer.floatChannelData?[0] {
                        memcpy(dst, src, Int(stagingBuffer.frameLength) * MemoryLayout<Float>.size)
                    }
                    // True VBR AAC: NEVER pass AVEncoderBitRateKey alongside AVAudioBitRateStrategy_Variable
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: sampleRate,
                        AVNumberOfChannelsKey: 1,
                        AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Variable,
                        AVEncoderAudioQualityForVBRKey: 118
                    ]
                    var audioFile: AVAudioFile? = try AVAudioFile(forWriting: fileURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                    try audioFile?.write(from: monoBuffer)
                    audioFile = nil
                    return
                } else {
                    let channels = Int(stagingBuffer.format.channelCount)
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: sampleRate,
                        AVNumberOfChannelsKey: channels,
                        AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Variable,
                        AVEncoderAudioQualityForVBRKey: 118
                    ]
                    var audioFile: AVAudioFile? = try AVAudioFile(forWriting: fileURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
                    try audioFile?.write(from: stagingBuffer)
                    audioFile = nil
                    return
                }
            } catch {
                try? fm.removeItem(at: fileURL)
                PeanutButterLog.storage.error("True VBR AAC write failed for \(fileURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        if isM4A {
            do {
                let channels = Int(buffer.format.channelCount)
                let alacSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatAppleLossless,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVEncoderBitDepthHintKey: 16
                ]
                var audioFile: AVAudioFile? = try AVAudioFile(forWriting: fileURL, settings: alacSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
                try audioFile?.write(from: buffer)
                audioFile = nil
                return
            } catch {
                try? fm.removeItem(at: fileURL)
            }
        }

        try writePCMBuffer(buffer, to: fileURL)
    }
    
    public func writePCMBuffer(_ buffer: AVAudioPCMBuffer, to fileURL: URL) throws {
        let floatBuffer = CompactPCMBuffer.expandToFloat32(buffer)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: floatBuffer.format.sampleRate,
            AVNumberOfChannelsKey: floatBuffer.format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let audioFile = try AVAudioFile(forWriting: fileURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try audioFile.write(from: floatBuffer)
    }
    
    public static func losslessProvenance(forFileAt url: URL) -> LosslessBufferProvenance? {
        let targetURL = unwrappedCloudTargetURL(for: url)
        guard MultitrackAudioEngine.isLosslessAudioURL(targetURL),
              let attrs = try? FileManager.default.attributesOfItem(atPath: targetURL.path),
              let sizeNum = attrs[.size] as? NSNumber,
              let modDate = attrs[.modificationDate] as? Date else {
            return nil
        }
        return LosslessBufferProvenance(
            standardizedSourcePath: targetURL.standardizedFileURL.path,
            fileSize: sizeNum.uint64Value,
            modTime: modDate.timeIntervalSinceReferenceDate
        )
    }

    public static func losslessProvenance(for buffer: AVAudioPCMBuffer) -> LosslessBufferProvenance? {
        guard !CompactPCMBuffer.isCompactInt16(buffer), buffer.floatChannelData != nil else {
            return nil
        }
        return (objc_getAssociatedObject(buffer, &losslessBufferProvenanceAssocKey) as? LosslessBufferProvenanceBox)?.provenance
    }

    public static func setLosslessProvenance(_ provenance: LosslessBufferProvenance?, on buffer: AVAudioPCMBuffer) {
        if let provenance, !CompactPCMBuffer.isCompactInt16(buffer), buffer.floatChannelData != nil {
            objc_setAssociatedObject(
                buffer,
                &losslessBufferProvenanceAssocKey,
                LosslessBufferProvenanceBox(provenance),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        } else {
            objc_setAssociatedObject(
                buffer,
                &losslessBufferProvenanceAssocKey,
                nil,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }

    public static func clearLosslessProvenance(on buffer: AVAudioPCMBuffer) {
        setLosslessProvenance(nil, on: buffer)
    }

    public static func tagLosslessProvenanceIfEligible(_ buffer: AVAudioPCMBuffer, sourceURL: URL) {
        guard let provenance = losslessProvenance(forFileAt: sourceURL) else {
            clearLosslessProvenance(on: buffer)
            return
        }
        setLosslessProvenance(provenance, on: buffer)
    }

    /// Returns `true` only when `buffer` is uncompressed Float32 at `canonicalFormat` whose
    /// recorded lossless provenance matches the current on-disk file at `losslessURL`.
    public static func canReuseInMemoryLosslessBuffer(
        _ buffer: AVAudioPCMBuffer,
        for losslessURL: URL,
        canonicalFormat: AVAudioFormat
    ) -> Bool {
        guard !CompactPCMBuffer.isCompactInt16(buffer),
              buffer.floatChannelData != nil,
              abs(buffer.format.sampleRate - canonicalFormat.sampleRate) < 1.0,
              buffer.format.channelCount == canonicalFormat.channelCount,
              let ramProvenance = losslessProvenance(for: buffer),
              let diskProvenance = losslessProvenance(forFileAt: losslessURL) else {
            return false
        }
        return ramProvenance == diskProvenance
    }

    public func readPCMBuffer(from fileURL: URL) throws -> AVAudioPCMBuffer {
        let targetURL = Self.unwrappedCloudTargetURL(for: fileURL)

        func readDirect(from url: URL) throws -> AVAudioPCMBuffer {
            let audioFile = try AVAudioFile(forReading: url)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFile.processingFormat, frameCapacity: AVAudioFrameCount(audioFile.length)) else {
                throw NSError(domain: "PlaybackFileManager", code: -4, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate audio buffer for \(url.lastPathComponent)"])
            }
            try audioFile.read(into: buffer)
            Self.tagLosslessProvenanceIfEligible(buffer, sourceURL: url)
            return buffer
        }

        // Fast path: skip NSFileCoordinator XPC overhead for purely local files (including StemCache).
        if !LibraryBrowserManager.isCloudStorageURL(targetURL) {
            return try readDirect(from: targetURL)
        }

        var coordError: NSError?
        var readError: Error?
        var resultBuffer: AVAudioPCMBuffer?

        // Coordinate reading only for FileProvider-backed cloud drives so the file is materialized before opening.
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: targetURL, options: [], error: &coordError) { coordinatedURL in
            do {
                resultBuffer = try readDirect(from: coordinatedURL)
            } catch {
                readError = error
            }
        }

        if let err = readError ?? coordError {
            throw err
        }
        guard let buffer = resultBuffer else {
            throw NSError(domain: "PlaybackFileManager", code: -4, userInfo: [NSLocalizedDescriptionKey: "Empty audio buffer for \(targetURL.lastPathComponent)"])
        }
        return buffer
    }
    
    /// Thread-safe stereo/sample-rate buffer normalization for parallel stem loading
    public static func normalizeBuffer(
        _ inputBuffer: AVAudioPCMBuffer,
        to targetFormat: AVAudioFormat,
        compactInt16: Bool = false
    ) -> AVAudioPCMBuffer {
        if compactInt16 &&
           CompactPCMBuffer.isCompactInt16(inputBuffer) &&
           abs(inputBuffer.format.sampleRate - targetFormat.sampleRate) < 1.0 &&
           inputBuffer.format.channelCount == targetFormat.channelCount {
            return inputBuffer
        }

        let preservedLosslessProvenance = (!compactInt16 && !CompactPCMBuffer.isCompactInt16(inputBuffer))
            ? Self.losslessProvenance(for: inputBuffer)
            : nil

        let buffer = CompactPCMBuffer.expandToFloat32(inputBuffer)
        let stereoBuffer: AVAudioPCMBuffer
        if buffer.format.channelCount == 1 {
            let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 2)!
            if let sBuf = AVAudioPCMBuffer(pcmFormat: stereoFormat, frameCapacity: buffer.frameLength) {
                sBuf.frameLength = buffer.frameLength
                if let mono = buffer.floatChannelData?[0],
                   let left = sBuf.floatChannelData?[0],
                   let right = sBuf.floatChannelData?[1] {
                    let bytes = Int(buffer.frameLength) * MemoryLayout<Float>.size
                    memcpy(left, mono, bytes)
                    memcpy(right, mono, bytes)
                }
                stereoBuffer = sBuf
            } else {
                stereoBuffer = buffer
            }
        } else {
            stereoBuffer = buffer
        }
        
        let normalized: AVAudioPCMBuffer
        if stereoBuffer.format.sampleRate == targetFormat.sampleRate && stereoBuffer.format.channelCount == targetFormat.channelCount {
            normalized = stereoBuffer
        } else {
            normalized = MasteringAudioResampler.convertBuffer(
                stereoBuffer,
                to: targetFormat,
                quality: preservedLosslessProvenance != nil ? .mastering : .livePlayback
            ) ?? stereoBuffer
        }
        if compactInt16 {
            return CompactPCMBuffer.compressToCompactInt16(normalized)
        }
        if let preservedLosslessProvenance {
            Self.setLosslessProvenance(preservedLosslessProvenance, on: normalized)
        }
        return normalized
    }
    
    /// SIMD-accelerated peak extraction via `vDSP_maxmgv` safe for concurrent worker threads
    public static func extractPeaks(from buffer: AVAudioPCMBuffer, samplesCount: Int) -> [Float] {
        guard buffer.frameLength > 0, samplesCount > 0 else {
            return Array(repeating: 0.1, count: max(1, samplesCount))
        }
        
        let totalFrames = Int(buffer.frameLength)
        var peaks = [Float](repeating: 0.0, count: samplesCount)

        if let channelData = buffer.floatChannelData?[0] {
            for bucket in 0..<samplesCount {
                let startFrame = Int((Double(bucket) * Double(totalFrames)) / Double(samplesCount))
                let endFrame = min(totalFrames, max(startFrame + 1, Int((Double(bucket + 1) * Double(totalFrames)) / Double(samplesCount))))
                let count = endFrame - startFrame
                if count > 0 {
                    var maxPeak: Float = 0.0
                    vDSP_maxmgv(channelData.advanced(by: startFrame), 1, &maxPeak, vDSP_Length(count))
                    peaks[bucket] = min(1.0, maxPeak)
                }
            }
            return peaks
        } else if let int16Data = buffer.int16ChannelData?[0] {
            let scale = CompactPCMBuffer.peakScale(for: buffer) / 32767.0
            for bucket in 0..<samplesCount {
                let startFrame = Int((Double(bucket) * Double(totalFrames)) / Double(samplesCount))
                let endFrame = min(totalFrames, max(startFrame + 1, Int((Double(bucket + 1) * Double(totalFrames)) / Double(samplesCount))))
                var maxSample: Int32 = 0
                for f in startFrame..<endFrame {
                    let v = Int32(int16Data[f])
                    let a = v < 0 ? -v : v
                    if a > maxSample { maxSample = a }
                }
                peaks[bucket] = min(1.0, Float(maxSample) * scale)
            }
            return peaks
        }
        
        return Array(repeating: 0.1, count: max(1, samplesCount))
    }
    
    // MARK: - Archive Security & Path Containment

    public static let defaultMaxArchiveUncompressedBytes: UInt64 = 50 * 1024 * 1024 * 1024 // 50 GiB
    public static let defaultMaxArchiveEntries: Int = 25_000

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        let lo = UInt64(readUInt32LE(data, at: offset))
        let hi = UInt64(readUInt32LE(data, at: offset + 4))
        return lo | (hi << 32)
    }

    private struct ValidatedZipEntry {
        let name: String
        let compressionMethod: UInt16
        let compressedSize: UInt64
        let declaredUncompressedSize: UInt64
        let dataOffset: UInt64
        let isDirectory: Bool
    }

    private static func hasZip64ExtraField(in extraData: Data) -> Bool {
        var pos = 0
        while pos + 4 <= extraData.count {
            let headerId = readUInt16LE(extraData, at: pos)
            let dataSize = Int(readUInt16LE(extraData, at: pos + 2))
            let fieldEnd = pos + 4 + dataSize
            guard fieldEnd <= extraData.count else { break }
            if headerId == 0x0001 {
                return true
            }
            pos = fieldEnd
        }
        return false
    }

    private static func parseValidatedZipEntries(
        handle: FileHandle,
        maxUncompressedBytes: UInt64,
        maxEntries: Int,
        verifyContiguousLayoutAndStreams: Bool = false
    ) throws -> [ValidatedZipEntry] {
        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else {
            throw ArchiveSecurityError.invalidArchive
        }

        // EOCD + max 64 KiB comment + optional 20B ZIP64 locator + 56B ZIP64 record
        let tailWindow = Int(min(fileSize, UInt64(65_557 + 98)))
        let tailStartOffset = fileSize - UInt64(tailWindow)
        try handle.seek(toOffset: tailStartOffset)
        guard let tail = try handle.read(upToCount: tailWindow), tail.count >= 22 else {
            throw ArchiveSecurityError.invalidArchive
        }

        var foundEocdOffsetInTail: Int?
        var scan = tail.count - 22
        while scan >= 0 {
            if readUInt32LE(tail, at: scan) == 0x06054b50 {
                let commentLen = Int(readUInt16LE(tail, at: scan + 20))
                if scan + 22 + commentLen == tail.count {
                    foundEocdOffsetInTail = scan
                    break
                }
            }
            if scan == 0 { break }
            scan -= 1
        }

        guard let eocdTailOffset = foundEocdOffsetInTail else {
            throw ArchiveSecurityError.invalidArchive
        }

        let eocdAbsOffset = tailStartOffset + UInt64(eocdTailOffset)
        let entryCount16 = readUInt16LE(tail, at: eocdTailOffset + 10)
        let cdSize32 = readUInt32LE(tail, at: eocdTailOffset + 12)
        let cdOffset32 = readUInt32LE(tail, at: eocdTailOffset + 16)

        var cdEntries = UInt64(entryCount16)
        var cdSize = UInt64(cdSize32)
        var cdOffset = UInt64(cdOffset32)
        var preTrailingStructureOffset = eocdAbsOffset

        if entryCount16 == 0xFFFF || cdSize32 == 0xFFFFFFFF || cdOffset32 == 0xFFFFFFFF {
            guard eocdAbsOffset >= 20 else {
                throw ArchiveSecurityError.invalidArchive
            }
            try handle.seek(toOffset: eocdAbsOffset - 20)
            guard let locData = try handle.read(upToCount: 20), locData.count == 20,
                  readUInt32LE(locData, at: 0) == 0x07064b50 else {
                throw ArchiveSecurityError.invalidArchive
            }
            let zip64EocdOffset = readUInt64LE(locData, at: 8)
            guard zip64EocdOffset + 56 <= eocdAbsOffset - 20 else {
                throw ArchiveSecurityError.invalidArchive
            }
            try handle.seek(toOffset: zip64EocdOffset)
            guard let zip64Record = try handle.read(upToCount: 56), zip64Record.count == 56,
                  readUInt32LE(zip64Record, at: 0) == 0x06064b50 else {
                throw ArchiveSecurityError.invalidArchive
            }
            cdEntries = readUInt64LE(zip64Record, at: 32)
            cdSize = readUInt64LE(zip64Record, at: 40)
            cdOffset = readUInt64LE(zip64Record, at: 48)
            preTrailingStructureOffset = zip64EocdOffset
        }

        if cdEntries > UInt64(maxEntries) {
            throw ArchiveSecurityError.tooManyEntries(Int(min(cdEntries, UInt64(Int.max))))
        }
        guard cdOffset <= fileSize, cdSize <= fileSize - cdOffset else {
            throw ArchiveSecurityError.invalidArchive
        }
        guard cdSize <= 512 * 1024 * 1024 else {
            throw ArchiveSecurityError.invalidArchive
        }
        if verifyContiguousLayoutAndStreams {
            guard cdOffset + cdSize == preTrailingStructureOffset else {
                throw ArchiveSecurityError.invalidArchive
            }
        }

        if cdSize == 0 && cdEntries == 0 {
            if verifyContiguousLayoutAndStreams {
                guard cdOffset == 0 else {
                    throw ArchiveSecurityError.invalidArchive
                }
            }
            return []
        }

        try handle.seek(toOffset: cdOffset)
        guard let cdData = try handle.read(upToCount: Int(cdSize)), cdData.count == Int(cdSize) else {
            throw ArchiveSecurityError.invalidArchive
        }

        var pos = 0
        var entriesSeen = 0
        var totalUncompressedBytes: UInt64 = 0
        var parsedEntries: [ValidatedZipEntry] = []
        parsedEntries.reserveCapacity(Int(min(cdEntries, 4096)))
        var entrySpans: [(start: UInt64, end: UInt64)] = []
        if verifyContiguousLayoutAndStreams {
            entrySpans.reserveCapacity(Int(min(cdEntries, 4096)))
        }

        while pos < cdData.count {
            guard pos + 46 <= cdData.count,
                  readUInt32LE(cdData, at: pos) == 0x02014b50 else {
                throw ArchiveSecurityError.invalidArchive
            }

            let versionMadeBy = readUInt16LE(cdData, at: pos + 4)
            let gpFlags = readUInt16LE(cdData, at: pos + 8)
            let method = readUInt16LE(cdData, at: pos + 10)
            let cdCRC32 = readUInt32LE(cdData, at: pos + 16)
            let compressedSize32 = readUInt32LE(cdData, at: pos + 20)
            let uncompressedSize32 = readUInt32LE(cdData, at: pos + 24)
            let nameLen = Int(readUInt16LE(cdData, at: pos + 28))
            let extraLen = Int(readUInt16LE(cdData, at: pos + 30))
            let commentLen = Int(readUInt16LE(cdData, at: pos + 32))
            let externalAttrs = readUInt32LE(cdData, at: pos + 38)
            let localHeaderOffset32 = readUInt32LE(cdData, at: pos + 42)

            let nameStart = pos + 46
            let extraStart = nameStart + nameLen
            let commentStart = extraStart + extraLen
            let headerEnd = commentStart + commentLen
            guard headerEnd <= cdData.count else {
                throw ArchiveSecurityError.invalidArchive
            }

            let nameData = cdData[(cdData.startIndex + nameStart)..<(cdData.startIndex + extraStart)]
            guard let entryName = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1),
                  !entryName.isEmpty else {
                throw ArchiveSecurityError.unsafeEntryPath("<invalid>")
            }

            let hasDrivePrefix = entryName.utf8.count >= 2
                && entryName.utf8[entryName.utf8.index(after: entryName.utf8.startIndex)] == UInt8(ascii: ":")
            if entryName.contains("\0")
                || entryName.contains("\\")
                || hasDrivePrefix
                || entryName.hasPrefix("/")
                || entryName.split(separator: "/", omittingEmptySubsequences: false).contains("..") {
                throw ArchiveSecurityError.unsafeEntryPath(entryName)
            }

            let creatorOS = versionMadeBy >> 8
            let posixType = (externalAttrs >> 16) & 0o170000
            if ((creatorOS == 3 || creatorOS == 19) || (externalAttrs >> 16) != 0) && posixType == 0o120000 {
                throw ArchiveSecurityError.symlinkEntry(entryName)
            }

            var entryUncompressedSize = UInt64(uncompressedSize32)
            var entryCompressedSize = UInt64(compressedSize32)
            var localHeaderOffset = UInt64(localHeaderOffset32)

            if uncompressedSize32 == 0xFFFFFFFF || compressedSize32 == 0xFFFFFFFF || localHeaderOffset32 == 0xFFFFFFFF {
                var zip64ExtraData: Data?
                var exPos = extraStart
                while exPos + 4 <= commentStart {
                    let headerId = readUInt16LE(cdData, at: exPos)
                    let dataSize = Int(readUInt16LE(cdData, at: exPos + 2))
                    let fieldBodyStart = exPos + 4
                    let fieldBodyEnd = fieldBodyStart + dataSize
                    guard fieldBodyEnd <= commentStart else { break }
                    if headerId == 0x0001 {
                        zip64ExtraData = Data(cdData[(cdData.startIndex + fieldBodyStart)..<(cdData.startIndex + fieldBodyEnd)])
                        break
                    }
                    exPos = fieldBodyEnd
                }
                guard let z64 = zip64ExtraData else {
                    throw ArchiveSecurityError.invalidArchive
                }
                var zPos = 0
                if uncompressedSize32 == 0xFFFFFFFF {
                    guard zPos + 8 <= z64.count else { throw ArchiveSecurityError.invalidArchive }
                    entryUncompressedSize = readUInt64LE(z64, at: zPos)
                    zPos += 8
                }
                if compressedSize32 == 0xFFFFFFFF {
                    guard zPos + 8 <= z64.count else { throw ArchiveSecurityError.invalidArchive }
                    entryCompressedSize = readUInt64LE(z64, at: zPos)
                    zPos += 8
                }
                if localHeaderOffset32 == 0xFFFFFFFF {
                    guard zPos + 8 <= z64.count else { throw ArchiveSecurityError.invalidArchive }
                    localHeaderOffset = readUInt64LE(z64, at: zPos)
                    zPos += 8
                }
            }

            let (nextTotal, overflow) = totalUncompressedBytes.addingReportingOverflow(entryUncompressedSize)
            if overflow || nextTotal > maxUncompressedBytes {
                throw ArchiveSecurityError.uncompressedSizeExceeded(overflow ? UInt64.max : nextTotal)
            }
            totalUncompressedBytes = nextTotal

            guard (gpFlags & 0x0001) == 0, method == 0 || method == 8 else {
                throw ArchiveSecurityError.invalidArchive
            }

            // Cross-check Local File Header (0x04034b50) to defeat header-differential attacks
            guard localHeaderOffset + 30 <= cdOffset else {
                throw ArchiveSecurityError.invalidArchive
            }
            try handle.seek(toOffset: localHeaderOffset)
            guard let lhData = try handle.read(upToCount: 30), lhData.count == 30,
                  readUInt32LE(lhData, at: 0) == 0x04034b50 else {
                throw ArchiveSecurityError.invalidArchive
            }
            let lhFlags = readUInt16LE(lhData, at: 6)
            let lhMethod = readUInt16LE(lhData, at: 8)
            let lhCRC32 = readUInt32LE(lhData, at: 14)
            let lhCompressed32 = readUInt32LE(lhData, at: 18)
            let lhUncompressed32 = readUInt32LE(lhData, at: 22)
            let lhNameLen = Int(readUInt16LE(lhData, at: 26))
            let lhExtraLen = Int(readUInt16LE(lhData, at: 28))
            guard (lhFlags & 0x0001) == 0, lhMethod == method else {
                throw ArchiveSecurityError.invalidArchive
            }
            let lhMetaEnd = localHeaderOffset + 30 + UInt64(lhNameLen) + UInt64(lhExtraLen)
            guard lhMetaEnd <= cdOffset else {
                throw ArchiveSecurityError.invalidArchive
            }
            let lhNameData = try handle.read(upToCount: lhNameLen) ?? Data()
            guard lhNameData.count == lhNameLen else {
                throw ArchiveSecurityError.invalidArchive
            }
            if Data(nameData) != lhNameData {
                let lhName = String(data: lhNameData, encoding: .utf8) ?? "<mismatched>"
                throw ArchiveSecurityError.unsafeEntryPath(lhName)
            }
            let (dataEnd, dataOverflow) = lhMetaEnd.addingReportingOverflow(entryCompressedSize)
            guard !dataOverflow, dataEnd <= cdOffset else {
                throw ArchiveSecurityError.invalidArchive
            }

            if verifyContiguousLayoutAndStreams {
                let lhExtraData: Data
                if lhExtraLen > 0 {
                    guard let extraBytes = try handle.read(upToCount: lhExtraLen), extraBytes.count == lhExtraLen else {
                        throw ArchiveSecurityError.invalidArchive
                    }
                    lhExtraData = extraBytes
                } else {
                    lhExtraData = Data()
                }

                let spanEnd: UInt64
                if (lhFlags & 0x0008) == 0 {
                    guard lhCRC32 == cdCRC32,
                          (lhCompressed32 == 0xFFFFFFFF || UInt64(lhCompressed32) == entryCompressedSize),
                          (lhUncompressed32 == 0xFFFFFFFF || UInt64(lhUncompressed32) == entryUncompressedSize) else {
                        throw ArchiveSecurityError.invalidArchive
                    }
                    spanEnd = dataEnd
                } else {
                    let hasLHZip64 = !lhExtraData.isEmpty && hasZip64ExtraField(in: lhExtraData)
                    let expectZip64Descriptor = hasLHZip64
                        || entryCompressedSize > UInt64(UInt32.max)
                        || entryUncompressedSize > UInt64(UInt32.max)
                    let maxDescAvail = cdOffset - dataEnd
                    try handle.seek(toOffset: dataEnd)

                    if expectZip64Descriptor {
                        let toRead = Int(min(24, maxDescAvail))
                        guard toRead >= 20, let dd = try handle.read(upToCount: toRead), dd.count == toRead else {
                            throw ArchiveSecurityError.invalidArchive
                        }
                        if dd.count >= 24,
                           readUInt32LE(dd, at: 0) == 0x08074b50,
                           readUInt32LE(dd, at: 4) == cdCRC32,
                           readUInt64LE(dd, at: 8) == entryCompressedSize,
                           readUInt64LE(dd, at: 16) == entryUncompressedSize {
                            spanEnd = dataEnd + 24
                        } else if readUInt32LE(dd, at: 0) == cdCRC32,
                                  readUInt64LE(dd, at: 4) == entryCompressedSize,
                                  readUInt64LE(dd, at: 12) == entryUncompressedSize {
                            spanEnd = dataEnd + 20
                        } else {
                            throw ArchiveSecurityError.invalidArchive
                        }
                    } else {
                        let toRead = Int(min(16, maxDescAvail))
                        guard toRead >= 12, let dd = try handle.read(upToCount: toRead), dd.count == toRead else {
                            throw ArchiveSecurityError.invalidArchive
                        }
                        let comp32 = UInt32(truncatingIfNeeded: entryCompressedSize)
                        let uncomp32 = UInt32(truncatingIfNeeded: entryUncompressedSize)
                        if dd.count >= 16,
                           readUInt32LE(dd, at: 0) == 0x08074b50,
                           readUInt32LE(dd, at: 4) == cdCRC32,
                           readUInt32LE(dd, at: 8) == comp32,
                           readUInt32LE(dd, at: 12) == uncomp32 {
                            spanEnd = dataEnd + 16
                        } else if readUInt32LE(dd, at: 0) == cdCRC32,
                                  readUInt32LE(dd, at: 4) == comp32,
                                  readUInt32LE(dd, at: 8) == uncomp32 {
                            spanEnd = dataEnd + 12
                        } else {
                            throw ArchiveSecurityError.invalidArchive
                        }
                    }
                }
                entrySpans.append((start: localHeaderOffset, end: spanEnd))
            }

            let isDir = entryName.hasSuffix("/") || ((creatorOS == 3 || creatorOS == 19) && posixType == 0o040000)
            parsedEntries.append(ValidatedZipEntry(
                name: entryName,
                compressionMethod: method,
                compressedSize: entryCompressedSize,
                declaredUncompressedSize: entryUncompressedSize,
                dataOffset: lhMetaEnd,
                isDirectory: isDir
            ))

            entriesSeen += 1
            if entriesSeen > maxEntries {
                throw ArchiveSecurityError.tooManyEntries(entriesSeen)
            }

            pos = headerEnd
        }

        guard entriesSeen == Int(cdEntries) else {
            throw ArchiveSecurityError.invalidArchive
        }

        if verifyContiguousLayoutAndStreams {
            entrySpans.sort { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
            guard let firstSpan = entrySpans.first, firstSpan.start == 0 else {
                throw ArchiveSecurityError.invalidArchive
            }
            for idx in 0..<(entrySpans.count - 1) {
                guard entrySpans[idx].end == entrySpans[idx + 1].start else {
                    throw ArchiveSecurityError.invalidArchive
                }
            }
            guard entrySpans[entrySpans.count - 1].end == cdOffset else {
                throw ArchiveSecurityError.invalidArchive
            }
        }
        return parsedEntries
    }

    private static func inflateRawDeflateStream(
        handle: FileHandle,
        entry: ValidatedZipEntry,
        scratch: inout [UInt8],
        onProduced: (_ slice: ArraySlice<UInt8>) throws -> Void
    ) throws -> UInt64 {
        if entry.compressedSize == 0 {
            guard entry.declaredUncompressedSize == 0 else {
                throw ArchiveSecurityError.invalidArchive
            }
            return 0
        }

        try handle.seek(toOffset: entry.dataOffset)
        var strm = z_stream()
        let initStatus = inflateInit2_(&strm, -MAX_WBITS, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw ArchiveSecurityError.invalidArchive
        }
        defer { inflateEnd(&strm) }

        let ioChunkSize = scratch.count
        var remaining = entry.compressedSize
        var reachedStreamEnd = false
        var entryInflated: UInt64 = 0

        while remaining > 0 && !reachedStreamEnd {
            let toRead = Int(min(UInt64(ioChunkSize), remaining))
            guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else {
                throw ArchiveSecurityError.invalidArchive
            }
            remaining -= UInt64(chunk.count)

            var trailingInputAfterEnd = false
            try chunk.withUnsafeBytes { inRaw in
                guard let baseIn = inRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                strm.next_in = UnsafeMutablePointer(mutating: baseIn)
                strm.avail_in = uInt(chunk.count)

                while (strm.avail_in > 0 || !reachedStreamEnd) && !reachedStreamEnd {
                    var produced = 0
                    let status: Int32 = scratch.withUnsafeMutableBufferPointer { outPtr in
                        strm.next_out = outPtr.baseAddress
                        strm.avail_out = uInt(ioChunkSize)
                        let rc = inflate(&strm, Z_NO_FLUSH)
                        produced = ioChunkSize - Int(strm.avail_out)
                        return rc
                    }
                    if produced > 0 {
                        let (nextEntry, entryOverflow) = entryInflated.addingReportingOverflow(UInt64(produced))
                        if entryOverflow {
                            throw ArchiveSecurityError.uncompressedSizeExceeded(UInt64.max)
                        }
                        entryInflated = nextEntry
                        try onProduced(scratch[..<produced])
                    }
                    if status == Z_STREAM_END {
                        reachedStreamEnd = true
                        if strm.avail_in > 0 {
                            trailingInputAfterEnd = true
                        }
                        break
                    } else if status != Z_OK && status != Z_BUF_ERROR {
                        throw ArchiveSecurityError.invalidArchive
                    }
                    if strm.avail_in == 0 && produced < ioChunkSize {
                        break
                    }
                    if produced == 0 && strm.avail_in > 0 && status == Z_BUF_ERROR {
                        break
                    }
                }
            }
            if trailingInputAfterEnd {
                throw ArchiveSecurityError.invalidArchive
            }
        }

        if !reachedStreamEnd {
            while !reachedStreamEnd {
                var produced = 0
                let status: Int32 = scratch.withUnsafeMutableBufferPointer { outPtr in
                    strm.next_in = nil
                    strm.avail_in = 0
                    strm.next_out = outPtr.baseAddress
                    strm.avail_out = uInt(ioChunkSize)
                    let rc = inflate(&strm, Z_FINISH)
                    produced = ioChunkSize - Int(strm.avail_out)
                    return rc
                }
                if produced > 0 {
                    let (nextEntry, entryOverflow) = entryInflated.addingReportingOverflow(UInt64(produced))
                    if entryOverflow {
                        throw ArchiveSecurityError.uncompressedSizeExceeded(UInt64.max)
                    }
                    entryInflated = nextEntry
                    try onProduced(scratch[..<produced])
                }
                if status == Z_STREAM_END {
                    reachedStreamEnd = true
                    break
                } else if status != Z_OK && status != Z_BUF_ERROR {
                    break
                }
                if produced == 0 {
                    break
                }
            }
        }

        guard reachedStreamEnd && remaining == 0 else {
            throw ArchiveSecurityError.invalidArchive
        }
        return entryInflated
    }

    /// Validates a ZIP archive's Central Directory (ZIP32 & ZIP64) and Local File Headers prior to extraction,
    /// rejecting header differentials, Zip Slip (`..` / leading `/` / `\`), symbolic links (`0o120000`),
    /// excessive entry counts, and decompression bombs above `maxUncompressedBytes`.
    /// When `verifyContiguousLayoutAndStreams` is enabled (used before invoking `/usr/bin/ditto`), it also
    /// verifies contiguous `[0 ..< cdOffset]` coverage and inflates Deflate streams into a 64 KiB scratch
    /// buffer to verify actual uncompressed byte counts against declared sizes and `maxUncompressedBytes`.
    public static func validateZipArchive(
        at archiveURL: URL,
        maxUncompressedBytes: UInt64 = defaultMaxArchiveUncompressedBytes,
        maxEntries: Int = defaultMaxArchiveEntries,
        verifyContiguousLayoutAndStreams: Bool = false
    ) throws {
        let handle = try FileHandle(forReadingFrom: archiveURL)
        defer { try? handle.close() }
        let entries = try parseValidatedZipEntries(
            handle: handle,
            maxUncompressedBytes: maxUncompressedBytes,
            maxEntries: maxEntries,
            verifyContiguousLayoutAndStreams: verifyContiguousLayoutAndStreams
        )
        guard verifyContiguousLayoutAndStreams else { return }

        var totalActualBytes: UInt64 = 0
        var scratch = [UInt8](repeating: 0, count: 64 * 1024)

        func accountVerified(_ delta: UInt64) throws {
            let (nextTotal, overflow) = totalActualBytes.addingReportingOverflow(delta)
            if overflow || nextTotal > maxUncompressedBytes {
                throw ArchiveSecurityError.uncompressedSizeExceeded(overflow ? UInt64.max : nextTotal)
            }
            totalActualBytes = nextTotal
        }

        for entry in entries {
            if entry.compressionMethod == 0 {
                guard entry.compressedSize == entry.declaredUncompressedSize else {
                    throw ArchiveSecurityError.invalidArchive
                }
                try accountVerified(entry.compressedSize)
            } else {
                let actualEntryBytes = try inflateRawDeflateStream(
                    handle: handle,
                    entry: entry,
                    scratch: &scratch
                ) { slice in
                    try accountVerified(UInt64(slice.count))
                }
                guard actualEntryBytes == entry.declaredUncompressedSize else {
                    throw ArchiveSecurityError.invalidArchive
                }
            }
        }
    }

    public static func rejectSymlinksAndOutsideFiles(in directoryURL: URL) throws {
        let fm = FileManager.default
        let canonicalRoot = directoryURL.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"
        guard let enumerator = fm.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [],
            errorHandler: nil
        ) else {
            return
        }
        for case let itemURL as URL in enumerator {
            let isSym = (try? itemURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            if isSym {
                try? fm.removeItem(at: directoryURL)
                throw ArchiveSecurityError.symlinkEntry(itemURL.lastPathComponent)
            }
            let resolved = itemURL.resolvingSymlinksInPath().standardizedFileURL.path
            if !resolved.hasPrefix(rootPrefix) {
                try? fm.removeItem(at: directoryURL)
                throw ArchiveSecurityError.pathTraversal(itemURL.path)
            }
        }
    }

    /// Resolves `relativePath` beneath `baseDirectory`, returning `nil` if the path attempts traversal
    /// (`..`, leading `/`, backslash, NUL) or traverses a symlink pointing outside `baseDirectory`.
    public static func containedFileURL(baseDirectory: URL, relativePath: String) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\0"),
              !trimmed.contains("\\"),
              !trimmed.hasPrefix("/") else {
            return nil
        }
        let rawComponents = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        guard !rawComponents.isEmpty, !rawComponents.contains("..") else {
            return nil
        }

        let stdBase = baseDirectory.standardizedFileURL.path
        let stdBasePrefix = stdBase.hasSuffix("/") ? stdBase : stdBase + "/"
        let candidate = baseDirectory.appendingPathComponent(trimmed).standardizedFileURL
        guard candidate.path.hasPrefix(stdBasePrefix) else {
            return nil
        }

        let fm = FileManager.default
        let realBase = baseDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let realBasePrefix = realBase.hasSuffix("/") ? realBase : realBase + "/"
        var cursor = baseDirectory.standardizedFileURL
        for comp in rawComponents {
            cursor.appendPathComponent(String(comp))
            let attrs = try? fm.attributesOfItem(atPath: cursor.path)
            let isSymLinkAttr = (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink
            let isSymRes = (try? cursor.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            if isSymLinkAttr || isSymRes {
                return nil
            }
            if attrs != nil {
                let resolved = cursor.resolvingSymlinksInPath().standardizedFileURL.path
                guard resolved.hasPrefix(realBasePrefix) else {
                    return nil
                }
            }
        }
        return candidate
    }

    /// Updates a saved setlist's metadata (`name`, `date`, `scheduledDate`, `serviceType`, `serviceTypeId`,
    /// `serviceTime`, `serviceTimes`, revision metadata) inside `session.json` without rewriting audio stems
    /// or renaming the `.pbsession` package on disk.
    @discardableResult
    public func updateSessionMetadata(at packageURL: URL, update: SessionMetadataUpdate) throws -> SessionPackageMetadata {
        let trimmedName = update.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw NSError(
                domain: "PlaybackFileManager",
                code: -10,
                userInfo: [NSLocalizedDescriptionKey: "Setlist name cannot be empty."]
            )
        }

        let fm = FileManager.default
        let isDir: Bool = {
            if let dirVal = try? packageURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory {
                return dirVal
            }
            var objCBool: ObjCBool = false
            _ = fm.fileExists(atPath: packageURL.path, isDirectory: &objCBool)
            return objCBool.boolValue
        }()

        func applyPatch(to meta: inout SessionPackageMetadata) {
            meta.name = trimmedName
            meta.date = update.date
            meta.scheduledDate = update.scheduledDate
            let normalizedServiceType = ServiceTypeManager.normalizedServiceTypeName(update.serviceType)
            meta.serviceType = normalizedServiceType
            meta.serviceTypeId = normalizedServiceType == nil ? nil : update.serviceTypeId
            meta.serviceTime = update.serviceTime
            meta.serviceTimes = update.serviceTimes
            meta.changeDescription = update.changeDescription
            meta.lastSavedRevisionId = update.revisionId
            meta.lastSavedByDeviceId = update.authorDeviceId
        }

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        if isDir {
            let jsonURL = packageURL.appendingPathComponent("session.json")
            let isCloud = LibraryBrowserManager.isURLInCloudLibrary(packageURL)
            let jsonData: Data?
            if isCloud && (!LibraryBrowserManager.checkIsDownloaded(at: jsonURL) || LibraryBrowserManager.checkHasCloudUpdate(at: jsonURL)) {
                jsonData = LibraryBrowserManager.coordinateReadSmallCloudFile(at: jsonURL, timeout: 10.0, forceLatest: true)
            } else {
                jsonData = try? Data(contentsOf: jsonURL)
            }
            guard let existingData = jsonData else {
                throw NSError(
                    domain: "PlaybackFileManager",
                    code: -11,
                    userInfo: [NSLocalizedDescriptionKey: "Could not read session.json for this setlist."]
                )
            }
            var meta = try decoder.decode(SessionPackageMetadata.self, from: existingData)
            applyPatch(to: &meta)
            let updatedData = try encoder.encode(meta)
            try coordinatedWriteData(updatedData, to: jsonURL)
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: packageURL.path)
            return meta
        } else {
            let isCloud = LibraryBrowserManager.isURLInCloudLibrary(packageURL)
            if isCloud && !LibraryBrowserManager.checkIsDownloaded(at: packageURL) {
                try? fm.startDownloadingUbiquitousItem(at: packageURL)
                throw NSError(
                    domain: "PlaybackFileManager",
                    code: -12,
                    userInfo: [NSLocalizedDescriptionKey: "Please download this setlist before editing its info."]
                )
            }
            guard fm.isReadableFile(atPath: packageURL.path) else {
                throw NSError(
                    domain: "PlaybackFileManager",
                    code: -12,
                    userInfo: [NSLocalizedDescriptionKey: "Could not read this setlist archive."]
                )
            }

            let tempExtractDir = fm.temporaryDirectory.appendingPathComponent("pb_meta_edit_\(UUID().uuidString)", isDirectory: true)
            let stagingDir = try Self.allocateReplacementStagingDirectory(appropriateFor: packageURL.deletingLastPathComponent())
            defer {
                try? fm.removeItem(at: tempExtractDir)
                try? fm.removeItem(at: stagingDir)
            }

            try unzipArchive(archiveURL: packageURL, toFolderURL: tempExtractDir)
            let jsonURL = tempExtractDir.appendingPathComponent("session.json")
            guard fm.fileExists(atPath: jsonURL.path) else {
                throw NSError(
                    domain: "PlaybackFileManager",
                    code: -13,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid session archive: missing session.json."]
                )
            }
            let existingData = try Data(contentsOf: jsonURL)
            var meta = try decoder.decode(SessionPackageMetadata.self, from: existingData)
            applyPatch(to: &meta)
            let updatedData = try encoder.encode(meta)
            try updatedData.write(to: jsonURL, options: .atomic)

            let stagedZip = stagingDir.appendingPathComponent(packageURL.lastPathComponent)
            try zipFolder(folderURL: tempExtractDir, toArchiveURL: stagedZip)
            Self.stripCloudExtendedAttributes(at: stagedZip)
            try coordinatedReplaceFile(stagedFileURL: stagedZip, destinationURL: packageURL)
            return meta
        }
    }

    // MARK: - Zip & Process Helpers
    
    func zipFolder(folderURL: URL, toArchiveURL: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = folderURL
        process.arguments = ["-0", "-r", "-q", toArchiveURL.path, "."]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw NSError(domain: "PlaybackFileManager", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Zip process failed with code \(process.terminationStatus)"])
        }
    }
    
    private static func normalizedZipRelativePath(_ raw: String) -> String {
        var s = raw
        while s.hasPrefix("./") {
            s.removeFirst(2)
        }
        return s
    }

    private static func matchesZipGlob(pattern: String, path: String) -> Bool {
        var regex = "^"
        for ch in pattern {
            switch ch {
            case "*": regex += "[^/]*"
            case "?": regex += "[^/]"
            default: regex += NSRegularExpression.escapedPattern(for: String(ch))
            }
        }
        regex += "$"
        return path.range(of: regex, options: .regularExpression) != nil
    }

    private static func preadExact(
        fd: Int32,
        offset: UInt64,
        buffer: UnsafeMutableRawPointer,
        count: Int
    ) throws {
        var totalRead = 0
        while totalRead < count {
            let n = Darwin.pread(fd, buffer.advanced(by: totalRead), count - totalRead, off_t(offset) + off_t(totalRead))
            if n > 0 {
                totalRead += n
            } else if n == 0 {
                throw ArchiveSecurityError.invalidArchive
            } else if errno == EINTR {
                continue
            } else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
    }

    private static func preadData(fd: Int32, offset: UInt64, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            try preadExact(fd: fd, offset: offset, buffer: base, count: count)
        }
        return data
    }

    private static func writeAll(fd: Int32, buffer: UnsafeRawPointer, count: Int) throws {
        var totalWritten = 0
        while totalWritten < count {
            let n = Darwin.write(fd, buffer.advanced(by: totalWritten), count - totalWritten)
            if n > 0 {
                totalWritten += n
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
        }
    }

    private static func inflateRawDeflateFromFD(
        fd: Int32,
        entry: ValidatedZipEntry,
        inBuffer: UnsafeMutablePointer<UInt8>,
        outBuffer: UnsafeMutablePointer<UInt8>,
        bufferCapacity: Int,
        onProduced: (_ ptr: UnsafePointer<UInt8>, _ count: Int) throws -> Void
    ) throws -> UInt64 {
        if entry.compressedSize == 0 {
            guard entry.declaredUncompressedSize == 0 else {
                throw ArchiveSecurityError.invalidArchive
            }
            return 0
        }
        var strm = z_stream()
        let initStatus = inflateInit2_(&strm, -MAX_WBITS, zlibVersion(), Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else {
            throw ArchiveSecurityError.invalidArchive
        }
        defer { inflateEnd(&strm) }

        var readOffset = entry.dataOffset
        var remaining = entry.compressedSize
        var reachedStreamEnd = false
        var entryInflated: UInt64 = 0

        while remaining > 0 && !reachedStreamEnd {
            let toRead = Int(min(UInt64(bufferCapacity), remaining))
            try preadExact(fd: fd, offset: readOffset, buffer: inBuffer, count: toRead)
            readOffset += UInt64(toRead)
            remaining -= UInt64(toRead)

            strm.next_in = inBuffer
            strm.avail_in = uInt(toRead)
            var trailingInputAfterEnd = false

            while (strm.avail_in > 0 || !reachedStreamEnd) && !reachedStreamEnd {
                strm.next_out = outBuffer
                strm.avail_out = uInt(bufferCapacity)
                let status = inflate(&strm, Z_NO_FLUSH)
                let produced = bufferCapacity - Int(strm.avail_out)
                if produced > 0 {
                    let (nextEntry, entryOverflow) = entryInflated.addingReportingOverflow(UInt64(produced))
                    if entryOverflow {
                        throw ArchiveSecurityError.uncompressedSizeExceeded(UInt64.max)
                    }
                    entryInflated = nextEntry
                    try onProduced(outBuffer, produced)
                }
                if status == Z_STREAM_END {
                    reachedStreamEnd = true
                    if strm.avail_in > 0 {
                        trailingInputAfterEnd = true
                    }
                    break
                } else if status != Z_OK && status != Z_BUF_ERROR {
                    throw ArchiveSecurityError.invalidArchive
                }
                if strm.avail_in == 0 && produced < bufferCapacity {
                    break
                }
                if produced == 0 && strm.avail_in > 0 && status == Z_BUF_ERROR {
                    break
                }
            }
            if trailingInputAfterEnd {
                throw ArchiveSecurityError.invalidArchive
            }
        }
        guard reachedStreamEnd && remaining == 0 else {
            throw ArchiveSecurityError.invalidArchive
        }
        return entryInflated
    }

    /// Directly extracts only missing `.m4a` stems from a pinned `O_RDONLY` `.pbstems` file descriptor
    /// into `StemCache` in parallel (up to 4 workers, 1 MB buffers) using thread-safe `Darwin.pread`,
    /// committing each file with atomic POSIX `rename()`.
    internal func extractCloudStemPackParallel(
        fromFileDescriptor fd: Int32,
        songEntry: SongPackageMetadata,
        stemsRoot: URL,
        songId: UUID,
        satisfiedTrackIds: Set<UUID> = [],
        isCancelled: (() -> Bool)? = nil,
        progressHandler: ((Double) -> Void)? = nil
    ) throws {
        _ = fcntl(fd, F_RDAHEAD, 1)
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let entries = try Self.parseValidatedZipEntries(
            handle: handle,
            maxUncompressedBytes: Self.defaultMaxArchiveUncompressedBytes,
            maxEntries: Self.defaultMaxArchiveEntries
        )

        var entriesByFileName: [String: ValidatedZipEntry] = [:]
        var tracksJsonEntry: ValidatedZipEntry? = nil
        for entry in entries where !entry.isDirectory {
            let rel = Self.normalizedZipRelativePath(entry.name)
            if rel.hasPrefix("__MACOSX/") || rel.isEmpty { continue }
            if rel == "tracks.json" {
                tracksJsonEntry = entry
            } else if rel.lowercased().hasSuffix(".m4a") {
                entriesByFileName[rel] = entry
            }
        }

        // Read manifest from inside the pinned archive first, falling back to `.tracks.json` sidecar
        var manifest: CloudStemPackManifest? = nil
        if let jsonEntry = tracksJsonEntry {
            if jsonEntry.compressionMethod == 0 {
                if let data = try? Self.preadData(fd: fd, offset: jsonEntry.dataOffset, count: Int(jsonEntry.compressedSize)) {
                    manifest = try? JSONDecoder().decode(CloudStemPackManifest.self, from: data)
                }
            } else {
                let bufCap = 64 * 1024
                let inBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufCap)
                let outBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufCap)
                defer {
                    inBuf.deallocate()
                    outBuf.deallocate()
                }
                var collected = Data()
                let _ = try? Self.inflateRawDeflateFromFD(
                    fd: fd,
                    entry: jsonEntry,
                    inBuffer: inBuf,
                    outBuffer: outBuf,
                    bufferCapacity: bufCap
                ) { ptr, count in
                    collected.append(ptr, count: count)
                }
                if !collected.isEmpty {
                    manifest = try? JSONDecoder().decode(CloudStemPackManifest.self, from: collected)
                }
            }
        }
        if manifest == nil {
            manifest = readCloudPackManifest(cloudStemsDir: stemsRoot, songId: songId)
        }

        // Build deduplicated selective extraction list (skip entries already valid in StemCache or satisfied locally)
        struct ExtractionTask {
            let entry: ValidatedZipEntry
            let primaryTrackId: UUID
            var remappedTrackIds: [UUID]
        }

        var taskIndexByEntryName: [String: Int] = [:]
        var tasks: [ExtractionTask] = []
        var linkOnlyPairs: [(sourceId: UUID, destId: UUID)] = []

        func registerTarget(fileName: String, trackId: UUID) {
            guard !hasValidCachedStem(for: trackId), !satisfiedTrackIds.contains(trackId) else { return }
            guard let entry = entriesByFileName[fileName] else { return }
            if let existingIdx = taskIndexByEntryName[fileName] {
                if tasks[existingIdx].primaryTrackId != trackId && !tasks[existingIdx].remappedTrackIds.contains(trackId) {
                    tasks[existingIdx].remappedTrackIds.append(trackId)
                }
                return
            }
            let baseName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
            if let baseUUID = UUID(uuidString: baseName), baseUUID != trackId, hasValidCachedStem(for: baseUUID) {
                linkOnlyPairs.append((sourceId: baseUUID, destId: trackId))
                return
            }
            taskIndexByEntryName[fileName] = tasks.count
            tasks.append(ExtractionTask(entry: entry, primaryTrackId: trackId, remappedTrackIds: []))
        }

        // 1. All uncached <uuid>.m4a entries inside the pack
        for (fileName, _) in entriesByFileName {
            let baseName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
            if let tId = UUID(uuidString: baseName) {
                registerTarget(fileName: fileName, trackId: tId)
            }
        }

        // 2. Manifest id & track-name remappings for caller songEntry
        if let manifest = manifest {
            for (idStr, matchedFileName) in manifest.byId {
                if let tId = UUID(uuidString: idStr) {
                    registerTarget(fileName: matchedFileName, trackId: tId)
                }
            }
            for tm in songEntry.tracks where !tm.relativeAudioPath.isEmpty {
                if let matchedFileName = manifest.byId[tm.id.uuidString] ?? manifest.byName[tm.name.lowercased()] {
                    registerTarget(fileName: matchedFileName, trackId: tm.id)
                }
            }
        }

        let fm = FileManager.default
        try fm.createDirectory(at: stemCacheDirectory, withIntermediateDirectories: true)

        // Immediately satisfy any link-only remapped tracks whose source UUID was already cached
        for pair in linkOnlyPairs {
            let srcURL = cachedStemURL(for: pair.sourceId)
            let dstURL = cachedStemURL(for: pair.destId)
            if hasValidCachedStem(for: pair.sourceId) && !hasValidCachedStem(for: pair.destId) {
                try? linkOrCopyFile(from: srcURL, to: dstURL)
            }
        }

        guard !tasks.isEmpty else {
            progressHandler?(1.0)
            return
        }

        let workerCount = max(1, min(4, tasks.count))
        let nextIdxLock = NSLock()
        var nextIdx = 0
        var completedCount = 0
        var firstError: Error? = nil

        let ioChunkSize = 1_048_576 // 1 MB per worker
        DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
            let readBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: ioChunkSize)
            defer { readBuf.deallocate() }
            var inflateOutBuf: UnsafeMutablePointer<UInt8>? = nil
            defer { inflateOutBuf?.deallocate() }

            while true {
                if isCancelled?() == true { return }
                nextIdxLock.lock()
                if firstError != nil || nextIdx >= tasks.count {
                    nextIdxLock.unlock()
                    return
                }
                let idx = nextIdx
                nextIdx += 1
                nextIdxLock.unlock()

                let task = tasks[idx]
                let destURL = cachedStemURL(for: task.primaryTrackId)
                let tmpURL = stemCacheDirectory.appendingPathComponent("tmp_\(UUID().uuidString).m4a")
                let outFD = Darwin.open(tmpURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
                guard outFD >= 0 else {
                    nextIdxLock.lock()
                    if firstError == nil {
                        firstError = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    nextIdxLock.unlock()
                    return
                }

                var didSucceed = false
                defer {
                    Darwin.close(outFD)
                    if !didSucceed {
                        Darwin.unlink(tmpURL.path)
                    }
                }

                do {
                    if task.entry.compressionMethod == 0 {
                        var offset = task.entry.dataOffset
                        var remaining = task.entry.compressedSize
                        while remaining > 0 {
                            if isCancelled?() == true { return }
                            let toRead = Int(min(UInt64(ioChunkSize), remaining))
                            try Self.preadExact(fd: fd, offset: offset, buffer: readBuf, count: toRead)
                            try Self.writeAll(fd: outFD, buffer: readBuf, count: toRead)
                            offset += UInt64(toRead)
                            remaining -= UInt64(toRead)
                        }
                    } else {
                        if inflateOutBuf == nil {
                            inflateOutBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: ioChunkSize)
                        }
                        let _ = try Self.inflateRawDeflateFromFD(
                            fd: fd,
                            entry: task.entry,
                            inBuffer: readBuf,
                            outBuffer: inflateOutBuf!,
                            bufferCapacity: ioChunkSize
                        ) { ptr, count in
                            try Self.writeAll(fd: outFD, buffer: ptr, count: count)
                        }
                    }
                    if Darwin.rename(tmpURL.path, destURL.path) != 0 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    didSucceed = true
                } catch {
                    nextIdxLock.lock()
                    if firstError == nil {
                        firstError = error
                    }
                    nextIdxLock.unlock()
                    return
                }

                nextIdxLock.lock()
                completedCount += 1
                let done = completedCount
                nextIdxLock.unlock()
                progressHandler?(Double(done) / Double(tasks.count))
            }
        }

        if let err = firstError {
            throw err
        }
        if isCancelled?() == true {
            return
        }

        // Link any secondary remapped track IDs from their extracted primary stem
        for task in tasks where !task.remappedTrackIds.isEmpty {
            let srcURL = cachedStemURL(for: task.primaryTrackId)
            guard hasValidCachedStem(for: task.primaryTrackId) else { continue }
            for remappedId in task.remappedTrackIds where !hasValidCachedStem(for: remappedId) {
                try? linkOrCopyFile(from: srcURL, to: cachedStemURL(for: remappedId))
            }
        }
    }

    private func extractValidatedZip(
        fromFileDescriptor fd: Int32,
        toFolderURL: URL,
        entryPatterns: [String]?,
        maxUncompressedBytes: UInt64,
        maxEntries: Int
    ) throws {
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try extractValidatedZip(
            from: handle,
            toFolderURL: toFolderURL,
            entryPatterns: entryPatterns,
            maxUncompressedBytes: maxUncompressedBytes,
            maxEntries: maxEntries
        )
    }

    private func extractValidatedZip(
        archiveURL: URL,
        toFolderURL: URL,
        entryPatterns: [String]?,
        maxUncompressedBytes: UInt64,
        maxEntries: Int
    ) throws {
        let handle = try FileHandle(forReadingFrom: archiveURL)
        defer { try? handle.close() }
        try extractValidatedZip(
            from: handle,
            toFolderURL: toFolderURL,
            entryPatterns: entryPatterns,
            maxUncompressedBytes: maxUncompressedBytes,
            maxEntries: maxEntries
        )
    }

    private func extractValidatedZip(
        from handle: FileHandle,
        toFolderURL: URL,
        entryPatterns: [String]?,
        maxUncompressedBytes: UInt64,
        maxEntries: Int
    ) throws {
        let fm = FileManager.default

        let entries = try Self.parseValidatedZipEntries(
            handle: handle,
            maxUncompressedBytes: maxUncompressedBytes,
            maxEntries: maxEntries
        )
        try fm.createDirectory(at: toFolderURL, withIntermediateDirectories: true)

        var totalWrittenBytes: UInt64 = 0
        let ioChunkSize = 64 * 1024

        do {
            for entry in entries {
                let relPath = Self.normalizedZipRelativePath(entry.name)
                if relPath.isEmpty || relPath == "." || relPath == "./" {
                    continue
                }
                if entry.isDirectory {
                    if entryPatterns == nil {
                        let trimmedDir = relPath.hasSuffix("/") ? String(relPath.dropLast()) : relPath
                        guard let dirURL = Self.containedFileURL(baseDirectory: toFolderURL, relativePath: trimmedDir) else {
                            throw ArchiveSecurityError.unsafeEntryPath(entry.name)
                        }
                        try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
                    }
                    continue
                }
                if relPath.hasPrefix("__MACOSX/") {
                    continue
                }
                if let patterns = entryPatterns {
                    let matched = patterns.contains { Self.matchesZipGlob(pattern: $0, path: relPath) }
                    if !matched { continue }
                }

                guard let destURL = Self.containedFileURL(baseDirectory: toFolderURL, relativePath: relPath) else {
                    throw ArchiveSecurityError.unsafeEntryPath(entry.name)
                }
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: destURL.path) {
                    try fm.removeItem(at: destURL)
                }
                fm.createFile(atPath: destURL.path, contents: nil)
                let outHandle = try FileHandle(forWritingTo: destURL)

                func accountWritten(_ delta: Int) throws {
                    guard delta > 0 else { return }
                    let uDelta = UInt64(delta)
                    let (nextTotal, overflow) = totalWrittenBytes.addingReportingOverflow(uDelta)
                    if overflow || nextTotal > maxUncompressedBytes {
                        try? outHandle.close()
                        throw ArchiveSecurityError.uncompressedSizeExceeded(overflow ? UInt64.max : nextTotal)
                    }
                    totalWrittenBytes = nextTotal
                }

                try handle.seek(toOffset: entry.dataOffset)

                if entry.compressionMethod == 0 {
                    var remaining = entry.compressedSize
                    while remaining > 0 {
                        let toRead = Int(min(UInt64(ioChunkSize), remaining))
                        guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else {
                            try? outHandle.close()
                            throw ArchiveSecurityError.invalidArchive
                        }
                        try accountWritten(chunk.count)
                        try outHandle.write(contentsOf: chunk)
                        remaining -= UInt64(chunk.count)
                    }
                } else {
                    var scratch = [UInt8](repeating: 0, count: ioChunkSize)
                    do {
                        _ = try Self.inflateRawDeflateStream(
                            handle: handle,
                            entry: entry,
                            scratch: &scratch
                        ) { slice in
                            try accountWritten(slice.count)
                            try outHandle.write(contentsOf: slice)
                        }
                    } catch {
                        try? outHandle.close()
                        throw error
                    }
                }
                try outHandle.close()
            }
            try Self.rejectSymlinksAndOutsideFiles(in: toFolderURL)
        } catch {
            try? fm.removeItem(at: toFolderURL)
            throw error
        }
    }

    public func unzipArchive(
        archiveURL: URL,
        toFolderURL: URL,
        maxUncompressedBytes: UInt64 = defaultMaxArchiveUncompressedBytes,
        maxEntries: Int = defaultMaxArchiveEntries
    ) throws {
        try extractValidatedZip(
            archiveURL: archiveURL,
            toFolderURL: toFolderURL,
            entryPatterns: nil,
            maxUncompressedBytes: maxUncompressedBytes,
            maxEntries: maxEntries
        )
    }

    public func unzipSelectedEntries(
        archiveURL: URL,
        entryPatterns: [String],
        toFolderURL: URL,
        requiredRelativeFile: String? = nil,
        maxUncompressedBytes: UInt64 = defaultMaxArchiveUncompressedBytes,
        maxEntries: Int = defaultMaxArchiveEntries
    ) throws {
        try extractValidatedZip(
            archiveURL: archiveURL,
            toFolderURL: toFolderURL,
            entryPatterns: entryPatterns,
            maxUncompressedBytes: maxUncompressedBytes,
            maxEntries: maxEntries
        )

        if let req = requiredRelativeFile {
            guard let targetURL = Self.containedFileURL(baseDirectory: toFolderURL, relativePath: req),
                  FileManager.default.fileExists(atPath: targetURL.path) else {
                throw NSError(domain: "PlaybackFileManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Archive missing required metadata file \(req)."])
            }
        }
    }
    
    /// Extracts only `session.json`, `songs/*/artwork.png`, and `songs/*/peaks.bin` from a `.pbsession` zip archive in milliseconds, skipping all heavy `.m4a` stems
    private func unzipMetadataOnly(archiveURL: URL, toFolderURL: URL) throws {
        try unzipSelectedEntries(
            archiveURL: archiveURL,
            entryPatterns: ["session.json", "songs/*/artwork.png", "songs/*/peaks.bin", "songs/*/charts/*"],
            toFolderURL: toFolderURL,
            requiredRelativeFile: "session.json"
        )
    }
    
    private func sanitizeFileName(_ name: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "\\/:*?\"<>|")
        return name.components(separatedBy: invalidCharacters).joined(separator: "_")
    }

    // MARK: - Background Cloud Stem Pack Migration

    /// Automatically migrates any legacy loose `<CloudRoot>/Stems/<songId>/` directories or manually
    /// dropped `.pbsong` packages with embedded `stems/` in `<CloudRoot>/Songs/` into atomic
    /// `<CloudRoot>/Stems/<songId>.pbstems` packs + `<songId>.tracks.json` manifests.
    public func migrateLegacyCloudStemsInBackground(
        cloudRootOverride: URL? = nil,
        synchronous: Bool = false
    ) {
        let work: @Sendable () -> Void = {
            guard let cloudRoot = cloudRootOverride ?? LibraryBrowserManager.cloudRootDirectoryURL else { return }
            let fm = FileManager.default
            let songsDir = cloudRoot.appendingPathComponent("Songs", isDirectory: true)
            let setlistsDir = cloudRoot.appendingPathComponent("Setlists", isDirectory: true)
            let stemsDir = cloudRoot.appendingPathComponent("Stems", isDirectory: true)
            guard fm.fileExists(atPath: stemsDir.path) else { return }

            let decoder = JSONDecoder()
            let encoder = JSONEncoder()
            var tracksBySongId: [UUID: [TrackFileMetadata]] = [:]

            // 1. Scan Cloud Songs (only inspect packages whose `song.json` is already materialized locally
            //    AND that actually contain a local embedded `stems/` folder or a local loose `Stems/<id>/` folder).
            if let songItems = try? fm.contentsOfDirectory(at: songsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for pkgURL in songItems where pkgURL.pathExtension.lowercased() == "pbsong" || pkgURL.pathExtension.lowercased() == "multitrack" {
                    let isDir = (try? pkgURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    guard isDir else { continue }
                    let embeddedStemsDir = pkgURL.appendingPathComponent("stems", isDirectory: true)
                    let jsonURL = pkgURL.appendingPathComponent("song.json")
                    guard fm.fileExists(atPath: jsonURL.path),
                          LibraryBrowserManager.checkIsDownloaded(at: jsonURL) else { continue }
                    guard let data = try? Data(contentsOf: jsonURL),
                          var meta = try? decoder.decode(SongPackageMetadata.self, from: data) else { continue }

                    let stemSongId = meta.sourceSongId ?? meta.id
                    let looseDir = stemsDir.appendingPathComponent(stemSongId.uuidString, isDirectory: true)
                    let hasEmbeddedStems = fm.fileExists(atPath: embeddedStemsDir.path)
                    let hasLooseDir = fm.fileExists(atPath: looseDir.path)
                    guard hasEmbeddedStems || hasLooseDir else { continue }

                    var didUpdateJSON = false
                    var updatedTracks: [TrackFileMetadata] = []
                    for var tm in meta.tracks {
                        if !tm.relativeAudioPath.isEmpty && !tm.relativeAudioPath.hasPrefix("cloudstems/") {
                            if let embeddedURL = Self.containedFileURL(baseDirectory: pkgURL, relativePath: tm.relativeAudioPath),
                               self.hasValidStemFile(at: embeddedURL) {
                                // Stage migrated embedded stems into local StemCache (never loose inside Cloud/Stems/)
                                if !self.hasValidCachedStem(for: tm.id) {
                                    try? fm.createDirectory(at: self.stemCacheDirectory, withIntermediateDirectories: true)
                                    try? self.linkOrCopyFile(from: embeddedURL, to: self.cachedStemURL(for: tm.id))
                                }
                                tm = TrackFileMetadata(
                                    id: tm.id, name: tm.name, role: tm.role,
                                    relativeAudioPath: self.cloudStemRelativePath(songId: stemSongId, trackId: tm.id),
                                    volume: tm.volume, pan: tm.pan, isMuted: tm.isMuted, isSoloed: tm.isSoloed, isSoloSafe: tm.isSoloSafe, isIncluded: tm.isIncluded,
                                    routing: tm.routing, assignedBusName: tm.assignedBusName, includeInWaveform: tm.includeInWaveform,
                                    duration: tm.duration, waveformPeaksData: tm.waveformPeaksData,
                                    relativeTransposedAudioPath: nil, transposedSemitones: tm.transposedSemitones,
                                    sourceFilePath: tm.sourceFilePath
                                )
                                didUpdateJSON = true
                            }
                        }
                        updatedTracks.append(tm)
                    }
                    if didUpdateJSON {
                        meta.tracks = updatedTracks
                        if let outData = try? encoder.encode(meta) {
                            try? self.coordinatedWriteData(outData, to: jsonURL)
                        }
                        if fm.fileExists(atPath: embeddedStemsDir.path) {
                            try? fm.removeItem(at: embeddedStemsDir)
                        }
                    }
                    var merged = tracksBySongId[stemSongId] ?? []
                    let existingIds = Set(merged.map { $0.id })
                    for t in meta.tracks where !t.relativeAudioPath.isEmpty && !existingIds.contains(t.id) {
                        merged.append(t)
                    }
                    tracksBySongId[stemSongId] = merged
                }
            }

            // 2. Scan Cloud Setlists ONLY when loose `Stems/<songId>/` directories exist locally
            let localLooseSongIds: Set<UUID> = {
                guard let items = try? fm.contentsOfDirectory(at: stemsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                    return []
                }
                var ids = Set<UUID>()
                for item in items {
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDir, let parsed = UUID(uuidString: item.lastPathComponent) {
                        ids.insert(parsed)
                    }
                }
                return ids
            }()

            if !localLooseSongIds.isEmpty,
               let setlistItems = try? fm.contentsOfDirectory(at: setlistsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for sessURL in setlistItems where sessURL.pathExtension.lowercased() == "pbsession" {
                    let isDir = (try? sessURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    guard isDir else { continue }
                    let jsonURL = sessURL.appendingPathComponent("session.json")
                    guard fm.fileExists(atPath: jsonURL.path),
                          LibraryBrowserManager.checkIsDownloaded(at: jsonURL) else { continue }
                    guard let data = try? Data(contentsOf: jsonURL),
                          let sessMeta = try? decoder.decode(SessionPackageMetadata.self, from: data) else { continue }
                    for songEntry in sessMeta.songEntries {
                        let stemSongId = songEntry.sourceSongId ?? songEntry.id
                        guard localLooseSongIds.contains(stemSongId) || localLooseSongIds.contains(songEntry.id) else { continue }
                        let targetId = localLooseSongIds.contains(stemSongId) ? stemSongId : songEntry.id
                        var merged = tracksBySongId[targetId] ?? []
                        let existingIds = Set(merged.map { $0.id })
                        for t in songEntry.tracks where !t.relativeAudioPath.isEmpty && !existingIds.contains(t.id) {
                            merged.append(t)
                        }
                        tracksBySongId[targetId] = merged
                    }
                }
            }

            // 3. Build `<songId>.pbstems` ONLY for songs with a legacy loose `Stems/<songId>/` folder
            //    or verified-missing pack (never treating evicted `.<songId>.pbstems.icloud` as missing).
            for (songId, tracks) in tracksBySongId {
                let packURL = self.resolveCloudStemPackURL(cloudStemsDir: stemsDir, songId: songId)
                let looseDir = stemsDir.appendingPathComponent(songId.uuidString, isDirectory: true)
                let packExistsOrEvicted = Self.cloudItemOrPlaceholderExists(at: packURL)
                if fm.fileExists(atPath: looseDir.path) || !packExistsOrEvicted {
                    self.writeCloudStemPack(cloudStemsDir: stemsDir, songId: songId, tracks: tracks)
                }
            }
        }
        if synchronous {
            work()
        } else {
            Task.detached(priority: .utility) {
                work()
            }
        }
    }
}
