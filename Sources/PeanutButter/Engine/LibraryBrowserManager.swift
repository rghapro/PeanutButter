import Foundation
import AppKit
import CoreServices

// MARK: - Library Source & Item Models

public enum LibrarySource: String, Codable, Sendable, CaseIterable {
    case local = "Local"
    case cloud = "Cloud"
}

public enum LibrarySourceFilter: String, CaseIterable, Sendable {
    case all = "All"
    case local = "Local"
    case cloud = "Cloud"
}

public struct SongLibraryItem: Identifiable {
    public let id: URL
    public let url: URL
    public let title: String
    public let artist: String
    public let bpm: Double
    public let musicalKey: String
    public let duration: TimeInterval
    public let artwork: NSImage?
    public let modifiedDate: Date
    public let source: LibrarySource
    public let isDownloaded: Bool
    public let songId: UUID?

    public init(
        id: URL,
        url: URL,
        title: String,
        artist: String,
        bpm: Double,
        musicalKey: String,
        duration: TimeInterval,
        artwork: NSImage?,
        modifiedDate: Date,
        source: LibrarySource,
        isDownloaded: Bool,
        songId: UUID? = nil
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.artist = artist
        self.bpm = bpm
        self.musicalKey = musicalKey
        self.duration = duration
        self.artwork = artwork
        self.modifiedDate = modifiedDate
        self.source = source
        self.isDownloaded = isDownloaded
        self.songId = songId
    }

    public var formattedDuration: String {
        let total = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

public struct SetlistSongPreview: Identifiable {
    public let id: UUID
    public let title: String
    public let artist: String
    public let bpm: Double
    public let musicalKey: String
    public let timeSignature: String
    public let duration: TimeInterval
    public let artwork: NSImage?
    public let isDownloaded: Bool

    public var formattedDuration: String {
        let total = max(0, Int(duration.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

public struct SetlistLibraryItem: Identifiable {
    public let id: URL
    public let url: URL
    public let name: String
    public let songCount: Int
    public let formattedDate: String
    public let formattedDuration: String
    public let artworks: [NSImage]
    public let modifiedDate: Date
    public let source: LibrarySource
    public let isDownloaded: Bool
    public let hasCloudUpdate: Bool
    public let changeDescription: String?
    public let hasUnresolvedServerUpdate: Bool
    public let lastSavedRevisionId: UUID?
    public let lastSavedByDeviceId: String?
    public let scheduledDate: Date?
    public let serviceType: String?

    public init(
        id: URL,
        url: URL,
        name: String,
        songCount: Int,
        formattedDate: String,
        formattedDuration: String,
        artworks: [NSImage],
        modifiedDate: Date,
        source: LibrarySource,
        isDownloaded: Bool,
        hasCloudUpdate: Bool,
        changeDescription: String? = nil,
        hasUnresolvedServerUpdate: Bool = false,
        lastSavedRevisionId: UUID? = nil,
        lastSavedByDeviceId: String? = nil,
        scheduledDate: Date? = nil,
        serviceType: String? = nil
    ) {
        self.id = id
        self.url = url
        self.name = name
        self.songCount = songCount
        self.formattedDate = formattedDate
        self.formattedDuration = formattedDuration
        self.artworks = artworks
        self.modifiedDate = modifiedDate
        self.source = source
        self.isDownloaded = isDownloaded
        self.hasCloudUpdate = hasCloudUpdate
        self.changeDescription = changeDescription
        self.hasUnresolvedServerUpdate = hasUnresolvedServerUpdate
        self.lastSavedRevisionId = lastSavedRevisionId
        self.lastSavedByDeviceId = lastSavedByDeviceId
        self.scheduledDate = scheduledDate
        self.serviceType = serviceType
    }
}

// MARK: - Library Browser Manager (5.2 In-App Song & Setlist Browser + BYOC Cloud Sync)

/// Scans and manages both Local (`~/Library/Application Support/PeanutButter/`) and optional user-selected Cloud
/// (`Songs/`, `Setlists/`, `Stems/`, `Pads/`) libraries without loading audio stems.
@MainActor
public final class LibraryBrowserManager: ObservableObject {
    public static let shared = LibraryBrowserManager()

    private nonisolated static let cloudPathDefaultsKey = "Playback_CloudLibraryPath"
    private nonisolated static let cloudBookmarkDefaultsKey = "Playback_CloudLibraryBookmark"
    private let metadataWriteQueue = DispatchQueue(label: "com.peanutbutter.library-metadata-write", qos: .userInitiated)

    @Published public private(set) var songs: [SongLibraryItem] = []
    @Published public private(set) var setlists: [SetlistLibraryItem] = []
    @Published public private(set) var isScanningSongs: Bool = false
    @Published public private(set) var isScanningSetlists: Bool = false
    @Published public private(set) var cloudRootURL: URL? = nil
    @Published public private(set) var cloudSyncWarning: String? = nil
    @Published public private(set) var isSyncingJellyFolder: Bool = false
    @Published public private(set) var jellySyncStatusMessage: String? = nil
    @Published public private(set) var cloudSongsRevision: UInt64 = 0

    private var activeSecurityScopedCloudURL: URL? = nil
    private var cloudSongsFSEventWatcher: RecursiveDirectoryFSEventWatcher?
    private var cloudSetlistsFSEventWatcher: RecursiveDirectoryFSEventWatcher?
    private var cloudJellyFSEventWatcher: RecursiveDirectoryFSEventWatcher?
    private var lastSeenJellyIndexModDate: Date? = nil
    private var watcherDebounceWorkItem: DispatchWorkItem?
    private var cloudSetlistPollTimer: Timer?
    private var isPlaybackActive: Bool = false
    private var needsDeferredSetlistRefresh: Bool = false
    private var isSetlistScanInFlight: Bool = false
    private var isSongScanInFlight: Bool = false
    private var activeCloudSetlistURL: URL? = nil
    private var activeCloudSetlistPresenter: CloudSetlistFilePresenter? = nil
    private var activeSetlistFastCheckWorkItem: DispatchWorkItem? = nil

    private final class SetlistPackageCache: @unchecked Sendable {
        struct Entry {
            let modDate: Date
            let isDownloaded: Bool
            let hasCloudUpdate: Bool
            let source: LibrarySource
            let item: SetlistLibraryItem
        }

        private let lock = NSLock()
        private var entries: [URL: Entry] = [:]

        func get(url: URL, modDate: Date, isDownloaded: Bool, hasCloudUpdate: Bool, source: LibrarySource) -> SetlistLibraryItem? {
            let key = url.standardizedFileURL
            lock.lock()
            defer { lock.unlock() }
            guard let entry = entries[key] else { return nil }
            guard entry.modDate == modDate,
                  entry.isDownloaded == isDownloaded,
                  entry.hasCloudUpdate == hasCloudUpdate,
                  entry.source == source else {
                return nil
            }
            // If a cloud setlist previously had undownloaded stems while its root was present, allow re-checking stem status.
            if source == .cloud && isDownloaded && !entry.item.isDownloaded {
                return nil
            }
            return entry.item
        }

        func set(url: URL, modDate: Date, isDownloaded: Bool, hasCloudUpdate: Bool, source: LibrarySource, item: SetlistLibraryItem) {
            let key = url.standardizedFileURL
            lock.lock()
            defer { lock.unlock() }
            if entries.count > 200 {
                entries.removeAll()
            }
            entries[key] = Entry(
                modDate: modDate,
                isDownloaded: isDownloaded,
                hasCloudUpdate: hasCloudUpdate,
                source: source,
                item: item
            )
        }

        func invalidate(url: URL) {
            let key = url.standardizedFileURL
            lock.lock()
            entries.removeValue(forKey: key)
            lock.unlock()
        }

        func invalidateAll() {
            lock.lock()
            entries.removeAll()
            lock.unlock()
        }
    }

    private nonisolated static let setlistPackageCache = SetlistPackageCache()

    public nonisolated static func invalidateSetlistPackageCache(for url: URL? = nil) {
        if let url = url {
            setlistPackageCache.invalidate(url: url)
        } else {
            setlistPackageCache.invalidateAll()
        }
    }

    public var isCloudConnected: Bool { cloudRootURL != nil }

    public nonisolated static var localSongsDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("PeanutButter/Songs", isDirectory: true)
    }

    public nonisolated static var localSetlistsDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("PeanutButter/Setlists", isDirectory: true)
    }

    public nonisolated var songsDirectory: URL {
        Self.localSongsDirectoryURL
    }

    public nonisolated var setlistsDirectory: URL {
        Self.localSetlistsDirectoryURL
    }

    public nonisolated static var cloudRootDirectoryURL: URL? {
        guard let path = UserDefaults.standard.string(forKey: cloudPathDefaultsKey),
              !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    public nonisolated static var cloudStemsDirectoryURL: URL? {
        cloudRootDirectoryURL?.appendingPathComponent("Stems", isDirectory: true)
    }

    public nonisolated static var cloudPadsDirectoryURL: URL? {
        cloudRootDirectoryURL?.appendingPathComponent("Pads", isDirectory: true)
    }

    public nonisolated static var cloudClicksDirectoryURL: URL? {
        cloudRootDirectoryURL?.appendingPathComponent("ClickSamples", isDirectory: true)
    }

    public nonisolated static var cloudGuidesDirectoryURL: URL? {
        cloudRootDirectoryURL?.appendingPathComponent("GuideSamples", isDirectory: true)
    }

    public nonisolated static func isURLInCloudLibrary(_ url: URL) -> Bool {
        guard let root = cloudRootDirectoryURL else { return false }
        let rootPath = root.standardizedFileURL.path
        let targetPath = url.standardizedFileURL.path
        return targetPath == rootPath || targetPath.hasPrefix(rootPath + "/")
    }

    /// Returns `true` if `url` resides inside the connected Cloud Library, macOS `~/Library/CloudStorage/`
    /// (Google Drive, OneDrive, Dropbox, Box), iCloud Drive (`Mobile Documents`), or is a ubiquitous item.
    public nonisolated static func isCloudStorageURL(_ url: URL) -> Bool {
        if isURLInCloudLibrary(url) { return true }
        let path = url.standardizedFileURL.path
        if path.contains("/Library/CloudStorage/") || path.contains("/Library/Mobile Documents/") {
            return true
        }
        if let vals = try? url.resourceValues(forKeys: [.isUbiquitousItemKey]),
           vals.isUbiquitousItem == true {
            return true
        }
        return false
    }

    public nonisolated var cloudRootDirectory: URL? {
        Self.cloudRootDirectoryURL
    }

    public nonisolated var cloudSongsDirectory: URL? {
        cloudRootDirectory?.appendingPathComponent("Songs", isDirectory: true)
    }

    public nonisolated var cloudSetlistsDirectory: URL? {
        cloudRootDirectory?.appendingPathComponent("Setlists", isDirectory: true)
    }

    public nonisolated var cloudStemsDirectory: URL? {
        cloudRootDirectory?.appendingPathComponent("Stems", isDirectory: true)
    }

    public nonisolated var cloudPadsDirectory: URL? {
        cloudRootDirectory?.appendingPathComponent("Pads", isDirectory: true)
    }

    public nonisolated var cloudClicksDirectory: URL? {
        cloudRootDirectory?.appendingPathComponent("ClickSamples", isDirectory: true)
    }

    public nonisolated var cloudGuidesDirectory: URL? {
        cloudRootDirectory?.appendingPathComponent("GuideSamples", isDirectory: true)
    }

    private init() {
        ensureDefaultDirectoriesExist()
        migrateLegacyMusicLibraryIfNeeded()
        restoreCloudLibraryFolder()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self,
                      !self.isPlaybackActive,
                      self.needsDeferredSetlistRefresh,
                      self.isCloudConnected,
                      !self.isSetlistScanInFlight else { return }
                self.needsDeferredSetlistRefresh = false
                self.refreshSetlists()
            }
        }
    }

    public func setPlaybackActive(_ active: Bool) {
        isPlaybackActive = active
        if !active && needsDeferredSetlistRefresh && isCloudConnected && !isSetlistScanInFlight {
            needsDeferredSetlistRefresh = false
            refreshSetlists()
        }
    }

    private nonisolated func migrateLegacyMusicLibraryIfNeeded() {
        let fm = FileManager.default
        let music = fm.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Music")
        let legacyRoot = music.appendingPathComponent("PeanutButter", isDirectory: true)
        guard fm.fileExists(atPath: legacyRoot.path) else { return }
        
        let pairs: [(URL, URL)] = [
            (legacyRoot.appendingPathComponent("Songs", isDirectory: true), songsDirectory),
            (legacyRoot.appendingPathComponent("Setlists", isDirectory: true), setlistsDirectory)
        ]
        for (srcDir, dstDir) in pairs where fm.fileExists(atPath: srcDir.path) {
            guard let items = try? fm.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items {
                let dstItem = dstDir.appendingPathComponent(item.lastPathComponent)
                if !fm.fileExists(atPath: dstItem.path) {
                    try? fm.moveItem(at: item, to: dstItem)
                }
            }
        }
    }

    public nonisolated func ensureDefaultDirectoriesExist() {
        let fm = FileManager.default
        try? fm.createDirectory(at: songsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: setlistsDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Cloud Library Configuration & Watchers

    private func restoreCloudLibraryFolder() {
        let fm = FileManager.default
        if let bookmarkData = UserDefaults.standard.data(forKey: Self.cloudBookmarkDefaultsKey) {
            var isStale = false
            if let resolved = (try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )) ?? (try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )) {
                _ = resolved.startAccessingSecurityScopedResource()
                activeSecurityScopedCloudURL = resolved
                UserDefaults.standard.set(resolved.path, forKey: Self.cloudPathDefaultsKey)
                cloudRootURL = resolved
                ensureCloudSubdirectoriesExist(at: resolved)
                startCloudWatchers()
                PlaybackFileManager.shared.migrateLegacyCloudStemsInBackground()
                return
            }
        }
        if let path = UserDefaults.standard.string(forKey: Self.cloudPathDefaultsKey),
           !path.isEmpty,
           fm.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            cloudRootURL = url
            ensureCloudSubdirectoriesExist(at: url)
            startCloudWatchers()
            PlaybackFileManager.shared.migrateLegacyCloudStemsInBackground()
        }
    }

    public func setCloudLibraryFolder(_ url: URL) {
        stopCloudWatchers()
        activeSecurityScopedCloudURL?.stopAccessingSecurityScopedResource()
        activeSecurityScopedCloudURL = nil

        if url.startAccessingSecurityScopedResource() {
            activeSecurityScopedCloudURL = url
        }

        if let bookmark = (try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )) ?? (try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )) {
            UserDefaults.standard.set(bookmark, forKey: Self.cloudBookmarkDefaultsKey)
        }
        UserDefaults.standard.set(url.path, forKey: Self.cloudPathDefaultsKey)
        cloudRootURL = url
        cloudSyncWarning = nil
        ensureCloudSubdirectoriesExist(at: url)
        startCloudWatchers()
        PlaybackFileManager.shared.migrateLegacyCloudStemsInBackground()
        refreshSongs()
        refreshSetlists()
        PadLibraryManager.shared.reloadPacks()
    }

