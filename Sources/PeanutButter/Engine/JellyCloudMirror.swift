import Foundation
import JellyChartKit

// MARK: - <BYOC>/Jelly/index.json Models

public struct JellyCloudIndex: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var updatedAt: Date
    public var setlists: [JellyCloudSetlistIndexEntry]
    public var charts: [JellyCloudChartIndexEntry]

    public init(
        schemaVersion: Int = 1,
        updatedAt: Date = Date(),
        setlists: [JellyCloudSetlistIndexEntry] = [],
        charts: [JellyCloudChartIndexEntry] = []
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.setlists = setlists
        self.charts = charts
    }
}

public struct JellyCloudSetlistIndexEntry: Codable, Sendable, Equatable {
    public var setlistId: UUID
    public var setlistName: String
    public var songCount: Int
    public var chartedSongCount: Int
    public var updatedAt: Date
    public var scheduledDate: Date?
    public var fileName: String

    public init(
        setlistId: UUID,
        setlistName: String,
        songCount: Int,
        chartedSongCount: Int,
        updatedAt: Date,
        scheduledDate: Date? = nil,
        fileName: String
    ) {
        self.setlistId = setlistId
        self.setlistName = setlistName
        self.songCount = songCount
        self.chartedSongCount = chartedSongCount
        self.updatedAt = updatedAt
        self.scheduledDate = scheduledDate
        self.fileName = fileName
    }
}

public struct JellyCloudChartIndexEntry: Codable, Sendable, Equatable {
    public var songId: UUID
    public var sourceSongId: UUID?
    public var title: String
    public var artist: String
    public var baseKey: String
    public var bpm: Double
    public var timeSignatureNumerator: Int
    public var timeSignatureDenominator: Int
    public var hasPdf: Bool
    public var revisionHash: String
    public var updatedAt: Date
    public var variantIds: [UUID]?

    public init(
        songId: UUID,
        sourceSongId: UUID? = nil,
        title: String,
        artist: String,
        baseKey: String,
        bpm: Double,
        timeSignatureNumerator: Int,
        timeSignatureDenominator: Int,
        hasPdf: Bool,
        revisionHash: String,
        updatedAt: Date,
        variantIds: [UUID]? = nil
    ) {
        self.songId = songId
        self.sourceSongId = sourceSongId
        self.title = title
        self.artist = artist
        self.baseKey = baseKey
        self.bpm = bpm
        self.timeSignatureNumerator = timeSignatureNumerator
        self.timeSignatureDenominator = timeSignatureDenominator
        self.hasPdf = hasPdf
        self.revisionHash = revisionHash
        self.updatedAt = updatedAt
        self.variantIds = variantIds
    }
}

public struct JellyCloudChartVariantsManifest: Codable, Sendable, Equatable {
    public var chartsUpdatedAt: Date
    public var variants: [SongChartVariantMetadata]

    public init(chartsUpdatedAt: Date, variants: [SongChartVariantMetadata]) {
        self.chartsUpdatedAt = chartsUpdatedAt
        self.variants = variants
    }
}

public struct JellyCloudBackfillResult: Sendable, Equatable {
    public let setlistCount: Int
    public let chartCount: Int
    public let skippedOfflineCount: Int

    public init(setlistCount: Int, chartCount: Int, skippedOfflineCount: Int) {
        self.setlistCount = setlistCount
        self.chartCount = chartCount
        self.skippedOfflineCount = skippedOfflineCount
    }
}

// MARK: - JellyCloudMirror

/// Mirrors lightweight, stem-free `.jellyset`, `.jellychart`, `.pdf`, and `index.json` files
/// into `<BYOC>/Jelly/` so Jelly clients can browse upcoming sets & charts without touching `Stems/`.
public final class JellyCloudMirror: @unchecked Sendable {
    public static let shared = JellyCloudMirror()

    private static let queueKey = DispatchSpecificKey<Void>()
    private let queue = DispatchQueue(label: "com.peanutbutter.jelly-cloud-mirror", qos: .utility)

    private init() {
        queue.setSpecific(key: Self.queueKey, value: ())
    }

