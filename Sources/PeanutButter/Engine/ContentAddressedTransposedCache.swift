import Foundation
import AVFoundation
import CryptoKit
import Darwin

/// Content-addressed per-stem transposed/time-stretched WAV cache stored inside
/// `StemCache/content_transposed/` (deliberately NOT prefixed with `transposed_` so legacy
/// `transposed_*` directory scanners never misclassify it).
///
/// Maintains a thread-safe, persistent reference index (`index.json`) tracking:
/// 1. Memoized file SHA-256 fingerprints keyed by `(standardizedPath, fileSize, mtimeNs, inode)`.
/// 2. Owner song UUIDs per cache key (`cacheKey -> Set<UUID>`), updated on BOTH writes AND hits
///    so shared stems reused by Local Songs/Setlists are never deleted when a Cloud Setlist is evicted.
public final class ContentAddressedTransposedCache: @unchecked Sendable {

    public static let directoryName = "content_transposed"
    public static let indexFileName = "index.json"
    public static let engineVersion = "rb3_v4"
    public static let defaultMaxTransposedCacheBytes: Int64 = 20 * 1024 * 1024 * 1024 // 20 GB
    public static let minFreeDiskSpaceForPreBakeBytes: Int64 = 15 * 1024 * 1024 * 1024 // 15 GB

    public struct FileStatKey: Codable, Hashable, Sendable {
        public let standardizedPath: String
        public let fileSize: UInt64
        public let mtimeNanoseconds: Int64
        public let inode: UInt64

        public init(standardizedPath: String, fileSize: UInt64, mtimeNanoseconds: Int64, inode: UInt64) {
            self.standardizedPath = standardizedPath
            self.fileSize = fileSize
            self.mtimeNanoseconds = mtimeNanoseconds
            self.inode = inode
        }

        var encodedKey: String {
            "\(standardizedPath)|\(fileSize)|\(mtimeNanoseconds)|\(inode)"
        }
    }

    public struct StemCacheDescriptor: Hashable, Sendable {
        public let stemSHA256: String
        public let canonicalSampleRate: Int
        public let effectiveSemitones: Int
        public let effectiveFormant: Bool
        public let inputFrames: Int
        public let outputFrames: Int
        public let tempoScale: Double
        public let keyChangeSignature: String

        public init(
            stemSHA256: String,
            canonicalSampleRate: Int,
            effectiveSemitones: Int,
            effectiveFormant: Bool,
            inputFrames: Int,
            outputFrames: Int,
            tempoScale: Double,
            keyChangeSignature: String
        ) {
            self.stemSHA256 = stemSHA256
            self.canonicalSampleRate = canonicalSampleRate
            self.effectiveSemitones = effectiveSemitones
            self.effectiveFormant = effectiveFormant
            self.inputFrames = inputFrames
            self.outputFrames = outputFrames
            self.tempoScale = tempoScale
            self.keyChangeSignature = keyChangeSignature
        }

        /// Deterministic filename-safe cache key incorporating every DSP parameter affecting the stem.
        public var cacheKey: String {
            let quantizedTempo = String(format: "%.9f", tempoScale)
            let raw = [
                ContentAddressedTransposedCache.engineVersion,
                stemSHA256,
                "sr\(canonicalSampleRate)",
                "st\(effectiveSemitones)",
                effectiveFormant ? "vf1" : "vf0",
                "in\(inputFrames)",
                "out\(outputFrames)",
                "ts\(quantizedTempo)",
                "kc\(keyChangeSignature)"
            ].joined(separator: "|")
            let digest = SHA256.hash(data: Data(raw.utf8))
            let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
            return "rb3v4_\(hex)"
        }
    }

    private struct PersistedIndex: Codable {
        var version: Int = 1
        var fileHashes: [String: String] = [:]            // FileStatKey.encodedKey -> sha256Hex
        var ownership: [String: [String]] = [:]           // cacheKey -> sorted owner UUID strings
        var songManifests: [String: [String: String]] = [:] // songTransformKey -> [trackIdString: cacheKey]

        init(
            version: Int = 1,
            fileHashes: [String: String] = [:],
            ownership: [String: [String]] = [:],
            songManifests: [String: [String: String]] = [:]
        ) {
            self.version = version
            self.fileHashes = fileHashes
            self.ownership = ownership
            self.songManifests = songManifests
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            self.fileHashes = try c.decodeIfPresent([String: String].self, forKey: .fileHashes) ?? [:]
            self.ownership = try c.decodeIfPresent([String: [String]].self, forKey: .ownership) ?? [:]
            self.songManifests = try c.decodeIfPresent([String: [String: String]].self, forKey: .songManifests) ?? [:]
        }
    }