    public func disconnectCloudLibrary() {
        stopCloudWatchers()
        activeSecurityScopedCloudURL?.stopAccessingSecurityScopedResource()
        activeSecurityScopedCloudURL = nil
        UserDefaults.standard.removeObject(forKey: Self.cloudBookmarkDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.cloudPathDefaultsKey)
        cloudRootURL = nil
        cloudSyncWarning = nil
        refreshSongs()
        refreshSetlists()
        PadLibraryManager.shared.reloadPacks()
    }

    private func ensureCloudSubdirectoriesExist(at root: URL) {
        let fm = FileManager.default
        for sub in ["Songs", "Setlists", "Stems", "Pads", "Jelly/Charts"] {
            try? fm.createDirectory(at: root.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    public nonisolated func isURLInCloudLibrary(_ url: URL) -> Bool {
        Self.isURLInCloudLibrary(url)
    }

    private func startCloudWatchers() {
        stopCloudWatchers()
        if let songsDir = cloudSongsDirectory {
            cloudSongsFSEventWatcher = RecursiveDirectoryFSEventWatcher(rootURL: songsDir) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    if self.isPlaybackActive {
                        self.needsDeferredSetlistRefresh = true
                        return
                    }
                    self.scheduleCloudRefresh(bumpCloudSongsRevision: true)
                }
            }
        }
        if let cloudRoot = cloudRootURL {
            let jellyDir = cloudRoot.appendingPathComponent("Jelly", isDirectory: true)
            if FileManager.default.fileExists(atPath: jellyDir.path) {
                cloudJellyFSEventWatcher = RecursiveDirectoryFSEventWatcher(rootURL: jellyDir) { [weak self] changedPaths in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        let hitsCharts = changedPaths.contains { rawPath in
                            let std = URL(fileURLWithPath: rawPath).standardizedFileURL.path
                            return std.contains("/Jelly/Charts") || std.hasSuffix("/Jelly/index.json")
                        }
                        guard hitsCharts else { return }
                        if self.isPlaybackActive {
                            self.needsDeferredSetlistRefresh = true
                            return
                        }
                        self.scheduleCloudRefresh(bumpCloudSongsRevision: true)
                    }
                }
            }
        }
        if let setlistsDir = cloudSetlistsDirectory {
            cloudSetlistsFSEventWatcher = RecursiveDirectoryFSEventWatcher(rootURL: setlistsDir) { [weak self] changedPaths in
                Task { @MainActor [weak self] in
                    guard let self = self, !self.isPlaybackActive else { return }
                    if let activeURL = self.activeCloudSetlistURL {
                        let activePath = activeURL.standardizedFileURL.path
                        let hitsActive = changedPaths.contains { rawPath in
                            let stdPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
                            return stdPath == activePath || stdPath.hasPrefix(activePath + "/")
                        }
                        if hitsActive {
                            self.scheduleActiveCloudSetlistFastCheck()
                        }
                    }
                    self.scheduleCloudRefresh()
                }
            }
            // Also poll periodically as a fallback for cloud providers that coalesce or defer FSEvents.
            cloudSetlistPollTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self, self.isCloudConnected else { return }
                    if self.isPlaybackActive {
                        self.needsDeferredSetlistRefresh = true
                        return
                    }
                    if !NSApp.isActive {
                        self.needsDeferredSetlistRefresh = true
                        if let activeURL = self.activeCloudSetlistURL {
                            self.refreshSingleCloudSetlist(at: activeURL)
                        }
                        return
                    }
                    if !self.isSetlistScanInFlight {
                        self.needsDeferredSetlistRefresh = false
                        self.refreshSetlists()
                    }
                    if !self.isSongScanInFlight {
                        self.refreshSongs()
                    }
                    if let jellyIndexURL = self.cloudRootURL?.appendingPathComponent("Jelly/index.json") {
                        var fresh = URL(fileURLWithPath: jellyIndexURL.path)
                        fresh.removeAllCachedResourceValues()
                        if let mod = try? fresh.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                           mod != self.lastSeenJellyIndexModDate {
                            let isFirstSample = (self.lastSeenJellyIndexModDate == nil)
                            self.lastSeenJellyIndexModDate = mod
                            if !isFirstSample {
                                self.cloudSongsRevision &+= 1
                            }
                        }
                    }
                }
            }
        }
    }

    private func stopCloudWatchers() {
        cloudSongsFSEventWatcher?.stop()
        cloudSongsFSEventWatcher = nil
        cloudJellyFSEventWatcher?.stop()
        cloudJellyFSEventWatcher = nil
        lastSeenJellyIndexModDate = nil
        cloudSetlistsFSEventWatcher?.stop()
        cloudSetlistsFSEventWatcher = nil
        watcherDebounceWorkItem?.cancel()
        watcherDebounceWorkItem = nil
        activeSetlistFastCheckWorkItem?.cancel()
        activeSetlistFastCheckWorkItem = nil
        if let prev = activeCloudSetlistPresenter {
            NSFileCoordinator.removeFilePresenter(prev)
            activeCloudSetlistPresenter = nil
        }
        activeCloudSetlistURL = nil
        cloudSetlistPollTimer?.invalidate()
        cloudSetlistPollTimer = nil
    }

    private func scheduleCloudRefresh(bumpCloudSongsRevision: Bool = false) {
        watcherDebounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.refreshSongs()
            if bumpCloudSongsRevision {
                self?.cloudSongsRevision &+= 1
            }
            self?.refreshSetlists()
            PadLibraryManager.shared.reloadPacks()
        }
        watcherDebounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private func scheduleActiveCloudSetlistFastCheck() {
        guard let targetURL = activeCloudSetlistURL, !isPlaybackActive else { return }
        activeSetlistFastCheckWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.refreshSingleCloudSetlist(at: targetURL)
        }
        activeSetlistFastCheckWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    public func watchActiveCloudSetlist(url: URL?) {
        let target = url.flatMap { Self.isURLInCloudLibrary($0) ? $0.standardizedFileURL : nil }
        if target == activeCloudSetlistURL {
            return
        }
        if let prev = activeCloudSetlistPresenter {
            NSFileCoordinator.removeFilePresenter(prev)
            activeCloudSetlistPresenter = nil
        }
        activeSetlistFastCheckWorkItem?.cancel()
        activeSetlistFastCheckWorkItem = nil
        activeCloudSetlistURL = target
        if let target = target {
            let presenter = CloudSetlistFilePresenter(url: target) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleActiveCloudSetlistFastCheck()
                }
            }
            activeCloudSetlistPresenter = presenter
            NSFileCoordinator.addFilePresenter(presenter)
        }
    }

    public func refreshSingleCloudSetlist(at url: URL) {
        guard !isPlaybackActive, Self.isURLInCloudLibrary(url) else { return }
        let stdURL = url.standardizedFileURL
        Self.invalidateSetlistPackageCache(for: stdURL)
        Task.detached(priority: .userInitiated) {
            var cloudReadFailed = false
            guard let refreshedItem = Self.inspectSetlistPackage(at: stdURL, source: .cloud, cloudReadFailed: &cloudReadFailed) else {
                return
            }
            await MainActor.run {
                var updated = self.setlists
                if let idx = updated.firstIndex(where: { $0.url.standardizedFileURL == stdURL }) {
                    updated[idx] = refreshedItem
                } else {
                    updated.append(refreshedItem)
                    updated.sort { $0.modifiedDate > $1.modifiedDate }
                }
                if Self.hasMeaningfulSetlistChanges(old: self.setlists, new: updated) {
                    self.setlists = updated
                }
            }
        }
    }

    internal nonisolated static func hasMeaningfulSetlistChanges(old: [SetlistLibraryItem], new: [SetlistLibraryItem]) -> Bool {
        guard old.count == new.count else { return true }
        for (a, b) in zip(old, new) {
            if a.id != b.id ||
                a.url.standardizedFileURL != b.url.standardizedFileURL ||
                a.name != b.name ||
                a.songCount != b.songCount ||
                a.formattedDate != b.formattedDate ||
                a.formattedDuration != b.formattedDuration ||
                a.modifiedDate != b.modifiedDate ||
                a.source != b.source ||
                a.isDownloaded != b.isDownloaded ||
                a.hasCloudUpdate != b.hasCloudUpdate ||
                a.changeDescription != b.changeDescription ||
                a.hasUnresolvedServerUpdate != b.hasUnresolvedServerUpdate ||
                a.lastSavedRevisionId != b.lastSavedRevisionId ||
                a.lastSavedByDeviceId != b.lastSavedByDeviceId ||
                a.artworks.count != b.artworks.count {
                return true
            }
        }
        return false
    }

    // MARK: - Refresh Local + Cloud Libraries

    public static func hasMeaningfulSongChanges(old: [SongLibraryItem], new: [SongLibraryItem]) -> Bool {
        guard old.count == new.count else { return true }
        for (a, b) in zip(old, new) {
            if a.id != b.id ||
                a.title != b.title ||
                a.artist != b.artist ||
                abs(a.bpm - b.bpm) > 0.001 ||
                a.musicalKey != b.musicalKey ||
                abs(a.duration - b.duration) > 0.05 ||
                (a.artwork != nil) != (b.artwork != nil) ||
                abs(a.modifiedDate.timeIntervalSince(b.modifiedDate)) > 0.5 ||
                a.source != b.source ||
                a.isDownloaded != b.isDownloaded {
                return true
            }
        }
        return false
    }

    public func refreshSongs() {
        guard !isSongScanInFlight else { return }
        isSongScanInFlight = true
        ensureDefaultDirectoriesExist()
        if songs.isEmpty {
            isScanningSongs = true
        }
        let localDir = songsDirectory
        let cloudDir = cloudSongsDirectory

        Task.detached(priority: .userInitiated) {
            var combined = Self.scanSongsSync(in: localDir, source: .local)
            if let cDir = cloudDir {
                combined.append(contentsOf: Self.scanSongsSync(in: cDir, source: .cloud))
            }
            combined.sort {
                let cmp = $0.title.localizedCaseInsensitiveCompare($1.title)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.source == .local && $1.source == .cloud
            }
            let finalItems = combined
            await MainActor.run {
                if Self.hasMeaningfulSongChanges(old: self.songs, new: finalItems) {
                    self.songs = finalItems
                    if cloudDir != nil {
                        self.cloudSongsRevision &+= 1
                    }
                }
                self.isSongScanInFlight = false
                if self.isScanningSongs {
                    self.isScanningSongs = false
                }
            }
        }
    }

    public func refreshSetlists() {
        guard !isSetlistScanInFlight else { return }
        isSetlistScanInFlight = true
        ensureDefaultDirectoriesExist()
        if setlists.isEmpty {
            isScanningSetlists = true
        }
        let localDir = setlistsDirectory
        let cloudDir = cloudSetlistsDirectory

        Task.detached(priority: .userInitiated) {
            let localScan = Self.scanSetlistsSync(in: localDir, source: .local)
            var combined = localScan.items
            var cloudWarning: String? = nil
            if let cDir = cloudDir {
                let cloudScan = Self.scanSetlistsSync(in: cDir, source: .cloud)
                combined.append(contentsOf: cloudScan.items)
                if cloudScan.hadReadFailure {
                    cloudWarning = "Cloud folder is offline or paused. Make sure your cloud sync app (Google Drive, iCloud, Dropbox, or OneDrive) is running."
                }
            }
            combined.sort { $0.modifiedDate > $1.modifiedDate }
            let finalItems = combined
            let finalWarning = cloudWarning
            await MainActor.run {
                if Self.hasMeaningfulSetlistChanges(old: self.setlists, new: finalItems) {
                    self.setlists = finalItems
                }
                if self.cloudSyncWarning != finalWarning {
                    self.cloudSyncWarning = finalWarning
                }
                self.isSetlistScanInFlight = false
                if self.isScanningSetlists {
                    self.isScanningSetlists = false
                }
            }
        }
    }

    /// Immediately clears cloud-update indicators on matching in-memory setlist items after a local or cloud save on this Mac.
    public func markSetlistSavedOnThisDevice(urls: [URL], setlistName: String, revisionId: UUID) {
        if urls.isEmpty {
            Self.invalidateSetlistPackageCache(for: nil)
        } else {
            for u in urls {
                Self.invalidateSetlistPackageCache(for: u)
            }
        }
        let targetStdPaths = Set(urls.map { $0.standardizedFileURL.path })
        let targetFileName = Self.sanitizedPackageFilename(setlistName, ext: "pbsession").lowercased()
        let deviceId = PlaybackFileManager.currentDeviceInstanceId
        let now = Date()
        var didModify = false
        var updated = setlists
        for idx in updated.indices {
            let item = updated[idx]
            let matchesURL = targetStdPaths.contains(item.url.standardizedFileURL.path)
            let matchesName = !targetFileName.isEmpty && (
                Self.sanitizedPackageFilename(item.name, ext: "pbsession").lowercased() == targetFileName
                    || item.url.lastPathComponent.lowercased() == targetFileName
            )
            if matchesURL || matchesName {
                updated[idx] = SetlistLibraryItem(
                    id: item.id,
                    url: item.url,
                    name: item.name,
                    songCount: item.songCount,
                    formattedDate: item.formattedDate,
                    formattedDuration: item.formattedDuration,
                    artworks: item.artworks,
                    modifiedDate: matchesURL ? max(item.modifiedDate, now) : item.modifiedDate,
                    source: item.source,
                    isDownloaded: matchesURL ? true : item.isDownloaded,
                    hasCloudUpdate: false,
                    changeDescription: item.changeDescription,
                    hasUnresolvedServerUpdate: false,
                    lastSavedRevisionId: matchesURL ? revisionId : item.lastSavedRevisionId,
                    lastSavedByDeviceId: matchesURL ? deviceId : item.lastSavedByDeviceId,
                    scheduledDate: item.scheduledDate,
                    serviceType: item.serviceType
                )
                didModify = true
            }
        }
        if didModify {
            setlists = updated
        }
    }

    /// Synchronously clears cloud-update flags and updates revision metadata for a setlist that was just
    /// downloaded/loaded from iCloud so the UI cyan dot clears immediately without waiting for a library rescan.
    @MainActor
    public func markSetlistSyncedFromCloud(url: URL, revisionId: UUID?, modifiedDate: Date?) {
        Self.invalidateSetlistPackageCache(for: url)
        let targetStdPath = url.standardizedFileURL.path
        var didModify = false
        var updated = setlists
        for idx in updated.indices {
            let item = updated[idx]
            if item.url.standardizedFileURL.path == targetStdPath {
                updated[idx] = SetlistLibraryItem(
                    id: item.id,
                    url: item.url,
                    name: item.name,
                    songCount: item.songCount,
                    formattedDate: item.formattedDate,
                    formattedDuration: item.formattedDuration,
                    artworks: item.artworks,
                    modifiedDate: max(item.modifiedDate, modifiedDate ?? item.modifiedDate),
                    source: item.source,
                    isDownloaded: true,
                    hasCloudUpdate: false,
                    changeDescription: item.changeDescription,
                    hasUnresolvedServerUpdate: false,
                    lastSavedRevisionId: revisionId ?? item.lastSavedRevisionId,
                    lastSavedByDeviceId: item.lastSavedByDeviceId,
                    scheduledDate: item.scheduledDate,
                    serviceType: item.serviceType
                )
                didModify = true
            }
        }
        if didModify {
            setlists = updated
        }
    }

    @MainActor
    internal func setSetlistsForTesting(_ items: [SetlistLibraryItem]) {
        setlists = items
    }

    /// Generates a unique setlist display name ending in `(Local)` / `(Local N)` that does not collide in `directory`.
    public nonisolated static func uniqueLocalCopyName(baseName: String, in directory: URL) -> String {
        let fm = FileManager.default
        var clean = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { clean = "Untitled Session" }
        if let range = clean.range(of: #"\s+\(Local(?:\s+\d+)?\)$"#, options: .regularExpression) {
            clean.removeSubrange(range)
        }
        var attempt = "\(clean) (Local)"
        var counter = 2
        while fm.fileExists(atPath: directory.appendingPathComponent(sanitizedPackageFilename(attempt, ext: "pbsession")).path) {
            attempt = "\(clean) (Local \(counter))"
            counter += 1
        }
        return attempt
    }

    /// Scans Local Setlists and Local Songs libraries to collect song and track UUIDs that must be kept in `StemCache`.
    public nonisolated static func collectLocalProtectedIds(
        localSetlistsDir: URL,
        localSongsDir: URL
    ) -> (songIds: Set<UUID>, trackIds: Set<UUID>) {
        let fm = FileManager.default
        var songIds = Set<UUID>()
        var trackIds = Set<UUID>()

        if let setlistURLs = try? fm.contentsOfDirectory(
            at: localSetlistsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for url in setlistURLs where url.pathExtension.lowercased() == "pbsession" {
                if let meta = readSessionMetadata(at: url) {
                    for song in meta.songEntries {
                        songIds.insert(song.id)
                        for track in song.tracks {
                            trackIds.insert(track.id)
                        }
                    }
                }
            }
        }

        let decoder = JSONDecoder()
        if let songURLs = try? fm.contentsOfDirectory(
            at: localSongsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in songURLs where url.pathExtension.lowercased() == "pbsong" {
                let songJSON = url.appendingPathComponent("song.json")
                if let data = try? Data(contentsOf: songJSON),
                   let meta = try? decoder.decode(SongPackageMetadata.self, from: data) {
                    songIds.insert(meta.id)
                    for track in meta.tracks {
                        trackIds.insert(track.id)
                    }
                }
            }
        }

        return (songIds, trackIds)
    }

    /// Removes only Cloud-only stem and transposed caches inside `stemCacheDir` while strictly preserving
    /// every song/track referenced by Local Setlists, Local `.pbsong` packages, or `additionalProtected*`.
    /// Removes `autoSaveURL` only when `shouldRemoveAutoSave` is true.
    public nonisolated static func pruneCloudOnlyDeviceCaches(
        stemCacheDir: URL,
        localSetlistsDir: URL,
        localSongsDir: URL,
        autoSaveURL: URL?,
        shouldRemoveAutoSave: Bool,
        additionalProtectedSongIds: Set<UUID> = [],
        additionalProtectedTrackIds: Set<UUID> = []
    ) {
        let fm = FileManager.default
        let localProtected = collectLocalProtectedIds(
            localSetlistsDir: localSetlistsDir,
            localSongsDir: localSongsDir
        )
        let protectedSongIds = localProtected.songIds.union(additionalProtectedSongIds)
        let protectedTrackIds = localProtected.trackIds.union(additionalProtectedTrackIds)
        let protectedSongIdStrings = protectedSongIds.map(\.uuidString)

        if let cachedItems = try? fm.contentsOfDirectory(
            at: stemCacheDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for itemURL in cachedItems {
                let name = itemURL.lastPathComponent
                if name.hasPrefix("transposed_") {
                    let isProtectedSong = protectedSongIdStrings.contains {
                        name.localizedCaseInsensitiveContains($0)
                    }
                    if !isProtectedSong {
                        try? fm.removeItem(at: itemURL)
                    }
                } else if let trackUUID = UUID(uuidString: itemURL.deletingPathExtension().lastPathComponent) {
                    if !protectedTrackIds.contains(trackUUID) {
                        try? fm.removeItem(at: itemURL)
                    }
                } else if name.hasPrefix("tmp_") {
                    try? fm.removeItem(at: itemURL)
                }
            }
        }

        if shouldRemoveAutoSave, let autoURL = autoSaveURL, fm.fileExists(atPath: autoURL.path) {
            try? fm.removeItem(at: autoURL)
        }
    }

    /// Evicts all downloaded Cloud Library content from this device (iCloud ubiquitous items across
    /// Setlists, Songs, Stems, Pads, Clicks, Guides) and clears Cloud-only downloaded caches in `StemCache`,
    /// strictly preserving all Local Setlists, Local Songs, and their cached stems.
    public func deleteAllCloudSetlistsFromDevice(
        additionalProtectedSongIds: Set<UUID> = [],
        additionalProtectedTrackIds: Set<UUID> = [],
        isActiveSessionCloud: Bool = true
    ) {
        let cloudDirs = [
            cloudSetlistsDirectory,
            cloudSongsDirectory,
            cloudStemsDirectory,
            cloudPadsDirectory,
            cloudClicksDirectory,
            cloudGuidesDirectory
        ].compactMap { $0 }
        let localSetlistsDir = setlistsDirectory
        let localSongsDir = songsDirectory
        let stemCacheDir = PlaybackFileManager.shared.stemCacheDirectory

        Task.detached(priority: .userInitiated) { [weak self] in
            let fm = FileManager.default

            let autoSaveURL = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("PeanutButter/AutoSaveSession.pbsession")
            let shouldRemoveAutoSave: Bool = {
                if isActiveSessionCloud { return true }
                guard let autoURL = autoSaveURL,
                      let associated = PlaybackFileManager.shared.peekAssociatedSessionPath(at: autoURL),
                      !associated.isEmpty else {
                    return false
                }
                return Self.isURLInCloudLibrary(URL(fileURLWithPath: associated))
            }()

            // 1 & 2. Prune only Cloud-only StemCache / transposed caches (and Cloud AutoSave if applicable),
            // leaving all Local Setlist / Local Song stems intact.
            Self.pruneCloudOnlyDeviceCaches(
                stemCacheDir: stemCacheDir,
                localSetlistsDir: localSetlistsDir,
                localSongsDir: localSongsDir,
                autoSaveURL: autoSaveURL,
                shouldRemoveAutoSave: shouldRemoveAutoSave,
                additionalProtectedSongIds: additionalProtectedSongIds,
                additionalProtectedTrackIds: additionalProtectedTrackIds
            )

            // 3. Collect only downloaded, non-directory ubiquitous files (skip .notDownloaded & .icloud placeholders)
            let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isDirectoryKey]
            var urlsToEvict: [URL] = []

            for dir in cloudDirs {
                guard let contents = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: Array(keys),
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for itemURL in contents {
                    let itemVals = try? itemURL.resourceValues(forKeys: keys)
                    let isUbiquitous = itemVals?.isUbiquitousItem ?? fm.isUbiquitousItem(at: itemURL)
                    guard isUbiquitous else { continue }

                    if itemVals?.isDirectory == true {
                        if let enumerator = fm.enumerator(at: itemURL, includingPropertiesForKeys: Array(keys)) {
                            for case let child as URL in enumerator {
                                let name = child.lastPathComponent
                                if name.hasPrefix(".") && name.hasSuffix(".icloud") { continue }
                                // Keep lightweight metadata & artwork files locally so the built-in browser
                                // continues showing all Cloud Songs & Cloud Setlists with titles, keys, and art.
                                let ext = child.pathExtension.lowercased()
                                if ext == "json" || ext == "png" || ext == "jpg" || ext == "jpeg" { continue }
                                let childVals = try? child.resourceValues(forKeys: keys)
                                if childVals?.isDirectory == true { continue }
                                if childVals?.ubiquitousItemDownloadingStatus == .notDownloaded { continue }
                                urlsToEvict.append(child)
                            }
                        }
                    } else if itemVals?.ubiquitousItemDownloadingStatus != .notDownloaded {
                        let ext = itemURL.pathExtension.lowercased()
                        if ext != "json" && ext != "png" && ext != "jpg" && ext != "jpeg" {
                            urlsToEvict.append(itemURL)
                        }
                    }
                }
            }

            // 4. Evict downloaded ubiquitous files concurrently off the main thread
            if !urlsToEvict.isEmpty {
                DispatchQueue.concurrentPerform(iterations: urlsToEvict.count) { idx in
                    try? FileManager.default.evictUbiquitousItem(at: urlsToEvict[idx])
                }
            }

            await MainActor.run {
                self?.refreshSetlists()
                self?.refreshSongs()
            }
        }
    }

    /// Fires `startDownloadingUbiquitousItem` without blocking so iCloud Drive can pipeline downloads.
    public nonisolated static func triggerCloudDownload(at packageURL: URL) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: packageURL.path, isDirectory: &isDir) {
            if isDir.boolValue {
                if let enumerator = fm.enumerator(at: packageURL, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey]) {
                    for case let child as URL in enumerator {
                        if child.lastPathComponent.hasPrefix(".") && child.pathExtension == "icloud" {
                            try? fm.startDownloadingUbiquitousItem(at: child)
                        } else if let vals = try? child.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
                                  vals.ubiquitousItemDownloadingStatus == .notDownloaded || vals.ubiquitousItemDownloadingStatus == .downloaded {
                            try? fm.startDownloadingUbiquitousItem(at: child)
                        }
                    }
                }
            } else {
                var freshURL = URL(fileURLWithPath: packageURL.path)
                freshURL.removeAllCachedResourceValues()
                if let vals = try? freshURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
                   vals.ubiquitousItemDownloadingStatus == .notDownloaded || vals.ubiquitousItemDownloadingStatus == .downloaded {
                    try? fm.startDownloadingUbiquitousItem(at: freshURL)
                } else if fm.isUbiquitousItem(at: freshURL) {
                    try? fm.startDownloadingUbiquitousItem(at: freshURL)
                }
            }
        } else {
            let placeholder = packageURL.deletingLastPathComponent()
                .appendingPathComponent(".\(packageURL.lastPathComponent).icloud")
            if fm.fileExists(atPath: placeholder.path) {
                try? fm.startDownloadingUbiquitousItem(at: placeholder)
            } else {
                try? fm.startDownloadingUbiquitousItem(at: packageURL)
            }
        }
    }

    /// Triggers iCloud Drive / Google Drive / FileProvider download for any evicted `.icloud` placeholder
    /// files or dataless files inside `packageURL` (or for `packageURL` itself) and waits for local availability.
    /// Resets the timeout window whenever `fileAllocatedSize` increases so active transfers never time out mid-stream.
    public nonisolated static func ensureCloudItemDownloaded(at packageURL: URL, timeout: TimeInterval = 60.0, isCancelled: (() -> Bool)? = nil, progressHandler: ((Double) -> Void)? = nil) {
        let fm = FileManager.default
        let placeholder = packageURL.deletingLastPathComponent()
            .appendingPathComponent(".\(packageURL.lastPathComponent).icloud")
        let hasFile = fm.fileExists(atPath: packageURL.path)
        let hasPlaceholder = fm.fileExists(atPath: placeholder.path)
        // If neither the file nor an .icloud placeholder exists, there is nothing to download — return immediately.
        guard hasFile || hasPlaceholder else { return }
        if checkIsDownloaded(at: packageURL) {
            progressHandler?(1.0)
            return
        }

        triggerCloudDownload(at: packageURL)

        var deadline = Date().addingTimeInterval(timeout)
        var lastRetrigger = Date()
        let initialVals = try? packageURL.resourceValues(forKeys: [.fileSizeKey, .fileAllocatedSizeKey])
        var lastAllocated: Int = initialVals?.fileAllocatedSize ?? 0
        var lastReportedFrac: Double = 0.0

        while Date() < deadline && !checkIsDownloaded(at: packageURL) {
            if isCancelled?() == true { return }
            Thread.sleep(forTimeInterval: 0.15)
            var pollURL = URL(fileURLWithPath: packageURL.path)
            pollURL.removeAllCachedResourceValues()
            if let vals = try? pollURL.resourceValues(forKeys: [.fileSizeKey, .fileAllocatedSizeKey]) {
                let curAlloc = vals.fileAllocatedSize ?? 0
                let totalSize = vals.fileSize ?? 0
                if curAlloc > lastAllocated {
                    lastAllocated = curAlloc
                    // Active bytes are arriving on disk — extend idle timeout window
                    deadline = max(deadline, Date().addingTimeInterval(min(timeout, 45.0)))
                }
                if totalSize > 0 && curAlloc > 0 {
                    let frac = min(0.99, Double(curAlloc) / Double(totalSize))
                    if frac - lastReportedFrac >= 0.01 {
                        lastReportedFrac = frac
                        progressHandler?(frac)
                    }
                }
            }
            if Date().timeIntervalSince(lastRetrigger) >= 4.0 {
                lastRetrigger = Date()
                triggerCloudDownload(at: packageURL)
            }
        }
        if checkIsDownloaded(at: packageURL) {
            progressHandler?(1.0)
        }
    }

    /// Reads a small cloud file (such as `session.json`) using `NSFileCoordinator` so macOS FileProvider
    /// prioritizes the download immediately, bounded by `timeout` so offline devices never hang.
    public nonisolated static func coordinateReadSmallCloudFile(at fileURL: URL, timeout: TimeInterval = 15.0, forceLatest: Bool = false) -> Data? {
        if !forceLatest && checkIsDownloaded(at: fileURL) && !checkHasCloudUpdate(at: fileURL) {
            return try? Data(contentsOf: fileURL)
        }
        triggerCloudDownload(at: fileURL)
        let lock = NSLock()
        var resultData: Data? = nil
        let sem = DispatchSemaphore(value: 0)
        let coordinator = NSFileCoordinator()
        DispatchQueue.global(qos: .userInitiated).async {
            var coordError: NSError?
            coordinator.coordinate(readingItemAt: fileURL, options: [], error: &coordError) { readURL in
                let d = try? Data(contentsOf: readURL)
                lock.lock()
                resultData = d
                lock.unlock()
            }
            sem.signal()
        }
        if sem.wait(timeout: .now() + max(1.0, timeout)) == .timedOut {
            coordinator.cancel()
            return try? Data(contentsOf: fileURL)
        }
        lock.lock()
        let out = resultData
        lock.unlock()
        return out ?? (try? Data(contentsOf: fileURL))
    }

    public nonisolated static func checkIsDownloaded(at packageURL: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: packageURL.path) else {
            return false
        }
        var isDir: ObjCBool = false
        let resourceKeys: Set<URLResourceKey> = [
            .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemIsDownloadingKey,
            .fileSizeKey,
            .fileAllocatedSizeKey
        ]
        guard fm.fileExists(atPath: packageURL.path, isDirectory: &isDir), isDir.boolValue else {
            var freshURL = URL(fileURLWithPath: packageURL.path)
            freshURL.removeAllCachedResourceValues()
            if let vals = try? freshURL.resourceValues(forKeys: resourceKeys) {
                if vals.ubiquitousItemDownloadingStatus == .notDownloaded {
                    return false
                }
                if vals.ubiquitousItemIsDownloading == true {
                    return false
                }
                // On macOS FileProvider (Google Drive, OneDrive, Dropbox), dataless files have fileSize > 0 and fileAllocatedSize == 0
                if isCloudStorageURL(freshURL),
                   let size = vals.fileSize, size > 0,
                   let alloc = vals.fileAllocatedSize, alloc == 0 {
                    return false
                }
            }
            return true
        }
        if let enumerator = fm.enumerator(
            at: packageURL,
            includingPropertiesForKeys: Array(resourceKeys.union([.isDirectoryKey])),
            options: []
        ) {
            for case let child as URL in enumerator {
                let name = child.lastPathComponent
                if name.hasPrefix(".") && name.hasSuffix(".icloud") {
                    return false
                }
                if let vals = try? child.resourceValues(forKeys: resourceKeys.union([.isDirectoryKey])) {
                    if vals.isDirectory == true { continue }
                    if vals.ubiquitousItemDownloadingStatus == .notDownloaded {
                        return false
                    }
                    if vals.ubiquitousItemIsDownloading == true {
                        return false
                    }
                    if isCloudStorageURL(child),
                       let size = vals.fileSize, size > 0,
                       let alloc = vals.fileAllocatedSize, alloc == 0 {
                        return false
                    }
                }
            }
        }
        return true
    }

    /// Checks whether all audio stems referenced by `meta` are available locally on this device
    /// (either in `StemCache`, downloaded as `<CloudRoot>/Stems/<songId>.pbstems`, or downloaded inside `<CloudRoot>/Stems/` or `rootFolder`).
    public nonisolated static func areSongStemsDownloaded(meta: SongPackageMetadata, rootFolder: URL) -> Bool {
        let fm = FileManager.default
        let cloudStems = cloudStemsDirectoryURL
        let inferredStems = rootFolder
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Stems", isDirectory: true)
        let stemsRoots = [cloudStems, inferredStems].compactMap { $0 }

        // Check if the single atomic `<songId>.pbstems` pack is already downloaded
        for stemsRoot in stemsRoots {
            let packURL = PlaybackFileManager.shared.resolveCloudStemPackURL(cloudStemsDir: stemsRoot, songId: meta.id)
            if fm.fileExists(atPath: packURL.path) && checkIsDownloaded(at: packURL) {
                return true
            }
        }

        for tm in meta.tracks where !tm.relativeAudioPath.isEmpty {
            if PlaybackFileManager.shared.hasValidCachedStem(for: tm.id) {
                continue
            }
            if tm.relativeAudioPath.hasPrefix("cloudstems/") {
                let subPath = String(tm.relativeAudioPath.dropFirst("cloudstems/".count))
                let comps = subPath.split(separator: "/")
                if comps.count >= 2, let parsedSongId = UUID(uuidString: String(comps[0])) {
                    let packReady = stemsRoots.contains { root in
                        let p = PlaybackFileManager.shared.resolveCloudStemPackURL(cloudStemsDir: root, songId: parsedSongId)
                        return fm.fileExists(atPath: p.path) && checkIsDownloaded(at: p)
                    }
                    if packReady { continue }
                }
                let candidates = [cloudStems?.appendingPathComponent(subPath), inferredStems.appendingPathComponent(subPath)].compactMap { $0 }
                guard let existing = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
                    return false
                }
                if !checkIsDownloaded(at: existing) {
                    return false
                }
            } else {
                let localURL = rootFolder.appendingPathComponent(tm.relativeAudioPath)
                if !checkIsDownloaded(at: localURL) {
                    return false
                }
            }
        }
        return true
    }

    private nonisolated static func hasServerUpdateResourceValues(_ values: URLResourceValues) -> Bool {
        if values.ubiquitousItemHasUnresolvedConflicts == true {
            return true
        }
        // While an item is still uploading from this Mac, do not mistake it for an incoming server update.
        if values.ubiquitousItemIsUploading == true || values.ubiquitousItemIsUploaded == false {
            return false
        }
        return values.ubiquitousItemDownloadingStatus == .downloaded
    }

    /// Returns `true` when an iCloud Drive item has a newer version on the server (`.downloaded`
    /// stale local copy or unresolved conflict) compared to what is currently on disk.
    public nonisolated static func checkHasCloudUpdate(at packageURL: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: packageURL.path) else {
            return false
        }
        let keys: Set<URLResourceKey> = [
            .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemHasUnresolvedConflictsKey,
            .ubiquitousItemIsUploadingKey,
            .ubiquitousItemIsUploadedKey
        ]
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: packageURL.path, isDirectory: &isDir), isDir.boolValue else {
            var freshURL = URL(fileURLWithPath: packageURL.path)
            freshURL.removeAllCachedResourceValues()
            if let vals = try? freshURL.resourceValues(forKeys: keys), hasServerUpdateResourceValues(vals) {
                return true
            }
            return false
        }
        let jsonURL = packageURL.appendingPathComponent("session.json")
        if fm.fileExists(atPath: jsonURL.path) {
            var freshJson = URL(fileURLWithPath: jsonURL.path)
            freshJson.removeAllCachedResourceValues()
            if let vals = try? freshJson.resourceValues(forKeys: keys), hasServerUpdateResourceValues(vals) {
                return true
            }
        }
        if let enumerator = fm.enumerator(
            at: packageURL,
            includingPropertiesForKeys: Array(keys),
            options: []
        ) {
            for case let child as URL in enumerator {
                if let vals = try? child.resourceValues(forKeys: keys), hasServerUpdateResourceValues(vals) {
                    return true
                }
            }
        }
        return false
    }

    /// Sanitizes a title or name for safe filenames on macOS / iCloud / Dropbox / Google Drive
    public nonisolated static func sanitizedPackageFilename(_ rawName: String, ext: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = rawName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Untitled" : cleaned
        return base.lowercased().hasSuffix(".\(ext)") ? base : "\(base).\(ext)"
    }

    // MARK: - Direct Song Library Save & Import Helpers

    /// Exports a song from `engine` directly into the Local Song Library (`~/Library/Application Support/PeanutButter/Songs`) and refreshes the library list.
    @discardableResult
    public func saveSongToLocalLibrary(engine: MultitrackAudioEngine, songIndex: Int) throws -> URL {
        ensureDefaultDirectoriesExist()
        let song = (songIndex >= 0 && songIndex < engine.currentSetlist.songs.count)
            ? engine.currentSetlist.songs[songIndex]
            : engine.currentSong
        let rawTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Song" : song.title
        let fileName = Self.sanitizedPackageFilename(rawTitle, ext: "pbsong")
        let destURL = songsDirectory.appendingPathComponent(fileName)
        try engine.exportSongPackage(forSongIndex: songIndex, to: destURL, sanitizeForLibraryMaster: true)
        if let cloudRoot = cloudRootURL {
            JellyCloudMirror.shared.mirrorSongAsync(song, cloudRoot: cloudRoot)
        }
        refreshSongs()
        return destURL
    }

    /// Exports a song from `engine` directly into the connected Cloud Song Library (`<CloudRoot>/Songs`) and refreshes the library list.
    @discardableResult
    public func saveSongToCloudLibrary(engine: MultitrackAudioEngine, songIndex: Int) throws -> URL {
        guard let cloudDir = cloudSongsDirectory else {
            throw NSError(
                domain: "LibraryBrowserManager",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "No Cloud Library folder is connected. Connect a Cloud folder in Settings first."]
            )
        }
        try FileManager.default.createDirectory(at: cloudDir, withIntermediateDirectories: true)
        let song = (songIndex >= 0 && songIndex < engine.currentSetlist.songs.count)
            ? engine.currentSetlist.songs[songIndex]
            : engine.currentSong
        let rawTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Song" : song.title
        let fileName = Self.sanitizedPackageFilename(rawTitle, ext: "pbsong")
        let destURL = cloudDir.appendingPathComponent(fileName)
        try engine.exportSongPackage(forSongIndex: songIndex, to: destURL, sanitizeForLibraryMaster: true)
        if let cloudRoot = cloudRootURL {
            JellyCloudMirror.shared.mirrorSongAsync(song, cloudRoot: cloudRoot)
        }
        refreshSongs()
        return destURL
    }

    /// Copies one or more `.pbsong` / `.multitrack` packages from Finder directly into the Local or Cloud Song Library.
    @discardableResult
    public func importSongPackagesToLibrary(from urls: [URL], toCloud: Bool = false) throws -> Int {
        let targetDir: URL
        if toCloud {
            guard let cloudDir = cloudSongsDirectory else {
                throw NSError(
                    domain: "LibraryBrowserManager",
                    code: 404,
                    userInfo: [NSLocalizedDescriptionKey: "No Cloud Library folder is connected."]
                )
            }
            try FileManager.default.createDirectory(at: cloudDir, withIntermediateDirectories: true)
            targetDir = cloudDir
        } else {
            ensureDefaultDirectoriesExist()
            targetDir = songsDirectory
        }

        var importedCount = 0
        for sourceURL in urls {
            let ext = sourceURL.pathExtension.lowercased()
            guard ext == "pbsong" || ext == "multitrack" else { continue }
            let didAccess = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if didAccess { sourceURL.stopAccessingSecurityScopedResource() }
            }
            Self.ensureCloudItemDownloaded(at: sourceURL)
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let destFileName = Self.sanitizedPackageFilename(baseName, ext: ext)
            let destURL = targetDir.appendingPathComponent(destFileName)
            if sourceURL.standardizedFileURL != destURL.standardizedFileURL {
                try PlaybackFileManager.shared.copyLibraryPackage(from: sourceURL, to: destURL, isSong: true)
            }
            importedCount += 1
        }
        refreshSongs()
        return importedCount
    }

    // MARK: - Fast Metadata Scanning (No Audio Stems Loaded)

    private nonisolated static func scanSongsSync(in directory: URL, source: LibrarySource) -> [SongLibraryItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var results: [SongLibraryItem] = []
        for url in urls {
            let ext = url.pathExtension.lowercased()
            guard ext == "pbsong" || ext == "multitrack" else { continue }
            if let item = inspectSongPackage(at: url, source: source) {
                results.append(item)
            }
        }
        return results
    }

    private nonisolated static func scanSetlistsSync(in directory: URL, source: LibrarySource) -> (items: [SetlistLibraryItem], hadReadFailure: Bool) {
        let fm = FileManager.default
        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            if source == .cloud {
                PeanutButterLog.storage.error("Failed to enumerate cloud setlists directory \(directory.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            return ([], source == .cloud)
        }

        var results: [SetlistLibraryItem] = []
        var hadReadFailure = false
        for url in urls {
            guard url.pathExtension.lowercased() == "pbsession" else { continue }
            var itemReadFailed = false
            if let item = inspectSetlistPackage(at: url, source: source, cloudReadFailed: &itemReadFailed) {
                results.append(item)
            }
            if itemReadFailed {
                hadReadFailure = true
            }
        }
        return (results, hadReadFailure)
    }

    private nonisolated static func inspectSongPackage(at url: URL, source: LibrarySource) -> SongLibraryItem? {
        let fm = FileManager.default
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
        let modDate = values?.contentModificationDate ?? Date.distantPast
        let isDir = values?.isDirectory ?? false
        let downloaded = checkIsDownloaded(at: url)

        var jsonData: Data?
        var artwork: NSImage?

        if isDir {
            let jsonURL = url.appendingPathComponent("song.json")
            jsonData = try? Data(contentsOf: jsonURL)
            let artURL = url.appendingPathComponent("artwork.png")
            if fm.fileExists(atPath: artURL.path) {
                artwork = NSImage(contentsOf: artURL)
            }
        } else if downloaded {
            let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_scan_song_\(UUID().uuidString)")
            defer { try? fm.removeItem(at: tempDir) }

            try? PlaybackFileManager.shared.unzipSelectedEntries(
                archiveURL: url,
                entryPatterns: ["song.json", "artwork.png"],
                toFolderURL: tempDir,
                requiredRelativeFile: "song.json"
            )

            let jsonURL = tempDir.appendingPathComponent("song.json")
            jsonData = try? Data(contentsOf: jsonURL)
            let artURL = tempDir.appendingPathComponent("artwork.png")
            if fm.fileExists(atPath: artURL.path) {
                artwork = NSImage(contentsOf: artURL)
            }
        }

        if let data = jsonData,
           let meta = try? JSONDecoder().decode(SongPackageMetadata.self, from: data) {
            let duration = meta.tracks.compactMap { $0.duration }.max()
                ?? meta.sections.map { $0.endTime }.max()
                ?? 0.0
            let stemsDownloaded = (source == .local)
                ? true
                : (downloaded && areSongStemsDownloaded(meta: meta, rootFolder: url))
            return SongLibraryItem(
                id: url,
                url: url,
                title: meta.title.isEmpty ? url.deletingPathExtension().lastPathComponent : meta.title,
                artist: meta.artist,
                bpm: meta.bpm,
                musicalKey: meta.musicalKey,
                duration: duration,
                artwork: artwork,
                modifiedDate: modDate,
                source: source,
                isDownloaded: stemsDownloaded,
                songId: meta.id
            )
        }

        return SongLibraryItem(
            id: url,
            url: url,
            title: url.deletingPathExtension().lastPathComponent,
            artist: "",
            bpm: 120.0,
            musicalKey: "C",
            duration: 0,
            artwork: artwork,
            modifiedDate: modDate,
            source: source,
            isDownloaded: downloaded
        )
    }

    /// Returns the newest modification date between the `.pbsession` package itself and its inner `session.json`.
    public nonisolated static func packageModificationDate(at url: URL) -> Date {
        var freshRoot = URL(fileURLWithPath: url.path)
        freshRoot.removeAllCachedResourceValues()
        let values = try? freshRoot.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
        let rootMod = values?.contentModificationDate ?? Date.distantPast
        guard values?.isDirectory == true else { return rootMod }
        var freshJson = URL(fileURLWithPath: url.appendingPathComponent("session.json").path)
        freshJson.removeAllCachedResourceValues()
        let jsonMod = (try? freshJson.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
        return max(rootMod, jsonMod)
    }

    private nonisolated static func inspectSetlistPackage(at url: URL, source: LibrarySource, cloudReadFailed: inout Bool) -> SetlistLibraryItem? {
        let fm = FileManager.default
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
        let isDir = values?.isDirectory ?? false
        let modDate = packageModificationDate(at: url)
        let downloaded = checkIsDownloaded(at: url)
        let rawServerCloudUpdate = (source == .cloud) ? checkHasCloudUpdate(at: url) : false

        if let cached = setlistPackageCache.get(
            url: url,
            modDate: modDate,
            isDownloaded: downloaded,
            hasCloudUpdate: rawServerCloudUpdate,
            source: source
        ) {
            return cached
        }

        var jsonData: Data?
        var artworks: [NSImage] = []
        var pkgRoot: URL? = nil
        var cleanupTempDir: URL? = nil
        defer {
            if let dir = cleanupTempDir {
                try? fm.removeItem(at: dir)
            }
        }

        if isDir {
            let jsonURL = url.appendingPathComponent("session.json")
            let needsCloudFetch = (source == .cloud) && (rawServerCloudUpdate || !checkIsDownloaded(at: jsonURL) || checkHasCloudUpdate(at: jsonURL))
            if needsCloudFetch {
                if let coordinated = coordinateReadSmallCloudFile(at: jsonURL, timeout: 6.0, forceLatest: true) {
                    jsonData = coordinated
                } else {
                    do {
                        jsonData = try Data(contentsOf: jsonURL)
                    } catch {
                        cloudReadFailed = true
                        PeanutButterLog.storage.error("Failed reading cloud session.json at \(jsonURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }
            } else {
                do {
                    jsonData = try Data(contentsOf: jsonURL)
                } catch {
                    if source == .cloud {
                        cloudReadFailed = true
                        PeanutButterLog.storage.error("Failed reading cloud session.json at \(jsonURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
            pkgRoot = url
        } else if downloaded {
            let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_scan_sess_\(UUID().uuidString)")
            cleanupTempDir = tempDir

            try? PlaybackFileManager.shared.unzipSelectedEntries(
                archiveURL: url,
                entryPatterns: ["session.json", "songs/*/artwork.png"],
                toFolderURL: tempDir,
                requiredRelativeFile: "session.json"
            )

            let jsonURL = tempDir.appendingPathComponent("session.json")
            jsonData = try? Data(contentsOf: jsonURL)
            pkgRoot = tempDir
        }

        if let data = jsonData,
           let meta = try? JSONDecoder().decode(SessionPackageMetadata.self, from: data) {
            if let root = pkgRoot {
                for (idx, song) in meta.songEntries.enumerated() where artworks.count < 4 {
                    let songDir = PlaybackFileManager.resolveSessionSongDirectory(rootFolder: root, songId: song.id, fallbackIndex: idx)
                    if let img = NSImage(contentsOf: songDir.appendingPathComponent("artwork.png")) {
                        artworks.append(img)
                    }
                }
            }
            let name = meta.name.isEmpty ? url.deletingPathExtension().lastPathComponent : meta.name
            let songCount = meta.songEntries.count
            let totalDuration = meta.songEntries.reduce(0.0) { acc, song in
                let d = song.tracks.compactMap { $0.duration }.max()
                    ?? song.sections.map { $0.endTime }.max()
                    ?? 0.0
                return acc + d
            }
            let totalSec = max(0, Int(totalDuration.rounded()))
            let mins = totalSec / 60
            let secs = totalSec % 60
            let formattedDur = String(format: "%d:%02d", mins, secs)

            let effectiveScheduledDate = meta.scheduledDate ?? meta.date
            let dateFmt = DateFormatter()
            dateFmt.dateStyle = .medium
            dateFmt.timeStyle = .short
            let dateStr = dateFmt.string(from: effectiveScheduledDate)

            let allSongsDownloaded = (source == .local)
                ? true
                : (downloaded && meta.songEntries.allSatisfy { areSongStemsDownloaded(meta: $0, rootFolder: url) })

            let item = SetlistLibraryItem(
                id: url,
                url: url,
                name: name,
                songCount: songCount,
                formattedDate: dateStr,
                formattedDuration: formattedDur,
                artworks: artworks,
                modifiedDate: modDate,
                source: source,
                isDownloaded: allSongsDownloaded,
                hasCloudUpdate: rawServerCloudUpdate,
                changeDescription: meta.changeDescription,
                hasUnresolvedServerUpdate: rawServerCloudUpdate,
                lastSavedRevisionId: meta.lastSavedRevisionId,
                lastSavedByDeviceId: meta.lastSavedByDeviceId,
                scheduledDate: effectiveScheduledDate,
                serviceType: meta.serviceType
            )
            setlistPackageCache.set(
                url: url,
                modDate: modDate,
                isDownloaded: downloaded,
                hasCloudUpdate: rawServerCloudUpdate,
                source: source,
                item: item
            )
            return item
        }

        if source == .cloud {
            cloudReadFailed = true
        }
        let item = SetlistLibraryItem(
            id: url,
            url: url,
            name: url.deletingPathExtension().lastPathComponent,
            songCount: 0,
            formattedDate: "",
            formattedDuration: "0:00",
            artworks: artworks,
            modifiedDate: modDate,
            source: source,
            isDownloaded: downloaded,
            hasCloudUpdate: rawServerCloudUpdate,
            hasUnresolvedServerUpdate: rawServerCloudUpdate
        )
        return item
    }

    /// Fetches the latest `changeDescription` from `session.json` inside a `.pbsession` package or archive,
    /// coordinating a cloud download first so stale local copies do not show outdated or missing notes.
    public nonisolated static func fetchLatestChangeDescription(for packageURL: URL) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: packageURL.path, isDirectory: &isDir) else {
                return nil
            }
            let jsonData: Data?
            if isDir.boolValue {
                let jsonURL = packageURL.appendingPathComponent("session.json")
                jsonData = coordinateReadSmallCloudFile(at: jsonURL, timeout: 4.0, forceLatest: true)
                    ?? (try? Data(contentsOf: jsonURL))
            } else {
                let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_desc_fetch_\(UUID().uuidString)")
                defer { try? fm.removeItem(at: tempDir) }
                try? PlaybackFileManager.shared.unzipSelectedEntries(
                    archiveURL: packageURL,
                    entryPatterns: ["session.json"],
                    toFolderURL: tempDir,
                    requiredRelativeFile: "session.json"
                )
                let jsonURL = tempDir.appendingPathComponent("session.json")
                jsonData = try? Data(contentsOf: jsonURL)
            }
            guard let data = jsonData,
                  let meta = try? JSONDecoder().decode(SessionPackageMetadata.self, from: data),
                  let desc = meta.changeDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !desc.isEmpty else {
                return nil
            }
            return desc
        }.value
    }

    /// Loads lightweight song previews (title, key, BPM, duration, artwork) from a `.pbsession` package or archive.
    public nonisolated static func loadSetlistSongsPreview(for item: SetlistLibraryItem) -> [SetlistSongPreview] {
        let fm = FileManager.default
        let url = item.url
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let downloaded = checkIsDownloaded(at: url)

        var jsonData: Data?
        var pkgRoot: URL? = nil
        var cleanupTempDir: URL? = nil
        defer {
            if let dir = cleanupTempDir {
                try? fm.removeItem(at: dir)
            }
        }

        if isDir {
            let jsonURL = url.appendingPathComponent("session.json")
            let needsCloudFetch = (item.source == .cloud) && (
                item.hasCloudUpdate ||
                item.hasUnresolvedServerUpdate ||
                !checkIsDownloaded(at: jsonURL) ||
                checkHasCloudUpdate(at: jsonURL)
            )
            if needsCloudFetch {
                jsonData = coordinateReadSmallCloudFile(at: jsonURL, timeout: 4.0, forceLatest: true)
                    ?? (try? Data(contentsOf: jsonURL))
            } else {
                jsonData = try? Data(contentsOf: jsonURL)
            }
            pkgRoot = url
        } else if downloaded {
            let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_preview_sess_\(UUID().uuidString)")
            cleanupTempDir = tempDir

            try? PlaybackFileManager.shared.unzipSelectedEntries(
                archiveURL: url,
                entryPatterns: ["session.json", "songs/*/artwork.png"],
                toFolderURL: tempDir,
                requiredRelativeFile: "session.json"
            )

            jsonData = try? Data(contentsOf: tempDir.appendingPathComponent("session.json"))
            pkgRoot = tempDir
        }

        guard let data = jsonData,
              let meta = try? JSONDecoder().decode(SessionPackageMetadata.self, from: data) else {
            return []
        }

        return meta.songEntries.enumerated().map { idx, song in
            let dur = song.tracks.compactMap { $0.duration }.max()
                ?? song.sections.map { $0.endTime }.max()
                ?? 0.0
            let sig = "\(song.timeSignatureNumerator)/\(song.timeSignatureDenominator)"
            let songDownloaded = (item.source == .local)
                ? true
                : (downloaded && areSongStemsDownloaded(meta: song, rootFolder: url))
            var resolvedArtwork: NSImage? = song.artworkData.flatMap { NSImage(data: $0) }
            if resolvedArtwork == nil, let root = pkgRoot {
                let songDir = PlaybackFileManager.resolveSessionSongDirectory(rootFolder: root, songId: song.id, fallbackIndex: idx)
                resolvedArtwork = NSImage(contentsOf: songDir.appendingPathComponent("artwork.png"))
            }
            return SetlistSongPreview(
                id: song.id,
                title: song.title.isEmpty ? "Untitled Song" : song.title,
                artist: song.artist,
                bpm: song.bpm,
                musicalKey: song.effectiveMusicalKey,
                timeSignature: sig,
                duration: dur,
                artwork: resolvedArtwork,
                isDownloaded: songDownloaded
            )
        }
    }

    /// Evicts the local downloaded copy of a cloud setlist and its unshared cloud song stems
    /// (and StemCache / transposed WAV renders) from this device while leaving files in the cloud.
    public func removeSetlistFromDevice(_ item: SetlistLibraryItem) {
        let fm = FileManager.default
        let url = item.url

        // 1. Read this setlist's songEntries before evicting it
        let targetMeta = Self.readSessionMetadata(at: url)

        // 2. Collect song/track IDs still referenced by Local Setlists, Local Songs, and other downloaded Cloud Setlists
        let localProtected = Self.collectLocalProtectedIds(
            localSetlistsDir: setlistsDirectory,
            localSongsDir: songsDirectory
        )
        var stillNeededSongIds = localProtected.songIds
        var stillNeededTrackIds = localProtected.trackIds
        if let cloudDir = cloudSetlistsDirectory,
           let siblings = try? fm.contentsOfDirectory(at: cloudDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for sibling in siblings where sibling.pathExtension.lowercased() == "pbsession" {
                if sibling.standardizedFileURL == url.standardizedFileURL { continue }
                if let sibMeta = Self.readSessionMetadata(at: sibling),
                   sibMeta.songEntries.allSatisfy({ Self.areSongStemsDownloaded(meta: $0, rootFolder: sibling) }) {
                    for s in sibMeta.songEntries {
                        stillNeededSongIds.insert(s.id)
                        for t in s.tracks {
                            stillNeededTrackIds.insert(t.id)
                        }
                    }
                }
            }
        }

        // 3. Evict cloud stems & clear StemCache / transposed caches for songs not used elsewhere
        let stemCacheDir = PlaybackFileManager.shared.stemCacheDirectory
        let transposedDirs = (try? fm.contentsOfDirectory(at: stemCacheDir, includingPropertiesForKeys: nil)) ?? []

        if let meta = targetMeta {
            for song in meta.songEntries {
                if !stillNeededSongIds.contains(song.id) {
                    if let cStems = cloudStemsDirectory {
                        let packURL = PlaybackFileManager.shared.resolveCloudStemPackURL(cloudStemsDir: cStems, songId: song.id)
                        if fm.fileExists(atPath: packURL.path) {
                            Self.evictItemRecursively(at: packURL)
                        }
                        let stemsDir = cStems.appendingPathComponent(song.id.uuidString, isDirectory: true)
                        if fm.fileExists(atPath: stemsDir.path) {
                            Self.evictItemRecursively(at: stemsDir)
                        }
                    }
                    if let songsDir = cloudSongsDirectory {
                        let songFile = songsDir.appendingPathComponent(Self.sanitizedPackageFilename(song.title, ext: "pbsong"))
                        if fm.fileExists(atPath: songFile.path) {
                            Self.evictItemRecursively(at: songFile)
                        }
                    }
                    let songIdStr = song.id.uuidString
                    for dir in transposedDirs where dir.lastPathComponent.hasPrefix("transposed_") && dir.lastPathComponent.contains(songIdStr) {
                        try? fm.removeItem(at: dir)
                    }
                }
                for track in song.tracks where !stillNeededTrackIds.contains(track.id) {
                    let cached = PlaybackFileManager.shared.cachedStemURL(for: track.id)
                    if fm.fileExists(atPath: cached.path) {
                        try? fm.removeItem(at: cached)
                    }
                }
            }
        }

        // 4. Evict heavy files inside the .pbsession while preserving lightweight JSON & artwork metadata
        Self.evictItemRecursively(at: url)
        refreshSetlists()
        refreshSongs()
    }

    private nonisolated static func evictItemRecursively(at url: URL) {
        let fm = FileManager.default
        let isUbiquitous = (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) ?? fm.isUbiquitousItem(at: url)
        guard isUbiquitous else { return }
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let child as URL in enumerator {
                let ext = child.pathExtension.lowercased()
                if ext == "json" || ext == "png" || ext == "jpg" || ext == "jpeg" { continue }
                if (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
                try? fm.evictUbiquitousItem(at: child)
            }
        } else {
            let ext = url.pathExtension.lowercased()
            if ext != "json" && ext != "png" && ext != "jpg" && ext != "jpeg" {
                try? fm.evictUbiquitousItem(at: url)
            }
        }
    }

    private nonisolated static func readSessionMetadata(at url: URL) -> SessionPackageMetadata? {
        let fm = FileManager.default
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir {
            guard let data = try? Data(contentsOf: url.appendingPathComponent("session.json")) else { return nil }
            return try? JSONDecoder().decode(SessionPackageMetadata.self, from: data)
        }
        guard checkIsDownloaded(at: url) else { return nil }
        let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_meta_read_\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempDir) }
        try? PlaybackFileManager.shared.unzipSelectedEntries(
            archiveURL: url,
            entryPatterns: ["session.json"],
            toFolderURL: tempDir,
            requiredRelativeFile: "session.json"
        )
        guard let data = try? Data(contentsOf: tempDir.appendingPathComponent("session.json")) else { return nil }
        return try? JSONDecoder().decode(SessionPackageMetadata.self, from: data)
    }

    /// Deletes only the `.pbsession` file/package from either Local or Cloud Setlists,
    /// without deleting any songs from the user's song library.
    public func deleteSetlist(_ item: SetlistLibraryItem) throws {
        let deletedSetlistId: UUID? = (item.source == .cloud) ? Self.readSessionMetadata(at: item.url)?.id : nil
        let fm = FileManager.default
        if fm.fileExists(atPath: item.url.path) {
            try fm.removeItem(at: item.url)
        } else {
            let placeholder = item.url.deletingLastPathComponent()
                .appendingPathComponent(".\(item.url.lastPathComponent).icloud")
            if fm.fileExists(atPath: placeholder.path) {
                try fm.removeItem(at: placeholder)
            }
        }
        if item.source == .cloud, let cloudRoot = cloudRootURL {
            JellyCloudMirror.shared.removeSetlistAsync(
                setlistId: deletedSetlistId,
                setlistName: item.name,
                cloudRoot: cloudRoot
            )
        }
        refreshSetlists()
    }

    /// Deletes a `.pbsong` / `.multitrack` package from either Local or Cloud Songs library
    /// and refreshes the song library list.
    public func deleteSong(_ item: SongLibraryItem) throws {
        let deletedIdentity = (item.source == .cloud) ? Self.readSongChartIdentity(at: item.url) : nil
        let fm = FileManager.default
        if fm.fileExists(atPath: item.url.path) {
            try fm.removeItem(at: item.url)
        } else {
            let placeholder = item.url.deletingLastPathComponent()
                .appendingPathComponent(".\(item.url.lastPathComponent).icloud")
            if fm.fileExists(atPath: placeholder.path) {
                try fm.removeItem(at: placeholder)
            }
        }
        if item.source == .cloud, let identity = deletedIdentity, let cloudRoot = cloudRootURL {
            JellyCloudMirror.shared.removeSongAsync(songId: identity.songId, variantIds: identity.variantIds, cloudRoot: cloudRoot)
        }
        refreshSongs()
    }

    private nonisolated static func readSongChartIdentity(at url: URL) -> (songId: UUID, variantIds: [UUID])? {
        let fm = FileManager.default
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir {
            let jsonURL = url.appendingPathComponent("song.json")
            guard let data = try? Data(contentsOf: jsonURL),
                  let meta = try? JSONDecoder().decode(SongPackageMetadata.self, from: data) else { return nil }
            return (meta.id, meta.chartVariants?.map(\.id) ?? [])
        }
        guard checkIsDownloaded(at: url) else { return nil }
        let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_song_id_\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempDir) }
        try? PlaybackFileManager.shared.unzipSelectedEntries(
            archiveURL: url,
            entryPatterns: ["song.json"],
            toFolderURL: tempDir,
            requiredRelativeFile: "song.json"
        )
        guard let data = try? Data(contentsOf: tempDir.appendingPathComponent("song.json")),
              let meta = try? JSONDecoder().decode(SongPackageMetadata.self, from: data) else { return nil }
        return (meta.id, meta.chartVariants?.map(\.id) ?? [])
    }

    /// Scans existing Cloud Setlists & Songs (metadata only, never loading audio stems)
    /// and mirrors them into `<cloudRootURL>/Jelly/`.
    public func syncChartsToJellyFolder() {
        guard !isSyncingJellyFolder, let cloudRoot = cloudRootURL else { return }
        isSyncingJellyFolder = true
        jellySyncStatusMessage = "Syncing charts to Jelly folder..."
        Task.detached(priority: .utility) {
            do {
                let result = try JellyCloudMirror.shared.backfillCloudLibrarySync(cloudRoot: cloudRoot)
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isSyncingJellyFolder = false
                    var msg = "Synced \(result.setlistCount) set\(result.setlistCount == 1 ? "" : "s"), \(result.chartCount) chart\(result.chartCount == 1 ? "" : "s")"
                    if result.skippedOfflineCount > 0 {
                        msg += " (\(result.skippedOfflineCount) offline skipped)"
                    }
                    self.jellySyncStatusMessage = msg
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isSyncingJellyFolder = false
                    self.jellySyncStatusMessage = "Sync failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Updates any existing `.pbsong` copy of the given song in Local and/or Cloud Song Libraries.
    /// Returns the list of library locations updated ("Local", "Cloud").
    @discardableResult
    public func saveSongChangesToExistingLibraries(
        engine: MultitrackAudioEngine,
        songIndex: Int,
        preserveExistingLibraryArrangements: Bool = true
    ) throws -> [String] {
        let fm = FileManager.default
        let song = (songIndex >= 0 && songIndex < engine.currentSetlist.songs.count)
            ? engine.currentSetlist.songs[songIndex]
            : engine.currentSong
        let rawTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Song" : song.title
        let fileName = Self.sanitizedPackageFilename(rawTitle, ext: "pbsong")

        var updatedLocations: [String] = []

        let localMatch = songs.first(where: {
            $0.source == .local && $0.title.caseInsensitiveCompare(rawTitle) == .orderedSame
        })?.url ?? songsDirectory.appendingPathComponent(fileName)
        if fm.fileExists(atPath: localMatch.path) {
            try engine.exportSongPackage(
                forSongIndex: songIndex,
                to: localMatch,
                sanitizeForLibraryMaster: true,
                preserveExistingLibraryArrangements: preserveExistingLibraryArrangements
            )
            updatedLocations.append("Local")
        }

        if let cloudDir = cloudSongsDirectory {
            let cloudMatch = songs.first(where: {
                $0.source == .cloud && $0.title.caseInsensitiveCompare(rawTitle) == .orderedSame
            })?.url ?? cloudDir.appendingPathComponent(fileName)
            if fm.fileExists(atPath: cloudMatch.path) {
                try engine.exportSongPackage(
                    forSongIndex: songIndex,
                    to: cloudMatch,
                    sanitizeForLibraryMaster: true,
                    preserveExistingLibraryArrangements: preserveExistingLibraryArrangements
                )
                updatedLocations.append("Cloud")
                if let cloudRoot = cloudRootURL {
                    JellyCloudMirror.shared.mirrorSongAsync(song, cloudRoot: cloudRoot)
                }
            }
        }

        if !updatedLocations.isEmpty {
            refreshSongs()
        }
        return updatedLocations
    }

    func flushMetadataWritesForTesting() {
        metadataWriteQueue.sync {}
    }

    /// Updates `savedArrangements` (and missing `defaultSections`) in `song.json` on any existing Local/Cloud `.pbsong`
    /// packages asynchronously off the main thread, without re-exporting stems, `peaks.bin`, artwork, or chart sidecars.
    public func persistSongArrangementsToExistingLibrariesAsync(
        song: Song,
        sourceTrackNamesById: [UUID: String] = [:],
        preserveExistingLibraryArrangements: Bool = true,
        cloudSongsDirOverride: URL? = nil,
        localSongsDirOverride: URL? = nil,
        completion: (@MainActor ([String]) -> Void)? = nil
    ) {
        let rawTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Song" : song.title
        let fileName = Self.sanitizedPackageFilename(rawTitle, ext: "pbsong")

        let localDir = localSongsDirOverride ?? songsDirectory
        let localMatch: URL = {
            if localSongsDirOverride == nil,
               let match = songs.first(where: { $0.source == .local && $0.title.caseInsensitiveCompare(rawTitle) == .orderedSame }) {
                return match.url
            }
            return localDir.appendingPathComponent(fileName)
        }()

        let cloudMatch: URL? = {
            guard let cloudDir = cloudSongsDirOverride ?? cloudSongsDirectory else { return nil }
            if cloudSongsDirOverride == nil,
               let match = songs.first(where: { $0.source == .cloud && $0.title.caseInsensitiveCompare(rawTitle) == .orderedSame }) {
                return match.url
            }
            return cloudDir.appendingPathComponent(fileName)
        }()

        let incomingArrangements = song.savedArrangements
        let incomingDefaultSections = song.defaultSections
        let trackNamesById = sourceTrackNamesById
        let preserveExisting = preserveExistingLibraryArrangements

        metadataWriteQueue.async { [weak self] in
            let fm = FileManager.default
            let decoder = JSONDecoder()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

            func patchPackage(at pkgURL: URL) -> Bool {
                let songJsonURL = pkgURL.appendingPathComponent("song.json")
                guard fm.fileExists(atPath: songJsonURL.path),
                      let data = try? Data(contentsOf: songJsonURL),
                      var meta = try? decoder.decode(SongPackageMetadata.self, from: data) else {
                    return false
                }

                let targetTracks = meta.tracks.map { (id: $0.id, name: $0.name, role: $0.role) }
                let mappedIncoming: [SavedArrangement]
                if !trackNamesById.isEmpty && !targetTracks.isEmpty {
                    mappedIncoming = incomingArrangements.map {
                        PlaybackImporter.remapArrangementTrackIDs($0, sourceTrackNamesById: trackNamesById, targetTracks: targetTracks)
                    }
                } else {
                    mappedIncoming = incomingArrangements
                }

                if preserveExisting {
                    var merged = mappedIncoming
                    for diskArr in meta.savedArrangements {
                        let normName = diskArr.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if let idx = merged.firstIndex(where: {
                            $0.id == diskArr.id || (!normName.isEmpty && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normName)
                        }) {
                            if (merged[idx].trackMixStates ?? []).isEmpty,
                               let mix = diskArr.trackMixStates, !mix.isEmpty {
                                merged[idx].trackMixStates = mix
                            }
                            if merged[idx].automationPoints.isEmpty,
                               !diskArr.automationPoints.isEmpty {
                                merged[idx].automationPoints = diskArr.automationPoints
                            }
                            if merged[idx].clickGuideState == nil {
                                merged[idx].clickGuideState = diskArr.clickGuideState
                            }
                            if merged[idx].padTransitionState == nil {
                                merged[idx].padTransitionState = diskArr.padTransitionState
                            }
                        } else {
                            merged.append(diskArr)
                        }
                    }
                    meta.savedArrangements = merged
                } else {
                    meta.savedArrangements = mappedIncoming
                }

                if meta.defaultSections.isEmpty && !incomingDefaultSections.isEmpty {
                    meta.defaultSections = incomingDefaultSections
                }

                do {
                    let encoded = try encoder.encode(meta)
                    try PlaybackFileManager.shared.coordinatedWriteData(encoded, to: songJsonURL)
                    return true
                } catch {
                    return false
                }
            }

            var updatedLocations: [String] = []
            if patchPackage(at: localMatch) {
                updatedLocations.append("Local")
            }
            if let cloudURL = cloudMatch, patchPackage(at: cloudURL) {
                updatedLocations.append("Cloud")
            }

            Task { @MainActor [weak self] in
                if !updatedLocations.isEmpty {
                    self?.refreshSongs()
                }
                completion?(updatedLocations)
            }
        }
    }

    /// Surgically updates only the chart fields (`chart`, `chartPdfData`, `chartVariants`, `skipInJellyCharts`)
    /// and `charts/` sidecars on existing Local/Cloud Library `.pbsong` packages for `song`,
    /// leaving stems, arrangements, sections, mix, and cues untouched.
    @discardableResult
    public func persistSongChartsToExistingLibraries(
        song: Song,
        cloudSongsDirOverride: URL? = nil,
        localSongsDirOverride: URL? = nil,
        cloudRootOverride: URL? = nil
    ) -> [String] {
        let fm = FileManager.default
        let rawTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Song" : song.title
        let fileName = Self.sanitizedPackageFilename(rawTitle, ext: "pbsong")

        var updatedLocations: [String] = []
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        func updatePackage(at pkgURL: URL) -> Bool {
            let songJsonURL = pkgURL.appendingPathComponent("song.json")
            let data: Data? = {
                if Self.isCloudStorageURL(songJsonURL) && !Self.checkIsDownloaded(at: songJsonURL) {
                    return Self.coordinateReadSmallCloudFile(at: songJsonURL, timeout: 5.0)
                }
                if fm.fileExists(atPath: songJsonURL.path), let local = try? Data(contentsOf: songJsonURL) {
                    return local
                }
                return Self.coordinateReadSmallCloudFile(at: songJsonURL, timeout: 5.0)
            }()
            guard let data,
                  var meta = try? decoder.decode(SongPackageMetadata.self, from: data) else {
                return false
            }

            let resolvedVariants = song.resolvedChartVariants
            meta.chart = song.chart
            meta.chartPdfData = song.chartPdfData
            meta.chartVariants = resolvedVariants.isEmpty ? nil : resolvedVariants.map { variant in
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
            }
            meta.skipInJellyCharts = song.skipInJellyCharts ? true : nil
            meta.chartsUpdatedAt = song.chartsUpdatedAt ?? Date()

            do {
                let encoded = try encoder.encode(meta)
                try PlaybackFileManager.shared.coordinatedWriteData(encoded, to: songJsonURL)
                try PlaybackFileManager.shared.writeChartVariantSidecars(for: song, into: pkgURL)
                return true
            } catch {
                return false
            }
        }

        let localDir = localSongsDirOverride ?? songsDirectory
        let localMatch: URL = {
            if localSongsDirOverride == nil {
                if let idMatch = songs.first(where: {
                    $0.source == .local && ($0.songId == song.sourceSongId || $0.songId == song.id)
                }) {
                    return idMatch.url
                }
                if let titleMatch = songs.first(where: {
                    $0.source == .local && $0.title.caseInsensitiveCompare(rawTitle) == .orderedSame
                }) {
                    return titleMatch.url
                }
            }
            return localDir.appendingPathComponent(fileName)
        }()
        if updatePackage(at: localMatch) {
            updatedLocations.append("Local")
        }

        if let cloudDir = cloudSongsDirOverride ?? cloudSongsDirectory {
            let cloudMatch: URL = {
                if cloudSongsDirOverride == nil {
                    if let idMatch = songs.first(where: {
                        $0.source == .cloud && ($0.songId == song.sourceSongId || $0.songId == song.id)
                    }) {
                        return idMatch.url
                    }
                    if let titleMatch = songs.first(where: {
                        $0.source == .cloud && $0.title.caseInsensitiveCompare(rawTitle) == .orderedSame
                    }) {
                        return titleMatch.url
                    }
                }
                return cloudDir.appendingPathComponent(fileName)
            }()
            if updatePackage(at: cloudMatch) {
                updatedLocations.append("Cloud")
            }
        }

        let hasAnyChart = !song.resolvedChartVariants.isEmpty || song.chart != nil
        if hasAnyChart, let effectiveCloudRoot = cloudRootOverride ?? (cloudSongsDirOverride == nil ? cloudRootURL : nil) {
            if cloudRootOverride != nil {
                try? JellyCloudMirror.shared.mirrorSongSync(song, cloudRoot: effectiveCloudRoot)
            } else {
                JellyCloudMirror.shared.mirrorSongAsync(song, cloudRoot: effectiveCloudRoot)
            }
            if !updatedLocations.contains("Cloud") {
                updatedLocations.append("Cloud")
            }
        }

        return updatedLocations
    }

    public func hasExistingLibraryCopy(for song: Song) -> Bool {
        let fm = FileManager.default
        let rawTitle = song.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Song" : song.title
        let fileName = Self.sanitizedPackageFilename(rawTitle, ext: "pbsong")
        if songs.contains(where: { $0.title.caseInsensitiveCompare(rawTitle) == .orderedSame }) { return true }
        if fm.fileExists(atPath: songsDirectory.appendingPathComponent(fileName).path) { return true }
        if let cloudDir = cloudSongsDirectory,
           fm.fileExists(atPath: cloudDir.appendingPathComponent(fileName).path) {
            return true
        }
        return false
    }
}

// MARK: - Recursive FSEvents & Cloud Setlist NSFilePresenter

internal final class RecursiveDirectoryFSEventWatcher: @unchecked Sendable {
    private final class CallbackBox: @unchecked Sendable {
        let onEvents: @Sendable ([String]) -> Void
        init(_ onEvents: @escaping @Sendable ([String]) -> Void) {
            self.onEvents = onEvents
        }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.peanutbutter.fsevents.cloudsetlists", qos: .utility)
    private var stream: FSEventStreamRef?

    init?(rootURL: URL, latency: TimeInterval = 0.25, onEvents: @escaping @Sendable ([String]) -> Void) {
        let box = CallbackBox(onEvents)
        let pathsToWatch = [rootURL.path] as CFArray
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer
        )
        let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPaths, _, _ in
            guard let info = clientCallBackInfo else { return }
            let callbackBox = Unmanaged<CallbackBox>.fromOpaque(info).takeUnretainedValue()
            let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            var changedPaths: [String] = []
            changedPaths.reserveCapacity(numEvents)
            for idx in 0..<numEvents {
                if let raw = CFArrayGetValueAtIndex(cfArray, idx) {
                    let cfStr = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue()
                    changedPaths.append(cfStr as String)
                }
            }
            if !changedPaths.isEmpty {
                callbackBox.onEvents(changedPaths)
            }
        }

        var createdStream: FSEventStreamRef?
        withExtendedLifetime(box) {
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(box).toOpaque(),
                retain: { info in
                    guard let info else { return nil }
                    _ = Unmanaged<CallbackBox>.fromOpaque(info).retain()
                    return UnsafeRawPointer(info)
                },
                release: { info in
                    guard let info else { return }
                    Unmanaged<CallbackBox>.fromOpaque(info).release()
                },
                copyDescription: nil
            )
            createdStream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                pathsToWatch,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                latency,
                flags
            )
        }
        guard let stream = createdStream else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        if !FSEventStreamStart(stream) {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            return nil
        }
    }

    func stop() {
        lock.lock()
        let activeStream = stream
        stream = nil
        lock.unlock()
        guard let activeStream else { return }
        FSEventStreamStop(activeStream)
        FSEventStreamInvalidate(activeStream)
        FSEventStreamRelease(activeStream)
    }

    deinit {
        stop()
    }
}

private final class CloudSetlistFilePresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue
    private let onChange: @Sendable () -> Void

    init(url: URL, onChange: @escaping @Sendable () -> Void) {
        self.presentedItemURL = url
        let opQueue = OperationQueue()
        opQueue.name = "com.peanutbutter.cloudsetlist.presenter"
        opQueue.maxConcurrentOperationCount = 1
        opQueue.qualityOfService = .utility
        self.presentedItemOperationQueue = opQueue
        self.onChange = onChange
        super.init()
    }

    func presentedItemDidChange() {
        onChange()
    }

    func presentedSubitemDidChange(at url: URL) {
        if url.lastPathComponent == "session.json" ||
            url.standardizedFileURL == presentedItemURL?.standardizedFileURL {
            onChange()
        }
    }
}
