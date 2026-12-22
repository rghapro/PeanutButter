import Foundation
import AVFoundation
import Darwin

extension MultitrackAudioEngine {

    // MARK: - Global Priority Transposition Coordinator (Workstreams 3A, 3B, 3C & 4A)

    enum TransposeJobPriority: Int, Comparable {
        case activeSong = 0
        case nextSong = 1
        case windowSong = 2
        case backgroundDiskPreBake = 3

        static func < (lhs: TransposeJobPriority, rhs: TransposeJobPriority) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    struct TransposeStemSnapshotItem: @unchecked Sendable {
        let trackId: UUID
        let isVocal: Bool
        let isClickOrGuide: Bool
        let buffer: AVAudioPCMBuffer?
        let losslessURL: URL?
        let trackFileURL: URL?
        let trackSourceFileURL: URL?
    }

    struct PreBakeSignature: Hashable {
        let songId: UUID
        let semitones: Int
        let preserveVocalFormants: Bool
        let bpmHundredths: Int
        let keyChangeSignature: String
        let sampleRateHz: Int
    }

    final class PendingTransposeJob {
        let songId: UUID
        var songSnapshot: Song
        var targetSemitones: Int
        var preserveVocalFormants: Bool
        var targetBPM: Double
        var originalBPM: Double
        var tempoScale: Double
        var bpmHundredths: Int
        var keyChangeSignature: String
        var hasPitchKeyChanges: Bool
        var forceRerender: Bool
        var keepInRAM: Bool
        let jobToken: UUID
        var generation: Int
        let canonicalFormat: AVAudioFormat
        let useCompactInt16: Bool
        var ownerSongIds: Set<UUID>
        var stemItems: [TransposeStemSnapshotItem]
        var completedStems: [UUID: AVAudioPCMBuffer] = [:]
        var completedTrackIds: Set<UUID> = []
        var completedFromLosslessCount: Int = 0
        var completedFromM4aCount: Int = 0
        var rubberBandRenderedTrackIds: Set<UUID> = []
        var lastReportedProgress: Float = 0.0
        var completionContinuations: [CheckedContinuation<Void, Never>] = []
        var isCompleted: Bool = false

        init(
            songId: UUID,
            songSnapshot: Song,
            targetSemitones: Int,
            preserveVocalFormants: Bool,
            targetBPM: Double,
            originalBPM: Double,
            tempoScale: Double,
            bpmHundredths: Int,
            keyChangeSignature: String,
            hasPitchKeyChanges: Bool,
            forceRerender: Bool,
            keepInRAM: Bool,
            jobToken: UUID,
            generation: Int,
            canonicalFormat: AVAudioFormat,
            useCompactInt16: Bool,
            ownerSongIds: Set<UUID>,
            stemItems: [TransposeStemSnapshotItem]
        ) {
            self.songId = songId
            self.songSnapshot = songSnapshot
            self.targetSemitones = targetSemitones
            self.preserveVocalFormants = preserveVocalFormants
            self.targetBPM = targetBPM
            self.originalBPM = originalBPM
            self.tempoScale = tempoScale
            self.bpmHundredths = bpmHundredths
            self.keyChangeSignature = keyChangeSignature
            self.hasPitchKeyChanges = hasPitchKeyChanges
            self.forceRerender = forceRerender
            self.keepInRAM = keepInRAM
            self.jobToken = jobToken
            self.generation = generation
            self.canonicalFormat = canonicalFormat
            self.useCompactInt16 = useCompactInt16
            self.ownerSongIds = ownerSongIds
            self.stemItems = stemItems
        }

        func resolveAllContinuations() {
            guard !isCompleted else { return }
            isCompleted = true
            let conts = completionContinuations
            completionContinuations.removeAll()
            for cont in conts {
                cont.resume()
            }
        }
    }

    // MARK: - Priority Computation

    func transposePriority(for songId: UUID) -> TransposeJobPriority {
        if songId == currentSong.id {
            return .activeSong
        }
        if currentSetlist.songs.indices.contains(currentSongIndex + 1),
           currentSetlist.songs[currentSongIndex + 1].id == songId {
            return .nextSong
        }
        if isSongInProtectedRAMWindow(songId) {
            return .windowSong
        }
        return .backgroundDiskPreBake
    }

    private func setlistOrderIndex(for songId: UUID) -> Int {
        currentSetlist.songs.firstIndex(where: { $0.id == songId }) ?? Int.max
    }

    // MARK: - Enqueue, Cancel & Reprioritize

    func enqueueCoordinatedTransposeJob(
        song: Song,
        targetSemitones: Int,
        preserveVocalFormants: Bool,
        targetBPM: Double,
        originalBPM: Double,
        tempoScale: Double,
        bpmHundredths: Int,
        keyChangeSignature: String,
        hasPitchKeyChanges: Bool,
        forceRerender: Bool,
        keepInRAM: Bool,
        canonicalFormat: AVAudioFormat,
        ownerSongIds: Set<UUID>,
        stemItems: [TransposeStemSnapshotItem]
    ) {
        let songId = song.id
        // If an identical job is already pending/active with the same parameters and not forced, keep it alive
        if !forceRerender,
           let existing = pendingTransposeJobs[songId],
           existing.targetSemitones == targetSemitones,
           existing.preserveVocalFormants == preserveVocalFormants,
           existing.bpmHundredths == bpmHundredths,
           existing.keyChangeSignature == keyChangeSignature,
           existing.keepInRAM == keepInRAM,
           !existing.isCompleted {
            reprioritizeTransposeCoordinator()
            return
        }

        // Supersede any existing job for this song cleanly (resolving old logical waiters)
        if let oldJob = pendingTransposeJobs.removeValue(forKey: songId) {
            if activeTransposeJobSongId == songId {
                activeTransposeWorkerWasPreempted = false
                activeTransposeWorkerTask?.cancel()
                activeTransposeWorkerTask = nil
                activeTransposeWorkerToken = nil
                activeTransposeJobSongId = nil
                activeTransposeWorkerPriority = nil
            }
            oldJob.resolveAllContinuations()
            transposeTasksBySong.removeValue(forKey: songId)
            transposeTaskTokensBySong.removeValue(forKey: songId)
        }

        let jobToken = UUID()
        transposeGeneration &+= 1
        let activeGeneration = transposeGeneration

        let job = PendingTransposeJob(
            songId: songId,
            songSnapshot: song,
            targetSemitones: targetSemitones,
            preserveVocalFormants: preserveVocalFormants,
            targetBPM: targetBPM,
            originalBPM: originalBPM,
            tempoScale: tempoScale,
            bpmHundredths: bpmHundredths,
            keyChangeSignature: keyChangeSignature,
            hasPitchKeyChanges: hasPitchKeyChanges,
            forceRerender: forceRerender,
            keepInRAM: keepInRAM,
            jobToken: jobToken,
            generation: activeGeneration,
            canonicalFormat: canonicalFormat,
            useCompactInt16: shouldUseCompactInt16Buffers,
            ownerSongIds: ownerSongIds,
            stemItems: stemItems
        )

        pendingTransposeJobs[songId] = job
        transposeTaskTokensBySong[songId] = jobToken

        if keepInRAM {
            transposeProgressBySong[songId] = 0.0
            refreshTransposingPublishedState()
        }

        // Logical completion handle: stays alive across queue preemptions until job finishes or is superseded/cancelled
        let logicalTask = Task { @MainActor [weak job] in
            guard let job = job else { return }
            if job.isCompleted { return }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                if job.isCompleted {
                    cont.resume()
                } else {
                    job.completionContinuations.append(cont)
                }
            }
        }
        transposeTasksBySong[songId] = logicalTask
        transposeTask = logicalTask