    public let stemCacheDirectory: URL
    public let cacheDirectory: URL
    private let indexURL: URL

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.peanutbutter.contentTransposedCache.io", qos: .utility)
    private var fileHashes: [String: String] = [:]
    private var ownership: [String: Set<UUID>] = [:]
    private var songManifests: [String: [String: String]] = [:]
    private var globalInvalidationEpoch: UInt64 = 0
    private var songInvalidationEpochs: [UUID: UInt64] = [:]
    private var indexLoaded = false
    private var indexDirty = false
    private var persistWorkItem: DispatchWorkItem?

    public init(stemCacheDirectory: URL) {
        self.stemCacheDirectory = stemCacheDirectory
        self.cacheDirectory = stemCacheDirectory.appendingPathComponent(Self.directoryName, isDirectory: true)
        self.indexURL = self.cacheDirectory.appendingPathComponent(Self.indexFileName)
    }

    // MARK: - Owner Song ID Helpers

    /// Collects all song ownership UUIDs matching `performRemoveSetlistFromDevice`
    /// (`song.id`, `song.sourceSongId`, and any `cloudstems/<uuid>/...` owner IDs).
    public static func ownerSongIds(for song: Song, tracks: [StemTrack] = []) -> Set<UUID> {
        var ids: Set<UUID> = [song.id]
        if let srcId = song.sourceSongId {
            ids.insert(srcId)
        }
        for track in tracks {
            for candidate in [track.fileURL, track.sourceFileURL].compactMap({ $0 }) {
                if let parsed = parseCloudStemsOwnerUUID(from: candidate.path) {
                    ids.insert(parsed)
                }
            }
        }
        for url in song.stemURLs {
            if let parsed = parseCloudStemsOwnerUUID(from: url.path) {
                ids.insert(parsed)
            }
        }
        return ids
    }

    public static func ownerSongIds(for entry: SongPackageMetadata) -> Set<UUID> {
        var ids: Set<UUID> = [entry.id]
        if let srcId = entry.sourceSongId {
            ids.insert(srcId)
        }
        for t in entry.tracks where t.relativeAudioPath.hasPrefix("cloudstems/") {
            let comps = t.relativeAudioPath.split(separator: "/")
            if comps.count >= 3, let parsed = UUID(uuidString: String(comps[1])) {
                ids.insert(parsed)
            }
        }
        return ids
    }

    private static func parseCloudStemsOwnerUUID(from path: String) -> UUID? {
        if let range = path.range(of: "/Stems/") {
            let tail = path[range.upperBound...]
            let comps = tail.split(separator: "/")
            if let first = comps.first {
                let raw = String(first)
                let cleaned = raw.hasSuffix(".pbstems") ? String(raw.dropLast(".pbstems".count)) : raw
                if let uuid = UUID(uuidString: cleaned) {
                    return uuid
                }
            }
        }
        if let range = path.range(of: "cloudstems/") {
            let tail = path[range.upperBound...]
            let comps = tail.split(separator: "/")
            if let first = comps.first, let uuid = UUID(uuidString: String(first)) {
                return uuid
            }
        }
        return nil
    }

    // MARK: - Stat & Off-Main Memoized SHA-256 Fingerprinting

    public static func statKey(forFileAt url: URL) -> FileStatKey? {
        let targetURL = PlaybackFileManager.unwrappedCloudTargetURL(for: url).standardizedFileURL
        var st = stat()
        guard stat(targetURL.path, &st) == 0 else { return nil }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        let mtimeNs = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        return FileStatKey(
            standardizedPath: targetURL.path,
            fileSize: UInt64(max(0, st.st_size)),
            mtimeNanoseconds: mtimeNs,
            inode: UInt64(st.st_ino)
        )
    }

    /// Pure O(1) lock lookup of an already-memoized SHA-256 hash. Never reads file bytes.
    /// Safe to call anywhere without blocking.
    public func memoizedSHA256HexIfPresent(forFileAt url: URL) -> String? {
        guard let key = Self.statKey(forFileAt: url) else { return nil }
        lock.lock()
        ensureIndexLoadedLocked()
        let hit = fileHashes[key.encodedKey]
        lock.unlock()
        return hit
    }

