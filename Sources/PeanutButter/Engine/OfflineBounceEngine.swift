import Foundation
import AVFoundation
import Accelerate
import CLame

public enum PracticeInstrument: String, CaseIterable, Identifiable, Sendable {
    case electricGuitars = "Electric Guitars (All)"
    case bass = "Bass"
    case drums = "Drums"
    case acoustic = "Acoustic"
    case piano = "Piano"
    case vocals = "Vocals"

    public var id: String { rawValue }

    public var fileLabel: String {
        switch self {
        case .electricGuitars: return "Electric Guitars (All)"
        case .bass: return "Bass"
        case .drums: return "Drums"
        case .acoustic: return "Acoustic"
        case .piano: return "Piano"
        case .vocals: return "Vocals"
        }
    }

    public func matches(category: StemCategory) -> Bool {
        switch self {
        case .electricGuitars:
            return category == .electricGuitars
        case .bass:
            return category == .bass || category == .synthBass
        case .drums:
            return category == .drums || category == .percussion
        case .acoustic:
            return category == .acousticGuitars
        case .piano:
            return category == .piano
        case .vocals:
            return category == .vocals
        }
    }
}

public enum BounceAudioFormat: String, CaseIterable, Identifiable, Sendable {
    case mp3 = "MP3 (256kbps)"
    case m4a = "M4A (AAC)"
    case wav = "WAV (PCM)"

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .mp3: return "mp3"
        case .m4a: return "m4a"
        case .wav: return "wav"
        }
    }
}

/// Faster-than-real-time offline audio renderer for Session Reference Tracks and Song Practice Tracks (5.3).
public final class OfflineBounceEngine {
    public static let secondaryInstrumentGain: Float = powf(10.0, -10.0 / 20.0) // -10 dB (~0.3162)
    public static let backgroundTrackGain: Float = powf(10.0, -20.0 / 20.0)     // -20 dB (0.1000)
    public static let stopCueGapSeconds: TimeInterval = 5.0

    public init() {}

    // MARK: - Gain Staging & Naming Rules

    public static func isCoreInstrument(_ category: StemCategory) -> Bool {
        switch category {
        case .drums, .percussion, .bass, .synthBass,
             .acousticGuitars, .electricGuitars,
             .piano, .vocals:
            return true
        default:
            return false
        }
    }

    public static func computePracticeGain(
        category: StemCategory,
        targetInstrument: PracticeInstrument,
        includeClick: Bool,
        includeGuide: Bool
    ) -> Float {
        if category == .click {
            return includeClick ? 1.0 : 0.0
        }
        if category == .guide {
            return includeGuide ? 1.0 : 0.0
        }
        if targetInstrument.matches(category: category) {
            return 1.0 // 0 dB (Prominent / Target)
        }
        if isCoreInstrument(category) {
            return secondaryInstrumentGain // -10 dB
        }
        return backgroundTrackGain // -20 dB (Synths, Loops, FX, BGV/Other)
    }

    public static func practiceTrackFileName(
        song: Song,
        instrument: PracticeInstrument,
        fileExtension: String
    ) -> String {
        let safeTitle = sanitizeFileComponent(song.title.isEmpty ? "Untitled" : song.title)
        let keyCandidate = !song.effectiveKey.isEmpty ? song.effectiveKey : (song.musicalKey.isEmpty ? "C" : song.musicalKey)
        let safeKey = sanitizeFileComponent(keyCandidate)
        return "\(safeTitle) - \(instrument.fileLabel) - Key of \(safeKey).\(fileExtension)"
    }

    private struct BusBounceSnapshot: Sendable {
        let name: String
        let volume: Float
        let linearGain: Float
        let isMuted: Bool
        let isSoloed: Bool
        let isSoloSafe: Bool
        let isMono: Bool
    }

    /// Returns automation points that are active on the song's current arrangement timeline
    /// (excluding trimmed-out cues and orphaned cues whose section no longer exists), sorted by time.
    public static func activeAutomationPoints(for song: Song) -> [AutomationPoint] {
        guard !song.automationPoints.isEmpty else { return [] }
        let sectionIds = Set(song.sections.map(\.id))
        let hasSections = !song.sections.isEmpty
        return song.automationPoints
            .filter { pt in
                if MultitrackAudioEngine.isCueInTrimmedRegion(
                    cueTime: pt.time,
                    sectionId: pt.sectionId,
                    in: song.sections
                ) {
                    return false
                }
                if hasSections, let secId = pt.sectionId, !sectionIds.contains(secId) {
                    return false
                }
                return true
            }
            .sorted { $0.time < $1.time }
    }

    private static func busAutomationValue<T>(_ dict: [String: T], busName: String) -> T? {
        if let exact = dict[busName] { return exact }
        let lower = busName.lowercased()
        return dict.first(where: { $0.key.lowercased() == lower })?.value
    }

    public static func consoleLinearGain(for volume: Float) -> Float {
        if volume <= 0.001 { return 0.0 }
        if volume >= 0.80 {
            let db = ((volume - 0.80) / 0.20) * 6.0
            return powf(10.0, db / 20.0)
        }
        let norm = volume / 0.80
        return norm * norm
    }

    public static func transitionGapSeconds(for transition: SongTransitionType) -> TimeInterval {
        switch transition {
        case .stayInSong, .cueNextSong, .cueFirstSong:
            return stopCueGapSeconds // 5-second gap
        case .autoLink, .overlap, .crossfade:
            return 0.0
        }
    }

    public static func nextSongStartOffsetSeconds(
        from currentSong: Song,
        currentDuration: TimeInterval,
        to nextSong: Song
    ) -> (startOffset: TimeInterval, crossfadeDuration: TimeInterval) {
        switch currentSong.transitionType {
        case .stayInSong, .cueNextSong, .cueFirstSong:
            return (currentDuration + stopCueGapSeconds, 0.0)
        case .autoLink:
            return (currentDuration, 0.0)
        case .overlap:
            let startSec = MultitrackAudioEngine.overlapTransitionStartTime(
                from: currentSong,
                currentDuration: currentDuration,
                to: nextSong
            )
            return (startSec, 0.0)
        case .crossfade:
            let nextBPM = nextSong.bpm > 20.0 ? nextSong.bpm : 120.0
            let beatsPerBar = Double(max(1, nextSong.timeSignatureNumerator))
            let secPerBar = (60.0 / nextBPM) * (4.0 / Double(max(1, nextSong.timeSignatureDenominator))) * beatsPerBar
            let twoBarsSec = max(0.5, secPerBar * 2.0)
            let fadeSec = min(currentDuration, twoBarsSec)
            return (max(0.0, currentDuration - fadeSec), fadeSec)
        }
    }

    // MARK: - Session Reference Track Bounce (5.3A)