        reprioritizeTransposeCoordinator()
    }

    func cancelCoordinatedTransposeJob(for songId: UUID) {
        let wasActive = (activeTransposeJobSongId == songId)
        if wasActive {
            activeTransposeWorkerWasPreempted = false
            activeTransposeWorkerTask?.cancel()
            activeTransposeWorkerTask = nil
            activeTransposeWorkerToken = nil
            activeTransposeJobSongId = nil
            activeTransposeWorkerPriority = nil
        }
        if let job = pendingTransposeJobs.removeValue(forKey: songId) {
            job.resolveAllContinuations()
        }
        transposeTasksBySong.removeValue(forKey: songId)?.cancel()
        transposeTaskTokensBySong.removeValue(forKey: songId)
        transposeProgressBySong.removeValue(forKey: songId)
        refreshTransposingPublishedState()
        if wasActive {
            pumpTransposeCoordinator()
        }
    }

    func cancelAllCoordinatedTransposeJobs() {
        activeTransposeWorkerWasPreempted = false
        activeTransposeWorkerTask?.cancel()
        activeTransposeWorkerTask = nil
        activeTransposeWorkerToken = nil
        activeTransposeJobSongId = nil
        activeTransposeWorkerPriority = nil

        let jobs = Array(pendingTransposeJobs.values)
        pendingTransposeJobs.removeAll()
        for job in jobs {
            job.resolveAllContinuations()
        }
        transposeTask?.cancel()
        transposeTask = nil
        transposeTasksBySong.values.forEach { $0.cancel() }
        transposeTasksBySong.removeAll()
        transposeTaskTokensBySong.removeAll()
        transposeProgressBySong.removeAll()
        backgroundPreBakedSongSignatures.removeAll()
        transposePreBakeQuotaPrunePending = false
        transposeGeneration &+= 1
        isTransposing = false
        transposeProgress = 0.0
        transposingSongId = nil
        objectWillChange.send()
    }

    func handlePlaybackStateChangeForTransposition(isPlaying: Bool) {
        if isPlaying {
            reprioritizeTransposeCoordinator()
        } else {
            pumpTransposeCoordinator()
        }
    }

    /// Re-evaluates active vs. pending job priorities (and live-stage transport safety),
    /// preempting a lower-priority or disallowed background job at the stem boundary without
    /// breaking external `await` callers.
    func reprioritizeTransposeCoordinator() {
        let isPlaying = (playbackState == .playing)

        if let activeId = activeTransposeJobSongId,
           let activeJob = pendingTransposeJobs[activeId],
           activeTransposeWorkerTask != nil {
            let currentPriority = activeJob.keepInRAM ? transposePriority(for: activeId) : .backgroundDiskPreBake
            activeTransposeWorkerPriority = currentPriority

            // Live-stage safety: immediately suspend Priority 2/3 whenever playing
            if isPlaying && currentPriority >= .windowSong {
                if !activeTransposeWorkerWasPreempted {
                    activeTransposeWorkerWasPreempted = true
                    transposePreemptionCount += 1
                    activeTransposeWorkerTask?.cancel()
                }
                return
            }

            // Preempt if a strictly higher-priority eligible job is waiting
            if let best = selectNextEligibleTransposeJob(isPlaying: isPlaying),
               best.job.songId != activeId,
               best.priority < currentPriority {
                if !activeTransposeWorkerWasPreempted {
                    activeTransposeWorkerWasPreempted = true
                    transposePreemptionCount += 1
                    activeTransposeWorkerTask?.cancel()
                }
                return
            }
            return
        }

        pumpTransposeCoordinator()
    }

    private func selectNextEligibleTransposeJob(isPlaying: Bool) -> (job: PendingTransposeJob, priority: TransposeJobPriority)? {
        let maxAllowed: TransposeJobPriority = isPlaying ? .nextSong : .backgroundDiskPreBake
        var best: (job: PendingTransposeJob, priority: TransposeJobPriority, order: Int)? = nil

        for job in pendingTransposeJobs.values where !job.isCompleted {
            let prio: TransposeJobPriority = job.keepInRAM ? transposePriority(for: job.songId) : .backgroundDiskPreBake
            if prio > maxAllowed { continue }
            let order = setlistOrderIndex(for: job.songId)
            if let currentBest = best {
                if prio < currentBest.priority || (prio == currentBest.priority && order < currentBest.order) {
                    best = (job, prio, order)
                }
            } else {
                best = (job, prio, order)
            }
        }
        return best.map { ($0.job, $0.priority) }
    }