    /// Computes (or retrieves memoized) full-file `CryptoKit.SHA256` hex digest.
    /// Must be called off `@MainActor` (streams file in 256 KB chunks).
    public func sha256Hex(forFileAt url: URL) -> String? {
        guard let key = Self.statKey(forFileAt: url) else { return nil }
        let encoded = key.encodedKey

        lock.lock()
        ensureIndexLoadedLocked()
        if let cached = fileHashes[encoded] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let targetURL = URL(fileURLWithPath: key.standardizedPath)
        guard let handle = try? FileHandle(forReadingFrom: targetURL) else {
            return nil
        }
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 256 * 1024
        while true {
            let chunk: Data? = autoreleasepool {
                try? handle.read(upToCount: chunkSize)
            }
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        let digest = hasher.finalize()
        let hex = digest.map { String(format: "%02x", $0) }.joined()

        lock.lock()
        ensureIndexLoadedLocked()
        // Keep memo table bounded to prevent unbounded growth across years of use
        if fileHashes.count > 20_000 {
            fileHashes.removeAll(keepingCapacity: true)
        }
        fileHashes[encoded] = hex
        markDirtyAndSchedulePersistLocked()
        lock.unlock()
        return hex
    }

    // MARK: - Per-Stem Cache Operations

    public func wavURL(forCacheKey cacheKey: String) -> URL {
        cacheDirectory.appendingPathComponent("\(cacheKey).wav")
    }

    public func hasCachedStem(forCacheKey cacheKey: String) -> Bool {
        let url = wavURL(forCacheKey: cacheKey)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64 else {
            return false
        }
        return size > 8192
    }

    /// Loads a cached per-stem WAV if present and valid, recording `ownerSongIds` on cache hit
    /// and performing a 24h-throttled True-LRU modification date touch.
    public func loadStem(
        forCacheKey cacheKey: String,
        canonicalFormat: AVAudioFormat,
        compactInt16: Bool,
        ownerSongIds: Set<UUID>
    ) -> AVAudioPCMBuffer? {
        let url = wavURL(forCacheKey: cacheKey)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }

        guard let raw = try? PlaybackFileManager.shared.readPCMBuffer(from: url), raw.frameLength > 100 else {
            try? fm.removeItem(at: url)
            lock.lock()
            ensureIndexLoadedLocked()
            let removedOwner = (ownership.removeValue(forKey: cacheKey) != nil)
            let removedManifest = pruneManifestsLocked(removedCacheKeys: [cacheKey])
            if removedOwner || removedManifest {
                markDirtyAndSchedulePersistLocked()
            }
            lock.unlock()
            return nil
        }

        // Record ownership on cache HIT (Safeguard #2)
        if !ownerSongIds.isEmpty {
            recordOwnership(cacheKey: cacheKey, ownerSongIds: ownerSongIds)
        }

        // 24h-throttled True-LRU mtime touch
        let now = Date()
        let mtime = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if mtime == nil || now.timeIntervalSince(mtime!) >= 86_400.0 {
            try? fm.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        }

        return PlaybackFileManager.normalizeBuffer(raw, to: canonicalFormat, compactInt16: compactInt16)
    }

    public struct WriteEpoch: Equatable, Sendable {
        public let global: UInt64
        public let song: UInt64

        public init(global: UInt64, song: UInt64) {
            self.global = global
            self.song = song
        }
    }

    public func currentWriteEpoch(forSongId songId: UUID) -> WriteEpoch {
        lock.lock()
        let epoch = WriteEpoch(
            global: globalInvalidationEpoch,
            song: songInvalidationEpochs[songId] ?? 0
        )
        lock.unlock()
        return epoch
    }

    public func isWriteEpochValid(_ epoch: WriteEpoch, forSongId songId: UUID) -> Bool {
        lock.lock()
        let valid = (globalInvalidationEpoch == epoch.global) &&
                    ((songInvalidationEpochs[songId] ?? 0) == epoch.song)
        lock.unlock()
        return valid
    }

    /// Writes a rendered per-stem 24-bit WAV atomically into `content_transposed/` and records
    /// `ownerSongIds` into the persistent reference index.
    /// Returns `true` both when a new atomic write succeeds AND when `!overwrite` finds an
    /// already-valid WAV (`> 8192` bytes) on disk; returns `false` only on invalid buffer or error.
    @discardableResult
    public func saveStem(
        buffer: AVAudioPCMBuffer,
        forCacheKey cacheKey: String,
        ownerSongIds: Set<UUID>,
        overwrite: Bool = false
    ) -> Bool {
        guard buffer.frameLength > 100 else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let targetURL = wavURL(forCacheKey: cacheKey)

        if !overwrite && fm.fileExists(atPath: targetURL.path) {
            let existingSize = (try? fm.attributesOfItem(atPath: targetURL.path)[.size] as? Int64) ?? 0
            if existingSize > 8192 {
                if !ownerSongIds.isEmpty {
                    recordOwnership(cacheKey: cacheKey, ownerSongIds: ownerSongIds)
                }
                return true
            }
        }

        let tmpURL = cacheDirectory.appendingPathComponent("tmp_\(UUID().uuidString).wav")
        defer { try? fm.removeItem(at: tmpURL) }
        do {
            try PlaybackFileManager.shared.writeWAVBuffer(buffer, to: tmpURL)
            if fm.fileExists(atPath: targetURL.path) {
                _ = try fm.replaceItemAt(targetURL, withItemAt: tmpURL)
            } else {
                try fm.moveItem(at: tmpURL, to: targetURL)
            }
            if !ownerSongIds.isEmpty {
                recordOwnership(cacheKey: cacheKey, ownerSongIds: ownerSongIds)
            }
            return true
        } catch {
            return false
        }
    }

