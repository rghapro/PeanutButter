import Foundation
import AVFoundation
import Accelerate
import CryptoKit

@MainActor
public final class PracticeAudioBouncer: ObservableObject {
    public static let shared = PracticeAudioBouncer()

    @Published public private(set) var currentStatus = PracticePrepareStatus(
        status: "idle",
        completedSongs: 0,
        totalSongs: 0,
        currentSongTitle: nil,
        errorMessage: nil
    )
    public private(set) var preparedManifest: PracticeSetManifest?
    public private(set) var preparedSetlistSignature: String?

    private var stemFileURLsBySongId: [UUID: [String: URL]] = [:]
    private var activePrepareTask: Task<PracticeSetManifest, Error>?
    private var activePrepareSignature: String?

    private init() {}

    public nonisolated static func defaultCacheRootURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("PeanutButter", isDirectory: true)
            .appendingPathComponent("PracticeCache", isDirectory: true)
    }

    // MARK: - Setlist Preparation & Caching

    public func stemFileURL(songId: UUID, stemId: String) -> URL? {
        stemFileURLsBySongId[songId]?[stemId.lowercased()]
    }

    public func stemURLsBySong() -> [UUID: [String: URL]] {
        stemFileURLsBySongId
    }

    public func setlistSignature(for setlist: Setlist, engine: MultitrackAudioEngine) -> String {
        var parts: [String] = [setlist.id.uuidString.lowercased(), setlist.name]
        for song in setlist.songs {
            let tracks: [StemTrack]
            if song.id == engine.currentSong.id && !engine.tracks.isEmpty {
                tracks = engine.tracks
            } else if let cached = engine.songBuffersCache[song.id], !cached.isEmpty {
                tracks = cached.map { $0.track }
            } else if let backup = engine.songTrackMetadataBackup[song.id], !backup.isEmpty {
                tracks = backup
            } else {
                tracks = []
            }
            let faderSig = tracks.map {
                String(format: "%@:%.4f:%.4f", $0.id.uuidString.lowercased(), $0.volume, $0.pan)
            }.joined(separator: ",")
            parts.append("\(song.id.uuidString.lowercased()):\(Self.revisionHash(for: song, tracks: tracks)):\(faderSig)")
        }
        return parts.joined(separator: "|")
    }

    public func startPreparingIfNeeded(engine: MultitrackAudioEngine) {
        let sig = setlistSignature(for: engine.currentSetlist, engine: engine)
        if preparedSetlistSignature == sig,
           let manifest = preparedManifest,
           Self.allStemsExist(manifest: manifest, stemURLsBySong: stemFileURLsBySongId) {
            currentStatus = PracticePrepareStatus(
                status: "ready",
                completedSongs: manifest.songs.count,
                totalSongs: manifest.songs.count,
                currentSongTitle: nil,
                errorMessage: nil
            )
            return
        }
        if activePrepareSignature == sig, activePrepareTask != nil {
            return
        }
        Task { @MainActor [weak self] in
            _ = try? await self?.prepareSetlist(engine: engine)
        }
    }

    public func prepareSetlist(
        engine: MultitrackAudioEngine,
        cacheRootURL: URL? = nil,
        includedSongIds: Set<UUID>? = nil,
        progress: ((PracticePrepareStatus) -> Void)? = nil
    ) async throws -> PracticeSetManifest {
        var setlist = engine.currentSetlist
        if let includedSongIds {
            setlist.songs = setlist.songs.filter { includedSongIds.contains($0.id) }
        }
        let sig = setlistSignature(for: setlist, engine: engine)

        if preparedSetlistSignature == sig,
           let manifest = preparedManifest,
           Self.allStemsExist(manifest: manifest, stemURLsBySong: stemFileURLsBySongId) {
            let ready = PracticePrepareStatus(
                status: "ready",
                completedSongs: manifest.songs.count,
                totalSongs: manifest.songs.count,
                currentSongTitle: nil,
                errorMessage: nil
            )
            currentStatus = ready
            progress?(ready)
            return manifest
        }

        if activePrepareSignature == sig, let existing = activePrepareTask {
            return try await existing.value
        }

        activePrepareTask?.cancel()
        activePrepareSignature = sig

        let resolvedCacheRoot = cacheRootURL ?? Self.defaultCacheRootURL()
        let canonicalSR = engine.getCanonicalProcessingFormat().sampleRate
        let sampleRate: Double = canonicalSR > 0 ? canonicalSR : 44100.0

        let task = Task<PracticeSetManifest, Error> { @MainActor [weak self] in
            let songs = setlist.songs
            let total = songs.count
            var entries: [PracticeSongEntry] = []
            entries.reserveCapacity(total)
            var urlMap: [UUID: [String: URL]] = [:]

            for (idx, song) in songs.enumerated() {
                try Task.checkCancellation()
                let prepStatus = PracticePrepareStatus(
                    status: "preparing",
                    completedSongs: idx,
                    totalSongs: total,
                    currentSongTitle: song.title,
                    errorMessage: nil
                )
                self?.currentStatus = prepStatus
                progress?(prepStatus)

                let trackBuffers = await engine.resolveTracksWithBuffersForBounce(song: song)
                let (songEntry, songStemURLs) = try await Task.detached(priority: .userInitiated) {
                    try Self.bakeSongStems(
                        song: song,
                        trackBuffers: trackBuffers,
                        sampleRate: sampleRate,
                        cacheRootURL: resolvedCacheRoot
                    )
                }.value

                entries.append(songEntry)
                urlMap[song.id] = songStemURLs
            }

            let manifest = PracticeSetManifest(
                schemaVersion: 1,
                setlistId: setlist.id,
                setlistName: setlist.name.isEmpty ? "Untitled Setlist" : setlist.name,
                generatedAt: Date(),
                songs: entries
            )
            self?.preparedManifest = manifest
            self?.preparedSetlistSignature = sig
            self?.stemFileURLsBySongId = urlMap
            let ready = PracticePrepareStatus(
                status: "ready",
                completedSongs: total,
                totalSongs: total,
                currentSongTitle: nil,
                errorMessage: nil
            )
            self?.currentStatus = ready
            progress?(ready)
            return manifest
        }

        activePrepareTask = task
        do {
            let result = try await task.value
            if activePrepareSignature == sig {
                activePrepareTask = nil
            }
            return result
        } catch {
            if activePrepareSignature == sig {
                activePrepareTask = nil
                let errStatus = PracticePrepareStatus(
                    status: "error",
                    completedSongs: currentStatus.completedSongs,
                    totalSongs: setlist.songs.count,
                    currentSongTitle: currentStatus.currentSongTitle,
                    errorMessage: error.localizedDescription
                )
                currentStatus = errStatus
                progress?(errStatus)
            }
            throw error
        }
    }

    private nonisolated static func allStemsExist(
        manifest: PracticeSetManifest,
        stemURLsBySong: [UUID: [String: URL]]
    ) -> Bool {
        let fm = FileManager.default
        for song in manifest.songs {
            guard let map = stemURLsBySong[song.songId] else { return false }
            for stem in song.stems {
                guard let url = map[stem.id.lowercased()], fm.fileExists(atPath: url.path) else {
                    return false
                }
            }
        }
        return true
    }

    // MARK: - Revision Hashing & Timeline Mapping

    /// Apple Core Audio True VBR AAC-LC quality (0-127 scale) for `.jellypractice` and LAN practice stems.
    public nonisolated static let practiceAACVBRQuality: Int = 73

    public nonisolated static func revisionHash(for song: Song, tracks: [StemTrack]) -> String {
        var components: [String] = [
            "enc=vbr_mono_aac_q\(practiceAACVBRQuality)",
            "id=\(song.id.uuidString.lowercased())",
            "tr=\(song.transposeSemitones)",
            String(format: "bpm=%.4f", song.bpm),
            "ts=\(song.timeSignatureNumerator)/\(song.timeSignatureDenominator)",
            "cs=\(song.clickSource.rawValue):\(song.clickSound.rawValue)",
            "gs=\(song.guideSource.rawValue):\(song.guideVoice.rawValue):\(song.guideFallbackVoice.rawValue):\(song.guideCountInEnabled ? 1 : 0):\(song.guideSectionsEnabled ? 1 : 0):\(song.guideDirectionsEnabled ? 1 : 0)"
        ]
        for cue in song.directionalCues.sorted(by: { $0.time < $1.time }) {
            components.append(String(
                format: "dc=%.4f:%@:%@",
                cue.time,
                cue.label,
                cue.sectionId?.uuidString.lowercased() ?? ""
            ))
        }
        for sec in song.sections {
            components.append(String(
                format: "sec=%.4f:%.4f:%.4f:%d",
                sec.startTime,
                sec.endTime,
                sec.sourceAudioStartTime,
                sec.effectiveIsClickSection ? 1 : 0
            ))
        }
        for kc in song.keyChanges {
            components.append(String(format: "kc=%.4f:%@", kc.audioTime, kc.targetKey))
        }
        for tc in song.timeSignatureChanges {
            components.append(String(format: "tc=%.4f:%d/%d", tc.audioTime, tc.numerator, tc.denominator))
        }
        for te in song.tempoEvents {
            components.append(String(format: "te=%.4f:%.4f:%d", te.audioTime, te.targetBPM, te.isRamp ? 1 : 0))
        }
        for track in tracks {
            components.append(String(
                format: "trk=%@:%@:%@",
                track.id.uuidString.lowercased(),
                track.name,
                track.role.rawValue
            ))
        }
        let digest = SHA256.hash(data: Data(components.joined(separator: ";").utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func arrangementSlices(
        for song: Song,
        trackBuffers: [(track: StemTrack, buffer: AVAudioPCMBuffer)]
    ) -> [(startSec: Double, endSec: Double, sourceStartSec: Double, muteStems: Bool)] {
        if !song.sections.isEmpty {
            return song.sections.map { sec in
                let dur = max(0.0, sec.endTime - sec.startTime)
                let srcStart = sec.sourceAudioStartTime
                return (sec.startTime, sec.startTime + dur, srcStart, sec.effectiveIsClickSection)
            }
        } else {
            let maxDur = trackBuffers.map { Double($0.buffer.frameLength) / max(1.0, $0.buffer.format.sampleRate) }.max() ?? 0.0
            return [(0.0, maxDur, 0.0, false)]
        }
    }

    private nonisolated static func mapSourceTimeToArrangement(
        sourceTime: Double,
        slices: [(startSec: Double, endSec: Double, sourceStartSec: Double, muteStems: Bool)],
        hasSections: Bool
    ) -> [Double] {
        guard hasSections else {
            return sourceTime >= 0 ? [sourceTime] : []
        }
        var mapped: [Double] = []
        for slice in slices {
            let sliceDur = slice.endSec - slice.startSec
            guard sliceDur > 0 else { continue }
            let srcEnd = slice.sourceStartSec + sliceDur
            if sourceTime >= slice.sourceStartSec - 1e-4 && sourceTime < srcEnd - 1e-4 {
                let t = max(0.0, slice.startSec + (sourceTime - slice.sourceStartSec))
                mapped.append(t)
            }
        }
        return mapped
    }

    private nonisolated static func categoryIdentifier(for category: StemCategory) -> String {
        switch category {
        case .click: return "click"
        case .guide: return "guide"
        case .drums: return "drums"
        case .percussion: return "percussion"
        case .loops: return "loops"
        case .fx: return "fx"
        case .bass: return "bass"
        case .synthBass: return "synth_bass"
        case .acousticGuitars: return "acoustic_guitars"
        case .electricGuitars: return "electric_guitars"
        case .piano: return "piano"
        case .organs: return "organs"
        case .keys: return "keys"
        case .arps: return "arps"
        case .synths: return "synths"
        case .orchestral: return "orchestral"
        case .vocals: return "vocals"
        case .other: return "other"
        }
    }

    // MARK: - Per-Song Stem Baking

    public nonisolated static func bakeSongStems(
        song: Song,
        trackBuffers: [(track: StemTrack, buffer: AVAudioPCMBuffer)],
        sampleRate: Double,
        cacheRootURL: URL
    ) throws -> (entry: PracticeSongEntry, stemURLs: [String: URL]) {
        let fm = FileManager.default
        let orderedTracks = orderTracksForPractice(trackBuffers)
        let revHash = revisionHash(for: song, tracks: orderedTracks.map { $0.track })
        let songCacheDir = cacheRootURL.appendingPathComponent("\(song.id.uuidString.lowercased())_\(revHash)", isDirectory: true)
        let metaURL = songCacheDir.appendingPathComponent("song_meta.json")

        if let data = try? Data(contentsOf: metaURL),
           let cachedEntry = try? PracticeManifestJSON.decoder.decode(PracticeSongEntry.self, from: data) {
            var cachedMap: [String: URL] = [:]
            var allPresent = true
            for stem in cachedEntry.stems {
                let stemURL = songCacheDir.appendingPathComponent("\(stem.id).m4a")
                if fm.fileExists(atPath: stemURL.path) {
                    cachedMap[stem.id.lowercased()] = stemURL
                } else {
                    allPresent = false
                    break
                }
            }
            if allPresent && cachedEntry.stems.count == orderedTracks.count {
                let refreshedStems: [PracticeStemEntry] = zip(cachedEntry.stems, orderedTracks).map { existingStem, item in
                    PracticeStemEntry(
                        id: existingStem.id,
                        name: existingStem.name,
                        category: existingStem.category,
                        isClick: existingStem.isClick,
                        isGuide: existingStem.isGuide,
                        defaultVolume: Double(max(0.0, min(1.0, item.track.volume))),
                        defaultPan: Double(max(-1.0, min(1.0, item.track.pan))),
                        fileSizeBytes: existingStem.fileSizeBytes
                    )
                }
                let refreshedEntry = PracticeSongEntry(
                    songId: cachedEntry.songId,
                    title: song.title,
                    duration: cachedEntry.duration,
                    bpm: cachedEntry.bpm,
                    originalKey: cachedEntry.originalKey,
                    effectiveKey: cachedEntry.effectiveKey,
                    timeSignatureNumerator: cachedEntry.timeSignatureNumerator,
                    timeSignatureDenominator: cachedEntry.timeSignatureDenominator,
                    revisionHash: cachedEntry.revisionHash,
                    keyChanges: cachedEntry.keyChanges,
                    timeSignatureChanges: cachedEntry.timeSignatureChanges,
                    stems: refreshedStems
                )
                if refreshedEntry != cachedEntry,
                   let metaData = try? PracticeManifestJSON.encoder.encode(refreshedEntry) {
                    try? metaData.write(to: metaURL, options: .atomic)
                }
                return (refreshedEntry, cachedMap)
            }
        }

        // Prune older cache folders for this songId before writing the new revision
        let songPrefix = "\(song.id.uuidString.lowercased())_"
        if let siblings = try? fm.contentsOfDirectory(at: cacheRootURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for sibling in siblings where sibling.lastPathComponent.hasPrefix(songPrefix) && sibling.lastPathComponent != songCacheDir.lastPathComponent {
                try? fm.removeItem(at: sibling)
            }
        }

        try fm.createDirectory(at: songCacheDir, withIntermediateDirectories: true)

        let slices = arrangementSlices(for: song, trackBuffers: orderedTracks)
        let totalSeconds = slices.map { $0.endSec }.max() ?? 0.0
        let totalFrames = max(1, Int((totalSeconds * sampleRate).rounded()))
        let bounceStereoFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!

        var stemEntries: [PracticeStemEntry] = []
        stemEntries.reserveCapacity(orderedTracks.count)
        var stemURLs: [String: URL] = [:]
        var usedStemIds = Set<String>()

        for (track, rawBuffer) in orderedTracks {
            let isClick = (track.role == .click)
            let isGuide = (track.role == .guide)
            let stemId = uniqueStemId(for: track, usedIds: &usedStemIds)
            let cat = StemCategory.category(for: track.name, role: track.role)
            let destURL = songCacheDir.appendingPathComponent("\(stemId).m4a")

            var left = [Float](repeating: 0, count: totalFrames)
            var right = [Float](repeating: 0, count: totalFrames)

            let buffer: AVAudioPCMBuffer
            if abs(rawBuffer.format.sampleRate - sampleRate) > 0.5 {
                buffer = PlaybackFileManager.normalizeBuffer(rawBuffer, to: bounceStereoFormat)
            } else {
                buffer = CompactPCMBuffer.expandToFloat32(rawBuffer)
            }

            if let channelData = buffer.floatChannelData {
                let bufRate = buffer.format.sampleRate
                let bufFrames = Int(buffer.frameLength)
                let channelCount = Int(buffer.format.channelCount)
                if bufFrames > 0, channelCount > 0 {
                    let isUtility = isClick || isGuide
                    let isTimelineAligned = (isClick && song.clickSource == .generated)
                        || (isGuide && song.guideSource == .generated)
                    let srcLeft = channelData[0]
                    let srcRight = channelCount > 1 ? channelData[1] : channelData[0]

                    for slice in slices {
                        if slice.muteStems && !isUtility { continue }

                        let destStartFrame = max(0, Int((slice.startSec * sampleRate).rounded()))
                        let destEndFrame = min(totalFrames, Int((slice.endSec * sampleRate).rounded()))
                        let sliceFrameCount = destEndFrame - destStartFrame
                        guard sliceFrameCount > 0 else { continue }

                        let effectiveSourceStartSec = isTimelineAligned ? slice.startSec : slice.sourceStartSec
                        let srcStartSample = Int((effectiveSourceStartSec * bufRate).rounded())
                        let rateRatio = bufRate / sampleRate
                        let isUnityRate = abs(rateRatio - 1.0) < 1e-6

                        if isUnityRate {
                            let validStart = max(0, -srcStartSample)
                            let validEnd = min(sliceFrameCount, bufFrames - srcStartSample)
                            let count = validEnd - validStart
                            if count > 0 {
                                let srcOffset = srcStartSample + validStart
                                let dstOffset = destStartFrame + validStart
                                left.withUnsafeMutableBufferPointer { dstLPtr in
                                    right.withUnsafeMutableBufferPointer { dstRPtr in
                                        guard let dstLBase = dstLPtr.baseAddress,
                                              let dstRBase = dstRPtr.baseAddress else { return }
                                        dstLBase.advanced(by: dstOffset).update(from: srcLeft.advanced(by: srcOffset), count: count)
                                        dstRBase.advanced(by: dstOffset).update(from: srcRight.advanced(by: srcOffset), count: count)
                                    }
                                }
                            }
                        } else {
                            for i in 0..<sliceFrameCount {
                                let srcIdx = srcStartSample + Int(Double(i) * rateRatio)
                                guard srcIdx >= 0 && srcIdx < bufFrames else { continue }
                                let dIdx = destStartFrame + i
                                left[dIdx] = srcLeft[srcIdx]
                                right[dIdx] = srcRight[srcIdx]
                            }
                        }
                    }
                }
            }

            OfflineBounceEngine.softLimitStereo(left: &left, right: &right)
            try writeAACFile(left: left, right: right, sampleRate: sampleRate, to: destURL)

            let attrs = try? fm.attributesOfItem(atPath: destURL.path)
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

            let entry = PracticeStemEntry(
                id: stemId,
                name: track.name,
                category: categoryIdentifier(for: cat),
                isClick: isClick,
                isGuide: isGuide,
                defaultVolume: Double(max(0.0, min(1.0, track.volume))),
                defaultPan: Double(max(-1.0, min(1.0, track.pan))),
                fileSizeBytes: fileSize
            )
            stemEntries.append(entry)
            stemURLs[stemId.lowercased()] = destURL
        }

        let hasSections = !song.sections.isEmpty
        var mappedKeyChanges: [PracticeKeyChange] = []
        for kc in song.keyChanges.sorted(by: { $0.audioTime < $1.audioTime }) {
            let effKey = MusicalKeyHelper.transposedKey(originalKey: kc.targetKey, semitones: song.transposeSemitones)
            for t in mapSourceTimeToArrangement(sourceTime: kc.audioTime, slices: slices, hasSections: hasSections) {
                mappedKeyChanges.append(PracticeKeyChange(time: t, effectiveKey: effKey))
            }
        }
        mappedKeyChanges.sort { $0.time < $1.time }

        var mappedTSChanges: [PracticeTimeSignatureChange] = []
        for tc in song.timeSignatureChanges.sorted(by: { $0.audioTime < $1.audioTime }) {
            for t in mapSourceTimeToArrangement(sourceTime: tc.audioTime, slices: slices, hasSections: hasSections) {
                mappedTSChanges.append(PracticeTimeSignatureChange(time: t, numerator: tc.numerator, denominator: tc.denominator))
            }
        }
        mappedTSChanges.sort { $0.time < $1.time }

        let origKey = (!song.musicalKey.isEmpty && song.musicalKey != "—") ? song.musicalKey : "C"
        let effKey = (!song.currentTransposedKey.isEmpty && song.currentTransposedKey != "—")
            ? song.currentTransposedKey
            : MusicalKeyHelper.transposedKey(originalKey: origKey, semitones: song.transposeSemitones)

        let songEntry = PracticeSongEntry(
            songId: song.id,
            title: song.title,
            duration: totalSeconds,
            bpm: song.bpm,
            originalKey: origKey,
            effectiveKey: effKey,
            timeSignatureNumerator: song.timeSignatureNumerator,
            timeSignatureDenominator: song.timeSignatureDenominator,
            revisionHash: revHash,
            keyChanges: mappedKeyChanges,
            timeSignatureChanges: mappedTSChanges,
            stems: stemEntries
        )

        if let metaData = try? PracticeManifestJSON.encoder.encode(songEntry) {
            try? metaData.write(to: metaURL, options: .atomic)
        }

        return (songEntry, stemURLs)
    }

    private nonisolated static func orderTracksForPractice(
        _ trackBuffers: [(track: StemTrack, buffer: AVAudioPCMBuffer)]
    ) -> [(track: StemTrack, buffer: AVAudioPCMBuffer)] {
        let clicks = trackBuffers.filter { $0.track.role == .click }
        let guides = trackBuffers.filter { $0.track.role == .guide }
        let others = trackBuffers.filter { $0.track.role != .click && $0.track.role != .guide }
        return clicks + guides + others
    }

    private nonisolated static func uniqueStemId(for track: StemTrack, usedIds: inout Set<String>) -> String {
        let base: String
        if track.role == .click {
            base = "click"
        } else if track.role == .guide {
            base = "guide"
        } else {
            base = track.id.uuidString.lowercased()
        }
        var candidate = base
        var suffix = 2
        while usedIds.contains(candidate) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        usedIds.insert(candidate)
        return candidate
    }

    private nonisolated static func writeAACFile(
        left: [Float],
        right: [Float],
        sampleRate: Double,
        to url: URL
    ) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        let isMono: Bool = {
            guard left.count == right.count else { return false }
            for i in 0..<left.count {
                if abs(left[i] - right[i]) > 1e-6 {
                    return false
                }
            }
            return true
        }()
        let channelCount: AVAudioChannelCount = isMono ? 1 : 2
        guard let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channelCount),
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(left.count)) else {
            throw NSError(
                domain: "PracticeAudioBouncer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to allocate PCM buffer for AAC encoding."]
            )
        }
        pcmBuffer.frameLength = AVAudioFrameCount(left.count)
        if let dst = pcmBuffer.floatChannelData {
            left.withUnsafeBufferPointer { srcL in
                if let base = srcL.baseAddress {
                    dst[0].update(from: base, count: left.count)
                }
            }
            if !isMono {
                right.withUnsafeBufferPointer { srcR in
                    if let base = srcR.baseAddress {
                        dst[1].update(from: base, count: right.count)
                    }
                }
            }
        }
        // True VBR AAC-LC: NEVER pass AVEncoderBitRateKey alongside AVAudioBitRateStrategy_Variable
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(channelCount),
            AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Variable,
            AVEncoderAudioQualityForVBRKey: practiceAACVBRQuality
        ]
        var audioFile: AVAudioFile? = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try audioFile?.write(from: pcmBuffer)
        audioFile = nil
    }

    // MARK: - Store-Mode .jellypractice ZIP Export

    public nonisolated static func writePracticeBundle(
        setlist: Setlist,
        manifest: PracticeSetManifest,
        stemURLsBySong: [UUID: [String: URL]],
        to destinationURL: URL
    ) throws {
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("pb_practice_export_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let jellysetData = try PlaybackFileManager.shared.encodeJellySetlistBundleData(setlist: setlist)
        try jellysetData.write(to: stagingDir.appendingPathComponent("setlist.jellyset"), options: .atomic)

        let manifestData = try PracticeManifestJSON.encoder.encode(manifest)
        try manifestData.write(to: stagingDir.appendingPathComponent("practice_manifest.json"), options: .atomic)

        let stemsRoot = stagingDir.appendingPathComponent("stems", isDirectory: true)
        try fm.createDirectory(at: stemsRoot, withIntermediateDirectories: true)

        for song in manifest.songs {
            let songFolderName = song.songId.uuidString.lowercased()
            let songDir = stemsRoot.appendingPathComponent(songFolderName, isDirectory: true)
            try fm.createDirectory(at: songDir, withIntermediateDirectories: true)
            let songMap = stemURLsBySong[song.songId] ?? [:]
            for stem in song.stems {
                guard let srcURL = songMap[stem.id.lowercased()], fm.fileExists(atPath: srcURL.path) else {
                    throw NSError(
                        domain: "PracticeAudioBouncer",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Missing baked stem '\(stem.name)' for \(song.title)."]
                    )
                }
                let dstURL = songDir.appendingPathComponent("\(stem.id).m4a")
                do {
                    try fm.linkItem(at: srcURL, to: dstURL)
                } catch {
                    try fm.copyItem(at: srcURL, to: dstURL)
                }
            }
        }

        let pdfsRoot = stagingDir.appendingPathComponent("pdfs", isDirectory: true)
        let variantPdfsRoot = stagingDir.appendingPathComponent("variant_pdfs", isDirectory: true)
        var createdPdfsDir = false
        var createdVariantPdfsDir = false

        for song in setlist.songs {
            let variants = song.resolvedChartVariants
            for variant in variants {
                if let pdfData = variant.pdfData, (variant.chart.sourceFormat == .pdf || variant.isDefault) {
                    if !createdVariantPdfsDir {
                        try fm.createDirectory(at: variantPdfsRoot, withIntermediateDirectories: true)
                        createdVariantPdfsDir = true
                    }
                    let variantPdfURL = variantPdfsRoot.appendingPathComponent("\(variant.id.uuidString).pdf")
                    try pdfData.write(to: variantPdfURL, options: .atomic)
                }
            }

            let defaultVariant = variants.first(where: { $0.isDefault }) ?? variants.first
            if let primaryPdfData = defaultVariant?.pdfData ?? song.chartPdfData {
                if !createdPdfsDir {
                    try fm.createDirectory(at: pdfsRoot, withIntermediateDirectories: true)
                    createdPdfsDir = true
                }
                let primaryPdfURL = pdfsRoot.appendingPathComponent("\(song.id.uuidString).pdf")
                try primaryPdfData.write(to: primaryPdfURL, options: .atomic)
            }
        }

        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        let tempZip = stagingDir.deletingLastPathComponent().appendingPathComponent("pb_practice_\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: tempZip) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = stagingDir
        process.arguments = ["-0", "-q", "-r", tempZip.path, "."]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "PracticeAudioBouncer",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Failed to package .jellypractice archive (zip exit \(process.terminationStatus))."]
            )
        }

        try fm.moveItem(at: tempZip, to: destinationURL)
    }
}