    func pumpTransposeCoordinator() {
        guard activeTransposeWorkerTask == nil else { return }
        let isPlaying = (playbackState == .playing)

        if let next = selectNextEligibleTransposeJob(isPlaying: isPlaying) {
            startCoordinatedTransposeWorker(for: next.job, priority: next.priority, isPlaying: isPlaying)
            return
        }

        // No Priorities 0-2 (or existing Priority 3) jobs eligible right now
        if !isPlaying {
            if enqueueNextBackgroundDiskPreBakeJobIfEligible() {
                return
            }
            if transposePreBakeQuotaPrunePending {
                transposePreBakeQuotaPrunePending = false
                let activeIds = Set(currentSetlist.songs.map(\.id))
                PlaybackFileManager.shared.scheduleTransposedCacheQuotaPrune(activeSetlistSongIds: activeIds)
            }
        }
    }

    // MARK: - Priority 3 Out-of-Window Cloud-Safe Background Pre-Bake

    private func isTrackBackingFileLocallyAvailableWithoutDownload(track: StemTrack) -> URL? {
        let fm = FileManager.default
        let cachedM4a = PlaybackFileManager.shared.cachedStemURL(for: track.id)
        let candidates: [URL?] = [
            Self.resolveLosslessSourceURL(for: track),
            fm.fileExists(atPath: cachedM4a.path) ? cachedM4a : nil,
            track.fileURL,
            track.sourceFileURL
        ]
        for candidate in candidates {
            guard let url = candidate else { continue }
            let target = PlaybackFileManager.unwrappedCloudTargetURL(for: url)
            if target.lastPathComponent.hasPrefix(".") && target.pathExtension.lowercased() == "icloud" {
                continue
            }
            if fm.fileExists(atPath: target.path),
               LibraryBrowserManager.checkIsDownloaded(at: target) {
                return target
            }
        }
        return nil
    }

    @discardableResult
    private func enqueueNextBackgroundDiskPreBakeJobIfEligible() -> Bool {
        guard playbackState != .playing else { return false }
        guard !currentSetlist.songs.isEmpty else { return false }

        // Skip Priority 3 pre-baking when available free space is < 15 GB
        if let freeBytes = ContentAddressedTransposedCache.availableFreeDiskSpaceBytes(
            at: PlaybackFileManager.shared.stemCacheDirectory
        ), freeBytes < ContentAddressedTransposedCache.minFreeDiskSpaceForPreBakeBytes {
            return false
        }

        let canonicalFormat = getCanonicalProcessingFormat()
        let srHz = Int(canonicalFormat.sampleRate.rounded())

        for song in currentSetlist.songs {
            if isSongInProtectedRAMWindow(song.id) { continue }
            guard song.needsAudioTransform else { continue }
            if pendingTransposeJobs[song.id] != nil { continue }

            // Cloud safety guard: never trigger FileProvider downloads or touch cancelled/failed/downloading songs
            if songCloudTransferStates[song.id] != nil { continue }
            if cancelledDownloadSongIds.contains(song.id) { continue }
            if downloadingSongProgress[song.id] != nil { continue }

            let origBPM = song.originalBPM > 0 ? song.originalBPM : song.bpm
            let bpmHundredths = PlaybackFileManager.cacheBPMHundredths(song.bpm)
            let kcSig = song.pitchKeyChangeSignature
            let preBakeSig = PreBakeSignature(
                songId: song.id,
                semitones: song.transposeSemitones,
                preserveVocalFormants: song.preserveVocalFormants,
                bpmHundredths: bpmHundredths,
                keyChangeSignature: kcSig,
                sampleRateHz: srHz
            )
            if backgroundPreBakedSongSignatures.contains(preBakeSig) { continue }

            // Resolve tracks from metadata backup or songBuffersCache without loading PCM into RAM
            let songTracks: [StemTrack] = {
                if let cached = songBuffersCache[song.id], !cached.isEmpty {
                    return cached.map(\.track)
                }
                if let backup = songTrackMetadataBackup[song.id], !backup.isEmpty {
                    return backup
                }
                return []
            }()
            guard !songTracks.isEmpty else { continue }

            let isTempoShifted = abs(song.bpm - origBPM) > 0.005
            let eligibleTracks = songTracks.filter { shouldRenderTransformedTrack($0, for: song, tempoShifted: isTempoShifted) }
            guard !eligibleTracks.isEmpty else { continue }

            // Every eligible stem must already exist locally (zero cloud downloads triggered)
            var items: [TransposeStemSnapshotItem] = []
            items.reserveCapacity(eligibleTracks.count)
            var allLocallyAvailable = true
            for track in eligibleTracks {
                guard let localURL = isTrackBackingFileLocallyAvailableWithoutDownload(track: track) else {
                    allLocallyAvailable = false
                    break
                }
                let losslessURL = Self.resolveLosslessSourceURL(for: track)
                items.append(TransposeStemSnapshotItem(
                    trackId: track.id,
                    isVocal: Self.isVocalTrack(track),
                    isClickOrGuide: Self.isClickOrGuideTrack(track),
                    buffer: nil,
                    losslessURL: losslessURL,
                    trackFileURL: localURL,
                    trackSourceFileURL: track.sourceFileURL
                ))
            }
            guard allLocallyAvailable, !items.isEmpty else { continue }

            let tempoScale = song.bpm / max(20.0, origBPM)
            let ownerIds = ContentAddressedTransposedCache.ownerSongIds(for: song, tracks: songTracks)
            enqueueCoordinatedTransposeJob(
                song: song,
                targetSemitones: song.transposeSemitones,
                preserveVocalFormants: song.preserveVocalFormants,
                targetBPM: song.bpm,
                originalBPM: origBPM,
                tempoScale: tempoScale,
                bpmHundredths: bpmHundredths,
                keyChangeSignature: kcSig,
                hasPitchKeyChanges: song.hasPitchShiftedKeyChanges,
                forceRerender: false,
                keepInRAM: false,
                canonicalFormat: canonicalFormat,
                ownerSongIds: ownerIds,
                stemItems: items
            )
            return true
        }
        return false
    }

    // MARK: - Workstream C: Adaptive P/E-Core Concurrency & Heaviest-Stem-First (LPT) Ordering