    public func recordOwnership(cacheKey: String, ownerSongIds: Set<UUID>) {
        guard !ownerSongIds.isEmpty else { return }
        lock.lock()
        ensureIndexLoadedLocked()
        var existing = ownership[cacheKey] ?? Set<UUID>()
        let beforeCount = existing.count
        existing.formUnion(ownerSongIds)
        if existing.count != beforeCount || ownership[cacheKey] == nil {
            ownership[cacheKey] = existing
            markDirtyAndSchedulePersistLocked()
        }
        lock.unlock()
    }

    public func owners(forCacheKey cacheKey: String) -> Set<UUID> {
        lock.lock()
        ensureIndexLoadedLocked()
        let result = ownership[cacheKey] ?? []
        lock.unlock()
        return result
    }

    // MARK: - O(1) Song-Transform Manifest (Zero Synchronous Hashing on @MainActor)

    public static func songTransformManifestKey(
        songId: UUID,
        sampleRateHz: Int,
        semitones: Int,
        preserveVocalFormants: Bool,
        bpm: Double?,
        originalBPM: Double?,
        keyChangeSignature: String
    ) -> String {
        let tempoChanged: Bool = {
            guard let bpm = bpm, let orig = originalBPM else { return false }
            return abs(bpm - orig) > 0.005
        }()
        let bpmTag = (tempoChanged && bpm != nil)
            ? "bpm\(PlaybackFileManager.cacheBPMHundredths(bpm!))"
            : "bpmOrig"
        let vfTag = preserveVocalFormants ? "vf1" : "vf0"
        return "\(songId.uuidString)|sr\(sampleRateHz)|st\(semitones)|\(vfTag)|\(bpmTag)|kc\(keyChangeSignature)"
    }

    public func recordSongTrackMapping(manifestKey: String, trackId: UUID, cacheKey: String) {
        let tidStr = trackId.uuidString
        lock.lock()
        ensureIndexLoadedLocked()
        if songManifests[manifestKey]?[tidStr] != cacheKey {
            var map = songManifests[manifestKey] ?? [:]
            map[tidStr] = cacheKey
            songManifests[manifestKey] = map
            markDirtyAndSchedulePersistLocked()
        }
        lock.unlock()
    }

    public func resolveManifestTrackCacheKeys(manifestKey: String, trackIds: [UUID]) -> [UUID: String]? {
        guard !trackIds.isEmpty else { return nil }
        lock.lock()
        ensureIndexLoadedLocked()
        guard let map = songManifests[manifestKey] else {
            lock.unlock()
            return nil
        }
        var resolved: [UUID: String] = [:]
        resolved.reserveCapacity(trackIds.count)
        for tid in trackIds {
            guard let cacheKey = map[tid.uuidString] else {
                lock.unlock()
                return nil
            }
            resolved[tid] = cacheKey
        }
        lock.unlock()
        return resolved
    }

    /// Pure O(1) manifest + `stat()` check requiring zero file hashing; safe on `@MainActor`.
    public func hasManifestStemsOnDisk(manifestKey: String, trackIds: [UUID]) -> Bool {
        guard let resolved = resolveManifestTrackCacheKeys(manifestKey: manifestKey, trackIds: trackIds) else {
            return false
        }
        for tid in trackIds {
            guard let key = resolved[tid], hasCachedStem(forCacheKey: key) else {
                return false
            }
        }
        return true
    }

