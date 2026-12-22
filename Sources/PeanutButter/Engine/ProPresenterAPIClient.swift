import Foundation
import Network
import Combine

/// Native ProPresenter 7+ (through v21+) HTTP Network API client with:
/// - Strict serial FIFO trigger queue, monotonic 1.2s stale-cue TTL, and generation superseding
/// - Zero third-party dependencies (`URLSession` + `NWBrowser` Bonjour discovery for `_pro7._tcp` & `_pro6proremote._tcp`)
/// - Local-only `UserDefaults` configuration (never synced into `.pbsession` files) for Backup Rig safety
@MainActor
public final class ProPresenterAPIClient: ObservableObject {
    public static let shared = ProPresenterAPIClient()

    // MARK: - Types

    public enum ConnectionState: Equatable, Sendable {
        case disconnected
        case checking
        case connected(hostDescription: String)
        case error(String)
    }

    public enum CommandKind: Sendable, Equatable {
        case songStart
        case chaseCue
        case timelineCue
        case manualTest
    }

    public struct DiscoveredProPInstance: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let host: String
        public let port: Int
        public let hostDescription: String?

        public init(id: String, name: String, host: String, port: Int, hostDescription: String? = nil) {
            self.id = id
            self.name = name
            self.host = host
            self.port = port
            self.hostDescription = hostDescription
        }
    }

    private struct QueuedCommand {
        let request: URLRequest
        let kind: CommandKind
        let enqueuedUptime: TimeInterval
        let generation: UInt64
    }

    private enum DefaultsKeys {
        static let isEnabled = "PB_ProP_isEnabled"
        static let host = "PB_ProP_host"
        static let port = "PB_ProP_port"
        static let suppressBackupRig = "PB_ProP_suppressOutputForBackupRig"
        static let muteFollowsMIDIMute = "PB_ProP_muteFollowsMIDIMute"
        static let chaseOnSectionJump = "PB_ProP_chaseOnSectionJump"
        static let selectedPlaylistUUID = "PB_ProP_selectedPlaylistUUID"
        static let selectedLibraryName = "PB_ProP_selectedLibraryName"
    }

    public static let staleCueTTLSeconds: TimeInterval = 1.2
    private nonisolated static let strictPathSegmentAllowed = CharacterSet.urlPathAllowed.subtracting(
        CharacterSet(charactersIn: "/?&#%")
    )

    // MARK: - Dependencies

    private let userDefaults: UserDefaults
    private let triggerSession: URLSession
    private let browseSession: URLSession
    private let nowProvider: @Sendable () -> TimeInterval

    // MARK: - Persisted Local Settings

    @Published public var isEnabled: Bool {
        didSet { userDefaults.set(isEnabled, forKey: DefaultsKeys.isEnabled) }
    }

    @Published public var host: String {
        didSet { userDefaults.set(host, forKey: DefaultsKeys.host) }
    }

    @Published public var port: Int {
        didSet {
            let clamped = max(1, min(65535, port))
            if clamped != port {
                port = clamped
                return
            }
            userDefaults.set(port, forKey: DefaultsKeys.port)
        }
    }

    @Published public var suppressOutputForBackupRig: Bool {
        didSet { userDefaults.set(suppressOutputForBackupRig, forKey: DefaultsKeys.suppressBackupRig) }
    }

    @Published public var muteFollowsMIDIMute: Bool {
        didSet { userDefaults.set(muteFollowsMIDIMute, forKey: DefaultsKeys.muteFollowsMIDIMute) }
    }

    @Published public var chaseOnSectionJump: Bool {
        didSet { userDefaults.set(chaseOnSectionJump, forKey: DefaultsKeys.chaseOnSectionJump) }
    }

    @Published public var selectedPlaylistUUID: String? {
        didSet { userDefaults.set(selectedPlaylistUUID, forKey: DefaultsKeys.selectedPlaylistUUID) }
    }

    @Published public var selectedLibraryName: String? {
        didSet { userDefaults.set(selectedLibraryName, forKey: DefaultsKeys.selectedLibraryName) }
    }

    // MARK: - Published Live State & Caches

    @Published public private(set) var connectionState: ConnectionState = .disconnected
    @Published public private(set) var cachedLibraries: [ProPLibrary] = []
    @Published public private(set) var cachedPlaylistTree: [ProPPlaylistNode] = []
    @Published public private(set) var cachedPlaylistItems: [String: [ProPPlaylistItem]] = [:]
    @Published public private(set) var cachedLibraryItems: [String: [ProPIdentifier]] = [:]
    @Published public private(set) var cachedMacros: [ProPMacro] = []
    @Published public private(set) var cachedLooks: [ProPLook] = []
    @Published public private(set) var presentationCache: [String: ProPPresentation] = [:]
    @Published public private(set) var discoveredInstances: [DiscoveredProPInstance] = []
    @Published public private(set) var isScanningNetwork: Bool = false
    @Published public private(set) var lastTriggerDebugStatus: String? = nil

    public var availablePlaylists: [ProPPlaylistNode] {
        cachedPlaylistTree.flatMap { $0.flattenedPlaylists() }
    }

    public var shouldMuteWithMIDIMute: Bool {
        isEnabled && muteFollowsMIDIMute
    }

    // MARK: - Serial FIFO Queue State

    private var pendingCommands: [QueuedCommand] = []
    private var activeGeneration: UInt64 = 0
    private var drainTask: Task<Void, Never>? = nil
    private var inFlightKind: CommandKind? = nil
    private var inFlightURLTask: URLSessionDataTask? = nil
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    // MARK: - Bonjour State

    private var bonjourBrowsers: [NWBrowser] = []
    private var bonjourQueue = DispatchQueue(label: "com.peanutbutter.propresenter.bonjour", qos: .utility)
    private var activeResolvers: [UUID: NWConnection] = [:]
    private var verifiedEndpointKeys: Set<String> = []

    // MARK: - Initialization

    public init(
        userDefaults: UserDefaults = .standard,
        triggerSession: URLSession? = nil,
        browseSession: URLSession? = nil,
        nowProvider: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.userDefaults = userDefaults
        self.nowProvider = nowProvider

        if let triggerSession {
            self.triggerSession = triggerSession
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 1.5
            cfg.timeoutIntervalForResource = 2.0
            cfg.httpMaximumConnectionsPerHost = 2
            cfg.waitsForConnectivity = false
            cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            self.triggerSession = URLSession(configuration: cfg)
        }

        if let browseSession {
            self.browseSession = browseSession
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 4.0
            cfg.timeoutIntervalForResource = 6.0
            cfg.waitsForConnectivity = false
            cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            self.browseSession = URLSession(configuration: cfg)
        }

        self.isEnabled = userDefaults.object(forKey: DefaultsKeys.isEnabled) as? Bool ?? false
        let storedHost = userDefaults.string(forKey: DefaultsKeys.host)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.host = (storedHost?.isEmpty == false) ? storedHost! : "127.0.0.1"
        let storedPort = userDefaults.object(forKey: DefaultsKeys.port) as? Int ?? 50001
        self.port = max(1, min(65535, storedPort))
        self.suppressOutputForBackupRig = userDefaults.object(forKey: DefaultsKeys.suppressBackupRig) as? Bool ?? false
        self.muteFollowsMIDIMute = userDefaults.object(forKey: DefaultsKeys.muteFollowsMIDIMute) as? Bool ?? true
        self.chaseOnSectionJump = userDefaults.object(forKey: DefaultsKeys.chaseOnSectionJump) as? Bool ?? true
        self.selectedPlaylistUUID = userDefaults.string(forKey: DefaultsKeys.selectedPlaylistUUID)
        self.selectedLibraryName = userDefaults.string(forKey: DefaultsKeys.selectedLibraryName)
    }

    // MARK: - URL Construction & Encoding

    public nonisolated static func encodePathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: strictPathSegmentAllowed) ?? value
    }

    public var baseURL: URL? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let formattedHost = (trimmed.contains(":") && !trimmed.hasPrefix("[")) ? "[\(trimmed)]" : trimmed
        let clampedPort = max(1, min(65535, port))
        return URL(string: "http://\(formattedHost):\(clampedPort)")
    }

    private func makeURL(pathSegments: [String], customBase: URL? = nil) -> URL? {
        guard let root = customBase ?? baseURL else { return nil }
        let encoded = pathSegments.map { Self.encodePathSegment($0) }.joined(separator: "/")
        return URL(string: "\(root.absoluteString)/\(encoded)")
    }

    private func makeGetRequest(pathSegments: [String], customBase: URL? = nil) -> URLRequest? {
        guard let url = makeURL(pathSegments: pathSegments, customBase: customBase) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return req
    }

    // MARK: - Slide Index Drift Resolution

    /// Resolves a `.triggerSlide` cue's live flat 0-based slide index against a cached `ProPPresentation`
    /// in strict priority order:
    /// 1. Exact `(groupName, groupSlideIndex)` matching normalized `slidePreviewText` (or empty preview text)
    /// 2. Normalized `slidePreviewText` match anywhere within `groupName` (handles slide inserted/deleted in group)
    /// 3. Unverified `(groupName, groupSlideIndex)` within `groupName` (handles in-place lyric typo fix)
    /// 4. Stored `slideIndex` fallback
    public nonisolated static func resolveSlideIndex(
        presentation: ProPPresentation?,
        storedSlideIndex: Int,
        groupName: String?,
        groupSlideIndex: Int?,
        slidePreviewText: String?
    ) -> Int {
        guard let presentation, let rawGroupName = groupName, !rawGroupName.isEmpty else {
            return max(0, storedSlideIndex)
        }
        let targetGroup = rawGroupName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matchingGroups = presentation.groups.filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == targetGroup
        }
        guard !matchingGroups.isEmpty else {
            return max(0, storedSlideIndex)
        }
        // When multiple occurrences of a group exist (repeated Chorus/Verse in an expanded arrangement),
        // pick the occurrence whose slide index is closest to `storedSlideIndex`.
        let matchedGroup: ProPGroup
        if matchingGroups.count == 1 {
            matchedGroup = matchingGroups[0]
        } else {
            matchedGroup = matchingGroups.min(by: { a, b in
                let aIdx = (groupSlideIndex.flatMap { a.slides.indices.contains($0) ? a.slides[$0].slideIndex : nil }) ?? a.slides.first?.slideIndex ?? 0
                let bIdx = (groupSlideIndex.flatMap { b.slides.indices.contains($0) ? b.slides[$0].slideIndex : nil }) ?? b.slides.first?.slideIndex ?? 0
                return abs(aIdx - storedSlideIndex) < abs(bIdx - storedSlideIndex)
            }) ?? matchingGroups[0]
        }

        let normPreview = normalizeSlideText(slidePreviewText ?? "")

        // 1. Exact (groupName, groupSlideIndex) verified against preview text (when provided)
        if let gIdx = groupSlideIndex, gIdx >= 0, gIdx < matchedGroup.slides.count {
            let candidate = matchedGroup.slides[gIdx]
            if normPreview.isEmpty || normalizeSlideText(candidate.text) == normPreview {
                return candidate.slideIndex
            }
        }

        // 2. Normalized slidePreviewText match anywhere inside matchedGroup
        if !normPreview.isEmpty,
           let textMatch = matchedGroup.slides.first(where: { normalizeSlideText($0.text) == normPreview }) {
            return textMatch.slideIndex
        }

        // 3. Unverified (groupName, groupSlideIndex) (handles in-place lyric typo fix even if earlier groups changed)
        if let gIdx = groupSlideIndex, gIdx >= 0, gIdx < matchedGroup.slides.count {
            return matchedGroup.slides[gIdx].slideIndex
        }

        // 4. Stored flat slideIndex fallback
        return max(0, storedSlideIndex)
    }

    private nonisolated static func normalizeSlideText(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Title Normalization

    public nonisolated static func normalizeSongTitle(_ raw: String) -> String {
        var s = raw.lowercased()
        // Strip parenthesized / bracketed qualifiers like (Live), [Acoustic], (Key of G)
        let bracketPattern = #"\s*[\(\[][^\)\]]*[\)\]]"#
        s = s.replacingOccurrences(of: bracketPattern, with: " ", options: .regularExpression)
        // Strip trailing dash suffixes like "- Live", "- Acoustic", "- Key of D"
        let trailingSuffixPattern = #"\s+-\s+(live|acoustic|radio|studio|short|extended|instrumental|key of [a-g][b#]?|multitrack).*$"#
        s = s.replacingOccurrences(of: trailingSuffixPattern, with: "", options: .regularExpression)
        // Replace punctuation with spaces
        let kept = s.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return " "
        }
        return String(kept)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Live Trigger APIs (Non-Blocking Serial FIFO Queue)

    public func fireSongStart(
        target: ProPresenterSongTarget,
        isMidSongStart: Bool,
        isManualTest: Bool = false
    ) {
        guard isManualTest || (isEnabled && !suppressOutputForBackupRig) else { return }

        var requests: [URLRequest] = []

        // 1. Audience Look FIRST so Slide 1 never flashes under the previous song's Look
        if let lookId = target.songStartLookId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !lookId.isEmpty,
           let req = makeGetRequest(pathSegments: ["v1", "look", lookId, "trigger"]) {
            requests.append(req)
        }

        // 2. Song-Start Macro
        if let macroId = target.songStartMacroId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !macroId.isEmpty,
           let req = makeGetRequest(pathSegments: ["v1", "macro", macroId, "trigger"]) {
            requests.append(req)
        }

        // 3. Focus vs. Trigger Slide 1 (NEVER trigger Slide 1 on mid-song start/resume)
        let shouldTriggerFirstSlide = (target.triggerMode == .triggerFirstSlide) && !isMidSongStart
        let plUUID = target.playlistUUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let presUUID = target.presentationUUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !plUUID.isEmpty {
            if !shouldTriggerFirstSlide {
                // Playlist Focus Only / mid-song resume: focus the playlist ONLY.
                // Do NOT call `/v1/presentation/{uuid}/focus`, which kicks ProPresenter out to the Library.
                if let req = makeGetRequest(pathSegments: ["v1", "playlist", plUUID, "focus"]) {
                    requests.append(req)
                }
            } else if let resolvedIdx = resolvePlaylistItemIndex(for: target, playlistUUID: plUUID) {
                // Playlist Trigger Slide 1: focus playlist -> trigger item by index -> focus active playlist presentation
                if let focusPlReq = makeGetRequest(pathSegments: ["v1", "playlist", plUUID, "focus"]) {
                    requests.append(focusPlReq)
                }
                if let triggerReq = makeGetRequest(pathSegments: ["v1", "playlist", plUUID, String(resolvedIdx), "trigger"]) {
                    requests.append(triggerReq)
                }
                if let focusActiveReq = makeGetRequest(pathSegments: ["v1", "playlist", "active", "presentation", "focus"]) {
                    requests.append(focusActiveReq)
                }
            } else if !presUUID.isEmpty,
                      let req = makeGetRequest(pathSegments: ["v1", "presentation", presUUID, "trigger"]) {
                requests.append(req)
            }
        } else if !presUUID.isEmpty {
            let suffix = shouldTriggerFirstSlide ? "trigger" : "focus"
            if let req = makeGetRequest(pathSegments: ["v1", "presentation", presUUID, suffix]) {
                requests.append(req)
            }
        }

        guard !requests.isEmpty else { return }
        enqueueBatch(requests, kind: isManualTest ? .manualTest : .songStart)
    }

    public func fire(
        cue: ProPresenterCue,
        songTarget: ProPresenterSongTarget?,
        kind: CommandKind = .timelineCue
    ) {
        guard kind == .manualTest || (isEnabled && !suppressOutputForBackupRig) else { return }
        guard let req = buildRequest(for: cue.action, songTarget: songTarget) else { return }
        enqueueBatch([req], kind: kind)
    }

    public func fireChaseBatch(
        cues: [ProPresenterCue],
        songTarget: ProPresenterSongTarget?
    ) {
        guard isEnabled && !suppressOutputForBackupRig else { return }
        let requests = cues.compactMap { buildRequest(for: $0.action, songTarget: songTarget) }
        guard !requests.isEmpty else { return }
        enqueueBatch(requests, kind: .chaseCue)
    }

    public func buildRequest(
        for action: ProPresenterCueAction,
        songTarget: ProPresenterSongTarget?
    ) -> URLRequest? {
        switch action {
        case let .triggerSlide(cuePresUUID, slideIndex, groupName, groupSlideIndex, slidePreviewText):
            let effectivePres = resolvedPresentationSegment(cuePresUUID: cuePresUUID, songTarget: songTarget)
            let rawCached = (effectivePres == "active") ? nil : presentationCache[effectivePres]
            let cachedPres = rawCached?.expandedForArrangement(named: songTarget?.arrangementName)
            // Guard: when a playlist item uses a custom ProPresenter arrangement and our cache is still
            // Master-only (not expanded), do NOT overwrite `slideIndex` with a Master group offset!
            let resolvedIndex: Int
            if let target = songTarget, target.hasCustomArrangement, !(cachedPres?.isExpandedArrangement ?? false) {
                resolvedIndex = max(0, slideIndex)
            } else {
                resolvedIndex = Self.resolveSlideIndex(
                    presentation: cachedPres,
                    storedSlideIndex: slideIndex,
                    groupName: groupName,
                    groupSlideIndex: groupSlideIndex,
                    slidePreviewText: slidePreviewText
                )
            }
            if let target = songTarget,
               let plUUID = target.playlistUUID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !plUUID.isEmpty,
               (cuePresUUID == nil || cuePresUUID?.isEmpty == true || cuePresUUID == target.presentationUUID),
               let itemIdx = resolvePlaylistItemIndex(for: target, playlistUUID: plUUID) {
                return makeGetRequest(pathSegments: ["v1", "playlist", plUUID, String(itemIdx), String(resolvedIndex), "trigger"])
            }
            return makeGetRequest(pathSegments: ["v1", "presentation", effectivePres, String(resolvedIndex), "trigger"])

        case let .triggerGroup(cuePresUUID, groupName):
            let trimmedGroup = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedGroup.isEmpty else { return nil }
            // Keep group cues inside the active playlist presentation when linked to a playlist.
            if let target = songTarget,
               let plUUID = target.playlistUUID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !plUUID.isEmpty,
               (cuePresUUID == nil || cuePresUUID?.isEmpty == true || cuePresUUID == target.presentationUUID) {
                return makeGetRequest(pathSegments: ["v1", "presentation", "active", "group", trimmedGroup, "trigger"])
            }
            let effectivePres = resolvedPresentationSegment(cuePresUUID: cuePresUUID, songTarget: songTarget)
            return makeGetRequest(pathSegments: ["v1", "presentation", effectivePres, "group", trimmedGroup, "trigger"])

        case .nextSlide:
            return makeGetRequest(pathSegments: ["v1", "presentation", "active", "next", "trigger"])

        case .previousSlide:
            return makeGetRequest(pathSegments: ["v1", "presentation", "active", "previous", "trigger"])

        case let .triggerMacro(macroId, macroName):
            let key = !macroId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? macroId : macroName
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return makeGetRequest(pathSegments: ["v1", "macro", trimmed, "trigger"])

        case let .triggerLook(lookId, lookName):
            let key = !lookId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? lookId : lookName
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return makeGetRequest(pathSegments: ["v1", "look", trimmed, "trigger"])

        case let .clearLayer(layer):
            return makeGetRequest(pathSegments: ["v1", "clear", "layer", layer.rawValue])
        }
    }

    private func resolvedPresentationSegment(cuePresUUID: String?, songTarget: ProPresenterSongTarget?) -> String {
        if let c = cuePresUUID?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty {
            return c
        }
        if let s = songTarget?.presentationUUID?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        return "active"
    }

    private func resolvePlaylistItemIndex(for target: ProPresenterSongTarget, playlistUUID: String) -> Int? {
        if let items = cachedPlaylistItems[playlistUUID], !items.isEmpty {
            let distinctIndices = Set(items.map(\.id.index))
            let useExplicitIndex = distinctIndices.count == items.count && items.contains(where: { $0.id.index != 0 })
            if let itemUUID = target.playlistItemUUID, !itemUUID.isEmpty,
               let idx = items.firstIndex(where: { $0.id.uuid == itemUUID }) {
                return useExplicitIndex ? items[idx].id.index : idx
            }
            if let presUUID = target.presentationUUID, !presUUID.isEmpty,
               let idx = items.firstIndex(where: { $0.resolvedPresentationUUID == presUUID }) {
                return useExplicitIndex ? items[idx].id.index : idx
            }
        }
        if let fallback = target.playlistItemIndex, fallback >= 0 {
            return fallback
        }
        return nil
    }

    // MARK: - Queue Mechanics (Serial FIFO, TTL & Superseding)

    private func enqueueBatch(_ requests: [URLRequest], kind: CommandKind) {
        let now = nowProvider()

        if kind == .songStart || kind == .chaseCue {
            activeGeneration &+= 1
            pendingCommands.removeAll { cmd in
                switch cmd.kind {
                case .timelineCue, .chaseCue:
                    return true
                case .songStart:
                    return kind == .songStart
                case .manualTest:
                    return false
                }
            }
            // Cancel any hung in-flight timelineCue so new songStart/chase runs without head-of-line delay
            if inFlightKind == .timelineCue {
                inFlightURLTask?.cancel()
            }
        }

        let gen = activeGeneration
        for req in requests {
            pendingCommands.append(QueuedCommand(
                request: req,
                kind: kind,
                enqueuedUptime: now,
                generation: gen
            ))
        }

        startDrainLoopIfNeeded()
    }

    private func startDrainLoopIfNeeded() {
        guard drainTask == nil else { return }
        drainTask = Task { @MainActor [weak self] in
            await self?.drainPendingCommands()
        }
    }

    private func drainPendingCommands() async {
        defer {
            drainTask = nil
            inFlightKind = nil
            inFlightURLTask = nil
            let waiters = idleWaiters
            idleWaiters.removeAll()
            for w in waiters { w.resume() }
        }

        while !pendingCommands.isEmpty {
            let cmd = pendingCommands.removeFirst()

            // Stale-cue TTL and generation checks apply ONLY to `.timelineCue` items so
            // mid-song `fireSongStart` + `chaseProPresenterCue` always runs both in exact FIFO order.
            if cmd.kind == .timelineCue {
                if cmd.generation != activeGeneration {
                    continue
                }
                if (nowProvider() - cmd.enqueuedUptime) > Self.staleCueTTLSeconds {
                    continue
                }
            }

            inFlightKind = cmd.kind
            await performTriggerRequest(cmd.request)
            inFlightURLTask = nil
            inFlightKind = nil
        }
    }

    private func performTriggerRequest(_ request: URLRequest) async {
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? ""
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let task = triggerSession.dataTask(with: request) { [weak self] _, response, error in
                let statusText: String
                if let error {
                    statusText = "ERR \(method) \(path) (\(error.localizedDescription))"
                } else if let http = response as? HTTPURLResponse {
                    statusText = "\(http.statusCode) \(method) \(path)"
                } else {
                    statusText = "OK \(method) \(path)"
                }
                Task { @MainActor [weak self] in
                    self?.lastTriggerDebugStatus = statusText
                }
                continuation.resume()
            }
            self.inFlightURLTask = task
            task.resume()
        }
    }

    /// Awaits until all queued and in-flight trigger commands complete (primarily for deterministic tests).
    public func waitForTriggerQueueIdle() async {
        if pendingCommands.isEmpty && drainTask == nil && inFlightURLTask == nil {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            idleWaiters.append(continuation)
        }
    }

    // MARK: - Browse & Connectivity APIs

    @discardableResult
    public func testConnection() async -> Bool {
        guard let req = makeGetRequest(pathSegments: ["version"]) else {
            connectionState = .error("Invalid host")
            return false
        }
        connectionState = .checking
        do {
            let (data, response) = try await browseSession.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                connectionState = .error("HTTP \(http.statusCode)")
                return false
            }
            let version = try JSONDecoder().decode(ProPVersionResponse.self, from: data)
            let desc = !version.hostDescription.isEmpty
                ? version.hostDescription
                : (!version.name.isEmpty ? version.name : "ProPresenter")
            connectionState = .connected(hostDescription: desc)

            async let libs: () = refreshLibrariesSilently()
            async let pls: () = refreshPlaylistsSilently()
            async let macros: () = refreshMacrosSilently()
            async let looks: () = refreshLooksSilently()
            _ = await (libs, pls, macros, looks)
            return true
        } catch {
            connectionState = .error(error.localizedDescription)
            return false
        }
    }

    private func refreshLibrariesSilently() async { _ = try? await fetchLibraries() }
    private func refreshPlaylistsSilently() async { _ = try? await fetchPlaylists() }
    private func refreshMacrosSilently() async { _ = try? await fetchMacros() }
    private func refreshLooksSilently() async { _ = try? await fetchLooks() }

    @discardableResult
    public func fetchLibraries() async throws -> [ProPLibrary] {
        guard let req = makeGetRequest(pathSegments: ["v1", "libraries"]) else { return [] }
        let (data, _) = try await browseSession.data(for: req)
        let decoded = try JSONDecoder().decode([ProPLibrary].self, from: data)
        cachedLibraries = decoded
        if selectedLibraryName == nil, let first = decoded.first {
            selectedLibraryName = first.name
        }
        return decoded
    }

    @discardableResult
    public func fetchLibraryItems(libraryName: String) async throws -> [ProPIdentifier] {
        guard let req = makeGetRequest(pathSegments: ["v1", "library", libraryName]) else { return [] }
        let (data, _) = try await browseSession.data(for: req)
        let detail = try JSONDecoder().decode(ProPLibraryDetail.self, from: data)
        cachedLibraryItems[libraryName] = detail.items
        return detail.items
    }

    @discardableResult
    public func fetchPlaylists() async throws -> [ProPPlaylistNode] {
        guard let req = makeGetRequest(pathSegments: ["v1", "playlists"]) else { return [] }
        let (data, _) = try await browseSession.data(for: req)
        let decoded = try JSONDecoder().decode([ProPPlaylistNode].self, from: data)
        cachedPlaylistTree = decoded
        if selectedPlaylistUUID == nil, let first = decoded.flatMap({ $0.flattenedPlaylists() }).first {
            selectedPlaylistUUID = first.uuid
        }
        return decoded
    }

    @discardableResult
    public func fetchPlaylistItems(playlistUUID: String) async throws -> [ProPPlaylistItem] {
        guard let req = makeGetRequest(pathSegments: ["v1", "playlist", playlistUUID]) else { return [] }
        let (data, _) = try await browseSession.data(for: req)
        let detail = try JSONDecoder().decode(ProPPlaylistDetail.self, from: data)
        cachedPlaylistItems[playlistUUID] = detail.items
        return detail.items
    }

    @discardableResult
    public func fetchPresentation(uuid: String, forceRefresh: Bool = false) async throws -> ProPPresentation {
        if !forceRefresh, let cached = presentationCache[uuid] {
            return cached
        }
        guard let req = makeGetRequest(pathSegments: ["v1", "presentation", uuid]) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await browseSession.data(for: req)
        let decoded = try JSONDecoder().decode(ProPPresentation.self, from: data)
        presentationCache[uuid] = decoded
        return decoded
    }

    @discardableResult
    public func fetchActivePresentation() async throws -> ProPPresentation {
        guard let req = makeGetRequest(pathSegments: ["v1", "presentation", "active"]) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await browseSession.data(for: req)
        let decoded = try JSONDecoder().decode(ProPPresentation.self, from: data)
        if !decoded.uuid.isEmpty && !decoded.groups.isEmpty {
            presentationCache[decoded.uuid] = decoded
        }
        return decoded
    }

    @discardableResult
    public func fetchFocusedPresentation() async throws -> ProPPresentation {
        guard let req = makeGetRequest(pathSegments: ["v1", "presentation", "focused"]) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await browseSession.data(for: req)
        let decoded = try JSONDecoder().decode(ProPPresentation.self, from: data)
        if !decoded.uuid.isEmpty && !decoded.groups.isEmpty {
            presentationCache[decoded.uuid] = decoded
        }
        return decoded
    }

    public func fetchActiveSlideIndex() async throws -> ProPSlideIndexResponse {
        guard let req = makeGetRequest(pathSegments: ["v1", "presentation", "slide_index"]) else {
            throw URLError(.badURL)
        }
        let (data, _) = try await browseSession.data(for: req)
        return try JSONDecoder().decode(ProPSlideIndexResponse.self, from: data)
    }

    /// Loads the best available presentation order for `target`:
    /// 1. `/v1/presentation/focused` (if matching target UUID or no target UUID)
    /// 2. `/v1/presentation/active` (if matching target UUID)
    /// 3. `/v1/presentation/{uuid}` fallback
    /// Expands `arrangements[]` automatically when `target?.arrangementName` is set.
    public func fetchPresentationForSongTarget(
        _ target: ProPresenterSongTarget?,
        forceRefresh: Bool = false
    ) async -> (presentation: ProPPresentation?, statusNote: String?) {
        let wantedUUID = target?.presentationUUID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let arrName = target?.arrangementName

        if let focused = try? await fetchFocusedPresentation(),
           !focused.groups.isEmpty,
           (wantedUUID.isEmpty || focused.uuid == wantedUUID) {
            let expanded = focused.expandedForArrangement(named: arrName)
            let count = expanded.groups.reduce(0) { $0 + $1.slides.count }
            let finalPres = ProPPresentation(
                id: expanded.id,
                groups: expanded.groups,
                arrangements: expanded.arrangements,
                hasTimeline: expanded.hasTimeline,
                destination: expanded.destination,
                isExpandedArrangement: expanded.isExpandedArrangement || (target?.hasCustomArrangement ?? false)
            )
            if !finalPres.uuid.isEmpty {
                presentationCache[finalPres.uuid] = finalPres
            }
            return (finalPres, expanded.isExpandedArrangement
                ? "Loaded arrangement order (\(count) slides)"
                : "Loaded focused presentation (\(count) slides)")
        }

        if let active = try? await fetchActivePresentation(),
           !active.groups.isEmpty,
           (wantedUUID.isEmpty || active.uuid == wantedUUID) {
            let expanded = active.expandedForArrangement(named: arrName)
            let count = expanded.groups.reduce(0) { $0 + $1.slides.count }
            let finalPres = ProPPresentation(
                id: expanded.id,
                groups: expanded.groups,
                arrangements: expanded.arrangements,
                hasTimeline: expanded.hasTimeline,
                destination: expanded.destination,
                isExpandedArrangement: expanded.isExpandedArrangement || (target?.hasCustomArrangement ?? false)
            )
            if !finalPres.uuid.isEmpty {
                presentationCache[finalPres.uuid] = finalPres
            }
            return (finalPres, expanded.isExpandedArrangement
                ? "Loaded active arrangement (\(count) slides)"
                : "Loaded active presentation (\(count) slides)")
        }

        if !wantedUUID.isEmpty, let fetched = try? await fetchPresentation(uuid: wantedUUID, forceRefresh: forceRefresh) {
            let expanded = fetched.expandedForArrangement(named: arrName)
            if expanded.isExpandedArrangement {
                presentationCache[wantedUUID] = expanded
                let count = expanded.groups.reduce(0) { $0 + $1.slides.count }
                return (expanded, "Expanded arrangement order (\(count) slides)")
            }
            return (fetched, target?.hasCustomArrangement == true
                ? "Select this song in ProPresenter first, or use Capture Live Slide."
                : nil)
        }

        return (nil, "Could not load presentation from ProPresenter.")
    }

    @discardableResult
    public func fetchMacros() async throws -> [ProPMacro] {
        guard let req = makeGetRequest(pathSegments: ["v1", "macros"]) else { return [] }
        let (data, _) = try await browseSession.data(for: req)
        let decoded = try JSONDecoder().decode([ProPMacro].self, from: data)
        cachedMacros = decoded
        return decoded
    }

    @discardableResult
    public func fetchLooks() async throws -> [ProPLook] {
        guard let req = makeGetRequest(pathSegments: ["v1", "looks"]) else { return [] }
        let (data, _) = try await browseSession.data(for: req)
        let decoded = try JSONDecoder().decode([ProPLook].self, from: data)
        cachedLooks = decoded
        return decoded
    }

    // MARK: - Auto-Match

    public func autoMatchTarget(
        forSongTitle title: String,
        inPlaylistUUID playlistUUID: String? = nil,
        orLibraryName libraryName: String? = nil
    ) async -> ProPresenterSongTarget? {
        let query = Self.normalizeSongTitle(title)
        guard !query.isEmpty else { return nil }

        if let plUUID = playlistUUID, !plUUID.isEmpty {
            let items: [ProPPlaylistItem]
            if let cached = cachedPlaylistItems[plUUID] {
                items = cached
            } else {
                items = (try? await fetchPlaylistItems(playlistUUID: plUUID)) ?? []
            }
            let selectable = items.enumerated().filter { $0.element.isSelectablePresentation }
            let plName = availablePlaylists.first(where: { $0.uuid == plUUID })?.name

            if let exact = selectable.first(where: { Self.normalizeSongTitle($0.element.id.name) == query }) {
                return ProPresenterSongTarget(
                    playlistUUID: plUUID,
                    playlistName: plName,
                    playlistItemUUID: exact.element.id.uuid,
                    playlistItemIndex: exact.offset,
                    presentationUUID: exact.element.resolvedPresentationUUID,
                    presentationName: exact.element.id.name,
                    arrangementName: exact.element.arrangementName
                )
            }
            if let partial = selectable.first(where: {
                let norm = Self.normalizeSongTitle($0.element.id.name)
                return !norm.isEmpty && (norm.contains(query) || query.contains(norm))
            }) {
                return ProPresenterSongTarget(
                    playlistUUID: plUUID,
                    playlistName: plName,
                    playlistItemUUID: partial.element.id.uuid,
                    playlistItemIndex: partial.offset,
                    presentationUUID: partial.element.resolvedPresentationUUID,
                    presentationName: partial.element.id.name,
                    arrangementName: partial.element.arrangementName
                )
            }
        }

        if let libName = libraryName, !libName.isEmpty {
            let items: [ProPIdentifier]
            if let cached = cachedLibraryItems[libName] {
                items = cached
            } else {
                items = (try? await fetchLibraryItems(libraryName: libName)) ?? []
            }
            if let exact = items.first(where: { Self.normalizeSongTitle($0.name) == query }) {
                return ProPresenterSongTarget(
                    libraryName: libName,
                    presentationUUID: exact.uuid,
                    presentationName: exact.name
                )
            }
            if let partial = items.first(where: {
                let norm = Self.normalizeSongTitle($0.name)
                return !norm.isEmpty && (norm.contains(query) || query.contains(norm))
            }) {
                return ProPresenterSongTarget(
                    libraryName: libName,
                    presentationUUID: partial.uuid,
                    presentationName: partial.name
                )
            }
        }

        return nil
    }

    // MARK: - Bonjour LAN Discovery (`_pro7._tcp` & `_pro6proremote._tcp`)

    public func startBonjourDiscovery() {
        stopBonjourDiscovery()
        isScanningNetwork = true
        verifiedEndpointKeys.removeAll()
        discoveredInstances.removeAll()

        let serviceTypes = ["_pro7._tcp", "_pro6proremote._tcp"]
        for serviceType in serviceTypes {
            let params = NWParameters.tcp
            params.includePeerToPeer = false
            let browser = NWBrowser(for: .bonjour(type: serviceType, domain: "local."), using: params)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor [weak self] in
                    self?.handleBrowseResults(results)
                }
            }
            browser.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    Task { @MainActor [weak self] in
                        self?.isScanningNetwork = false
                    }
                }
            }
            browser.start(queue: bonjourQueue)
            bonjourBrowsers.append(browser)
        }
    }

    public func stopBonjourDiscovery() {
        for browser in bonjourBrowsers {
            browser.cancel()
        }
        bonjourBrowsers.removeAll()
        for conn in activeResolvers.values {
            conn.cancel()
        }
        activeResolvers.removeAll()
        isScanningNetwork = false
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>) {
        for result in results {
            guard case let .service(name, type, domain, _) = result.endpoint else { continue }
            let key = "\(name).\(type).\(domain)"
            guard !verifiedEndpointKeys.contains(key) else { continue }
            verifiedEndpointKeys.insert(key)
            resolveAndVerify(endpoint: result.endpoint, serviceName: name)
        }
    }

    private func resolveAndVerify(endpoint: NWEndpoint, serviceName: String) {
        let token = UUID()
        let connection = NWConnection(to: endpoint, using: .tcp)
        activeResolvers[token] = connection
        connection.stateUpdateHandler = { [weak self, token] state in
            switch state {
            case .ready:
                let remoteEndpoint = connection.currentPath?.remoteEndpoint
                connection.cancel()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activeResolvers.removeValue(forKey: token)
                    if case let .hostPort(nwHost, nwPort) = remoteEndpoint {
                        let hostStr = Self.cleanHostString(nwHost)
                        let portInt = Int(nwPort.rawValue)
                        await self.verifyDiscoveredHost(name: serviceName, host: hostStr, port: portInt)
                    }
                }
            case .failed, .cancelled:
                Task { @MainActor [weak self] in
                    self?.activeResolvers.removeValue(forKey: token)
                }
            default:
                break
            }
        }
        connection.start(queue: bonjourQueue)
    }

    private static func cleanHostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .name(let name, _):
            return name
        case .ipv4(let addr):
            return addr.debugDescription.components(separatedBy: "%").first ?? addr.debugDescription
        case .ipv6(let addr):
            return addr.debugDescription.components(separatedBy: "%").first ?? addr.debugDescription
        @unknown default:
            return "\(host)"
        }
    }

    private func verifyDiscoveredHost(name: String, host: String, port: Int) async {
        let formattedHost = (host.contains(":") && !host.hasPrefix("[")) ? "[\(host)]" : host
        guard let url = URL(string: "http://\(formattedHost):\(port)/version") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 1.5
        do {
            let (data, response) = try await browseSession.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return
            }
            let version = try JSONDecoder().decode(ProPVersionResponse.self, from: data)
            let id = "\(host):\(port)"
            guard !discoveredInstances.contains(where: { $0.id == id }) else { return }
            let instance = DiscoveredProPInstance(
                id: id,
                name: version.name.isEmpty ? name : version.name,
                host: host,
                port: port,
                hostDescription: version.hostDescription.isEmpty ? nil : version.hostDescription
            )
            discoveredInstances.append(instance)
        } catch {
            // Endpoint did not speak ProPresenter HTTP API on this port; ignore.
        }
    }
}