    private static let cachedCoreTopology: (pCores: Int, eCores: Int, totalCores: Int) = {
        func readSysctlInt(_ name: String) -> Int {
            var val: Int32 = 0
            var size = MemoryLayout<Int32>.size
            let status = sysctlbyname(name, &val, &size, nil, 0)
            return (status == 0 && val > 0) ? Int(val) : 0
        }
        let p = readSysctlInt("hw.perflevel0.logicalcpu")
        let e = readSysctlInt("hw.perflevel1.logicalcpu")
        let total = max(1, ProcessInfo.processInfo.activeProcessorCount)
        return (p, e, total)
    }()

    static func adaptiveTransposeConcurrency(
        remainingStemCount: Int,
        pCores: Int,
        eCores: Int,
        totalCores: Int,
        physicalRAMGB: UInt64,
        isPlaying: Bool,
        keepInRAM: Bool
    ) -> Int {
        let coreBudget = max(2, totalCores - 2)
        let ramCap = physicalRAMGB <= 8 ? 4 : (physicalRAMGB <= 16 ? 8 : 12)
        let normalConcurrency: Int
        if pCores > 0 && eCores > 0 {
            if remainingStemCount <= 2 * pCores {
                normalConcurrency = max(2, min(ramCap, pCores))
            } else {
                normalConcurrency = max(2, min(ramCap, pCores + max(1, eCores / 2)))
            }
        } else {
            normalConcurrency = max(2, min(ramCap, coreBudget))
        }
        if isPlaying {
            return max(2, coreBudget / 2)
        }
        if !keepInRAM {
            return max(2, min(4, normalConcurrency))
        }
        return normalConcurrency
    }