    /// Loads all requested stems in parallel from `content_transposed/` via the O(1) song-transform
    /// manifest, recording ownership and performing a 24h-throttled True-LRU touch on every hit.
    public func loadManifestStems(
        manifestKey: String,
        trackIds: [UUID],
        canonicalFormat: AVAudioFormat,
        compactInt16: Bool,
        ownerSongIds: Set<UUID>,
        isCancelled: (() -> Bool)? = nil
    ) -> [UUID: AVAudioPCMBuffer]? {
        if isCancelled?() == true { return nil }
        guard let resolved = resolveManifestTrackCacheKeys(manifestKey: manifestKey, trackIds: trackIds) else {
            return nil
        }
        let count = trackIds.count
        var orderedKeys: [String] = []
        orderedKeys.reserveCapacity(count)
        for tid in trackIds {
            if isCancelled?() == true { return nil }
            guard let key = resolved[tid], hasCachedStem(forCacheKey: key) else {
                return nil
            }
            orderedKeys.append(key)
        }

        let box = UnsafeMutableBufferPointer<AVAudioPCMBuffer?>.allocate(capacity: count)
        box.initialize(repeating: nil)
        defer {
            box.deinitialize()
            box.deallocate()
        }
        DispatchQueue.concurrentPerform(iterations: count) { idx in
            if isCancelled?() == true { return }
            let key = orderedKeys[idx]
            box[idx] = self.loadStem(
                forCacheKey: key,
                canonicalFormat: canonicalFormat,
                compactInt16: compactInt16,
                ownerSongIds: ownerSongIds
            )
        }
        if isCancelled?() == true { return nil }
        var result: [UUID: AVAudioPCMBuffer] = [:]
        result.reserveCapacity(count)
        for idx in 0..<count {
            guard let buf = box[idx] else { return nil }
            result[trackIds[idx]] = buf
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - Ownership Detachment & Eviction (Cloud Overhaul Integration)

    /// Detaches `songIds` from the reference index and deletes any content-addressed WAV files
    /// that no longer have any remaining owner (or any owner in `protectedOwners`).
    @discardableResult
    public func detachOwners(
        _ songIds: Set<UUID>,
        protectedOwners: Set<UUID> = [],
        deleteUnreferenced: Bool = true
    ) -> Int {
        guard !songIds.isEmpty else { return 0 }
        let detachable = songIds.subtracting(protectedOwners)
        guard !detachable.isEmpty else { return 0 }

        var keysToDelete: [String] = []
        lock.lock()
        ensureIndexLoadedLocked()
        for id in detachable {
            songInvalidationEpochs[id, default: 0] &+= 1
        }
        var changed = false
        for (key, var owners) in ownership {
            let before = owners.count
            owners.subtract(detachable)
            if owners.count != before {
                changed = true
                if owners.isEmpty {
                    ownership.removeValue(forKey: key)
                    if deleteUnreferenced {
                        keysToDelete.append(key)
                    }
                } else {
                    ownership[key] = owners
                }
            }
        }
        if pruneManifestsLocked(detachedSongIds: detachable, removedCacheKeys: Set(keysToDelete)) {
            changed = true
        }
        if changed {
            persistIndexLocked()
        }
        lock.unlock()

        let fm = FileManager.default
        var removed = 0
        for key in keysToDelete {
            let url = wavURL(forCacheKey: key)
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
                removed += 1
            }
        }
        return removed
    }

    /// Removes all owner references NOT in `protectedSongIds` and deletes every content-addressed
    /// WAV file that has no remaining protected owner (used by `pruneCloudOnlyDeviceCaches`).
    @discardableResult
    public func pruneUnprotectedEntries(protectedSongIds: Set<UUID>) -> Int {
        let fm = FileManager.default
        var filesToDelete: [URL] = []

        lock.lock()
        ensureIndexLoadedLocked()
        var changed = false
        var protectedKeys = Set<String>()
        for (key, owners) in ownership {
            let kept = owners.intersection(protectedSongIds)
            if kept.isEmpty {
                ownership.removeValue(forKey: key)
                changed = true
            } else {
                if kept.count != owners.count {
                    ownership[key] = kept
                    changed = true
                }
                protectedKeys.insert(key)
            }
        }
        if pruneManifestsLocked(allowedSongIds: protectedSongIds, allowedCacheKeys: protectedKeys) {
            changed = true
        }
        if changed {
            globalInvalidationEpoch &+= 1
            persistIndexLocked()
        }
        lock.unlock()

        if let items = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for item in items {
                let name = item.lastPathComponent
                if name == Self.indexFileName { continue }
                if name.hasPrefix("tmp_") {
                    filesToDelete.append(item)
                    continue
                }
                if item.pathExtension.lowercased() == "wav" {
                    let key = item.deletingPathExtension().lastPathComponent
                    if !protectedKeys.contains(key) {
                        filesToDelete.append(item)
                    }
                }
            }
        }

        var removed = 0
        for url in filesToDelete {
            if (try? fm.removeItem(at: url)) != nil {
                removed += 1
            }
        }
        return removed
    }

    // MARK: - Unified 30-Day Cloud LRU + 20 GB Disk Quota Sweep