    private func performOnQueue<T>(_ work: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: Self.queueKey) != nil {
            return try work()
        }
        return try queue.sync {
            try work()
        }
    }

    // MARK: - Async Fire-and-Forget Entrypoints (Never fail PeanutButter saves)

    public func mirrorSetlistAsync(_ setlist: Setlist, cloudRoot: URL) {
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                try self.mirrorSetlistSync(setlist, cloudRoot: cloudRoot)
            } catch {
                PeanutButterLog.storage.warning("Jelly cloud mirror failed for setlist '\(setlist.name, privacy: .public)': \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public func mirrorSongAsync(_ song: Song, cloudRoot: URL) {
        guard !song.resolvedChartVariants.isEmpty || song.chart != nil else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                try self.mirrorSongSync(song, cloudRoot: cloudRoot)
            } catch {
                PeanutButterLog.storage.warning("Jelly cloud mirror failed for song '\(song.title, privacy: .public)': \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public func removeSetlistAsync(setlistId: UUID?, setlistName: String? = nil, cloudRoot: URL) {
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                try self.removeSetlistSync(setlistId: setlistId, setlistName: setlistName, cloudRoot: cloudRoot)
            } catch {
                PeanutButterLog.storage.warning("Jelly cloud mirror removal failed for setlist \(setlistId?.uuidString ?? setlistName ?? "unknown", privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public func removeSongAsync(songId: UUID, variantIds: [UUID] = [], cloudRoot: URL) {
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                try self.removeSongSync(songId: songId, variantIds: variantIds, cloudRoot: cloudRoot)
            } catch {
                PeanutButterLog.storage.warning("Jelly cloud mirror removal failed for song \(songId.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Synchronous Mirroring Operations

    public func mirrorSetlistSync(_ setlist: Setlist, cloudRoot: URL) throws {
        try performOnQueue {
            try withSecurityScopedAccess(to: cloudRoot) {
                let dirs = try ensureJellyDirectories(at: cloudRoot)
                let previousVariantIdsBySong = loadExistingVariantIdsBySong(at: dirs.jellyRoot)
                try writeSetlistBundle(setlist, in: dirs.setlists)

                var overrides: [UUID: JellyCloudChartIndexEntry] = [:]
                let now = Date()
                for song in setlist.songs {
                    if let entry = try writeChartFilesIfNeeded(
                        for: song,
                        chartsDir: dirs.charts,
                        previousVariantIds: previousVariantIdsBySong[song.id] ?? [],
                        updatedAt: song.chartsUpdatedAt ?? now
                    ) {
                        overrides[song.id] = entry
                    }
                }
                try rebuildIndex(
                    at: dirs.jellyRoot,
                    chartMetadataOverrides: overrides,
                    setlistScheduledDateOverrides: [setlist.id: setlist.scheduledDate ?? setlist.date]
                )
            }
        }
    }

    public func mirrorSongSync(_ song: Song, cloudRoot: URL) throws {
        guard !song.resolvedChartVariants.isEmpty || song.chart != nil else { return }
        try performOnQueue {
            try withSecurityScopedAccess(to: cloudRoot) {
                let dirs = try ensureJellyDirectories(at: cloudRoot)
                let previousVariantIdsBySong = loadExistingVariantIdsBySong(at: dirs.jellyRoot)
                var overrides: [UUID: JellyCloudChartIndexEntry] = [:]
                let now = Date()
                if let entry = try writeChartFilesIfNeeded(
                    for: song,
                    chartsDir: dirs.charts,
                    previousVariantIds: previousVariantIdsBySong[song.id] ?? [],
                    updatedAt: song.chartsUpdatedAt ?? now
                ) {
                    overrides[song.id] = entry
                }
                try propagateSongChartsToMirroredSetlists(for: song, in: dirs.setlists)
                try rebuildIndex(at: dirs.jellyRoot, chartMetadataOverrides: overrides)
            }
        }
    }

    public func removeSetlistSync(setlistId: UUID?, setlistName: String? = nil, cloudRoot: URL) throws {
        try performOnQueue {
            try withSecurityScopedAccess(to: cloudRoot) {
                let dirs = try ensureJellyDirectories(at: cloudRoot)
                let fm = FileManager.default
                let decoder = makeDecoder()
                let trimmedName = setlistName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let sanitizedMirrorName = trimmedName.flatMap { $0.isEmpty ? nil : Self.sanitizedSetlistBaseName(from: $0) }
                var candidatePracticeNames = Set<String>()
                if let name = trimmedName, !name.isEmpty {
                    candidatePracticeNames.insert(LibraryBrowserManager.sanitizedPackageFilename(name, ext: "jellypractice").lowercased())
                    candidatePracticeNames.insert("\(Self.sanitizedSetlistBaseName(from: name)).jellypractice".lowercased())
                }

                if let files = try? fm.contentsOfDirectory(
                    at: dirs.setlists,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) {
                    for url in files where url.pathExtension.lowercased() == "jellyset" {
                        let stem = url.deletingPathExtension().lastPathComponent
                        let decodedBundle: JellySetlistBundle? = {
                            guard let data = try? Data(contentsOf: url) else { return nil }
                            return try? decoder.decode(JellySetlistBundle.self, from: data)
                        }()
                        let matchesById: Bool = {
                            guard let sid = setlistId else { return false }
                            if stem.caseInsensitiveCompare(sid.uuidString) == .orderedSame { return true }
                            return decodedBundle?.setlistId == sid
                        }()
                        let matchesByNameFallback: Bool = {
                            guard setlistId == nil, let targetName = trimmedName, !targetName.isEmpty else { return false }
                            if let san = sanitizedMirrorName, stem.caseInsensitiveCompare(san) == .orderedSame {
                                return true
                            }
                            if stem.caseInsensitiveCompare(targetName) == .orderedSame {
                                return true
                            }
                            if let bundleName = decodedBundle?.setlistName.trimmingCharacters(in: .whitespacesAndNewlines),
                               bundleName.caseInsensitiveCompare(targetName) == .orderedSame {
                                return true
                            }
                            return false
                        }()
                        if matchesById || matchesByNameFallback {
                            if let bundleName = decodedBundle?.setlistName.trimmingCharacters(in: .whitespacesAndNewlines),
                               !bundleName.isEmpty {
                                candidatePracticeNames.insert(LibraryBrowserManager.sanitizedPackageFilename(bundleName, ext: "jellypractice").lowercased())
                                candidatePracticeNames.insert("\(Self.sanitizedSetlistBaseName(from: bundleName)).jellypractice".lowercased())
                            }
                            try? fm.removeItem(at: url)
                        }
                    }
                }

                let practiceDir = dirs.jellyRoot.appendingPathComponent("Practice", isDirectory: true)
                if !candidatePracticeNames.isEmpty,
                   let practiceFiles = try? fm.contentsOfDirectory(
                       at: practiceDir,
                       includingPropertiesForKeys: nil,
                       options: [.skipsHiddenFiles]
                   ) {
                    for url in practiceFiles where url.pathExtension.lowercased() == "jellypractice" {
                        if candidatePracticeNames.contains(url.lastPathComponent.lowercased()) {
                            try? fm.removeItem(at: url)
                        }
                    }
                }

                try rebuildIndex(at: dirs.jellyRoot)
            }
        }
    }

    public func removeSongSync(songId: UUID, variantIds: [UUID] = [], cloudRoot: URL) throws {
        try performOnQueue {
            try withSecurityScopedAccess(to: cloudRoot) {
                let dirs = try ensureJellyDirectories(at: cloudRoot)
                let fm = FileManager.default
                var idsToDelete = Set(variantIds)
                let indexURL = dirs.jellyRoot.appendingPathComponent("index.json")
                if let existingData = try? Data(contentsOf: indexURL),
                   let existingIndex = try? makeDecoder().decode(JellyCloudIndex.self, from: existingData),
                   let entry = existingIndex.charts.first(where: { $0.songId == songId }) {
                    for vId in entry.variantIds ?? [] {
                        idsToDelete.insert(vId)
                    }
                }
                idsToDelete.insert(songId)
                for id in idsToDelete {
                    for ext in ["jellychart", "pdf", "musicxml", "variants.json"] {
                        let file = dirs.charts.appendingPathComponent("\(id.uuidString).\(ext)")
                        if fm.fileExists(atPath: file.path) {
                            try fm.removeItem(at: file)
                        }
                    }
                }
                try rebuildIndex(at: dirs.jellyRoot)
            }
        }
    }

    /// Scans existing `<cloudRoot>/Setlists/` and `<cloudRoot>/Songs/` metadata (never touching `Stems/`)
    /// and populates `<cloudRoot>/Jelly/` + `index.json`.
    public func backfillCloudLibrarySync(cloudRoot: URL) throws -> JellyCloudBackfillResult {
        try performOnQueue {
            try withSecurityScopedAccess(to: cloudRoot) {
                let fm = FileManager.default
                let dirs = try ensureJellyDirectories(at: cloudRoot)
                let previousVariantIdsBySong = loadExistingVariantIdsBySong(at: dirs.jellyRoot)
                let setlistsDir = cloudRoot.appendingPathComponent("Setlists", isDirectory: true)
                let songsDir = cloudRoot.appendingPathComponent("Songs", isDirectory: true)

                var overrides: [UUID: JellyCloudChartIndexEntry] = [:]
                var setlistScheduledDates: [UUID: Date] = [:]
                var mirroredSetlists = 0
                var skippedOffline = 0
                let now = Date()

                if fm.fileExists(atPath: setlistsDir.path),
                   let items = try? fm.contentsOfDirectory(at: setlistsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                    for url in items where url.pathExtension.lowercased() == "pbsession" {
                        guard let loadedSetlist = readSessionLightweightWithVariants(at: url) else {
                            skippedOffline += 1
                            continue
                        }
                        try writeSetlistBundle(loadedSetlist, in: dirs.setlists)
                        setlistScheduledDates[loadedSetlist.id] = loadedSetlist.scheduledDate ?? loadedSetlist.date
                        mirroredSetlists += 1

                        for song in loadedSetlist.songs {
                            if let entry = try writeChartFilesIfNeeded(
                                for: song,
                                chartsDir: dirs.charts,
                                previousVariantIds: previousVariantIdsBySong[song.id] ?? [],
                                updatedAt: now
                            ) {
                                overrides[song.id] = entry
                            }
                        }
                    }
                }

                if fm.fileExists(atPath: songsDir.path),
                   let items = try? fm.contentsOfDirectory(at: songsDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                    for url in items {
                        let ext = url.pathExtension.lowercased()
                        guard ext == "pbsong" || ext == "multitrack" else { continue }
                        guard let song = readSongLightweightWithVariants(at: url) else {
                            skippedOffline += 1
                            continue
                        }
                        if let entry = try writeChartFilesIfNeeded(
                            for: song,
                            chartsDir: dirs.charts,
                            previousVariantIds: previousVariantIdsBySong[song.id] ?? [],
                            updatedAt: now
                        ) {
                            overrides[song.id] = entry
                        }
                    }
                }

                let index = try rebuildIndex(
                    at: dirs.jellyRoot,
                    chartMetadataOverrides: overrides,
                    setlistScheduledDateOverrides: setlistScheduledDates
                )
                return JellyCloudBackfillResult(
                    setlistCount: index.setlists.count > 0 ? mirroredSetlists : 0,
                    chartCount: index.charts.count,
                    skippedOfflineCount: skippedOffline
                )
            }
        }
    }

    // MARK: - Internal Helpers

    private func withSecurityScopedAccess<T>(to root: URL, _ work: () throws -> T) rethrows -> T {
        let accessed = root.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                root.stopAccessingSecurityScopedResource()
            }
        }
        return try work()
    }

    private func ensureJellyDirectories(at cloudRoot: URL) throws -> (jellyRoot: URL, setlists: URL, charts: URL) {
        let fm = FileManager.default
        let jellyRoot = cloudRoot.appendingPathComponent("Jelly", isDirectory: true)
        let setlists = jellyRoot.appendingPathComponent("Setlists", isDirectory: true)
        let charts = jellyRoot.appendingPathComponent("Charts", isDirectory: true)
        try fm.createDirectory(at: jellyRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: setlists, withIntermediateDirectories: true)
        try fm.createDirectory(at: charts, withIntermediateDirectories: true)
        return (jellyRoot, setlists, charts)
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    internal static func sanitizedSetlistBaseName(from rawName: String) -> String {
        let illegal: Set<Character> = ["/", "\\", ":", "?", "%", "*", "|", "\"", "<", ">"]
        let mapped = String(rawName.map { ch -> Character in
            if illegal.contains(ch) || ch.isNewline || ch.unicodeScalars.contains(where: { $0.value < 0x20 }) {
                return "-"
            }
            return ch
        })
        let trimChars = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        var cleaned = mapped.trimmingCharacters(in: trimChars)
        if cleaned.count > 80 {
            cleaned = String(cleaned.prefix(80)).trimmingCharacters(in: trimChars)
        }
        return cleaned.isEmpty ? "Setlist" : cleaned
    }

    private func resolveSetlistFileURL(
        for setlist: Setlist,
        in setlistsDir: URL
    ) -> (targetURL: URL, staleURLsToRemove: [URL]) {
        let fm = FileManager.default
        let decoder = makeDecoder()
        let baseName = Self.sanitizedSetlistBaseName(from: setlist.name)

        var ownerByLowerName: [String: UUID] = [:]
        var existingOwnedURLs: [URL] = []

        if let files = try? fm.contentsOfDirectory(
            at: setlistsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for url in files where url.pathExtension.lowercased() == "jellyset" {
                let stem = url.deletingPathExtension().lastPathComponent
                let lowerName = url.lastPathComponent.lowercased()
                if let data = try? Data(contentsOf: url),
                   let bundle = try? decoder.decode(JellySetlistBundle.self, from: data) {
                    ownerByLowerName[lowerName] = bundle.setlistId
                    if bundle.setlistId == setlist.id {
                        existingOwnedURLs.append(url)
                    }
                } else if stem.caseInsensitiveCompare(setlist.id.uuidString) == .orderedSame {
                    existingOwnedURLs.append(url)
                }
            }
        }

        var chosenFileName = "\(baseName).jellyset"
        var suffix = 2
        while let ownerId = ownerByLowerName[chosenFileName.lowercased()], ownerId != setlist.id {
            chosenFileName = "\(baseName) (\(suffix)).jellyset"
            suffix += 1
        }

        let targetURL = setlistsDir.appendingPathComponent(chosenFileName)
        let staleURLs = existingOwnedURLs.filter { $0.lastPathComponent != chosenFileName }
        return (targetURL, staleURLs)
    }

    private func writeSetlistBundle(_ setlist: Setlist, in setlistsDir: URL) throws {
        let fm = FileManager.default
        let (targetURL, staleURLs) = resolveSetlistFileURL(for: setlist, in: setlistsDir)
        for staleURL in staleURLs where fm.fileExists(atPath: staleURL.path) {
            try? fm.removeItem(at: staleURL)
        }
        let bundleData = try PlaybackFileManager.shared.encodeJellySetlistBundleData(setlist: setlist)
        try writeDataIfChanged(bundleData, to: targetURL)
    }

    private func propagateSongChartsToMirroredSetlists(for song: Song, in setlistsDir: URL) throws {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: setlistsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let decoder = makeDecoder()
        let encoder = makeEncoder()
        let trimmedTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let variants = song.resolvedChartVariants
        let defaultVariant = variants.first(where: { $0.isDefault }) ?? variants.first
        var defaultChart = defaultVariant?.chart ?? song.chart
        defaultChart?.refreshRevisionHash()

        let defaultHasPdf = ((defaultVariant?.pdfData ?? song.chartPdfData) != nil && defaultChart?.sourceFormat == .pdf)
        var newVariantCharts: [String: SongChart] = [:]
        var newVariantMusicXml: [String: String] = [:]
        var newVariantSummaries: [ChartVariantSummary] = []
        for variant in variants {
            var chartCopy = variant.chart
            chartCopy.refreshRevisionHash()
            newVariantCharts[variant.id.uuidString] = chartCopy
            let hasPdf = (variant.pdfData != nil && chartCopy.sourceFormat == .pdf)
            let hasMusicXml = (variant.musicXmlData != nil && chartCopy.sourceFormat == .musicXml)
            if hasMusicXml, let xmlData = variant.musicXmlData, let xmlString = String(data: xmlData, encoding: .utf8) {
                newVariantMusicXml[variant.id.uuidString] = xmlString
            }
            newVariantSummaries.append(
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

        for url in files where url.pathExtension.lowercased() == "jellyset" {
            guard let data = try? Data(contentsOf: url),
                  let bundle = try? decoder.decode(JellySetlistBundle.self, from: data) else {
                continue
            }

            var updatedSongs = bundle.songs
            var updatedCharts = bundle.charts
            var updatedVariantCharts = bundle.variantCharts ?? [:]
            var updatedVariantMusicXml = bundle.variantMusicXml ?? [:]
            var didModify = false

            for idx in updatedSongs.indices {
                let summary = updatedSongs[idx]
                let matchesBySourceOrId: Bool = {
                    if let src = song.sourceSongId,
                       (summary.sourceSongId == src || summary.songId == src) {
                        return true
                    }
                    if summary.songId == song.id || summary.sourceSongId == song.id {
                        return true
                    }
                    if !trimmedTitle.isEmpty,
                       summary.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmedTitle) == .orderedSame {
                        return true
                    }
                    return false
                }()
                guard matchesBySourceOrId else { continue }

                for oldVariant in summary.chartVariants {
                    updatedVariantCharts.removeValue(forKey: oldVariant.id.uuidString)
                    updatedVariantMusicXml.removeValue(forKey: oldVariant.id.uuidString)
                }
                if let defChart = defaultChart {
                    updatedCharts[summary.songId.uuidString] = defChart
                } else {
                    updatedCharts.removeValue(forKey: summary.songId.uuidString)
                }
                for (vId, vChart) in newVariantCharts {
                    updatedVariantCharts[vId] = vChart
                }
                for (vId, vXml) in newVariantMusicXml {
                    updatedVariantMusicXml[vId] = vXml
                }

                updatedSongs[idx] = ChartSetlistSongSummary(
                    songId: summary.songId,
                    sourceSongId: summary.sourceSongId,
                    title: summary.title,
                    artist: summary.artist,
                    bpm: summary.bpm,
                    originalKey: summary.originalKey,
                    effectiveKey: summary.effectiveKey,
                    transposeSemitones: summary.transposeSemitones,
                    timeSignatureNumerator: summary.timeSignatureNumerator,
                    timeSignatureDenominator: summary.timeSignatureDenominator,
                    sections: summary.sections,
                    directionalCues: summary.directionalCues,
                    chartRevisionHash: defaultChart?.revisionHash,
                    hasPdf: defaultHasPdf,
                    skipInCharts: summary.skipInCharts,
                    transitionType: summary.transitionType,
                    transitionStartTime: summary.transitionStartTime,
                    chartVariants: newVariantSummaries
                )
                didModify = true
            }

            if didModify {
                let patched = JellySetlistBundle(
                    schemaVersion: bundle.schemaVersion,
                    setlistId: bundle.setlistId,
                    setlistName: bundle.setlistName,
                    exportedAt: Date(),
                    songs: updatedSongs,
                    charts: updatedCharts,
                    variantCharts: updatedVariantCharts.isEmpty ? nil : updatedVariantCharts,
                    variantMusicXml: updatedVariantMusicXml.isEmpty ? nil : updatedVariantMusicXml
                )
                try writeDataIfChanged(try encoder.encode(patched), to: url)
            }
        }
    }

    private func loadExistingVariantIdsBySong(at jellyRoot: URL) -> [UUID: [UUID]] {
        let indexURL = jellyRoot.appendingPathComponent("index.json")
        guard let existingData = try? Data(contentsOf: indexURL),
              let existingIndex = try? makeDecoder().decode(JellyCloudIndex.self, from: existingData) else {
            return [:]
        }
        var map: [UUID: [UUID]] = [:]
        for entry in existingIndex.charts {
            if let vIds = entry.variantIds, !vIds.isEmpty {
                map[entry.songId] = vIds
            }
        }
        return map
    }

    private func writeDataIfChanged(_ data: Data, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path),
           let existing = try? Data(contentsOf: url),
           existing == data {
            return
        }
        try PlaybackFileManager.shared.coordinatedWriteData(data, to: url)
    }

    private func writeChartFilesIfNeeded(
        for song: Song,
        chartsDir: URL,
        previousVariantIds: [UUID] = [],
        updatedAt: Date
    ) throws -> JellyCloudChartIndexEntry? {
        let variants = song.resolvedChartVariants
        let defaultVariant = variants.first(where: { $0.isDefault }) ?? variants.first
        guard var defaultChart = defaultVariant?.chart ?? song.chart else { return nil }
        defaultChart.refreshRevisionHash()

        let fm = FileManager.default
        let currentVariantIdSet = Set(variants.map(\.id))
        for oldVariantId in previousVariantIds where oldVariantId != song.id && !currentVariantIdSet.contains(oldVariantId) {
            for ext in ["jellychart", "pdf", "musicxml"] {
                let staleFile = chartsDir.appendingPathComponent("\(oldVariantId.uuidString).\(ext)")
                if fm.fileExists(atPath: staleFile.path) {
                    try? fm.removeItem(at: staleFile)
                }
            }
        }

        let encoder = makeEncoder()

        // 1. Write v1-compatible song-level files (<songId>.jellychart / .pdf / .musicxml)
        let chartURL = chartsDir.appendingPathComponent("\(song.id.uuidString).jellychart")
        try writeDataIfChanged(try encoder.encode(defaultChart), to: chartURL)

        let defaultPdfData = defaultVariant?.pdfData ?? song.chartPdfData
        let pdfURL = chartsDir.appendingPathComponent("\(song.id.uuidString).pdf")
        let hasPdf = (defaultPdfData != nil && defaultChart.sourceFormat == .pdf)
        if hasPdf, let pdfData = defaultPdfData {
            try writeDataIfChanged(pdfData, to: pdfURL)
        } else if FileManager.default.fileExists(atPath: pdfURL.path) {
            try? FileManager.default.removeItem(at: pdfURL)
        }

        let defaultXmlURL = chartsDir.appendingPathComponent("\(song.id.uuidString).musicxml")
        if defaultChart.sourceFormat == .musicXml, let xmlData = defaultVariant?.musicXmlData {
            try writeDataIfChanged(xmlData, to: defaultXmlURL)
        } else if FileManager.default.fileExists(atPath: defaultXmlURL.path) {
            try? FileManager.default.removeItem(at: defaultXmlURL)
        }

        let effectiveUpdatedAt = max(song.chartsUpdatedAt ?? updatedAt, updatedAt)
        var variantMetas: [SongChartVariantMetadata] = []

        // 2. Write per-variant sidecar files (<variantId>.jellychart / .pdf / .musicxml)
        for variant in variants {
            var vChart = variant.chart
            vChart.refreshRevisionHash()
            let vChartURL = chartsDir.appendingPathComponent("\(variant.id.uuidString).jellychart")
            try writeDataIfChanged(try encoder.encode(vChart), to: vChartURL)

            let vPdfURL = chartsDir.appendingPathComponent("\(variant.id.uuidString).pdf")
            let vHasPdf = (vChart.sourceFormat == .pdf && variant.pdfData != nil)
            if vHasPdf, let vPdf = variant.pdfData {
                try writeDataIfChanged(vPdf, to: vPdfURL)
            } else if FileManager.default.fileExists(atPath: vPdfURL.path) {
                try? FileManager.default.removeItem(at: vPdfURL)
            }

            let vXmlURL = chartsDir.appendingPathComponent("\(variant.id.uuidString).musicxml")
            let vHasXml = (vChart.sourceFormat == .musicXml && variant.musicXmlData != nil)
            if vHasXml, let vXml = variant.musicXmlData {
                try writeDataIfChanged(vXml, to: vXmlURL)
            } else if FileManager.default.fileExists(atPath: vXmlURL.path) {
                try? FileManager.default.removeItem(at: vXmlURL)
            }

            variantMetas.append(
                SongChartVariantMetadata(
                    id: variant.id,
                    name: variant.name,
                    instrumentRole: variant.instrumentRole,
                    sourceFormat: vChart.sourceFormat,
                    isDefault: variant.isDefault,
                    musicXmlFilename: vChart.musicXmlFilename,
                    partNames: variant.partNames,
                    revisionHash: vChart.revisionHash,
                    hasPdf: vHasPdf,
                    hasMusicXml: vHasXml
                )
            )
        }

        if !variantMetas.isEmpty {
            let manifest = JellyCloudChartVariantsManifest(
                chartsUpdatedAt: effectiveUpdatedAt,
                variants: variantMetas
            )
            let manifestURL = chartsDir.appendingPathComponent("\(song.id.uuidString).variants.json")
            try writeDataIfChanged(try encoder.encode(manifest), to: manifestURL)
        }

        let modDate = (try? chartURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? effectiveUpdatedAt
        return JellyCloudChartIndexEntry(
            songId: song.id,
            sourceSongId: song.sourceSongId,
            title: song.title,
            artist: song.artist,
            baseKey: defaultChart.baseKey.isEmpty ? song.musicalKey : defaultChart.baseKey,
            bpm: song.bpm,
            timeSignatureNumerator: song.timeSignatureNumerator,
            timeSignatureDenominator: song.timeSignatureDenominator,
            hasPdf: hasPdf,
            revisionHash: defaultChart.revisionHash,
            updatedAt: max(modDate, effectiveUpdatedAt),
            variantIds: variants.map(\.id)
        )
    }

    // MARK: - Canonical Cloud Chart Read Helper (PeanutButter Cross-Setlist Sync)

    /// Loads canonical chord chart variants from `<cloudRoot>/Jelly/Charts/` for `song`,
    /// supporting both multi-variant manifests (`<songId>.variants.json`) and legacy single-file
    /// `<songId>.jellychart` / `.pdf` / `.musicxml` exports. Safe for evicted cloud placeholders.
    public static func loadCanonicalCloudChart(
        for song: Song,
        cloudRoot: URL
    ) -> (variants: [SongChartVariant], updatedAt: Date)? {
        let didAccess = cloudRoot.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                cloudRoot.stopAccessingSecurityScopedResource()
            }
        }

        let fm = FileManager.default
        let jellyRoot = cloudRoot.appendingPathComponent("Jelly", isDirectory: true)
        let chartsDir = jellyRoot.appendingPathComponent("Charts", isDirectory: true)
        let indexURL = jellyRoot.appendingPathComponent("index.json")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        func cloudItemExists(_ url: URL) -> Bool {
            if fm.fileExists(atPath: url.path) { return true }
            let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
            return fm.fileExists(atPath: placeholder.path)
        }

        func readFile(_ url: URL) -> Data? {
            if !LibraryBrowserManager.isCloudStorageURL(url) {
                guard fm.fileExists(atPath: url.path) else { return nil }
                return try? Data(contentsOf: url)
            }
            guard cloudItemExists(url) else { return nil }
            if fm.fileExists(atPath: url.path), LibraryBrowserManager.checkIsDownloaded(at: url),
               let local = try? Data(contentsOf: url) {
                return local
            }
            return LibraryBrowserManager.coordinateReadSmallCloudFile(at: url, timeout: 6.0)
        }

        var index: JellyCloudIndex? = nil
        if let indexData = readFile(indexURL) {
            index = try? decoder.decode(JellyCloudIndex.self, from: indexData)
        }

        var matchedSongId: UUID? = nil
        var matchedEntry: JellyCloudChartIndexEntry? = nil

        // Priority 1: Direct ID match in Jelly/index.json
        if let charts = index?.charts {
            let idMatches = charts.filter { entry in
                if entry.songId == song.id || entry.sourceSongId == song.id { return true }
                if let src = song.sourceSongId, entry.songId == src || entry.sourceSongId == src { return true }
                return false
            }
            if let best = idMatches.max(by: { $0.updatedAt < $1.updatedAt }) {
                matchedSongId = best.songId
                matchedEntry = best
            }
        }

        // Priority 2: Direct <uuid>.jellychart existence (handles lagging/missing index.json)
        if matchedSongId == nil {
            let candidates = [song.sourceSongId, song.id].compactMap { $0 }
            for cid in candidates {
                let candidateChartURL = chartsDir.appendingPathComponent("\(cid.uuidString).jellychart")
                if cloudItemExists(candidateChartURL) {
                    matchedSongId = cid
                    break
                }
            }
        }

        // Priority 3: Title match in Jelly/index.json
        if matchedSongId == nil, let charts = index?.charts {
            let trimmedTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty {
                let titleMatches = charts.filter {
                    $0.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmedTitle) == .orderedSame
                }
                if let best = titleMatches.max(by: { $0.updatedAt < $1.updatedAt }) {
                    matchedSongId = best.songId
                    matchedEntry = best
                }
            }
        }

        guard let songId = matchedSongId else { return nil }

        let songChartURL = chartsDir.appendingPathComponent("\(songId.uuidString).jellychart")
        let chartFileModDate = (try? songChartURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let manifestURL = chartsDir.appendingPathComponent("\(songId.uuidString).variants.json")

        // Prefer multi-variant manifest when present
        if let manifestData = readFile(manifestURL),
           let manifest = try? decoder.decode(JellyCloudChartVariantsManifest.self, from: manifestData),
           !manifest.variants.isEmpty {
            let legacyDefaultChart: SongChart? = readFile(songChartURL).flatMap { try? decoder.decode(SongChart.self, from: $0) }
            let legacyDefaultPdfURL = chartsDir.appendingPathComponent("\(songId.uuidString).pdf")
            var loaded: [SongChartVariant] = []
            for vm in manifest.variants {
                let vChartURL = chartsDir.appendingPathComponent("\(vm.id.uuidString).jellychart")
                var decodedChart: SongChart? = readFile(vChartURL).flatMap { try? decoder.decode(SongChart.self, from: $0) }
                if decodedChart == nil, vm.isDefault {
                    decodedChart = legacyDefaultChart
                }
                guard var chart = decodedChart else { continue }
                chart.refreshRevisionHash()

                var pdfData: Data? = nil
                if vm.hasPdf || chart.sourceFormat == .pdf {
                    let vPdfURL = chartsDir.appendingPathComponent("\(vm.id.uuidString).pdf")
                    pdfData = readFile(vPdfURL) ?? (vm.isDefault ? readFile(legacyDefaultPdfURL) : nil)
                }

                var xmlData: Data? = nil
                if vm.hasMusicXml || chart.sourceFormat == .musicXml {
                    let vXmlURL = chartsDir.appendingPathComponent("\(vm.id.uuidString).musicxml")
                    xmlData = readFile(vXmlURL)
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
            if !loaded.isEmpty {
                let ts = max(manifest.chartsUpdatedAt, matchedEntry?.updatedAt ?? .distantPast)
                return (loaded, ts)
            }
        }

        // Legacy fallback: single <songId>.jellychart (+ optional .pdf / .musicxml)
        guard let chartData = readFile(songChartURL),
              var chart = try? decoder.decode(SongChart.self, from: chartData) else {
            return nil
        }
        chart.refreshRevisionHash()

        var pdfData: Data? = nil
        if chart.sourceFormat == .pdf || matchedEntry?.hasPdf == true {
            let pdfURL = chartsDir.appendingPathComponent("\(songId.uuidString).pdf")
            pdfData = readFile(pdfURL)
        }

        var xmlData: Data? = nil
        if chart.sourceFormat == .musicXml {
            let xmlURL = chartsDir.appendingPathComponent("\(songId.uuidString).musicxml")
            xmlData = readFile(xmlURL)
        }

        let defaultName = chart.sourceFormat == .pdf ? "PDF Chart" : (chart.sourceFormat == .musicXml ? "MusicXML Score" : "Chord Chart")
        let variant = SongChartVariant(
            id: chart.id,
            name: defaultName,
            instrumentRole: .chordChart,
            chart: chart,
            pdfData: pdfData,
            musicXmlData: xmlData,
            isDefault: true
        )

        let maxTs = max(matchedEntry?.updatedAt ?? .distantPast, chartFileModDate ?? .distantPast)
        let resolvedTs = (maxTs == .distantPast) ? Date() : maxTs
        return ([variant], resolvedTs)
    }

    @discardableResult
    private func rebuildIndex(
        at jellyRoot: URL,
        chartMetadataOverrides: [UUID: JellyCloudChartIndexEntry] = [:],
        setlistScheduledDateOverrides: [UUID: Date] = [:]
    ) throws -> JellyCloudIndex {
        let fm = FileManager.default
        let encoder = makeEncoder()
        let decoder = makeDecoder()

        let indexURL = jellyRoot.appendingPathComponent("index.json")
        var previousChartsById: [UUID: JellyCloudChartIndexEntry] = [:]
        var previousScheduledDatesBySetlistId: [UUID: Date] = [:]
        if let existingData = try? Data(contentsOf: indexURL),
           let existingIndex = try? decoder.decode(JellyCloudIndex.self, from: existingData) {
            for entry in existingIndex.charts {
                previousChartsById[entry.songId] = entry
            }
            for entry in existingIndex.setlists {
                if let scheduled = entry.scheduledDate {
                    previousScheduledDatesBySetlistId[entry.setlistId] = scheduled
                }
            }
        }

        let setlistsDir = jellyRoot.appendingPathComponent("Setlists", isDirectory: true)
        let chartsDir = jellyRoot.appendingPathComponent("Charts", isDirectory: true)

        var bestSetlistById: [UUID: (entry: JellyCloudSetlistIndexEntry, isConflict: Bool)] = [:]
        var summaryChartsById: [UUID: (summary: ChartSetlistSongSummary, updatedAt: Date)] = [:]
        var variantOnlyIds = Set<UUID>()
        for prev in previousChartsById.values {
            for vId in prev.variantIds ?? [] where vId != prev.songId {
                variantOnlyIds.insert(vId)
            }
        }
        for override in chartMetadataOverrides.values {
            for vId in override.variantIds ?? [] where vId != override.songId {
                variantOnlyIds.insert(vId)
            }
        }

        if let setlistFiles = try? fm.contentsOfDirectory(
            at: setlistsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in setlistFiles where url.pathExtension.lowercased() == "jellyset" {
                guard let data = try? Data(contentsOf: url),
                      let bundle = try? decoder.decode(JellySetlistBundle.self, from: data) else {
                    continue
                }
                let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                let chartedCount = bundle.songs.filter { bundle.charts[$0.songId.uuidString] != nil }.count
                let candidate = JellyCloudSetlistIndexEntry(
                    setlistId: bundle.setlistId,
                    setlistName: bundle.setlistName,
                    songCount: bundle.songs.count,
                    chartedSongCount: chartedCount,
                    updatedAt: modDate,
                    scheduledDate: setlistScheduledDateOverrides[bundle.setlistId] ?? previousScheduledDatesBySetlistId[bundle.setlistId],
                    fileName: url.lastPathComponent
                )
                let candidateIsConflict = url.lastPathComponent.lowercased().contains("conflicted copy")
                if let existing = bestSetlistById[bundle.setlistId] {
                    let shouldReplace: Bool = {
                        if candidate.updatedAt != existing.entry.updatedAt {
                            return candidate.updatedAt > existing.entry.updatedAt
                        }
                        if candidateIsConflict != existing.isConflict {
                            return !candidateIsConflict
                        }
                        return candidate.fileName.count < existing.entry.fileName.count
                    }()
                    if shouldReplace {
                        bestSetlistById[bundle.setlistId] = (candidate, candidateIsConflict)
                    }
                } else {
                    bestSetlistById[bundle.setlistId] = (candidate, candidateIsConflict)
                }

                for summary in bundle.songs where bundle.charts[summary.songId.uuidString] != nil {
                    for v in summary.chartVariants where v.id != summary.songId {
                        variantOnlyIds.insert(v.id)
                    }
                    if let existing = summaryChartsById[summary.songId], existing.updatedAt >= modDate {
                        continue
                    }
                    summaryChartsById[summary.songId] = (summary, modDate)
                }
            }
        }

        var setlistEntries = bestSetlistById.values.map(\.entry)
        setlistEntries.sort {
            if $0.updatedAt != $1.updatedAt {
                return $0.updatedAt > $1.updatedAt
            }
            return $0.setlistId.uuidString < $1.setlistId.uuidString
        }

        var chartEntries: [JellyCloudChartIndexEntry] = []
        if let chartFiles = try? fm.contentsOfDirectory(
            at: chartsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in chartFiles where url.pathExtension.lowercased() == "jellychart" {
                let stem = url.deletingPathExtension().lastPathComponent
                guard let songId = UUID(uuidString: stem),
                      !variantOnlyIds.contains(songId),
                      let data = try? Data(contentsOf: url),
                      var chart = try? decoder.decode(SongChart.self, from: data) else {
                    continue
                }
                chart.refreshRevisionHash()
                let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                let pdfExists = fm.fileExists(atPath: chartsDir.appendingPathComponent("\(songId.uuidString).pdf").path)

                if let override = chartMetadataOverrides[songId] {
                    var entry = override
                    entry.hasPdf = pdfExists
                    entry.revisionHash = chart.revisionHash
                    chartEntries.append(entry)
                } else if let fromSetlist = summaryChartsById[songId]?.summary {
                    chartEntries.append(
                        JellyCloudChartIndexEntry(
                            songId: songId,
                            sourceSongId: fromSetlist.sourceSongId,
                            title: fromSetlist.title,
                            artist: fromSetlist.artist,
                            baseKey: chart.baseKey.isEmpty ? fromSetlist.originalKey : chart.baseKey,
                            bpm: fromSetlist.bpm,
                            timeSignatureNumerator: fromSetlist.timeSignatureNumerator,
                            timeSignatureDenominator: fromSetlist.timeSignatureDenominator,
                            hasPdf: pdfExists,
                            revisionHash: chart.revisionHash,
                            updatedAt: modDate
                        )
                    )
                } else if let prev = previousChartsById[songId] {
                    var entry = prev
                    entry.baseKey = chart.baseKey.isEmpty ? prev.baseKey : chart.baseKey
                    entry.hasPdf = pdfExists
                    entry.revisionHash = chart.revisionHash
                    entry.updatedAt = modDate
                    chartEntries.append(entry)
                } else {
                    chartEntries.append(
                        JellyCloudChartIndexEntry(
                            songId: songId,
                            sourceSongId: nil,
                            title: chart.title,
                            artist: chart.artist,
                            baseKey: chart.baseKey,
                            bpm: 120.0,
                            timeSignatureNumerator: 4,
                            timeSignatureDenominator: 4,
                            hasPdf: pdfExists,
                            revisionHash: chart.revisionHash,
                            updatedAt: modDate
                        )
                    )
                }
            }
        }

        chartEntries.sort {
            let cmp = $0.title.localizedCaseInsensitiveCompare($1.title)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return $0.songId.uuidString < $1.songId.uuidString
        }

        let newIndex = JellyCloudIndex(
            schemaVersion: 1,
            updatedAt: Date(),
            setlists: setlistEntries,
            charts: chartEntries
        )

        if let existingData = try? Data(contentsOf: indexURL),
           let existingIndex = try? decoder.decode(JellyCloudIndex.self, from: existingData),
           existingIndex.schemaVersion == newIndex.schemaVersion,
           existingIndex.setlists == newIndex.setlists,
           existingIndex.charts == newIndex.charts {
            return existingIndex
        }

        let indexData = try encoder.encode(newIndex)
        try PlaybackFileManager.shared.coordinatedWriteData(indexData, to: indexURL)
        return newIndex
    }

    // MARK: - Lightweight Metadata Readers (Never touch Stems/)

    private func isPackageLocallyAvailable(_ url: URL) -> Bool {
        if let vals = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           vals.isUbiquitousItem == true {
            return vals.ubiquitousItemDownloadingStatus == .current ||
                   vals.ubiquitousItemDownloadingStatus == .downloaded
        }
        return true
    }

    private func readSessionMetadataLightweight(at url: URL) -> SessionPackageMetadata? {
        let fm = FileManager.default
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir {
            let sessionURL = url.appendingPathComponent("session.json")
            guard fm.fileExists(atPath: sessionURL.path),
                  isPackageLocallyAvailable(sessionURL),
                  let data = try? Data(contentsOf: sessionURL) else {
                return nil
            }
            return try? JSONDecoder().decode(SessionPackageMetadata.self, from: data)
        }
        guard isPackageLocallyAvailable(url) else { return nil }
        let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_jelly_meta_\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempDir) }
        try? PlaybackFileManager.shared.unzipSelectedEntries(
            archiveURL: url,
            entryPatterns: ["session.json"],
            toFolderURL: tempDir,
            requiredRelativeFile: "session.json"
        )
        guard let data = try? Data(contentsOf: tempDir.appendingPathComponent("session.json")) else {
            return nil
        }
        return try? JSONDecoder().decode(SessionPackageMetadata.self, from: data)
    }

    private func readSongMetadataLightweight(at url: URL) -> SongPackageMetadata? {
        let fm = FileManager.default
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir {
            let songURL = url.appendingPathComponent("song.json")
            guard fm.fileExists(atPath: songURL.path),
                  isPackageLocallyAvailable(songURL),
                  let data = try? Data(contentsOf: songURL) else {
                return nil
            }
            return try? JSONDecoder().decode(SongPackageMetadata.self, from: data)
        }
        guard isPackageLocallyAvailable(url) else { return nil }
        let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_jelly_song_\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempDir) }
        try? PlaybackFileManager.shared.unzipSelectedEntries(
            archiveURL: url,
            entryPatterns: ["song.json"],
            toFolderURL: tempDir,
            requiredRelativeFile: "song.json"
        )
        guard let data = try? Data(contentsOf: tempDir.appendingPathComponent("song.json")) else {
            return nil
        }
        return try? JSONDecoder().decode(SongPackageMetadata.self, from: data)
    }

    private func readSessionLightweightWithVariants(at url: URL) -> Setlist? {
        let fm = FileManager.default
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir {
            guard let meta = readSessionMetadataLightweight(at: url) else { return nil }
            let songs = meta.songEntries.enumerated().map { idx, entry in
                let songDir = PlaybackFileManager.resolveSessionSongDirectory(rootFolder: url, songId: entry.id, fallbackIndex: idx)
                let variants = PlaybackFileManager.shared.readChartVariantSidecars(meta: entry, from: songDir)
                return makeLightweightSong(from: entry, variants: variants)
            }
            return Setlist(
                id: meta.id,
                name: meta.name,
                date: meta.date,
                serviceType: meta.serviceType,
                serviceTime: meta.serviceTime,
                scheduledDate: meta.scheduledDate,
                songs: songs
            )
        }
        guard isPackageLocallyAvailable(url) else { return nil }
        let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_jelly_meta_\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempDir) }
        try? PlaybackFileManager.shared.unzipSelectedEntries(
            archiveURL: url,
            entryPatterns: ["session.json", "songs/*/charts/*"],
            toFolderURL: tempDir,
            requiredRelativeFile: "session.json"
        )
        guard let data = try? Data(contentsOf: tempDir.appendingPathComponent("session.json")),
              let meta = try? JSONDecoder().decode(SessionPackageMetadata.self, from: data) else {
            return nil
        }
        let songs = meta.songEntries.enumerated().map { idx, entry in
            let songDir = PlaybackFileManager.resolveSessionSongDirectory(rootFolder: tempDir, songId: entry.id, fallbackIndex: idx)
            let variants = PlaybackFileManager.shared.readChartVariantSidecars(meta: entry, from: songDir)
            return makeLightweightSong(from: entry, variants: variants)
        }
        return Setlist(
            id: meta.id,
            name: meta.name,
            date: meta.date,
            serviceType: meta.serviceType,
            serviceTime: meta.serviceTime,
            scheduledDate: meta.scheduledDate,
            songs: songs
        )
    }

    private func readSongLightweightWithVariants(at url: URL) -> Song? {
        let fm = FileManager.default
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir {
            guard let meta = readSongMetadataLightweight(at: url) else { return nil }
            let variants = PlaybackFileManager.shared.readChartVariantSidecars(meta: meta, from: url)
            return makeLightweightSong(from: meta, variants: variants)
        }
        guard isPackageLocallyAvailable(url) else { return nil }
        let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_jelly_song_\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempDir) }
        try? PlaybackFileManager.shared.unzipSelectedEntries(
            archiveURL: url,
            entryPatterns: ["song.json", "charts/*"],
            toFolderURL: tempDir,
            requiredRelativeFile: "song.json"
        )
        guard let data = try? Data(contentsOf: tempDir.appendingPathComponent("song.json")),
              let meta = try? JSONDecoder().decode(SongPackageMetadata.self, from: data) else {
            return nil
        }
        let variants = PlaybackFileManager.shared.readChartVariantSidecars(meta: meta, from: tempDir)
        return makeLightweightSong(from: meta, variants: variants)
    }

    private func makeLightweightSong(from meta: SongPackageMetadata, variants: [SongChartVariant] = []) -> Song {
        Song(
            id: meta.id,
            title: meta.title,
            artist: meta.artist,
            bpm: meta.bpm,
            originalBPM: meta.originalBPM,
            timeSignatureNumerator: meta.timeSignatureNumerator,
            timeSignatureDenominator: meta.timeSignatureDenominator,
            musicalKey: meta.musicalKey,
            transposeSemitones: meta.transposeSemitones,
            preserveVocalFormants: meta.preserveVocalFormants,
            sections: meta.sections,
            defaultSections: meta.defaultSections,
            directionalCues: meta.directionalCues,
            transitionType: meta.transitionType,
            chart: meta.chart,
            chartPdfData: meta.chartPdfData,
            chartVariants: variants,
            skipInJellyCharts: meta.skipInJellyCharts ?? false
        )
    }
}
