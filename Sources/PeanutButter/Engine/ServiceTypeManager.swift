import Foundation
import Combine

/// Synced catalog of reusable `ServiceTypeProfile` entries stored in Cloud Library `service_types.json`
/// and mirrored locally in Application Support for offline access.
@MainActor
public final class ServiceTypeManager: ObservableObject {
    public static let shared = ServiceTypeManager()

    public struct CatalogPayload: Codable, Equatable, Sendable {
        public var version: Int = 1
        public var items: [ServiceTypeProfile]
        public var deletedIds: [UUID: Date]

        public init(version: Int = 1, items: [ServiceTypeProfile] = [], deletedIds: [UUID: Date] = [:]) {
            self.version = version
            self.items = items
            self.deletedIds = deletedIds
        }

        private enum CodingKeys: String, CodingKey {
            case version, items, deletedIds
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            items = try c.decodeIfPresent([ServiceTypeProfile].self, forKey: .items) ?? []
            deletedIds = try c.decodeIfPresent([UUID: Date].self, forKey: .deletedIds) ?? [:]
        }
    }

    @Published public private(set) var serviceTypes: [ServiceTypeProfile] = []

    private let localFileURL: URL
    private let cloudFileURLOverride: URL?
    private let isIsolatedForTesting: Bool
    private var catalog = CatalogPayload()

    private var effectiveCloudFileURL: URL? {
        if isIsolatedForTesting {
            return cloudFileURLOverride
        }
        return cloudFileURLOverride ?? LibraryBrowserManager.cloudServiceTypesFileURL
    }

    public init(localFileURLOverride: URL? = nil, cloudFileURLOverride: URL? = nil) {
        self.cloudFileURLOverride = cloudFileURLOverride
        if let localFileURLOverride {
            self.localFileURL = localFileURLOverride
            self.isIsolatedForTesting = true
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.localFileURL = appSupport
                .appendingPathComponent("PeanutButter", isDirectory: true)
                .appendingPathComponent("service_types.json")
            self.isIsolatedForTesting = false
        }
        reload()
    }