    /// Sweeps both legacy `transposed_*` folders and `content_transposed/*.wav` under one policy:
    /// 1. Removes cloud-only entries untouched for `> maxAgeDays` (strictly exempting Local + Active).
    /// 2. If total transposed WAV size exceeds `maxTotalBytes` (default 20 GB), evicts oldest
    ///    non-active entries with strict priority: cloud-only first, then non-active local entries.
    ///    Never evicts anything belonging to `activeSetlistSongIds`.
    @discardableResult
    public func pruneUnifiedTransposedCaches(
        localProtectedSongIds: Set<UUID>,
        activeSetlistSongIds: Set<UUID>,
        maxAgeDays: Double = 30.0,
        maxTotalBytes: Int64 = ContentAddressedTransposedCache.defaultMaxTransposedCacheBytes,
        now: Date = Date()
    ) -> Int {
        let fm = FileManager.default
        let maxAgeSeconds = max(0.0, maxAgeDays * 86_400.0)
        let localAndActive = localProtectedSongIds.union(activeSetlistSongIds)
        let localSongIdStrings = localProtectedSongIds.map(\.uuidString)
        let activeSongIdStrings = activeSetlistSongIds.map(\.uuidString)

        struct Candidate {
            let url: URL
            let contentCacheKey: String? // non-nil for content_transposed/*.wav
            let sizeBytes: Int64
            let mtime: Date
            let isActive: Bool
            let isLocalProtected: Bool
        }

        var candidates: [Candidate] = []

        // 1. Scan legacy `transposed_*` directories inside stemCacheDirectory
        if let rootItems = try? fm.contentsOfDirectory(
            at: stemCacheDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for itemURL in rootItems {
                let name = itemURL.lastPathComponent
                guard name.hasPrefix("transposed_") else { continue }
                let vals = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                guard vals?.isDirectory == true else { continue }
                let isActive = activeSongIdStrings.contains { name.localizedCaseInsensitiveContains($0) }
                let isLocal = localSongIdStrings.contains { name.localizedCaseInsensitiveContains($0) }
                let mtime = vals?.contentModificationDate ?? Date.distantPast
                let dirBytes = Self.directorySizeBytes(at: itemURL)
                candidates.append(Candidate(
                    url: itemURL,
                    contentCacheKey: nil,
                    sizeBytes: dirBytes,
                    mtime: mtime,
                    isActive: isActive,
                    isLocalProtected: isLocal
                ))
            }
        }

        // 2. Scan content-addressed WAV files inside stemCacheDirectory/content_transposed/
        lock.lock()
        ensureIndexLoadedLocked()
        let ownershipSnapshot = ownership
        lock.unlock()

        if let contentItems = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for itemURL in contentItems {
                let name = itemURL.lastPathComponent
                if name == Self.indexFileName { continue }
                if name.hasPrefix("tmp_") {
                    try? fm.removeItem(at: itemURL)
                    continue
                }
                guard itemURL.pathExtension.lowercased() == "wav" else { continue }
                let key = itemURL.deletingPathExtension().lastPathComponent
                let vals = try? itemURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let sizeBytes = Int64(vals?.fileSize ?? 0)
                let mtime = vals?.contentModificationDate ?? Date.distantPast
                let owners = ownershipSnapshot[key] ?? []
                let isActive = !owners.isDisjoint(with: activeSetlistSongIds)
                let isLocal = !owners.isDisjoint(with: localProtectedSongIds)
                candidates.append(Candidate(
                    url: itemURL,
                    contentCacheKey: key,
                    sizeBytes: sizeBytes,
                    mtime: mtime,
                    isActive: isActive,
                    isLocalProtected: isLocal
                ))
            }
        }

        var removedCount = 0
        var removedKeys: [String] = []
        var survivors: [Candidate] = []
        survivors.reserveCapacity(candidates.count)

        // Pass A: 30-day cloud-only True-LRU sweep (exempts Local + Active)
        for cand in candidates {
            let isExemptFromAgeSweep = cand.isActive || cand.isLocalProtected
            if !isExemptFromAgeSweep && now.timeIntervalSince(cand.mtime) > maxAgeSeconds {
                if (try? fm.removeItem(at: cand.url)) != nil {
                    removedCount += 1
                    if let key = cand.contentCacheKey {
                        removedKeys.append(key)
                    }
                    continue
                }
            }
            survivors.append(cand)
        }