    @MainActor
    public static func bounceSessionReference(
        engine: MultitrackAudioEngine,
        includedSongIds: Set<UUID>? = nil,
        includeClick: Bool,
        includeGuide: Bool,
        ignoreMixAndAutomation: Bool = false,
        format: BounceAudioFormat,
        outputURL: URL,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws {
        let songs: [Song]
        if let includedIds = includedSongIds {
            songs = engine.currentSetlist.songs.filter { includedIds.contains($0.id) }
        } else {
            songs = engine.currentSetlist.songs
        }
        guard !songs.isEmpty else {
            let message = includedSongIds != nil ? "Select at least one song to bounce." : "Setlist has no songs to bounce."
            throw NSError(domain: "OfflineBounceEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }

        let canonicalSR = engine.getCanonicalProcessingFormat().sampleRate
        let sampleRate: Double = canonicalSR > 0 ? canonicalSR : 44100.0
        let padFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let padFadeIn = engine.padPlayer.fadeInSeconds
        let padFadeOut = engine.padPlayer.fadeOutSeconds

        let currentSongId = engine.currentSong.id
        let currentSongActiveAuto = ignoreMixAndAutomation ? [] : Self.activeAutomationPoints(for: engine.currentSong)
        var currentAutoVolTrackIds = Set<UUID>()
        var currentAutoPanTrackIds = Set<UUID>()
        var currentAutoMuteTrackIds = Set<UUID>()
        var currentAutoVolBusNames = Set<String>()
        var currentAutoMuteBusNames = Set<String>()
        var currentHasPadVolAuto = false
        var currentHasPadPanAuto = false
        var currentHasPadMuteAuto = false
        for pt in currentSongActiveAuto {
            currentAutoVolTrackIds.formUnion(pt.trackFaders.keys)
            currentAutoPanTrackIds.formUnion(pt.trackPans.keys)
            currentAutoMuteTrackIds.formUnion(pt.trackMutes.keys)
            for k in pt.busFaders.keys { currentAutoVolBusNames.insert(k.lowercased()) }
            for k in pt.busMutes.keys { currentAutoMuteBusNames.insert(k.lowercased()) }
            if pt.padVolume != nil { currentHasPadVolAuto = true }
            if pt.padPan != nil { currentHasPadPanAuto = true }
            if pt.padMuted != nil { currentHasPadMuteAuto = true }
        }

        let basePadVolume: Float = ignoreMixAndAutomation
            ? 0.80
            : (currentHasPadVolAuto ? engine.basePadVolume : engine.padChannelVolume)
        let basePadPan: Float = ignoreMixAndAutomation
            ? 0.0
            : (currentHasPadPanAuto ? engine.basePadPan : engine.padChannelPan)
        let basePadMuted: Bool = ignoreMixAndAutomation
            ? false
            : (currentHasPadMuteAuto ? engine.basePadMuted : engine.padChannelMuted)

        let anyBusSoloed = ignoreMixAndAutomation ? false : engine.busses.contains(where: { $0.isSoloed })
        let busSnapshots: [BusBounceSnapshot] = ignoreMixAndAutomation ? [] : engine.busses.map { bus in
            let lower = bus.name.lowercased()
            let vol = currentAutoVolBusNames.contains(lower) ? (engine.baseBusVolumes[bus.name] ?? bus.volume) : bus.volume
            let muted = currentAutoMuteBusNames.contains(lower) ? (engine.baseBusMutes[bus.name] ?? bus.isMuted) : bus.isMuted
            return BusBounceSnapshot(
                name: bus.name,
                volume: vol,
                linearGain: Self.consoleLinearGain(for: vol),
                isMuted: muted,
                isSoloed: bus.isSoloed,
                isSoloSafe: bus.isSoloSafe,
                isMono: bus.isMono
            )
        }
        let padBusSnapshot: BusBounceSnapshot? = ignoreMixAndAutomation ? nil : busSnapshots.first(where: { $0.name.lowercased() == "pad" })
        let padBusGain: Float = {
            if ignoreMixAndAutomation { return 1.0 }
            if let pb = padBusSnapshot {
                let muted = anyBusSoloed ? (pb.isSoloed ? false : (pb.isSoloSafe ? pb.isMuted : true)) : pb.isMuted
                return muted ? 0.0 : pb.linearGain
            }
            return anyBusSoloed ? 0.0 : 1.0
        }()
        let defaultPackId = PadLibraryManager.shared.activePackId
        let padChannelSoloed = ignoreMixAndAutomation ? false : engine.padChannelSoloed

        let currentTrackBaselines: [UUID: (volume: Float, pan: Float, isMuted: Bool)] = {
            if ignoreMixAndAutomation { return [:] }
            var map: [UUID: (Float, Float, Bool)] = [:]
            for track in engine.tracks {
                let vol = currentAutoVolTrackIds.contains(track.id) ? (engine.baseTrackVolumes[track.id] ?? track.volume) : track.volume
                let pan = currentAutoPanTrackIds.contains(track.id) ? (engine.baseTrackPans[track.id] ?? track.pan) : track.pan
                let muted = currentAutoMuteTrackIds.contains(track.id) ? (engine.baseTrackMutes[track.id] ?? track.isMuted) : track.isMuted
                map[track.id] = (vol, pan, muted)
            }
            return map
        }()

        let totalSongs = songs.count
        var preparedSongs: [(
            song: Song,
            trackBuffers: [(track: StemTrack, buffer: AVAudioPCMBuffer)],
            baseKey: String,
            basePack: String,
            padBuffers: [String: AVAudioPCMBuffer]
        )] = []
        preparedSongs.reserveCapacity(totalSongs)

        for (idx, song) in songs.enumerated() {
            progress(Double(idx) / Double(totalSongs) * 0.25, "Preparing \(song.title)...")
            let trackBuffers = await engine.resolveTracksWithBuffersForBounce(song: song)
            let songBaseKey = AudioSampleBank.normalizeKeyForPad(
                (!song.currentTransposedKey.isEmpty && song.currentTransposedKey != "—")
                    ? song.currentTransposedKey
                    : ((!song.musicalKey.isEmpty && song.musicalKey != "—") ? song.musicalKey : "C")
            )
            let songBasePack = song.padPresetId ?? defaultPackId

            // Pre-load pad buffers needed for this song's base key/pack, mid-song key changes, and active pad automation points
            var padBuffers: [String: AVAudioPCMBuffer] = [:]
            let loadPadBuf: (String, String) -> Void = { key, pack in
                let norm = AudioSampleBank.normalizeKeyForPad(key)
                let mapKey = "\(norm)|\(pack)"
                if padBuffers[mapKey] == nil,
                   let buf = PadLibraryManager.shared.getPadBuffer(for: norm, packId: pack, format: padFormat) {
                    padBuffers[mapKey] = buf
                }
            }
            loadPadBuf(songBaseKey, songBasePack)
            for kc in song.keyChanges {
                let effectiveKCKey = MusicalKeyHelper.transposedKey(originalKey: kc.targetKey, semitones: song.transposeSemitones)
                loadPadBuf(effectiveKCKey, songBasePack)
            }
            if !ignoreMixAndAutomation {
                for pt in Self.activeAutomationPoints(for: song) {
                    if pt.padKey != nil || pt.padPackId != nil {
                        loadPadBuf(pt.padKey ?? songBaseKey, pt.padPackId ?? songBasePack)
                    }
                }
            }

            preparedSongs.append((song, trackBuffers, songBaseKey, songBasePack, padBuffers))
        }

        progress(0.30, "Mixing \(totalSongs) \(totalSongs == 1 ? "song" : "songs")...")
        var rawMixes: [(left: [Float], right: [Float])?] = Array(repeating: nil, count: totalSongs)
        await withTaskGroup(of: (Int, [Float], [Float]).self) { group in
            for (idx, item) in preparedSongs.enumerated() {
                group.addTask(priority: .userInitiated) {
                    if ignoreMixAndAutomation {
                        let mix = Self.renderSongMix(
                            song: item.song,
                            trackBuffers: item.trackBuffers,
                            sampleRate: sampleRate,
                            applyAutomation: false,
                            applySongEndFade: true,
                            useConsoleTaperOnAutomation: false,
                            forceUnityPan: true,
                            isMonoBusProvider: { _ in false },
                            busSnapshotProvider: nil,
                            anyTrackSoloed: false,
                            anyBusSoloed: false,
                            baseTrackProvider: nil,
                            gainProvider: { track in
                                if !track.isIncluded { return 0.0 }
                                if track.role == .click && !includeClick { return 0.0 }
                                if track.role == .guide && !includeGuide { return 0.0 }
                                return 1.0
                            }
                        )
                        return (idx, mix.left, mix.right)
                    }

                    let anyTrackSoloed = padChannelSoloed || item.trackBuffers.contains { $0.track.isIncluded && $0.track.isSoloed }
                    let resolveBus: (StemTrack) -> BusBounceSnapshot? = { track in
                        let assignedLower = track.assignedBusName.lowercased()
                        if let exact = busSnapshots.first(where: { $0.name.lowercased() == assignedLower }) {
                            return exact
                        }
                        let autoName = StemTrack.autoAssignBus(for: track.name).lowercased()
                        return busSnapshots.first(where: { $0.name.lowercased() == autoName })
                    }
                    let baseTrackProvider: (StemTrack) -> (volume: Float, pan: Float, isMuted: Bool) = { track in
                        if item.song.id == currentSongId, let base = currentTrackBaselines[track.id] {
                            return base
                        }
                        return (track.volume, track.pan, track.isMuted)
                    }
                    let mix = Self.renderSongMix(
                        song: item.song,
                        trackBuffers: item.trackBuffers,
                        sampleRate: sampleRate,
                        applyAutomation: true,
                        applySongEndFade: true,
                        useConsoleTaperOnAutomation: true,
                        forceUnityPan: false,
                        isMonoBusProvider: { track in
                            resolveBus(track)?.isMono ?? false
                        },
                        busSnapshotProvider: resolveBus,
                        anyTrackSoloed: anyTrackSoloed,
                        anyBusSoloed: anyBusSoloed,
                        baseTrackProvider: baseTrackProvider,
                        gainProvider: { track in
                            if !track.isIncluded { return 0.0 }
                            if track.role == .click && !includeClick { return 0.0 }
                            if track.role == .guide && !includeGuide { return 0.0 }
                            let baseTrack = baseTrackProvider(track)
                            let trackMuted: Bool
                            if anyTrackSoloed {
                                trackMuted = track.isSoloed ? false : (track.isSoloSafe ? baseTrack.isMuted : true)
                            } else {
                                trackMuted = baseTrack.isMuted
                            }
                            let b = resolveBus(track)
                            let busMuted: Bool
                            if let b {
                                busMuted = anyBusSoloed ? (b.isSoloed ? false : (b.isSoloSafe ? b.isMuted : true)) : b.isMuted
                            } else {
                                busMuted = anyBusSoloed
                            }
                            let effectiveMute = track.isSoloed ? (anyBusSoloed && busMuted) : (trackMuted || busMuted)
                            if effectiveMute { return 0.0 }
                            return Self.consoleLinearGain(for: baseTrack.volume) * (b?.linearGain ?? 1.0)
                        }
                    )
                    return (idx, mix.left, mix.right)
                }
            }
            var completed = 0
            for await (idx, left, right) in group {
                rawMixes[idx] = (left, right)
                completed += 1
                progress(0.30 + (Double(completed) / Double(totalSongs)) * 0.45, "Mixed \(preparedSongs[idx].song.title)...")
            }
        }

        progress(0.76, "Aligning transitions & mixing pads...")
        var songStartFrames = [Int](repeating: 0, count: totalSongs)
        var crossfadeOutFrames = [Int](repeating: 0, count: totalSongs)
        var crossfadeInFrames = [Int](repeating: 0, count: totalSongs)
        let songFrameCounts = (0..<totalSongs).map { rawMixes[$0]?.left.count ?? 0 }

        for idx in 0..<max(0, totalSongs - 1) {
            let durSec = Double(songFrameCounts[idx]) / sampleRate
            let (offsetSec, fadeSec) = Self.nextSongStartOffsetSeconds(
                from: preparedSongs[idx].song,
                currentDuration: durSec,
                to: preparedSongs[idx + 1].song
            )
            songStartFrames[idx + 1] = songStartFrames[idx] + max(0, Int((offsetSec * sampleRate).rounded()))
            if fadeSec > 0.0 {
                let fadeSamples = Int((fadeSec * sampleRate).rounded())
                crossfadeOutFrames[idx] = min(songFrameCounts[idx], fadeSamples)
                crossfadeInFrames[idx + 1] = min(songFrameCounts[idx + 1], fadeSamples)
            }
        }

        var songSegments: [(song: Song, startFrame: Int, left: [Float], right: [Float], gapLeft: [Float], gapRight: [Float])] = []
        songSegments.reserveCapacity(totalSongs)
        var currentPadState: PadContinuationState? = nil

        for (idx, item) in preparedSongs.enumerated() {
            let initialMix = rawMixes[idx] ?? ([], [])
            rawMixes[idx] = nil
            let incomingPad = currentPadState
            let wasContinuingFromPrevSong = (incomingPad?.isActive == true)
            let initialPadActive = item.song.startPadWithSong || wasContinuingFromPrevSong
            let shouldContinueAfterSong = (idx < songs.count - 1) && item.song.continuePad
            let xfadeInCount = crossfadeInFrames[idx]
            let xfadeOutCount = crossfadeOutFrames[idx]
            let padFrameLimit: Int? = {
                guard idx < preparedSongs.count - 1 else { return nil }
                let nextStart = songStartFrames[idx + 1]
                let currentEnd = songStartFrames[idx] + initialMix.left.count
                if nextStart < currentEnd {
                    return max(0, nextStart - songStartFrames[idx])
                }
                return nil
            }()

            let (outL, outR, endPadState) = await Task.detached(priority: .userInitiated) {
                var left = initialMix.left
                var right = initialMix.right

                // Apply equal-power stem crossfade ramps before mixing continuous pad
                if xfadeInCount > 0 && xfadeInCount <= left.count {
                    for i in 0..<xfadeInCount {
                        let t = Float(i) / Float(max(1, xfadeInCount))
                        let gain = sin(t * (Float.pi * 0.5))
                        left[i] *= gain
                        right[i] *= gain
                    }
                }
                if xfadeOutCount > 0 && xfadeOutCount <= left.count {
                    let startIdx = left.count - xfadeOutCount
                    for i in 0..<xfadeOutCount {
                        let t = Float(i) / Float(max(1, xfadeOutCount))
                        let gain = cos(t * (Float.pi * 0.5))
                        left[startIdx + i] *= gain
                        right[startIdx + i] *= gain
                    }
                }

                let nextState = Self.mixPadIntoSong(
                    left: &left,
                    right: &right,
                    song: item.song,
                    sampleRate: sampleRate,
                    applyAutomation: !ignoreMixAndAutomation,
                    initialPadActive: initialPadActive,
                    incomingState: incomingPad,
                    shouldContinueAfterSong: shouldContinueAfterSong,
                    baseKey: item.baseKey,
                    basePackId: item.basePack,
                    padBuffers: item.padBuffers,
                    fadeInSeconds: padFadeIn,
                    fadeOutSeconds: padFadeOut,
                    basePadVolume: basePadVolume,
                    basePadPan: basePadPan,
                    basePadMuted: basePadMuted,
                    padBusGain: padBusGain,
                    padBusSnapshot: padBusSnapshot,
                    anyBusSoloed: anyBusSoloed,
                    padFrameLimit: padFrameLimit
                )
                return (left, right, nextState)
            }.value

            var gapL: [Float] = []
            var gapR: [Float] = []
            if idx < preparedSongs.count - 1 {
                let currentEnd = songStartFrames[idx] + outL.count
                let gapCount = max(0, songStartFrames[idx + 1] - currentEnd)
                if gapCount > 0 {
                    if item.song.continuePad && endPadState.isActive {
                        let nextItem = preparedSongs[idx + 1]
                        let nextKey = nextItem.baseKey
                        let nextPack = nextItem.basePack
                        let nextBuf = nextItem.padBuffers["\(nextKey)|\(nextPack)"]
                        let gapPadBusGain: Float = ignoreMixAndAutomation ? 1.0 : endPadState.padBusGain
                        let (gL, gR, postGapState) = await Task.detached(priority: .userInitiated) {
                            Self.renderPadGap(
                                frameCount: gapCount,
                                sampleRate: sampleRate,
                                incomingState: endPadState,
                                nextKey: nextKey,
                                nextPackId: nextPack,
                                nextBuffer: nextBuf,
                                padBusGain: gapPadBusGain
                            )
                        }.value
                        gapL = gL
                        gapR = gR
                        currentPadState = postGapState
                    } else {
                        currentPadState = nil
                    }
                } else {
                    currentPadState = (item.song.continuePad && endPadState.isActive) ? endPadState : nil
                }
            } else {
                currentPadState = nil
            }

            songSegments.append((item.song, songStartFrames[idx], outL, outR, gapL, gapR))
        }

        progress(0.88, "Assembling continuous service track...")
        let totalFrames = songSegments.reduce(0) { acc, seg in
            max(acc, seg.startFrame + seg.left.count + seg.gapLeft.count)
        }

        var outLeft = [Float](repeating: 0, count: totalFrames)
        var outRight = [Float](repeating: 0, count: totalFrames)

        outLeft.withUnsafeMutableBufferPointer { dstLPtr in
            outRight.withUnsafeMutableBufferPointer { dstRPtr in
                guard let dstLBase = dstLPtr.baseAddress, let dstRBase = dstRPtr.baseAddress else { return }
                for seg in songSegments {
                    let count = seg.left.count
                    if count > 0 {
                        seg.left.withUnsafeBufferPointer { srcLPtr in
                            seg.right.withUnsafeBufferPointer { srcRPtr in
                                guard let srcLBase = srcLPtr.baseAddress, let srcRBase = srcRPtr.baseAddress else { return }
                                vDSP_vadd(dstLBase.advanced(by: seg.startFrame), 1, srcLBase, 1, dstLBase.advanced(by: seg.startFrame), 1, vDSP_Length(count))
                                vDSP_vadd(dstRBase.advanced(by: seg.startFrame), 1, srcRBase, 1, dstRBase.advanced(by: seg.startFrame), 1, vDSP_Length(count))
                            }
                        }
                    }
                    let gapCount = seg.gapLeft.count
                    if gapCount > 0 {
                        let gapStart = seg.startFrame + count
                        seg.gapLeft.withUnsafeBufferPointer { gLPtr in
                            seg.gapRight.withUnsafeBufferPointer { gRPtr in
                                guard let gLBase = gLPtr.baseAddress, let gRBase = gRPtr.baseAddress else { return }
                                vDSP_vadd(dstLBase.advanced(by: gapStart), 1, gLBase, 1, dstLBase.advanced(by: gapStart), 1, vDSP_Length(gapCount))
                                vDSP_vadd(dstRBase.advanced(by: gapStart), 1, gRBase, 1, dstRBase.advanced(by: gapStart), 1, vDSP_Length(gapCount))
                            }
                        }
                    }
                }
            }
        }

        progress(0.94, "Writing \(outputURL.lastPathComponent)...")
        try await Task.detached(priority: .userInitiated) {
            Self.softLimitStereo(left: &outLeft, right: &outRight)
            try Self.writeAudioFile(left: outLeft, right: outRight, sampleRate: sampleRate, format: format, to: outputURL)
        }.value

        progress(1.0, "Bounce complete!")
    }

    // MARK: - Song Practice Tracks Bounce (5.3B)

    @MainActor
    public static func bouncePracticeTracks(
        song: Song,
        trackBuffers: [(track: StemTrack, buffer: AVAudioPCMBuffer)],
        instruments: [PracticeInstrument],
        includeClick: Bool,
        includeGuide: Bool,
        format: BounceAudioFormat,
        outputDirectory: URL,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> [URL] {
        guard !instruments.isEmpty else {
            throw NSError(domain: "OfflineBounceEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "Select at least one practice instrument."])
        }

        let detectedSR = trackBuffers.first?.buffer.format.sampleRate ?? 44100.0
        let sampleRate: Double = detectedSR > 0 ? detectedSR : 44100.0
        var writtenURLs: [URL] = []

        for (idx, instrument) in instruments.enumerated() {
            let fileName = practiceTrackFileName(song: song, instrument: instrument, fileExtension: format.fileExtension)
            let destURL = outputDirectory.appendingPathComponent(fileName)
            progress(Double(idx) / Double(instruments.count), "Rendering \(instrument.fileLabel)...")

            try await Task.detached(priority: .userInitiated) {
                var rendered = Self.renderSongMix(
                    song: song,
                    trackBuffers: trackBuffers,
                    sampleRate: sampleRate,
                    gainProvider: { track in
                        let category = StemCategory.category(for: track.name, role: track.role)
                        return Self.computePracticeGain(
                            category: category,
                            targetInstrument: instrument,
                            includeClick: includeClick,
                            includeGuide: includeGuide
                        )
                    }
                )
                Self.softLimitStereo(left: &rendered.left, right: &rendered.right)
                try Self.writeAudioFile(left: rendered.left, right: rendered.right, sampleRate: sampleRate, format: format, to: destURL)
            }.value

            writtenURLs.append(destURL)
        }

        progress(1.0, "Exported \(writtenURLs.count) practice tracks!")
        return writtenURLs
    }

    // MARK: - Offline Mix Kernel

    private static func renderSongMix(
        song: Song,
        trackBuffers: [(track: StemTrack, buffer: AVAudioPCMBuffer)],
        sampleRate: Double,
        applyAutomation: Bool = false,
        applySongEndFade: Bool = false,
        useConsoleTaperOnAutomation: Bool = false,
        forceUnityPan: Bool = false,
        isMonoBusProvider: ((StemTrack) -> Bool)? = nil,
        busSnapshotProvider: ((StemTrack) -> BusBounceSnapshot?)? = nil,
        anyTrackSoloed: Bool = false,
        anyBusSoloed: Bool = false,
        baseTrackProvider: ((StemTrack) -> (volume: Float, pan: Float, isMuted: Bool))? = nil,
        gainProvider: (StemTrack) -> Float
    ) -> (left: [Float], right: [Float]) {
        let arrangementSlices: [(startSec: Double, endSec: Double, sourceStartSec: Double, muteStems: Bool)] = {
            if !song.sections.isEmpty {
                return song.sections.map { sec in
                    let dur = max(0.0, sec.endTime - sec.startTime)
                    let srcStart = sec.sourceAudioStartTime ?? sec.startTime
                    return (sec.startTime, sec.startTime + dur, srcStart, sec.effectiveIsClickSection)
                }
            } else {
                let maxDur = trackBuffers.map { Double($0.buffer.frameLength) / $0.buffer.format.sampleRate }.max() ?? 0.0
                return [(0.0, maxDur, 0.0, false)]
            }
        }()

        let totalSeconds = arrangementSlices.map { $0.endSec }.max() ?? 0.0
        let totalFrames = max(1, Int((totalSeconds * sampleRate).rounded()))

        var outLeft = [Float](repeating: 0, count: totalFrames)
        var outRight = [Float](repeating: 0, count: totalFrames)

        let sortedAutomation: [AutomationPoint] = applyAutomation
            ? Self.activeAutomationPoints(for: song)
            : []
        let secPerBeat = (60.0 / max(20.0, song.bpm)) * (4.0 / Double(max(1, song.timeSignatureDenominator)))
        let blockSize = 64

        let bounceStereoFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!

        func mixTrackSubset(_ subset: [(track: StemTrack, buffer: AVAudioPCMBuffer)]) {
            for (track, rawBuffer) in subset {
                if !track.isIncluded { continue }
                let baseGain = gainProvider(track)
                let isUtility = (track.role == .click || track.role == .guide)
                let isTimelineAligned = (track.role == .click && song.clickSource == .generated)
                    || (track.role == .guide && song.guideSource == .generated)
                let busSnap = isUtility ? nil : busSnapshotProvider?(track)
                let hasTrackAutomation = !sortedAutomation.isEmpty && !isUtility && sortedAutomation.contains {
                    $0.trackFaders[track.id] != nil || $0.trackPans[track.id] != nil || $0.trackMutes[track.id] != nil
                }
                let hasBusAutomation = !sortedAutomation.isEmpty && !isUtility && (busSnap != nil) && sortedAutomation.contains {
                    Self.busAutomationValue($0.busFaders, busName: busSnap!.name) != nil
                        || Self.busAutomationValue($0.busMutes, busName: busSnap!.name) != nil
                }
                let hasAnyAutomation = hasTrackAutomation || hasBusAutomation
                if !hasAnyAutomation && baseGain <= 0.0001 { continue }

                let buffer: AVAudioPCMBuffer
                if abs(rawBuffer.format.sampleRate - sampleRate) > 0.5 {
                    buffer = PlaybackFileManager.normalizeBuffer(rawBuffer, to: bounceStereoFormat)
                } else {
                    buffer = CompactPCMBuffer.expandToFloat32(rawBuffer)
                }
                guard let channelData = buffer.floatChannelData else { continue }

                let bufRate = buffer.format.sampleRate
                let bufFrames = Int(buffer.frameLength)
                let channelCount = Int(buffer.format.channelCount)
                guard bufFrames > 0, channelCount > 0 else { continue }

                let isMonoBus = isMonoBusProvider?(track) ?? false
                let basePan: Float = (forceUnityPan || isMonoBus)
                    ? 0.0
                    : max(-1.0, min(1.0, (baseTrackProvider?(track).pan ?? track.pan)))
                let staticLeftGain: Float = basePan > 0.0 ? baseGain * (1.0 - basePan) : baseGain
                let staticRightGain: Float = basePan < 0.0 ? baseGain * (1.0 + basePan) : baseGain

                let srcLeft = channelData[0]
                let srcRight = channelCount > 1 ? channelData[1] : channelData[0]

                for slice in arrangementSlices {
                    if slice.muteStems && !isUtility { continue }

                    let destStartFrame = max(0, Int((slice.startSec * sampleRate).rounded()))
                    let destEndFrame = min(totalFrames, Int((slice.endSec * sampleRate).rounded()))
                    let sliceFrameCount = destEndFrame - destStartFrame
                    guard sliceFrameCount > 0 else { continue }

                    let effectiveSourceStartSec = isTimelineAligned ? slice.startSec : slice.sourceStartSec
                    let srcStartSample = Int((effectiveSourceStartSec * bufRate).rounded())
                    let rateRatio = bufRate / sampleRate
                    let isUnityRate = abs(rateRatio - 1.0) < 1e-6

                    if !hasAnyAutomation {
                        if isUnityRate {
                            let validStart = max(0, -srcStartSample)
                            let validEnd = min(sliceFrameCount, bufFrames - srcStartSample)
                            let count = validEnd - validStart
                            if count > 0 {
                                var lGain = staticLeftGain
                                var rGain = staticRightGain
                                let srcOffset = srcStartSample + validStart
                                let dstOffset = destStartFrame + validStart
                                outLeft.withUnsafeMutableBufferPointer { dstLPtr in
                                    outRight.withUnsafeMutableBufferPointer { dstRPtr in
                                        guard let dstLBase = dstLPtr.baseAddress, let dstRBase = dstRPtr.baseAddress else { return }
                                        vDSP_vsma(srcLeft.advanced(by: srcOffset), 1, &lGain, dstLBase.advanced(by: dstOffset), 1, dstLBase.advanced(by: dstOffset), 1, vDSP_Length(count))
                                        vDSP_vsma(srcRight.advanced(by: srcOffset), 1, &rGain, dstRBase.advanced(by: dstOffset), 1, dstRBase.advanced(by: dstOffset), 1, vDSP_Length(count))
                                    }
                                }
                            }
                        } else {
                            for i in 0..<sliceFrameCount {
                                let srcIdx = srcStartSample + Int(Double(i) * rateRatio)
                                guard srcIdx >= 0 && srcIdx < bufFrames else { continue }
                                let dIdx = destStartFrame + i
                                outLeft[dIdx] += srcLeft[srcIdx] * staticLeftGain
                                outRight[dIdx] += srcRight[srcIdx] * staticRightGain
                            }
                        }
                    } else {
                        let baseTrack = baseTrackProvider?(track) ?? (track.volume, track.pan, track.isMuted)
                        var i = 0
                        while i < sliceFrameCount {
                            let blockEnd = min(sliceFrameCount, i + blockSize)
                            let tSec = Double(destStartFrame + i) / sampleRate
                            let (effVol, effPan, effTrackMuted, effBusVol, effBusMuted) = Self.evaluateTrackAndBusAutomation(
                                trackId: track.id,
                                baseTrack: baseTrack,
                                busSnapshot: busSnap,
                                at: tSec,
                                sortedPoints: sortedAutomation,
                                secPerBeat: secPerBeat
                            )
                            let finalTrackMuted = anyTrackSoloed
                                ? (track.isSoloed ? false : (track.isSoloSafe ? effTrackMuted : true))
                                : effTrackMuted
                            let finalBusMuted: Bool = {
                                if let b = busSnap {
                                    return anyBusSoloed ? (b.isSoloed ? false : (b.isSoloSafe ? effBusMuted : true)) : effBusMuted
                                }
                                return anyBusSoloed
                            }()
                            let effectiveMute = !track.isIncluded || (track.isSoloed ? (anyBusSoloed && finalBusMuted) : (finalTrackMuted || finalBusMuted))
                            if !effectiveMute && effVol > 0.0001 {
                                let trackLinear = useConsoleTaperOnAutomation ? Self.consoleLinearGain(for: effVol) : effVol
                                let busLinear = (busSnap != nil) ? Self.consoleLinearGain(for: effBusVol) : 1.0
                                let linearVol = trackLinear * busLinear
                                if linearVol > 0.0001 {
                                    let pan = (forceUnityPan || isMonoBus) ? 0.0 : max(-1.0, min(1.0, effPan))
                                    var lGain: Float = pan > 0.0 ? linearVol * (1.0 - pan) : linearVol
                                    var rGain: Float = pan < 0.0 ? linearVol * (1.0 + pan) : linearVol
                                    if isUnityRate {
                                        let validStart = max(i, -srcStartSample)
                                        let validEnd = min(blockEnd, bufFrames - srcStartSample)
                                        let count = validEnd - validStart
                                        if count > 0 {
                                            let srcOffset = srcStartSample + validStart
                                            let dstOffset = destStartFrame + validStart
                                            outLeft.withUnsafeMutableBufferPointer { dstLPtr in
                                                outRight.withUnsafeMutableBufferPointer { dstRPtr in
                                                    guard let dstLBase = dstLPtr.baseAddress, let dstRBase = dstRPtr.baseAddress else { return }
                                                    vDSP_vsma(srcLeft.advanced(by: srcOffset), 1, &lGain, dstLBase.advanced(by: dstOffset), 1, dstLBase.advanced(by: dstOffset), 1, vDSP_Length(count))
                                                    vDSP_vsma(srcRight.advanced(by: srcOffset), 1, &rGain, dstRBase.advanced(by: dstOffset), 1, dstRBase.advanced(by: dstOffset), 1, vDSP_Length(count))
                                                }
                                            }
                                        }
                                    } else {
                                        for j in i..<blockEnd {
                                            let srcIdx = srcStartSample + Int(Double(j) * rateRatio)
                                            guard srcIdx >= 0 && srcIdx < bufFrames else { continue }
                                            let dIdx = destStartFrame + j
                                            outLeft[dIdx] += srcLeft[srcIdx] * lGain
                                            outRight[dIdx] += srcRight[srcIdx] * rGain
                                        }
                                    }
                                }
                            }
                            i = blockEnd
                        }
                    }
                }
            }
        }

        let musicalTracks = trackBuffers.filter { $0.track.role != .click && $0.track.role != .guide }
        let utilityTracks = trackBuffers.filter { $0.track.role == .click || $0.track.role == .guide }
        mixTrackSubset(musicalTracks)

        if applySongEndFade && totalFrames > 0 {
            let fadeWindow: (startSec: Double, endSec: Double)? = {
                if song.fadeEndSectionEnabled, let endSec = song.endSectionForFade, endSec.endTime > endSec.startTime + 0.05 {
                    return (endSec.startTime, min(totalSeconds, endSec.endTime))
                } else if song.endFadeOutEnabled && totalSeconds > 5.0 {
                    return (max(0.0, totalSeconds - 5.0), totalSeconds)
                }
                return nil
            }()
            if let fw = fadeWindow, fw.endSec > fw.startSec + 0.01 {
                let fStart = max(0, min(totalFrames, Int((fw.startSec * sampleRate).rounded())))
                let fEnd = max(fStart, min(totalFrames, Int((fw.endSec * sampleRate).rounded())))
                let span = max(1, fEnd - fStart)
                for f in fStart..<fEnd {
                    let prog = Float(f - fStart) / Float(span)
                    let gain = 0.5 * (1.0 + cosf(Float.pi * prog))
                    outLeft[f] *= gain
                    outRight[f] *= gain
                }
                if fEnd < totalFrames {
                    for f in fEnd..<totalFrames {
                        outLeft[f] = 0.0
                        outRight[f] = 0.0
                    }
                }
            }
        }

        // Mix Click and Guide after Song End Fade so utility tracks remain unfaded like live playback
        if !utilityTracks.isEmpty {
            mixTrackSubset(utilityTracks)
        }

        return (outLeft, outRight)
    }

    private static func evaluateTrackAndBusAutomation(
        trackId: UUID,
        baseTrack: (volume: Float, pan: Float, isMuted: Bool),
        busSnapshot: BusBounceSnapshot?,
        at time: TimeInterval,
        sortedPoints: [AutomationPoint],
        secPerBeat: Double
    ) -> (volume: Float, pan: Float, trackMuted: Bool, busVolume: Float, busMuted: Bool) {
        var vol = baseTrack.volume
        var pan = baseTrack.pan
        var trackMuted = baseTrack.isMuted
        var busVol = busSnapshot?.volume ?? 0.80
        var busMuted = busSnapshot?.isMuted ?? false

        for pt in sortedPoints {
            if pt.time > time { break }
            let durationSec = Double(pt.transitionBeats) * secPerBeat
            let isRamping = durationSec > 0.001 && time < (pt.time + durationSec)
            let progress = isRamping ? max(0.0, min(1.0, Float((time - pt.time) / durationSec))) : 1.0

            if let m = pt.trackMutes[trackId] {
                trackMuted = m
            }
            if let tv = pt.trackFaders[trackId] {
                vol = isRamping ? max(0.0, min(1.0, vol + (tv - vol) * progress)) : tv
            }
            if let tp = pt.trackPans[trackId] {
                pan = isRamping ? max(-1.0, min(1.0, pan + (tp - pan) * progress)) : tp
            }
            if let bName = busSnapshot?.name {
                if let bm = Self.busAutomationValue(pt.busMutes, busName: bName) {
                    busMuted = bm
                }
                if let bv = Self.busAutomationValue(pt.busFaders, busName: bName) {
                    busVol = isRamping ? max(0.0, min(1.0, busVol + (bv - busVol) * progress)) : bv
                }
            }
        }
        return (vol, pan, trackMuted, busVol, busMuted)
    }

    private struct PadContinuationState {
        var isActive: Bool
        var key: String
        var packId: String
        var buffer: AVAudioPCMBuffer?
        var primaryFrame: Int
        var crossfadeFrame: Int
        var fadeGain: Float
        var volume: Float
        var pan: Float
        var muted: Bool
        var padBusGain: Float = 1.0
        var outgoingBuffer: AVAudioPCMBuffer? = nil
        var outgoingFrame: Int = 0
        var keyCrossfadeProgress: Float = 1.0
    }

    private static func padChannelLinearGain(volume: Float, muted: Bool) -> Float {
        if muted { return 0.0 }
        return consoleLinearGain(for: volume)
    }

    private static func sourceTimeForArrangementTime(_ arrangementTime: Double, sections: [SongSection]) -> Double {
        guard !sections.isEmpty else { return arrangementTime }
        if let sec = sections.first(where: { arrangementTime >= $0.startTime && arrangementTime < $0.endTime }) ?? sections.last {
            let offset = max(0.0, min(sec.duration, arrangementTime - sec.startTime))
            return sec.sourceAudioStartTime + offset
        }
        return arrangementTime
    }

    private static func sampleLoopingPad(
        _ buf: AVAudioPCMBuffer,
        sampleRate: Double,
        loopCrossfadeSeconds: Double = 5.0,
        primary: inout Int,
        crossfade: inout Int
    ) -> (Float, Float) {
        guard let chData = buf.floatChannelData, buf.frameLength > 0 else { return (0, 0) }
        let bufLen = Int(buf.frameLength)
        let pL = chData[0]
        let pR = buf.format.channelCount > 1 ? chData[1] : chData[0]
        let crossfadeFrames = min(Int(loopCrossfadeSeconds * sampleRate), max(1, bufLen / 3))
        let loopPoint = max(1, bufLen - crossfadeFrames)

        let sL: Float
        let sR: Float
        if primary < loopPoint {
            sL = pL[primary % bufLen]
            sR = pR[primary % bufLen]
            primary += 1
        } else {
            let crossIdx = primary - loopPoint
            let t = max(0.0, min(1.0, Float(crossIdx) / Float(max(1, crossfadeFrames))))
            let angle = t * (Float.pi * 0.5)
            let w1 = cos(angle)
            let w2 = sin(angle)
            let idx1 = min(primary, bufLen - 1)
            let idx2 = crossfade % bufLen
            sL = pL[idx1] * w1 + pL[idx2] * w2
            sR = pR[idx1] * w1 + pR[idx2] * w2
            primary += 1
            crossfade += 1
            if primary >= bufLen {
                primary = crossfade
                crossfade = 0
            }
        }
        return (sL, sR)
    }

    private static func mixPadIntoSong(
        left: inout [Float],
        right: inout [Float],
        song: Song,
        sampleRate: Double,
        applyAutomation: Bool = true,
        initialPadActive: Bool,
        incomingState: PadContinuationState?,
        shouldContinueAfterSong: Bool,
        baseKey: String,
        basePackId: String,
        padBuffers: [String: AVAudioPCMBuffer],
        fadeInSeconds: Double,
        fadeOutSeconds: Double,
        basePadVolume: Float,
        basePadPan: Float,
        basePadMuted: Bool,
        padBusGain: Float,
        padBusSnapshot: BusBounceSnapshot? = nil,
        anyBusSoloed: Bool = false,
        padFrameLimit: Int? = nil
    ) -> PadContinuationState {
        let totalFrames = left.count
        let padEndFrame = min(totalFrames, max(0, padFrameLimit ?? totalFrames))
        let initialBuf = padBuffers["\(baseKey)|\(basePackId)"]
        guard padEndFrame > 0 else {
            return PadContinuationState(
                isActive: initialPadActive,
                key: baseKey,
                packId: basePackId,
                buffer: initialBuf,
                primaryFrame: incomingState?.primaryFrame ?? 0,
                crossfadeFrame: incomingState?.crossfadeFrame ?? 0,
                fadeGain: incomingState?.fadeGain ?? (initialPadActive ? 1.0 : 0.0),
                volume: basePadVolume,
                pan: basePadPan,
                muted: basePadMuted,
                padBusGain: padBusGain
            )
        }

        let sortedAutomation = applyAutomation ? Self.activeAutomationPoints(for: song) : []
        let hasAnyPadAutomation = sortedAutomation.contains { pt in
            if pt.padActive == true || pt.padMuted != nil || pt.padVolume != nil || pt.padPan != nil || pt.padKey != nil || pt.padPackId != nil {
                return true
            }
            if let pb = padBusSnapshot {
                return Self.busAutomationValue(pt.busFaders, busName: pb.name) != nil
                    || Self.busAutomationValue(pt.busMutes, busName: pb.name) != nil
            }
            return false
        }
        if !initialPadActive && !hasAnyPadAutomation {
            return PadContinuationState(
                isActive: false,
                key: baseKey,
                packId: basePackId,
                buffer: initialBuf,
                primaryFrame: 0,
                crossfadeFrame: 0,
                fadeGain: 0.0,
                volume: basePadVolume,
                pan: basePadPan,
                muted: basePadMuted,
                padBusGain: padBusGain
            )
        }

        let songDuration = Double(padEndFrame) / sampleRate
        let secPerBeat = (60.0 / max(20.0, song.bpm)) * (4.0 / Double(max(1, song.timeSignatureDenominator)))
        let fadeInStep = Float(1.0 / (max(0.05, fadeInSeconds) * sampleRate))
        let fadeOutStep = Float(1.0 / (max(0.05, fadeOutSeconds) * sampleRate))
        let defaultKeyCrossfadeStep = Float(1.0 / (max(0.05, PadPlayerEngine.defaultKeyCrossfadeSeconds) * sampleRate))
        let midSongKeyCrossfadeStep = Float(1.0 / (max(0.02, PadPlayerEngine.midSongKeyChangeCrossfadeSeconds) * sampleRate))
        var activeKeyCrossfadeStep = defaultKeyCrossfadeStep
        let loopCrossfadeSeconds = 5.0
        let blockSize = 64

        var fadeGain: Float = (incomingState?.isActive == true) ? (incomingState?.fadeGain ?? 1.0) : 0.0
        var primaryFrame = 0
        var crossfadeFrame = 0
        var lastActiveState = initialPadActive
        var lastEffKey = baseKey
        var lastEffPack = basePackId
        var lastEffVol = basePadVolume
        var lastEffPan = basePadPan
        var lastEffMuted = basePadMuted
        var lastEffPadBusGain = padBusGain
        var lastPadBuf: AVAudioPCMBuffer? = initialBuf

        var currentMapKey = "\(baseKey)|\(basePackId)"
        var outgoingBuf: AVAudioPCMBuffer? = nil
        var outgoingFrame = 0
        var keyCrossfadeProgress: Float = 1.0

        if let incoming = incomingState, incoming.isActive {
            if incoming.key == baseKey && incoming.packId == basePackId {
                primaryFrame = incoming.primaryFrame
                crossfadeFrame = incoming.crossfadeFrame
                outgoingBuf = incoming.outgoingBuffer
                outgoingFrame = incoming.outgoingFrame
                keyCrossfadeProgress = incoming.keyCrossfadeProgress
            } else if let inBuf = incoming.buffer, inBuf.frameLength > 0 {
                outgoingBuf = inBuf
                outgoingFrame = incoming.primaryFrame
                keyCrossfadeProgress = 0.0
            }
        }

        var frame = 0
        while frame < padEndFrame {
            let blockEnd = min(padEndFrame, frame + blockSize)
            let tSec = Double(frame) / sampleRate

            // Evaluate effective pad state at tSec using chronological sparse carry-forward
            var padOn = initialPadActive
            var effKey = baseKey
            let srcTime = Self.sourceTimeForArrangementTime(tSec, sections: song.sections)
            if let activeKeyChange = song.keyChanges.last(where: { $0.audioTime <= srcTime }) {
                let effectiveKCKey = MusicalKeyHelper.transposedKey(originalKey: activeKeyChange.targetKey, semitones: song.transposeSemitones)
                effKey = AudioSampleBank.normalizeKeyForPad(effectiveKCKey)
            }
            var effPack = basePackId
            var effVol = basePadVolume
            var effPan = basePadPan
            var effMuted = basePadMuted
            var effPadBusVol = padBusSnapshot?.volume ?? 0.80
            var effPadBusMuted = padBusSnapshot?.isMuted ?? false

            if song.padIntroOutroOnly, !song.sections.isEmpty {
                if let sec = song.sections.first(where: { tSec >= $0.startTime && tSec < $0.endTime }) {
                    if !sec.isIntroOrOutro {
                        padOn = false
                    }
                }
            }

            if !sortedAutomation.isEmpty {
                for pt in sortedAutomation {
                    if pt.time > tSec { break }
                    let dur = Double(pt.transitionBeats) * secPerBeat
                    let isRamping = dur > 0.001 && tSec < (pt.time + dur)
                    let progress = isRamping ? max(0.0, min(1.0, Float((tSec - pt.time) / dur))) : 1.0

                    if let a = pt.padActive { padOn = a }
                    if let k = pt.padKey { effKey = AudioSampleBank.normalizeKeyForPad(k) }
                    if let p = pt.padPackId { effPack = p }
                    if let m = pt.padMuted { effMuted = m }
                    if let tv = pt.padVolume {
                        effVol = isRamping ? max(0.0, min(1.0, effVol + (tv - effVol) * progress)) : tv
                    }
                    if let tp = pt.padPan {
                        effPan = isRamping ? max(-1.0, min(1.0, effPan + (tp - effPan) * progress)) : tp
                    }
                    if let pb = padBusSnapshot {
                        if let bm = Self.busAutomationValue(pt.busMutes, busName: pb.name) {
                            effPadBusMuted = bm
                        }
                        if let bv = Self.busAutomationValue(pt.busFaders, busName: pb.name) {
                            effPadBusVol = isRamping ? max(0.0, min(1.0, effPadBusVol + (bv - effPadBusVol) * progress)) : bv
                        }
                    }
                }
            }

            let effPadBusGain: Float = {
                if let pb = padBusSnapshot {
                    let finalMuted = anyBusSoloed ? (pb.isSoloed ? false : (pb.isSoloSafe ? effPadBusMuted : true)) : effPadBusMuted
                    return finalMuted ? 0.0 : Self.consoleLinearGain(for: effPadBusVol)
                }
                return padBusGain
            }()

            // Fade out smoothly at the end of the song when not continuing into the next song
            if !shouldContinueAfterSong && fadeOutSeconds > 0.05 && songDuration > fadeOutSeconds && tSec >= (songDuration - fadeOutSeconds) {
                padOn = false
            }

            lastActiveState = padOn

            let mapKey = "\(effKey)|\(effPack)"
            guard let padBuf = padBuffers[mapKey] ?? padBuffers["\(baseKey)|\(basePackId)"],
                  padBuf.frameLength > 0 else {
                frame = blockEnd
                continue
            }

            if mapKey != currentMapKey {
                if let prevBuf = padBuffers[currentMapKey] ?? padBuffers["\(baseKey)|\(basePackId)"] {
                    outgoingBuf = prevBuf
                    outgoingFrame = primaryFrame
                    keyCrossfadeProgress = 0.0
                    activeKeyCrossfadeStep = midSongKeyCrossfadeStep
                }
                currentMapKey = mapKey
                primaryFrame = 0
                crossfadeFrame = 0
            }

            lastEffKey = effKey
            lastEffPack = effPack
            lastEffVol = effVol
            lastEffPan = effPan
            lastEffMuted = effMuted
            lastEffPadBusGain = effPadBusGain
            lastPadBuf = padBuf

            let padChannelGain = Self.padChannelLinearGain(volume: effVol, muted: effMuted)
            let busVol = effPadBusGain * padChannelGain * PadPlayerEngine.defaultPadMixTrimGain
            let clampedPan = max(-1.0, min(1.0, effPan))
            let panL: Float = clampedPan <= 0 ? 1.0 : max(0.0, 1.0 - clampedPan)
            let panR: Float = clampedPan >= 0 ? 1.0 : max(0.0, 1.0 + clampedPan)

            let blockCount = blockEnd - frame
            if padOn && fadeGain >= 0.9999 && keyCrossfadeProgress >= 1.0,
               let chData = padBuf.floatChannelData, padBuf.frameLength > 0 {
                let bufLen = Int(padBuf.frameLength)
                let crossfadeFrames = min(Int(loopCrossfadeSeconds * sampleRate), max(1, bufLen / 3))
                let loopPoint = max(1, bufLen - crossfadeFrames)
                if primaryFrame + blockCount < loopPoint {
                    let pL = chData[0]
                    let pR = padBuf.format.channelCount > 1 ? chData[1] : chData[0]
                    var gL = busVol * panL
                    var gR = busVol * panR
                    if gL > 0.00001 || gR > 0.00001 {
                        left.withUnsafeMutableBufferPointer { dstLPtr in
                            right.withUnsafeMutableBufferPointer { dstRPtr in
                                guard let dstLBase = dstLPtr.baseAddress, let dstRBase = dstRPtr.baseAddress else { return }
                                vDSP_vsma(pL.advanced(by: primaryFrame), 1, &gL, dstLBase.advanced(by: frame), 1, dstLBase.advanced(by: frame), 1, vDSP_Length(blockCount))
                                vDSP_vsma(pR.advanced(by: primaryFrame), 1, &gR, dstRBase.advanced(by: frame), 1, dstRBase.advanced(by: frame), 1, vDSP_Length(blockCount))
                            }
                        }
                    }
                    primaryFrame += blockCount
                    frame = blockEnd
                    continue
                }
            }

            for i in frame..<blockEnd {
                if padOn {
                    if fadeGain < 1.0 { fadeGain = min(1.0, fadeGain + fadeInStep) }
                } else {
                    if fadeGain > 0.0 { fadeGain = max(0.0, fadeGain - fadeOutStep) }
                }
                if fadeGain <= 0.0001 {
                    continue
                }

                var (sL, sR) = Self.sampleLoopingPad(padBuf, sampleRate: sampleRate, loopCrossfadeSeconds: loopCrossfadeSeconds, primary: &primaryFrame, crossfade: &crossfadeFrame)
                if keyCrossfadeProgress < 1.0, let outBuf = outgoingBuf, let outCh = outBuf.floatChannelData, outBuf.frameLength > 0 {
                    let outLen = Int(outBuf.frameLength)
                    let idx = outgoingFrame % outLen
                    let oL = outCh[0][idx]
                    let oR = (outBuf.format.channelCount > 1 ? outCh[1] : outCh[0])[idx]
                    outgoingFrame += 1
                    let angle = keyCrossfadeProgress * (Float.pi * 0.5)
                    sL = oL * cos(angle) + sL * sin(angle)
                    sR = oR * cos(angle) + sR * sin(angle)
                    keyCrossfadeProgress = min(1.0, keyCrossfadeProgress + activeKeyCrossfadeStep)
                    if keyCrossfadeProgress >= 1.0 {
                        outgoingBuf = nil
                    }
                }

                let g = fadeGain * busVol
                left[i] += sL * g * panL
                right[i] += sR * g * panR
            }

            frame = blockEnd
        }

        return PadContinuationState(
            isActive: lastActiveState,
            key: lastEffKey,
            packId: lastEffPack,
            buffer: lastPadBuf,
            primaryFrame: primaryFrame,
            crossfadeFrame: crossfadeFrame,
            fadeGain: fadeGain,
            volume: lastEffVol,
            pan: lastEffPan,
            muted: lastEffMuted,
            padBusGain: lastEffPadBusGain,
            outgoingBuffer: outgoingBuf,
            outgoingFrame: outgoingFrame,
            keyCrossfadeProgress: keyCrossfadeProgress
        )
    }

    /// Renders continuous pad audio across a transition gap between songs,
    /// immediately initiating a 4-second equal-power crossfade if the next song uses a different key or pack.
    private static func renderPadGap(
        frameCount: Int,
        sampleRate: Double,
        incomingState: PadContinuationState,
        nextKey: String,
        nextPackId: String,
        nextBuffer: AVAudioPCMBuffer?,
        padBusGain: Float
    ) -> (left: [Float], right: [Float], state: PadContinuationState) {
        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)
        guard frameCount > 0 else {
            return (left, right, incomingState)
        }

        let sameTarget = (incomingState.key == nextKey && incomingState.packId == nextPackId)
        let targetKey = sameTarget ? incomingState.key : nextKey
        let targetPack = sameTarget ? incomingState.packId : nextPackId
        let activeBuf = (sameTarget ? incomingState.buffer : nextBuffer) ?? incomingState.buffer ?? nextBuffer

        guard let padBuf = activeBuf, padBuf.frameLength > 0 else {
            return (left, right, incomingState)
        }

        var primaryFrame = sameTarget ? incomingState.primaryFrame : 0
        var crossfadeFrame = sameTarget ? incomingState.crossfadeFrame : 0
        var outgoingBuf: AVAudioPCMBuffer? = sameTarget ? incomingState.outgoingBuffer : incomingState.buffer
        var outgoingFrame = sameTarget ? incomingState.outgoingFrame : incomingState.primaryFrame
        var keyCrossfadeProgress: Float = sameTarget ? incomingState.keyCrossfadeProgress : ((outgoingBuf != nil) ? 0.0 : 1.0)
        let keyCrossfadeStep = Float(1.0 / (max(0.05, PadPlayerEngine.defaultKeyCrossfadeSeconds) * sampleRate))
        let loopCrossfadeSeconds = 5.0

        let padChannelGain = Self.padChannelLinearGain(volume: incomingState.volume, muted: incomingState.muted)
        let busVol = padBusGain * padChannelGain * PadPlayerEngine.defaultPadMixTrimGain
        let clampedPan = max(-1.0, min(1.0, incomingState.pan))
        let panL: Float = clampedPan <= 0 ? 1.0 : max(0.0, 1.0 - clampedPan)
        let panR: Float = clampedPan >= 0 ? 1.0 : max(0.0, 1.0 + clampedPan)
        let fadeGain = incomingState.fadeGain

        for i in 0..<frameCount {
            if fadeGain <= 0.0001 { continue }
            var (sL, sR) = Self.sampleLoopingPad(padBuf, sampleRate: sampleRate, loopCrossfadeSeconds: loopCrossfadeSeconds, primary: &primaryFrame, crossfade: &crossfadeFrame)
            if keyCrossfadeProgress < 1.0, let outBuf = outgoingBuf, let outCh = outBuf.floatChannelData, outBuf.frameLength > 0 {
                let outLen = Int(outBuf.frameLength)
                let idx = outgoingFrame % outLen
                let oL = outCh[0][idx]
                let oR = (outBuf.format.channelCount > 1 ? outCh[1] : outCh[0])[idx]
                outgoingFrame += 1
                let angle = keyCrossfadeProgress * (Float.pi * 0.5)
                sL = oL * cos(angle) + sL * sin(angle)
                sR = oR * cos(angle) + sR * sin(angle)
                keyCrossfadeProgress = min(1.0, keyCrossfadeProgress + keyCrossfadeStep)
                if keyCrossfadeProgress >= 1.0 {
                    outgoingBuf = nil
                }
            }
            let g = fadeGain * busVol
            left[i] = sL * g * panL
            right[i] = sR * g * panR
        }

        var nextState = incomingState
        nextState.key = targetKey
        nextState.packId = targetPack
        nextState.buffer = padBuf
        nextState.primaryFrame = primaryFrame
        nextState.crossfadeFrame = crossfadeFrame
        nextState.outgoingBuffer = outgoingBuf
        nextState.outgoingFrame = outgoingFrame
        nextState.keyCrossfadeProgress = keyCrossfadeProgress
        return (left, right, nextState)
    }

    internal static func softLimitStereo(left: inout [Float], right: inout [Float]) {
        let softKnee: Float = 0.8912509 // -1.0 dBFS
        let softHeadroom: Float = 1.0 - softKnee

        func scrubAndLimitChannel(_ samples: inout [Float]) {
            guard !samples.isEmpty else { return }
            let n = samples.count
            var sumCheck: Float = 0
            var peakCheck: Float = 0
            vDSP_sve(samples, 1, &sumCheck, vDSP_Length(n))
            vDSP_maxmgv(samples, 1, &peakCheck, vDSP_Length(n))
            if sumCheck.isFinite && peakCheck.isFinite && peakCheck <= softKnee {
                return
            }
            for i in 0..<n {
                let x = samples[i]
                if !x.isFinite {
                    samples[i] = 0.0
                } else if x > softKnee {
                    samples[i] = min(1.0, softKnee + softHeadroom * tanhf((x - softKnee) / softHeadroom))
                } else if x < -softKnee {
                    samples[i] = max(-1.0, -(softKnee + softHeadroom * tanhf((-x - softKnee) / softHeadroom)))
                }
            }
        }

        scrubAndLimitChannel(&left)
        scrubAndLimitChannel(&right)
    }

    private static func writeAudioFile(
        left: [Float],
        right: [Float],
        sampleRate: Double,
        format: BounceAudioFormat,
        to url: URL
    ) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }

        if format == .mp3 {
            try encodeStereoFloatToMP3(left: left, right: right, sampleRate: sampleRate, to: url)
            return
        }

        guard let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(left.count)) else {
            throw NSError(domain: "OfflineBounceEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate PCM buffer."])
        }
        pcmBuffer.frameLength = AVAudioFrameCount(left.count)

        if let dst = pcmBuffer.floatChannelData {
            left.withUnsafeBufferPointer { srcL in
                if let base = srcL.baseAddress {
                    dst[0].update(from: base, count: left.count)
                }
            }
            right.withUnsafeBufferPointer { srcR in
                if let base = srcR.baseAddress {
                    dst[1].update(from: base, count: right.count)
                }
            }
        }

        let settings: [String: Any]
        switch format {
        case .wav:
            settings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ]
        case .m4a:
            settings = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 256_000
            ]
        case .mp3:
            return
        }

        let audioFile = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try audioFile.write(from: pcmBuffer)
    }

    static func encodeStereoFloatToMP3(
        left: [Float],
        right: [Float],
        sampleRate: Double,
        to mp3URL: URL
    ) throws {
        guard left.count == right.count, !left.isEmpty else {
            throw NSError(
                domain: "OfflineBounceEngine",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Invalid audio buffer for MP3 export."]
            )
        }

        guard let gfp = lame_init() else {
            throw NSError(
                domain: "OfflineBounceEngine",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Failed to initialize LAME MP3 encoder."]
            )
        }
        defer { lame_close(gfp) }

        let targetSR = MasteringAudioResampler.targetMP3SampleRate(for: sampleRate)
        let encodeLeft: [Float]
        let encodeRight: [Float]
        if abs(targetSR - sampleRate) > 0.5 {
            guard let resampled = MasteringAudioResampler.resampleStereoFloat(
                left: left,
                right: right,
                fromRate: sampleRate,
                toRate: targetSR
            ) else {
                throw NSError(
                    domain: "OfflineBounceEngine",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "Failed to resample audio from \(Int(sampleRate)) Hz to \(Int(targetSR)) Hz for MP3 export."]
                )
            }
            encodeLeft = resampled.left
            encodeRight = resampled.right
        } else {
            encodeLeft = left
            encodeRight = right
        }

        let srInt = Int32(targetSR.rounded())
        lame_set_in_samplerate(gfp, srInt)
        lame_set_out_samplerate(gfp, srInt)
        lame_set_num_channels(gfp, 2)
        lame_set_mode(gfp, JOINT_STEREO)
        lame_set_brate(gfp, 256)
        lame_set_quality(gfp, 5)
        lame_set_bWriteVbrTag(gfp, 0)

        guard lame_init_params(gfp) >= 0 else {
            throw NSError(
                domain: "OfflineBounceEngine",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Failed to configure LAME MP3 encoder parameters."]
            )
        }

        let totalSamples = encodeLeft.count
        let chunkSize = 16_384
        var leftChunk = [Float](repeating: 0, count: chunkSize)
        var rightChunk = [Float](repeating: 0, count: chunkSize)
        var mp3Chunk = [UInt8](repeating: 0, count: 32_768)
        var mp3Data = Data()
        mp3Data.reserveCapacity(max(8_192, totalSamples / 6))

        var clipLow: Float = -1.0
        var clipHigh: Float = 1.0
        var offset = 0
        while offset < totalSamples {
            let count = min(chunkSize, totalSamples - offset)
            encodeLeft.withUnsafeBufferPointer { srcL in
                encodeRight.withUnsafeBufferPointer { srcR in
                    leftChunk.withUnsafeMutableBufferPointer { dstL in
                        rightChunk.withUnsafeMutableBufferPointer { dstR in
                            guard let sL = srcL.baseAddress, let sR = srcR.baseAddress,
                                  let dL = dstL.baseAddress, let dR = dstR.baseAddress else { return }
                            vDSP_vclip(sL.advanced(by: offset), 1, &clipLow, &clipHigh, dL, 1, vDSP_Length(count))
                            vDSP_vclip(sR.advanced(by: offset), 1, &clipLow, &clipHigh, dR, 1, vDSP_Length(count))
                        }
                    }
                }
            }

            let bytesWritten: Int32 = leftChunk.withUnsafeMutableBufferPointer { lPtr in
                rightChunk.withUnsafeMutableBufferPointer { rPtr in
                    mp3Chunk.withUnsafeMutableBufferPointer { outPtr in
                        lame_encode_buffer_ieee_float(
                            gfp,
                            lPtr.baseAddress,
                            rPtr.baseAddress,
                            Int32(count),
                            outPtr.baseAddress,
                            Int32(outPtr.count)
                        )
                    }
                }
            }

            if bytesWritten < 0 {
                throw NSError(
                    domain: "OfflineBounceEngine",
                    code: Int(bytesWritten),
                    userInfo: [NSLocalizedDescriptionKey: "LAME MP3 encoder failed with code \(bytesWritten)."]
                )
            }
            if bytesWritten > 0 {
                mp3Data.append(contentsOf: mp3Chunk[0..<Int(bytesWritten)])
            }
            offset += count
        }

        let flushedBytes: Int32 = mp3Chunk.withUnsafeMutableBufferPointer { outPtr in
            lame_encode_flush(gfp, outPtr.baseAddress, Int32(outPtr.count))
        }
        if flushedBytes < 0 {
            throw NSError(
                domain: "OfflineBounceEngine",
                code: Int(flushedBytes),
                userInfo: [NSLocalizedDescriptionKey: "LAME MP3 flush failed with code \(flushedBytes)."]
            )
        }
        if flushedBytes > 0 {
            mp3Data.append(contentsOf: mp3Chunk[0..<Int(flushedBytes)])
        }

        try mp3Data.write(to: mp3URL, options: .atomic)
    }

    private static func sanitizeFileComponent(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "\\/:*?\"<>|")
        return name.components(separatedBy: invalid).joined(separator: "_")
    }
}