    private func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .custom { date, encoder in
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(fmt.string(from: date))
        }
        return enc
    }

    private func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = fractional.date(from: str) { return d }
            let basic = ISO8601DateFormatter()
            basic.formatOptions = [.withInternetDateTime]
            if let d = basic.date(from: str) { return d }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
        }
        return dec
    }

    private func readPayload(at url: URL, isCloud: Bool) -> CatalogPayload? {
        let data: Data?
        if isCloud {
            if PlaybackFileManager.cloudItemOrPlaceholderExists(at: url) && !LibraryBrowserManager.checkIsDownloaded(at: url) {
                data = LibraryBrowserManager.coordinateReadSmallCloudFile(at: url, timeout: 6.0)
            } else {
                data = try? Data(contentsOf: url)
            }
        } else {
            data = try? Data(contentsOf: url)
        }
        guard let data else { return nil }
        return try? makeDecoder().decode(CatalogPayload.self, from: data)
    }

    private func writePayload(_ payload: CatalogPayload, to url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? makeEncoder().encode(payload) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func mergePayloads(_ local: CatalogPayload?, _ cloud: CatalogPayload?) -> CatalogPayload {
        var deleted: [UUID: Date] = [:]
        for src in [local, cloud].compactMap({ $0 }) {
            for (id, dt) in src.deletedIds {
                if let existing = deleted[id] {
                    if dt > existing { deleted[id] = dt }
                } else {
                    deleted[id] = dt
                }
            }
        }

        var itemsById: [UUID: ServiceTypeProfile] = [:]
        for src in [local, cloud].compactMap({ $0 }) {
            for item in src.items {
                if let deletedAt = deleted[item.id], deletedAt >= item.updatedAt {
                    continue
                }
                if let existing = itemsById[item.id] {
                    if item.updatedAt >= existing.updatedAt {
                        itemsById[item.id] = item
                    }
                } else {
                    itemsById[item.id] = item
                }
            }
        }

        // Drop tombstones for items that were re-saved strictly after deletion
        for id in itemsById.keys {
            deleted.removeValue(forKey: id)
        }

        let sortedItems = itemsById.values.sorted {
            let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return $0.id.uuidString < $1.id.uuidString
        }
        return CatalogPayload(version: 1, items: sortedItems, deletedIds: deleted)
    }

    /// Reads local and optional Cloud `service_types.json`, merges by timestamp, and mirrors any newer state.
    public func reload() {
        let localPayload = readPayload(at: localFileURL, isCloud: false)
        let cloudURL = effectiveCloudFileURL
        let cloudPayload = cloudURL.flatMap { readPayload(at: $0, isCloud: true) }

        let merged = Self.mergePayloads(localPayload, cloudPayload)
        self.catalog = merged
        self.serviceTypes = merged.items

        let hasAnyData = !merged.items.isEmpty || !merged.deletedIds.isEmpty
        if hasAnyData && localPayload != merged {
            writePayload(merged, to: localFileURL)
        }
        if let cloudURL, hasAnyData && cloudPayload != merged {
            writePayload(merged, to: cloudURL)
        }
    }

    public func save(_ profile: ServiceTypeProfile) {
        var updated = profile
        updated.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.startTimes = Array(Set(profile.startTimes)).sorted()
        updated.nameTemplate = {
            let t = profile.nameTemplate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }()
        updated.updatedAt = Date()

        catalog.deletedIds.removeValue(forKey: updated.id)
        if let idx = catalog.items.firstIndex(where: { $0.id == updated.id }) {
            catalog.items[idx] = updated
        } else {
            catalog.items.append(updated)
        }
        catalog.items.sort {
            let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return $0.id.uuidString < $1.id.uuidString
        }

        serviceTypes = catalog.items
        persistCatalog()
    }

    public func delete(id: UUID) {
        catalog.items.removeAll { $0.id == id }
        catalog.deletedIds[id] = Date()
        serviceTypes = catalog.items
        persistCatalog()
    }

    private func persistCatalog() {
        writePayload(catalog, to: localFileURL)
        if let cloudURL = effectiveCloudFileURL {
            writePayload(catalog, to: cloudURL)
        }
    }

    /// Normalizes a Service Type label, treating empty strings and literal `"None"` (case-insensitive) as unset.
    public nonisolated static func normalizedServiceTypeName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.lowercased() != "none" else {
            return nil
        }
        return trimmed
    }

    public func profile(forId id: UUID?, fallbackName: String? = nil) -> ServiceTypeProfile? {
        if let id, let exact = serviceTypes.first(where: { $0.id == id }) {
            return exact
        }
        if let raw = Self.normalizedServiceTypeName(fallbackName),
           let byName = serviceTypes.first(where: { $0.name.caseInsensitiveCompare(raw) == .orderedSame }) {
            return byName
        }
        return nil
    }

    /// Sorted unique non-empty Service Type names found on setlists that do not yet match a saved profile.
    public func unlinkedServiceTypeNames(from setlists: [SetlistLibraryItem]) -> [String] {
        let known = Set(serviceTypes.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var seen = Set<String>()
        var result: [String] = []
        for item in setlists {
            guard let raw = Self.normalizedServiceTypeName(item.serviceType) else { continue }
            let lower = raw.lowercased()
            if !known.contains(lower) && seen.insert(lower).inserted {
                result.append(raw)
            }
        }
        return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    @discardableResult
    public func importFromExistingSetlistName(_ name: String, defaultStartTimes: [ServiceStartTime] = []) -> ServiceTypeProfile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = serviceTypes.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing
        }
        let profile = ServiceTypeProfile(
            name: trimmed,
            defaultWeekday: nil,
            startTimes: defaultStartTimes,
            nameTemplate: "{Name} - {M.d.yy}",
            defaultSaveToCloud: true
        )
        save(profile)
        return profile
    }
}

/// Persistent filter state for the Open Setlist browser (remembered across app launches via `UserDefaults`).
public struct SetlistBrowserFilterState: Equatable, Sendable {
    public static let sourceDefaultsKey = "PB_SetlistBrowser_SourceFilter"
    public static let serviceTypesDefaultsKey = "PB_SetlistBrowser_SelectedServiceTypes"