        // Pass B: Global disk cap (default 20 GB), never evicting activeSetlistSongIds,
        // evicting cloud-only entries before local-library entries.
        var totalBytes: Int64 = survivors.reduce(0) { $0 + $1.sizeBytes }
        if maxTotalBytes >= 0 && totalBytes > maxTotalBytes {
            let evictable = survivors
                .filter { !$0.isActive }
                .sorted { lhs, rhs in
                    // Cloud-only (isLocalProtected == false) evicted strictly before local-library entries
                    if lhs.isLocalProtected != rhs.isLocalProtected {
                        return !lhs.isLocalProtected
                    }
                    return lhs.mtime < rhs.mtime
                }
            for cand in evictable {
                if totalBytes <= maxTotalBytes { break }
                if (try? fm.removeItem(at: cand.url)) != nil {
                    totalBytes -= cand.sizeBytes
                    removedCount += 1
                    if let key = cand.contentCacheKey {
                        removedKeys.append(key)
                    }
                }
            }
        }

        // Clean up index entries for deleted or vanished WAV files
        if !removedKeys.isEmpty || !ownershipSnapshot.isEmpty {
            lock.lock()
            ensureIndexLoadedLocked()
            var changed = false
            for key in removedKeys {
                if ownership.removeValue(forKey: key) != nil {
                    changed = true
                }
            }
            var vanishedKeys = Set<String>(removedKeys)
            for key in Array(ownership.keys) {
                if !fm.fileExists(atPath: wavURL(forCacheKey: key).path) {
                    ownership.removeValue(forKey: key)
                    vanishedKeys.insert(key)
                    changed = true
                }
            }
            if pruneManifestsLocked(removedCacheKeys: vanishedKeys) {
                changed = true
            }
            if changed {
                globalInvalidationEpoch &+= 1
                persistIndexLocked()
            }
            lock.unlock()
        }

        _ = localAndActive
        return removedCount
    }

    public func flushIndexSynchronously() {
        lock.lock()
        ensureIndexLoadedLocked()
        persistWorkItem?.cancel()
        persistWorkItem = nil
        if indexDirty {
            persistIndexLocked()
        }
        lock.unlock()
    }

    public static func availableFreeDiskSpaceBytes(at url: URL) -> Int64? {
        if let vals = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let important = vals.volumeAvailableCapacityForImportantUsage {
            return important
        }
        if let vals = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let cap = vals.volumeAvailableCapacity {
            return Int64(cap)
        }
        return nil
    }

    // MARK: - Index Persistence Helpers (Lock Held)

    private static func directorySizeBytes(at dirURL: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dirURL,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if vals?.isRegularFile == true {
                total += Int64(vals?.fileSize ?? 0)
            }
        }
        return total
    }

    private func ensureIndexLoadedLocked() {
        guard !indexLoaded else { return }
        indexLoaded = true
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode(PersistedIndex.self, from: data) else {
            return
        }
        fileHashes = decoded.fileHashes
        var map: [String: Set<UUID>] = [:]
        map.reserveCapacity(decoded.ownership.count)
        for (key, uuidStrings) in decoded.ownership {
            let uuids = Set(uuidStrings.compactMap { UUID(uuidString: $0) })
            if !uuids.isEmpty {
                map[key] = uuids
            }
        }
        ownership = map
        songManifests = decoded.songManifests
    }

    @discardableResult
    private func pruneManifestsLocked(
        detachedSongIds: Set<UUID> = [],
        removedCacheKeys: Set<String> = [],
        allowedSongIds: Set<UUID>? = nil,
        allowedCacheKeys: Set<String>? = nil
    ) -> Bool {
        guard !songManifests.isEmpty else { return false }
        let detachedPrefixes = detachedSongIds.map { "\($0.uuidString)|" }
        let allowedPrefixes = allowedSongIds.map { Set($0.map(\.uuidString)) }
        var changed = false

        for key in Array(songManifests.keys) {
            if !detachedPrefixes.isEmpty && detachedPrefixes.contains(where: { key.hasPrefix($0) }) {
                songManifests.removeValue(forKey: key)
                changed = true
                continue
            }
            if let allowed = allowedPrefixes {
                let songIdPart = key.split(separator: "|", maxSplits: 1).first.map(String.init) ?? ""
                if !allowed.contains(songIdPart) {
                    songManifests.removeValue(forKey: key)
                    changed = true
                    continue
                }
            }
            if !removedCacheKeys.isEmpty || allowedCacheKeys != nil {
                guard var trackMap = songManifests[key] else { continue }
                let before = trackMap.count
                trackMap = trackMap.filter { (_, cacheKey) in
                    if removedCacheKeys.contains(cacheKey) { return false }
                    if let allowed = allowedCacheKeys, !allowed.contains(cacheKey) { return false }
                    return true
                }
                if trackMap.count != before {
                    changed = true
                    if trackMap.isEmpty {
                        songManifests.removeValue(forKey: key)
                    } else {
                        songManifests[key] = trackMap
                    }
                }
            }
        }
        return changed
    }

    private func markDirtyAndSchedulePersistLocked() {
        indexDirty = true
        persistWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            if self.indexDirty {
                self.persistIndexLocked()
            }
            self.persistWorkItem = nil
            self.lock.unlock()
        }
        persistWorkItem = work
        ioQueue.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func persistIndexLocked() {
        let fm = FileManager.default
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        var encodedOwnership: [String: [String]] = [:]
        encodedOwnership.reserveCapacity(ownership.count)
        for (key, owners) in ownership where !owners.isEmpty {
            encodedOwnership[key] = owners.map(\.uuidString).sorted()
        }
        let payload = PersistedIndex(
            version: 1,
            fileHashes: fileHashes,
            ownership: encodedOwnership,
            songManifests: songManifests
        )
        let tmpURL = cacheDirectory.appendingPathComponent("tmp_index_\(UUID().uuidString).json")
        defer { try? fm.removeItem(at: tmpURL) }
        do {
            let data = try JSONEncoder().encode(payload)
            try data.write(to: tmpURL, options: .atomic)
            if fm.fileExists(atPath: indexURL.path) {
                _ = try? fm.replaceItemAt(indexURL, withItemAt: tmpURL)
            } else {
                try fm.moveItem(at: tmpURL, to: indexURL)
            }
            indexDirty = false
        } catch {
            // Keep indexDirty = true for next attempt
        }
    }
}