    static func sortStemItemsHeaviestFirst(
        _ items: [TransposeStemSnapshotItem],
        preserveVocalFormants: Bool,
        targetSemitones: Int
    ) -> [TransposeStemSnapshotItem] {
        func backingFileSizeBytes(_ item: TransposeStemSnapshotItem) -> UInt64 {
            let candidates: [URL?] = [item.trackFileURL, item.losslessURL, item.trackSourceFileURL]
            for candidate in candidates {
                guard let url = candidate else { continue }
                let target = PlaybackFileManager.unwrappedCloudTargetURL(for: url)
                var st = stat()
                if stat(target.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG {
                    return UInt64(max(0, st.st_size))
                }
            }
            return 0
        }

        struct ScoredItem {
            let item: TransposeStemSnapshotItem
            let isVocalFormant: Bool
            let frameCount: Int
            let fileBytes: UInt64
            let originalIndex: Int
        }

        let scored: [ScoredItem] = items.enumerated().map { (idx, item) in
            let vocalFormant = !item.isClickOrGuide && item.isVocal && preserveVocalFormants && targetSemitones != 0
            let frames = Int(item.buffer?.frameLength ?? 0)
            let bytes = backingFileSizeBytes(item)
            return ScoredItem(
                item: item,
                isVocalFormant: vocalFormant,
                frameCount: frames,
                fileBytes: bytes,
                originalIndex: idx
            )
        }

        return scored.sorted { lhs, rhs in
            if lhs.isVocalFormant != rhs.isVocalFormant {
                return lhs.isVocalFormant && !rhs.isVocalFormant
            }
            if lhs.frameCount != rhs.frameCount {
                return lhs.frameCount > rhs.frameCount
            }
            if lhs.fileBytes != rhs.fileBytes {
                return lhs.fileBytes > rhs.fileBytes
            }
            return lhs.originalIndex < rhs.originalIndex
        }.map(\.item)
    }

    // MARK: - Workstream B: Thread-Safe ~20 Hz Throttled Intra-Stem Progress Aggregator

    private final class StemProgressAggregator: @unchecked Sendable {
        private let lock = NSLock()
        private let totalStems: Int
        private let baseCompleted: Int
        private var stemFractions: [UUID: Double] = [:]
        private var lastPublishedProgress: Float = 0.0
        private var lastPublishTime: CFAbsoluteTime = 0.0
        private let publishHandler: @Sendable (Float) -> Void

        init(
            totalStems: Int,
            alreadyCompleted: Int,
            initialProgress: Float,
            publishHandler: @escaping @Sendable (Float) -> Void
        ) {
            self.totalStems = max(1, totalStems)
            self.baseCompleted = max(0, alreadyCompleted)
            self.lastPublishedProgress = max(0.0, min(0.99, initialProgress))
            self.publishHandler = publishHandler
        }

        func update(trackId: UUID, fraction: Double, force: Bool = false) {
            let clamped = min(1.0, max(0.0, fraction))
            var toPublish: Float? = nil
            let now = CFAbsoluteTimeGetCurrent()

            lock.lock()
            let prev = stemFractions[trackId] ?? 0.0
            if clamped > prev || force {
                stemFractions[trackId] = max(prev, clamped)
            }
            let sum = stemFractions.values.reduce(0.0, +)
            let raw = Float((Double(baseCompleted) + sum) / Double(totalStems))
            let capped = min(0.99, max(lastPublishedProgress, raw))
            let dt = now - lastPublishTime
            let delta = capped - lastPublishedProgress
            let hitCeiling = (capped >= 0.99 && lastPublishedProgress < 0.99)
            if capped > lastPublishedProgress && (force || hitCeiling || dt >= 0.050 || delta >= 0.005) {
                lastPublishedProgress = capped
                lastPublishTime = now
                toPublish = capped
            }
            lock.unlock()

            if let prog = toPublish {
                publishHandler(prog)
            }
        }
    }

    // MARK: - Single-Song Coordinated Worker Execution

    private func startCoordinatedTransposeWorker(
        for job: PendingTransposeJob,
        priority: TransposeJobPriority,
        isPlaying: Bool
    ) {
        let workerToken = UUID()
        activeTransposeJobSongId = job.songId
        activeTransposeWorkerToken = workerToken
        activeTransposeWorkerPriority = priority
        activeTransposeWorkerWasPreempted = false

        let targetSongId = job.songId
        let jobToken = job.jobToken
        let activeGeneration = job.generation
        let keepInRAM = job.keepInRAM
        let forceRerender = job.forceRerender
        let canonicalFormat = job.canonicalFormat
        let useCompactInt16 = job.useCompactInt16
        let clampedSemitones = job.targetSemitones
        let newPreserveFormants = job.preserveVocalFormants
        let targetBPM = job.targetBPM
        let origBPM = job.originalBPM
        let tempoScale = job.tempoScale
        let bpmHundredths = job.bpmHundredths
        let keyChangeSig = job.keyChangeSignature
        let hasPitchKeyChanges = job.hasPitchKeyChanges
        let songSnapshotForSegments = job.songSnapshot
        let ownerSongIds = job.ownerSongIds
        let songManifestKey = ContentAddressedTransposedCache.songTransformManifestKey(
            songId: targetSongId,
            sampleRateHz: Int(canonicalFormat.sampleRate.rounded()),
            semitones: clampedSemitones,
            preserveVocalFormants: newPreserveFormants,
            bpm: targetBPM,
            originalBPM: origBPM,
            keyChangeSignature: keyChangeSig
        )

        // Remaining stems not yet completed by a prior preempted pass, ordered heaviest-first (Workstream C)
        let unsortedRemaining = job.stemItems.filter { !job.completedTrackIds.contains($0.trackId) }
        let remainingItems = Self.sortStemItemsHeaviestFirst(
            unsortedRemaining,
            preserveVocalFormants: newPreserveFormants,
            targetSemitones: clampedSemitones
        )
        let totalStems = max(1, job.stemItems.count)
        let alreadyCompletedCount = job.completedTrackIds.count

        // Adaptive Apple Silicon P/E-core concurrency + live-stage/Priority-3 throttling (Workstream C)
        let physicalRAMGB = ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024)
        let topo = Self.cachedCoreTopology
        let workerConcurrency = Self.adaptiveTransposeConcurrency(
            remainingStemCount: remainingItems.count,
            pCores: topo.pCores,
            eCores: topo.eCores,
            totalCores: topo.totalCores,
            physicalRAMGB: physicalRAMGB,
            isPlaying: isPlaying,
            keepInRAM: keepInRAM
        )
        let taskPriority: TaskPriority = (isPlaying || !keepInRAM) ? .utility : .userInitiated

        if keepInRAM {
            refreshTransposingPublishedState()
        }

        let initialProg = job.lastReportedProgress
        let progressAggregator: StemProgressAggregator? = keepInRAM
            ? StemProgressAggregator(
                totalStems: totalStems,
                alreadyCompleted: alreadyCompletedCount,
                initialProgress: initialProg
            ) { [weak self] monoProg in
                Task { @MainActor [weak self] in
                    guard let self = self,
                          let activeJob = self.pendingTransposeJobs[targetSongId],
                          activeJob.jobToken == jobToken else { return }
                    let clampedProg = max(activeJob.lastReportedProgress, monoProg)
                    activeJob.lastReportedProgress = clampedProg
                    self.transposeProgressBySong[targetSongId] = clampedProg
                    if self.activeTransposeJobSongId == targetSongId || self.transposeGeneration == activeGeneration {
                        self.transposingSongId = targetSongId
                        self.transposeProgress = clampedProg
                    }
                    self.objectWillChange.send()
                }
            }
            : nil

        let worker = Task.detached(priority: taskPriority) { [weak self] in
            struct StemResult: @unchecked Sendable {
                let trackId: UUID
                let buffer: AVAudioPCMBuffer?
                let usedLossless: Bool
                let didRunRubberBand: Bool
            }

            @Sendable func processStem(_ item: TransposeStemSnapshotItem) async -> StemResult {
                if Task.isCancelled {
                    return StemResult(trackId: item.trackId, buffer: nil, usedLossless: false, didRunRubberBand: false)
                }

                let pfm = PlaybackFileManager.shared
                let contentCache = pfm.contentTransposedCache
                let capturedEpoch = contentCache.currentWriteEpoch(forSongId: targetSongId)
                let hashSourceURL = pfm.resolvedRenderedSourceURL(
                    trackId: item.trackId,
                    trackFileURL: item.trackFileURL,
                    trackSourceFileURL: item.trackSourceFileURL,
                    ramBuffer: item.buffer,
                    losslessURL: item.losslessURL
                )

                // Obtain input buffer (from RAM for Priorities 0-2, or decoded off-main for Priority 3)
                var inputBuffer: AVAudioPCMBuffer? = item.buffer
                var usedLossless = false

                if let wavURL = item.losslessURL {
                    if let existing = inputBuffer,
                       PlaybackFileManager.canReuseInMemoryLosslessBuffer(existing, for: wavURL, canonicalFormat: canonicalFormat) {
                        usedLossless = true
                    } else {
                        // Defer reading lossless WAV until we know we missed the disk cache!
                        usedLossless = true
                    }
                }

                // Determine inputFrames for exact content-addressed descriptor without needlessly decoding
                var inputFrames = Int(inputBuffer?.frameLength ?? 0)
                if inputFrames <= 100, let fileURL = hashSourceURL {
                    if let audioFile = try? AVAudioFile(forReading: PlaybackFileManager.unwrappedCloudTargetURL(for: fileURL)) {
                        let ratio = canonicalFormat.sampleRate / max(1.0, audioFile.processingFormat.sampleRate)
                        inputFrames = max(1, Int((Double(audioFile.length) * ratio).rounded()))
                    }
                }

                let descriptor: ContentAddressedTransposedCache.StemCacheDescriptor? = {
                    guard let srcURL = hashSourceURL, inputFrames > 100 else { return nil }
                    return pfm.makeContentStemCacheDescriptor(
                        sourceFileURL: srcURL,
                        canonicalFormat: canonicalFormat,
                        inputFrames: inputFrames,
                        semitones: clampedSemitones,
                        isVocal: item.isVocal,
                        isClickOrGuide: item.isClickOrGuide,
                        preserveVocalFormants: newPreserveFormants,
                        tempoScale: tempoScale,
                        hasPitchKeyChanges: hasPitchKeyChanges,
                        keyChangeSignature: keyChangeSig
                    )
                }()

                // 1. Check per-stem content-addressed cache & legacy per-song fallback when !forceRerender
                if !forceRerender {
                    if let desc = descriptor {
                        if !keepInRAM && contentCache.hasCachedStem(forCacheKey: desc.cacheKey) {
                            if contentCache.isWriteEpochValid(capturedEpoch, forSongId: targetSongId) {
                                contentCache.recordOwnership(cacheKey: desc.cacheKey, ownerSongIds: ownerSongIds)
                                contentCache.recordSongTrackMapping(manifestKey: songManifestKey, trackId: item.trackId, cacheKey: desc.cacheKey)
                            }
                            return StemResult(trackId: item.trackId, buffer: nil, usedLossless: usedLossless, didRunRubberBand: false)
                        }
                        if keepInRAM,
                           let cachedBuf = contentCache.loadStem(
                               forCacheKey: desc.cacheKey,
                               canonicalFormat: canonicalFormat,
                               compactInt16: useCompactInt16,
                               ownerSongIds: ownerSongIds
                           ) {
                            if contentCache.isWriteEpochValid(capturedEpoch, forSongId: targetSongId) {
                                contentCache.recordSongTrackMapping(manifestKey: songManifestKey, trackId: item.trackId, cacheKey: desc.cacheKey)
                            }
                            progressAggregator?.update(trackId: item.trackId, fraction: 1.0)
                            return StemResult(trackId: item.trackId, buffer: cachedBuf, usedLossless: usedLossless, didRunRubberBand: false)
                        }
                    }

                    // Legacy fallback check (transposed_rb3*_<songId>_.../<trackId>.{wav,m4a})
                    if keepInRAM,
                       let legacyBuf = pfm.loadLegacyTransposedStemFromDisk(
                           songId: targetSongId,
                           trackId: item.trackId,
                           semitones: clampedSemitones,
                           preserveVocalFormants: newPreserveFormants,
                           bpm: targetBPM,
                           originalBPM: origBPM,
                           keyChangeSignature: keyChangeSig,
                           canonicalFormat: canonicalFormat,
                           compactInt16: useCompactInt16
                       ) {
                        progressAggregator?.update(trackId: item.trackId, fraction: 1.0)
                        return StemResult(trackId: item.trackId, buffer: legacyBuf, usedLossless: usedLossless, didRunRubberBand: false)
                    }
                }

                if Task.isCancelled {
                    return StemResult(trackId: item.trackId, buffer: nil, usedLossless: usedLossless, didRunRubberBand: false)
                }

                // 2. Cache miss -> prepare full-resolution inputBuffer for Rubber Band R3
                if let wavURL = item.losslessURL {
                    if let existing = inputBuffer,
                       PlaybackFileManager.canReuseInMemoryLosslessBuffer(existing, for: wavURL, canonicalFormat: canonicalFormat) {
                        usedLossless = true
                    } else if let rawLossless = try? pfm.readPCMBuffer(from: wavURL) {
                        inputBuffer = PlaybackFileManager.normalizeBuffer(rawLossless, to: canonicalFormat)
                        usedLossless = true
                    }
                } else if inputBuffer == nil || (inputBuffer?.frameLength ?? 0) <= 100 {
                    if let srcURL = hashSourceURL,
                       let raw = try? pfm.readPCMBuffer(from: srcURL) {
                        inputBuffer = PlaybackFileManager.normalizeBuffer(raw, to: canonicalFormat)
                    }
                }

                guard let readyInput = inputBuffer, readyInput.frameLength > 100 else {
                    return StemResult(trackId: item.trackId, buffer: nil, usedLossless: usedLossless, didRunRubberBand: false)
                }

                // Recompute descriptor with exact decoded inputFrames if it wasn't known before decode
                let exactDescriptor: ContentAddressedTransposedCache.StemCacheDescriptor? = {
                    if let existingDesc = descriptor, existingDesc.inputFrames == Int(readyInput.frameLength) {
                        return existingDesc
                    }
                    guard let srcURL = hashSourceURL else { return nil }
                    return pfm.makeContentStemCacheDescriptor(
                        sourceFileURL: srcURL,
                        canonicalFormat: canonicalFormat,
                        inputFrames: Int(readyInput.frameLength),
                        semitones: clampedSemitones,
                        isVocal: item.isVocal,
                        isClickOrGuide: item.isClickOrGuide,
                        preserveVocalFormants: newPreserveFormants,
                        tempoScale: tempoScale,
                        hasPitchKeyChanges: hasPitchKeyChanges,
                        keyChangeSignature: keyChangeSig
                    )
                }()

                // Re-check content cache once exact frame count is known (handles 44.1k->48k rounding differences)
                if !forceRerender, let exactDesc = exactDescriptor, exactDesc.cacheKey != descriptor?.cacheKey {
                    if !keepInRAM && contentCache.hasCachedStem(forCacheKey: exactDesc.cacheKey) {
                        if contentCache.isWriteEpochValid(capturedEpoch, forSongId: targetSongId) {
                            contentCache.recordOwnership(cacheKey: exactDesc.cacheKey, ownerSongIds: ownerSongIds)
                            contentCache.recordSongTrackMapping(manifestKey: songManifestKey, trackId: item.trackId, cacheKey: exactDesc.cacheKey)
                        }
                        return StemResult(trackId: item.trackId, buffer: nil, usedLossless: usedLossless, didRunRubberBand: false)
                    }
                    if keepInRAM,
                       let cachedBuf = contentCache.loadStem(
                           forCacheKey: exactDesc.cacheKey,
                           canonicalFormat: canonicalFormat,
                           compactInt16: useCompactInt16,
                           ownerSongIds: ownerSongIds
                       ) {
                        if contentCache.isWriteEpochValid(capturedEpoch, forSongId: targetSongId) {
                            contentCache.recordSongTrackMapping(manifestKey: songManifestKey, trackId: item.trackId, cacheKey: exactDesc.cacheKey)
                        }
                        progressAggregator?.update(trackId: item.trackId, fraction: 1.0)
                        return StemResult(trackId: item.trackId, buffer: cachedBuf, usedLossless: usedLossless, didRunRubberBand: false)
                    }
                }

                if Task.isCancelled {
                    return StemResult(trackId: item.trackId, buffer: nil, usedLossless: usedLossless, didRunRubberBand: false)
                }

                let trackSemitones = item.isClickOrGuide ? 0.0 : Double(clampedSemitones)
                let compensate = !item.isClickOrGuide && newPreserveFormants && item.isVocal
                let progressCB: ((Double) -> Bool)? = {
                    guard let agg = progressAggregator else {
                        return { _ in !Task.isCancelled }
                    }
                    let tid = item.trackId
                    return { frac in
                        if Task.isCancelled { return false }
                        agg.update(trackId: tid, fraction: frac)
                        return !Task.isCancelled
                    }
                }()

                let shifted: AVAudioPCMBuffer?
                do {
                    if hasPitchKeyChanges && !item.isClickOrGuide {
                        let dur = Double(readyInput.frameLength) / max(1.0, readyInput.format.sampleRate)
                        let segs = songSnapshotForSegments.pitchShiftSemitoneSegments(totalSourceDuration: dur)
                        shifted = try AudioPitchRenderer.renderPiecewisePitchShiftedBuffer(
                            sourceBuffer: readyInput,
                            segments: segs,
                            tonalityLimitHz: item.isVocal ? 10000.0 : 0.0,
                            compensateFormants: compensate,
                            tempoScale: tempoScale,
                            onProgressAndShouldContinue: progressCB
                        )
                    } else {
                        shifted = try AudioPitchRenderer.renderPitchShiftedBuffer(
                            sourceBuffer: readyInput,
                            semitones: trackSemitones,
                            tonalityLimitHz: item.isVocal ? 10000.0 : 0.0,
                            formantSemitones: 0.0,
                            compensateFormants: compensate && clampedSemitones != 0,
                            tempoScale: tempoScale,
                            onProgressAndShouldContinue: progressCB
                        )
                    }
                } catch is CancellationError {
                    return StemResult(trackId: item.trackId, buffer: nil, usedLossless: usedLossless, didRunRubberBand: false)
                } catch {
                    shifted = nil
                }

                guard let renderedFloat = shifted, renderedFloat.frameLength > 100 else {
                    return StemResult(trackId: item.trackId, buffer: nil, usedLossless: usedLossless, didRunRubberBand: true)
                }

                progressAggregator?.update(trackId: item.trackId, fraction: 1.0)

                if !keepInRAM {
                    // Priority 3: persist synchronously so pre-bake jobs only finish once WAVs are on disk,
                    // recording songManifests strictly only when saveStem succeeds.
                    if let exactDesc = exactDescriptor,
                       contentCache.isWriteEpochValid(capturedEpoch, forSongId: targetSongId) {
                        let saved = contentCache.saveStem(
                            buffer: renderedFloat,
                            forCacheKey: exactDesc.cacheKey,
                            ownerSongIds: ownerSongIds,
                            overwrite: forceRerender
                        )
                        if saved && contentCache.isWriteEpochValid(capturedEpoch, forSongId: targetSongId) {
                            contentCache.recordSongTrackMapping(
                                manifestKey: songManifestKey,
                                trackId: item.trackId,
                                cacheKey: exactDesc.cacheKey
                            )
                        }
                    }
                    return StemResult(trackId: item.trackId, buffer: nil, usedLossless: usedLossless, didRunRubberBand: true)
                }

                // Priorities 0-2 (Workstream E): compress for RAM immediately and persist 24-bit WAV
                // via the non-blocking bounded actor disk writer (max 2 in-flight Float32 buffers).
                let ramBuf = useCompactInt16 ? CompactPCMBuffer.compressToCompactInt16(renderedFloat) : renderedFloat
                if let exactDesc = exactDescriptor {
                    await pfm.transposedDiskWriter.enqueueWrite(
                        cache: contentCache,
                        buffer: renderedFloat,
                        cacheKey: exactDesc.cacheKey,
                        manifestKey: songManifestKey,
                        trackId: item.trackId,
                        songId: targetSongId,
                        ownerSongIds: ownerSongIds,
                        overwrite: forceRerender,
                        capturedEpoch: capturedEpoch
                    )
                }
                return StemResult(trackId: item.trackId, buffer: ramBuf, usedLossless: usedLossless, didRunRubberBand: true)
            }

            var batchRendered: [UUID: AVAudioPCMBuffer] = [:]
            var batchCompletedIds = Set<UUID>()
            var batchLosslessCount = 0
            var batchM4aCount = 0
            var batchRubberBandIds = Set<UUID>()

            let cancelledInGroup = await withTaskGroup(of: StemResult.self, returning: Bool.self) { group in
                var nextIdx = 0
                let initialBatch = min(workerConcurrency, remainingItems.count)
                while nextIdx < initialBatch {
                    let item = remainingItems[nextIdx]
                    nextIdx += 1
                    group.addTask { await processStem(item) }
                }

                for await res in group {
                    if res.buffer != nil || (!keepInRAM && (!Task.isCancelled || res.didRunRubberBand)) {
                        batchCompletedIds.insert(res.trackId)
                        if let buf = res.buffer {
                            batchRendered[res.trackId] = buf
                        }
                        if res.usedLossless { batchLosslessCount += 1 } else { batchM4aCount += 1 }
                        if res.didRunRubberBand { batchRubberBandIds.insert(res.trackId) }
                        progressAggregator?.update(trackId: res.trackId, fraction: 1.0)
                    }

                    if Task.isCancelled {
                        group.cancelAll()
                        // Drain already-started stems (aborted quickly via C progress callback)
                        for await tailRes in group {
                            if tailRes.buffer != nil || (!keepInRAM && tailRes.didRunRubberBand) {
                                batchCompletedIds.insert(tailRes.trackId)
                                if let buf = tailRes.buffer {
                                    batchRendered[tailRes.trackId] = buf
                                }
                                if tailRes.usedLossless { batchLosslessCount += 1 } else { batchM4aCount += 1 }
                                if tailRes.didRunRubberBand { batchRubberBandIds.insert(tailRes.trackId) }
                            }
                        }
                        return true
                    }

                    if nextIdx < remainingItems.count {
                        let nextItem = remainingItems[nextIdx]
                        nextIdx += 1
                        group.addTask { await processStem(nextItem) }
                    }
                }
                return Task.isCancelled
            }

            let finishedBatchBuffers = batchRendered
            let finishedCompletedIds = batchCompletedIds
            let finishedLossless = batchLosslessCount
            let finishedM4a = batchM4aCount
            let finishedRBIds = batchRubberBandIds

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                let isCurrentWorker = (self.activeTransposeWorkerToken == workerToken)
                let wasPreempted = isCurrentWorker && self.activeTransposeWorkerWasPreempted

                if isCurrentWorker {
                    self.activeTransposeWorkerTask = nil
                    self.activeTransposeWorkerToken = nil
                    self.activeTransposeJobSongId = nil
                    self.activeTransposeWorkerPriority = nil
                    self.activeTransposeWorkerWasPreempted = false
                }

                guard let job = self.pendingTransposeJobs[targetSongId],
                      job.jobToken == jobToken else {
                    self.pumpTransposeCoordinator()
                    return
                }

                // Merge completed stems (even on preemption so zero work is lost!)
                for (tid, buf) in finishedBatchBuffers {
                    job.completedStems[tid] = buf
                }
                job.completedTrackIds.formUnion(finishedCompletedIds)
                job.completedFromLosslessCount += finishedLossless
                job.completedFromM4aCount += finishedM4a
                job.rubberBandRenderedTrackIds.formUnion(finishedRBIds)

                if cancelledInGroup || Task.isCancelled {
                    if wasPreempted {
                        // Keep job pending and keep external completion handles alive!
                        self.refreshTransposingPublishedState()
                        self.pumpTransposeCoordinator()
                    } else {
                        self.cancelCoordinatedTransposeJob(for: targetSongId)
                    }
                    return
                }

                // Job completed!
                self.lastRenderedRubberBandTrackIdsBySong[targetSongId] = job.rubberBandRenderedTrackIds
                self.pendingTransposeJobs.removeValue(forKey: targetSongId)
                self.transposeTaskTokensBySong.removeValue(forKey: targetSongId)
                self.transposeTasksBySong.removeValue(forKey: targetSongId)

                if !keepInRAM {
                    let srHz = Int(canonicalFormat.sampleRate.rounded())
                    self.backgroundPreBakedSongSignatures.insert(PreBakeSignature(
                        songId: targetSongId,
                        semitones: clampedSemitones,
                        preserveVocalFormants: newPreserveFormants,
                        bpmHundredths: bpmHundredths,
                        keyChangeSignature: keyChangeSig,
                        sampleRateHz: srHz
                    ))
                    self.transposePreBakeQuotaPrunePending = true
                    job.resolveAllContinuations()
                    self.pumpTransposeCoordinator()
                    return
                }

                let finalRendered = job.completedStems
                let finalSourceLabel: String = {
                    if job.completedFromLosslessCount > 0 && job.completedFromM4aCount == 0 { return "WAV" }
                    if job.completedFromLosslessCount > 0 && job.completedFromM4aCount > 0 { return "WAV + M4A" }
                    return "M4A"
                }()
                let isValidRenderedSet = !finalRendered.isEmpty && finalRendered.values.allSatisfy { $0.frameLength > 100 }
                let songIdx = self.currentSetlist.songs.firstIndex(where: { $0.id == targetSongId }) ?? -1

                self.lastTransposeSourceBySong[targetSongId] = finalSourceLabel
                if isValidRenderedSet {
                    self.songTransposedBuffersCache[targetSongId] = (
                        clampedSemitones,
                        newPreserveFormants,
                        bpmHundredths,
                        keyChangeSig,
                        finalRendered
                    )
                    if songIdx >= 0 {
                        self.applyTransformedBuffers(finalRendered, forSongId: targetSongId, atIndex: songIdx, bpmChanged: false)
                    }
                } else {
                    self.songTransposedBuffersCache.removeValue(forKey: targetSongId)
                }

                self.transposeProgressBySong[targetSongId] = 1.0
                if self.transposeGeneration == activeGeneration || self.transposingSongId == targetSongId {
                    self.transposeProgress = 1.0
                }
                self.objectWillChange.send()

                // Resolve logical waiters immediately (no 350ms bounce/play delay!)
                job.resolveAllContinuations()

                let shouldTriggerPendingPlayNow = (
                    targetSongId == self.currentSong.id &&
                    self.pendingPlayAfterHydration &&
                    !self.isCurrentSongHydrating &&
                    !self.isCurrentSongDownloading
                )
                if shouldTriggerPendingPlayNow {
                    self.transposeProgressBySong.removeValue(forKey: targetSongId)
                    self.refreshTransposingPublishedState()
                    let queuedSection = self.pendingPlaySectionAfterHydration
                    let skipAnnounce = self.pendingPlaySkipAnnouncement
                    self.pendingPlayAfterHydration = false
                    self.pendingPlaySectionAfterHydration = nil
                    self.pendingPlaySkipAnnouncement = false
                    if let sec = queuedSection {
                        self.playSection(sec)
                    } else {
                        self.play(skipSongAnnouncement: skipAnnounce)
                    }
                }

                // Immediately pump next song in priority queue (zero 350ms inter-song idle gap)
                self.pumpTransposeCoordinator()

                // Brief visual 100% hold before clearing progress bar entry (when not immediately playing)
                if !shouldTriggerPendingPlayNow {
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        guard let self = self else { return }
                        guard self.pendingTransposeJobs[targetSongId] == nil else { return }
                        self.transposeProgressBySong.removeValue(forKey: targetSongId)
                        self.refreshTransposingPublishedState()
                        if targetSongId == self.currentSong.id &&
                           self.pendingPlayAfterHydration &&
                           !self.isCurrentSongHydrating &&
                           !self.isCurrentSongTransposing &&
                           !self.isCurrentSongDownloading {
                            let queuedSection = self.pendingPlaySectionAfterHydration
                            let skipAnnounce = self.pendingPlaySkipAnnouncement
                            self.pendingPlayAfterHydration = false
                            self.pendingPlaySectionAfterHydration = nil
                            self.pendingPlaySkipAnnouncement = false
                            if let sec = queuedSection {
                                self.playSection(sec)
                            } else {
                                self.play(skipSongAnnouncement: skipAnnounce)
                            }
                        }
                    }
                }
            }
        }

        activeTransposeWorkerTask = worker
    }

    func refreshTransposingPublishedState() {
        isTransposing = !transposeProgressBySong.isEmpty
        if let activeId = activeTransposeJobSongId, let prog = transposeProgressBySong[activeId] {
            transposingSongId = activeId
            transposeProgress = prog
        } else if let firstKey = transposeProgressBySong.keys.first {
            transposingSongId = firstKey
            transposeProgress = transposeProgressBySong[firstKey] ?? 0.0
        } else {
            transposingSongId = nil
            transposeProgress = 0.0
        }
        objectWillChange.send()
    }
}