    public var source: LibrarySourceFilter
    public var selectedServiceTypes: [String]

    public init(
        source: LibrarySourceFilter = .all,
        selectedServiceTypes: [String] = []
    ) {
        self.source = source
        self.selectedServiceTypes = Self.normalizedList(selectedServiceTypes)
    }

    private static func normalizedList(_ raw: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for entry in raw {
            guard let trimmed = ServiceTypeManager.normalizedServiceTypeName(entry) else { continue }
            let lower = trimmed.lowercased()
            if seen.insert(lower).inserted {
                result.append(trimmed)
            }
        }
        return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public static func load(defaults: UserDefaults = .standard) -> SetlistBrowserFilterState {
        let sourceRaw = defaults.string(forKey: sourceDefaultsKey)
        let source = sourceRaw.flatMap(LibrarySourceFilter.init(rawValue:)) ?? .all
        let types = defaults.stringArray(forKey: serviceTypesDefaultsKey) ?? []
        return SetlistBrowserFilterState(source: source, selectedServiceTypes: types)
    }

    public func save(defaults: UserDefaults = .standard) {
        defaults.set(source.rawValue, forKey: Self.sourceDefaultsKey)
        defaults.set(selectedServiceTypes, forKey: Self.serviceTypesDefaultsKey)
    }

    public var isAnyFiltered: Bool {
        source != .all || !selectedServiceTypes.isEmpty
    }

    public func containsServiceType(_ name: String) -> Bool {
        guard let trimmed = ServiceTypeManager.normalizedServiceTypeName(name) else { return false }
        return selectedServiceTypes.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    public mutating func toggleServiceType(_ name: String) {
        guard let trimmed = ServiceTypeManager.normalizedServiceTypeName(name) else { return }
        if let existingIdx = selectedServiceTypes.firstIndex(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            selectedServiceTypes.remove(at: existingIdx)
        } else {
            selectedServiceTypes.append(trimmed)
            selectedServiceTypes.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
    }

    public mutating func clearServiceTypes() {
        selectedServiceTypes = []
    }

    public mutating func removeServiceType(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        selectedServiceTypes.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    public mutating func renameServiceType(from oldName: String, to newName: String) {
        guard containsServiceType(oldName) else { return }
        removeServiceType(oldName)
        if let normalizedNew = ServiceTypeManager.normalizedServiceTypeName(newName),
           !containsServiceType(normalizedNew) {
            selectedServiceTypes.append(normalizedNew)
            selectedServiceTypes.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
    }

    public mutating func reset() {
        source = .all
        selectedServiceTypes = []
    }

    public func matches(_ item: SetlistLibraryItem) -> Bool {
        switch source {
        case .all:
            break
        case .local:
            guard item.source == .local else { return false }
        case .cloud:
            guard item.source == .cloud else { return false }
        }
        guard !selectedServiceTypes.isEmpty else { return true }
        guard let normalized = ServiceTypeManager.normalizedServiceTypeName(item.serviceType) else {
            return false
        }
        return containsServiceType(normalized)
    }

    public var buttonLabel: String {
        if !isAnyFiltered {
            return "Filter"
        }
        if source != .all && selectedServiceTypes.isEmpty {
            return source.rawValue
        }
        if source == .all {
            return selectedServiceTypes.count == 1
                ? selectedServiceTypes[0]
                : "\(selectedServiceTypes.count) Services"
        }
        return selectedServiceTypes.count == 1
            ? "\(source.rawValue) · \(selectedServiceTypes[0])"
            : "\(source.rawValue) · \(selectedServiceTypes.count)"
    }

    public var helpSummary: String {
        guard isAnyFiltered else {
            return "Filter setlists by location and service type"
        }
        var parts: [String] = []
        if source != .all {
            parts.append("Location: \(source.rawValue)")
        }
        if !selectedServiceTypes.isEmpty {
            parts.append("Services: \(selectedServiceTypes.joined(separator: ", "))")
        }
        return parts.joined(separator: " • ")
    }
}