/// Non-blocking bounded async disk writer for transposed 24-bit WAV persistence (Workstream E).
/// Caps in-flight uncompressed `Float32` buffers at `maxInFlight` (default 2) using a Swift `actor`
/// permit gate (zero `DispatchSemaphore.wait()` on Swift's cooperative pool), executes blocking
/// `AVAudioFile` I/O on a dedicated utility `DispatchQueue`, and guards every write and manifest
/// registration with `ContentAddressedTransposedCache.WriteEpoch`.
actor BoundedTransposedDiskWriter {

    private struct SendableBufferBox: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
    }

    private let maxInFlight: Int
    private var activeCount: Int = 0
    private var permitWaiters: [CheckedContinuation<Void, Never>] = []
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private let diskIOQueue = DispatchQueue(
        label: "com.peanutbutter.transposedDiskWriter.io",
        qos: .utility,
        attributes: .concurrent
    )

    init(maxInFlight: Int = 2) {
        self.maxInFlight = max(1, maxInFlight)
    }

    private func acquirePermit() async {
        if activeCount < maxInFlight {
            activeCount += 1
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            permitWaiters.append(cont)
        }
    }

    private func releasePermit() {
        if !permitWaiters.isEmpty {
            let next = permitWaiters.removeFirst()
            next.resume()
        } else {
            activeCount = max(0, activeCount - 1)
        }
    }

    private func finishWrite(id: UUID) {
        activeTasks.removeValue(forKey: id)
        releasePermit()
    }

    func enqueueWrite(
        cache: ContentAddressedTransposedCache,
        buffer: AVAudioPCMBuffer,
        cacheKey: String,
        manifestKey: String,
        trackId: UUID,
        songId: UUID,
        ownerSongIds: Set<UUID>,
        overwrite: Bool,
        capturedEpoch: ContentAddressedTransposedCache.WriteEpoch
    ) async {
        await acquirePermit()
        let taskId = UUID()
        let bufBox = SendableBufferBox(buffer: buffer)
        let queue = self.diskIOQueue
        let task = Task {
            let saved: Bool = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                queue.async {
                    guard cache.isWriteEpochValid(capturedEpoch, forSongId: songId) else {
                        cont.resume(returning: false)
                        return
                    }
                    let ok = cache.saveStem(
                        buffer: bufBox.buffer,
                        forCacheKey: cacheKey,
                        ownerSongIds: ownerSongIds,
                        overwrite: overwrite
                    )
                    cont.resume(returning: ok)
                }
            }
            if saved && cache.isWriteEpochValid(capturedEpoch, forSongId: songId) {
                cache.recordSongTrackMapping(
                    manifestKey: manifestKey,
                    trackId: trackId,
                    cacheKey: cacheKey
                )
            }
            self.finishWrite(id: taskId)
        }
        activeTasks[taskId] = task
    }

    func flushAll(cache: ContentAddressedTransposedCache) async {
        while !activeTasks.isEmpty {
            let snapshot = Array(activeTasks.values)
            for task in snapshot {
                await task.value
            }
        }
        cache.flushIndexSynchronously()
    }
}
