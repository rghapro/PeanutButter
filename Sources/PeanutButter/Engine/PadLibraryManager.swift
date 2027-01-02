import Foundation
import AVFoundation
import AppKit
import CryptoKit

/// Represents an ambient pad sound library pack containing 12 key audio tracks
public struct PadSoundPack: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var subtitle: String
    public var folderPath: String?
    public var isBundled: Bool
    public var isCloud: Bool
    public var isDownloaded: Bool
    
    public init(id: String, name: String, subtitle: String, folderPath: String? = nil, isBundled: Bool = false, isCloud: Bool = false, isDownloaded: Bool = true) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.folderPath = folderPath
        self.isBundled = isBundled
        self.isCloud = isCloud
        self.isDownloaded = isDownloaded
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, subtitle, folderPath, isBundled, isCloud, isDownloaded
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        subtitle = try c.decode(String.self, forKey: .subtitle)
        folderPath = try c.decodeIfPresent(String.self, forKey: .folderPath)
        isBundled = try c.decodeIfPresent(Bool.self, forKey: .isBundled) ?? false
        isCloud = try c.decodeIfPresent(Bool.self, forKey: .isCloud) ?? false
        isDownloaded = try c.decodeIfPresent(Bool.self, forKey: .isDownloaded) ?? true
    }
}

public enum PadCloudError: LocalizedError {
    case notFound
    case bundledNotSupported
    case cloudNotConnected
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notFound:
            return "Custom pad folder not found on disk."
        case .bundledNotSupported:
            return "Built-in pad packs cannot be saved to or removed from Cloud."
        case .cloudNotConnected:
            return "Connect a Cloud Library folder in Settings first."
        case .operationFailed(let reason):
            return reason
        }
    }
}

public enum PadRenameError: LocalizedError {
    case emptyName
    case unchanged
    case reservedName
    case duplicateName(String)
    case notFound
    case moveFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Enter a pad pack name."
        case .unchanged:
            return nil
        case .reservedName:
            return "\"Simple\" and \"Soft\" are reserved for built-in pads."
        case .duplicateName(let name):
            return "A pad pack named \"\(name)\" already exists."
        case .notFound:
            return "Custom pad folder not found on disk."
        case .moveFailed(let reason):
            return "Could not rename folder: \(reason)"
        }
    }
}

/// Central manager for ambient pad audio packs (bundled Fundamental, imported, or user-uploaded)
public final class PadLibraryManager: ObservableObject, @unchecked Sendable {
    public static let shared = PadLibraryManager()
    
    @Published public var availablePacks: [PadSoundPack] = []
    @Published public var cloudOnlyPacks: [PadSoundPack] = []
    @Published public var activePackId: String = "simple"

    private struct PadPackMetadata: Codable {
        let id: String
        let name: String?
    }
    private static let metadataFilename = ".pbpad.json"

    private static func readPackMetadata(in folderURL: URL) -> PadPackMetadata? {
        let metaURL = folderURL.appendingPathComponent(metadataFilename)
        guard !LibraryBrowserManager.isCloudStorageURL(metaURL) || LibraryBrowserManager.checkIsDownloaded(at: metaURL) else {
            return nil
        }
        guard let data = try? Data(contentsOf: metaURL) else { return nil }
        return try? JSONDecoder().decode(PadPackMetadata.self, from: data)
    }

    private static func writePackMetadata(id: String, name: String, in folderURL: URL) {
        let metaURL = folderURL.appendingPathComponent(metadataFilename)
        let meta = PadPackMetadata(id: id, name: name)
        guard let data = try? JSONEncoder().encode(meta) else { return }
        try? data.write(to: metaURL, options: .atomic)
    }
    
    private let customPadsDirectory: URL
    private let cloudPadsDirectoryOverride: URL?
    private let includeCloudPads: Bool
    private let customPadCacheLock = NSLock()
    private var customPadBufferCache: [String: AVAudioPCMBuffer] = [:]

    private var effectiveCloudPadsDirectory: URL? {
        cloudPadsDirectoryOverride ?? (includeCloudPads ? LibraryBrowserManager.cloudPadsDirectoryURL : nil)
    }
    
    public static func opaqueCustomPackId(forFolderPath path: String) -> String {
        let canonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data(canonical.utf8))
        let prefix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "custom-\(prefix)"
    }

    public static func cloudCustomPackId(forFolderName name: String) -> String {
        let canonical = "cloud:\(name.lowercased())"
        let digest = SHA256.hash(data: Data(canonical.utf8))
        let prefix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "cloud-\(prefix)"
    }

    public func resolvePack(for idOrLegacyPath: String?) -> PadSoundPack? {
        guard let target = idOrLegacyPath, !target.isEmpty else { return nil }
        if target == "fundamental" {
            return availablePacks.first(where: { $0.id == "simple" })
        }
        let allCandidates = availablePacks + cloudOnlyPacks
        if let exact = allCandidates.first(where: { $0.id == target }) {
            return exact
        }
        let canonicalTarget = URL(fileURLWithPath: target).resolvingSymlinksInPath().standardizedFileURL.path
        if let byLegacyPath = allCandidates.first(where: { pack in
            guard let fp = pack.folderPath else { return false }
            return fp == target || URL(fileURLWithPath: fp).resolvingSymlinksInPath().standardizedFileURL.path == canonicalTarget
        }) {
            return byLegacyPath
        }
        let legacyHashedId = Self.opaqueCustomPackId(forFolderPath: canonicalTarget)
        if let byHashedPath = allCandidates.first(where: { $0.id == legacyHashedId }) {
            return byHashedPath
        }
        return allCandidates.first(where: { $0.name.caseInsensitiveCompare(target) == .orderedSame })
    }

    public init(customPadsDirectoryOverride: URL? = nil, cloudPadsDirectoryOverride: URL? = nil) {
        self.cloudPadsDirectoryOverride = cloudPadsDirectoryOverride
        if let customPadsDirectoryOverride {
            self.customPadsDirectory = customPadsDirectoryOverride
            self.includeCloudPads = false
            self.activePackId = "simple"
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.customPadsDirectory = appSupport.appendingPathComponent("PeanutButter").appendingPathComponent("Pads")
            self.includeCloudPads = true
            let savedDefault = UserDefaults.standard.string(forKey: "Playback_DefaultAmbientPadId") ?? "simple"
            if savedDefault == "fundamental" {
                self.activePackId = "simple"
            } else if savedDefault.hasPrefix("/") {
                let migrated = Self.opaqueCustomPackId(forFolderPath: savedDefault)
                self.activePackId = migrated
                UserDefaults.standard.set(migrated, forKey: "Playback_DefaultAmbientPadId")
            } else {
                self.activePackId = savedDefault
            }
        }
        
        if customPadsDirectoryOverride != nil {
            try? FileManager.default.createDirectory(at: customPadsDirectory, withIntermediateDirectories: true)
            if let cloudPadsDirectoryOverride {
                try? FileManager.default.createDirectory(at: cloudPadsDirectoryOverride, withIntermediateDirectories: true)
            }
            reloadPacks()
        } else {
            self.availablePacks = Self.bundledPacks
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                try? FileManager.default.createDirectory(at: self.customPadsDirectory, withIntermediateDirectories: true)
                self.reloadPacks()
            }
        }
    }

    private static var bundledPacks: [PadSoundPack] {
        [
            PadSoundPack(id: "simple", name: "Simple", subtitle: "PeanutButterPads", isBundled: true),
            PadSoundPack(id: "soft", name: "Soft", subtitle: "PeanutButterPads", isBundled: true)
        ]
    }
    
    public var activePack: PadSoundPack {
        resolvePack(for: activePackId) ?? availablePacks.first ?? PadSoundPack(id: "simple", name: "Simple", subtitle: "PeanutButterPads", isBundled: true)
    }

    public func reloadPacksAsync() {
        Task.detached(priority: .utility) { [weak self] in
            self?.reloadPacks()
        }
    }
    
    static func listFilesUnwrappingICloud(in folderURL: URL) -> [URL] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
        var seen = Set<String>()
        var result: [URL] = []
        for item in items {
            let name = item.lastPathComponent
            if name == ".DS_Store" { continue }
            if name.hasPrefix(".") && !name.hasSuffix(".icloud") { continue }
            let unwrapped = PlaybackFileManager.unwrappedCloudTargetURL(for: item)
            let key = unwrapped.standardizedFileURL.path
            if seen.insert(key).inserted {
                result.append(unwrapped)
            }
        }
        return result
    }

    public func warmCloudPacksAsync() {
        let packsSnapshot = availablePacks.filter { !$0.isBundled && $0.folderPath != nil }
        guard !packsSnapshot.isEmpty else { return }
        Task.detached(priority: .utility) {
            for pack in packsSnapshot {
                guard let fp = pack.folderPath else { continue }
                let folderURL = URL(fileURLWithPath: fp, isDirectory: true)
                guard LibraryBrowserManager.isCloudStorageURL(folderURL) else { continue }
                for file in Self.listFilesUnwrappingICloud(in: folderURL) {
                    let isDir = (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDir { continue }
                    if !LibraryBrowserManager.checkIsDownloaded(at: file) {
                        _ = LibraryBrowserManager.materializeCloudFilePinned(
                            at: file,
                            stallTimeout: 30.0,
                            maxTotalTimeout: 120.0,
                            openPinnedFD: false
                        )
                    }
                }
            }
        }
    }

    public func reloadPacks() {
        customPadCacheLock.lock()
        customPadBufferCache.removeAll()
        customPadCacheLock.unlock()

        let fm = FileManager.default
        var localPacks: [PadSoundPack] = Self.bundledPacks
        var localFolderNames: Set<String> = []

        // Scan local custom pads folder (always downloaded)
        for sub in Self.listFilesUnwrappingICloud(in: customPadsDirectory) {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue {
                let folderName = sub.lastPathComponent
                let lowerName = folderName.lowercased()
                guard !localFolderNames.contains(lowerName) else { continue }
                localFolderNames.insert(lowerName)
                let packId = Self.readPackMetadata(in: sub)?.id ?? Self.opaqueCustomPackId(forFolderPath: sub.path)
                localPacks.append(
                    PadSoundPack(
                        id: packId,
                        name: folderName,
                        subtitle: "Custom Pad",
                        folderPath: sub.path,
                        isBundled: false,
                        isCloud: false,
                        isDownloaded: true
                    )
                )
            }
        }

        // Scan Cloud Pads folder: mark matching local packs with isCloud = true,
        // and list non-downloaded cloud packs under cloudOnlyPacks.
        var cloudOnly: [PadSoundPack] = []
        if let cloudPadsDir = effectiveCloudPadsDirectory {
            var seenCloudNames: Set<String> = []
            for sub in Self.listFilesUnwrappingICloud(in: cloudPadsDir) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue {
                    let folderName = sub.lastPathComponent
                    let lowerName = folderName.lowercased()
                    guard !seenCloudNames.contains(lowerName) else { continue }
                    seenCloudNames.insert(lowerName)
                    let cloudId = Self.readPackMetadata(in: sub)?.id ?? Self.cloudCustomPackId(forFolderName: folderName)
                    if let matchIndex = localPacks.firstIndex(where: { !$0.isBundled && ($0.id == cloudId || $0.name.lowercased() == lowerName) }) {
                        localPacks[matchIndex].isCloud = true
                    } else {
                        cloudOnly.append(
                            PadSoundPack(
                                id: cloudId,
                                name: folderName,
                                subtitle: "Cloud Pad",
                                folderPath: sub.path,
                                isBundled: false,
                                isCloud: true,
                                isDownloaded: false
                            )
                        )
                    }
                }
            }
        }
        cloudOnly.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        
        let applyPacks = {
            self.availablePacks = localPacks
            self.cloudOnlyPacks = cloudOnly
            let allPacks = localPacks + cloudOnly
            if !allPacks.contains(where: { $0.id == self.activePackId }) {
                if let migrated = self.resolvePack(for: self.activePackId) {
                    self.activePackId = migrated.id
                } else {
                    self.activePackId = "simple"
                }
            }
        }
        if Thread.isMainThread {
            applyPacks()
        } else {
            DispatchQueue.main.async(execute: applyPacks)
        }
    }
    
    public func selectPack(id: String) {
        activePackId = resolvePack(for: id)?.id ?? id
    }
    
    /// Deletes a custom (non-bundled) local pad pack from Application Support.
    /// Never removes the Cloud Library copy if one exists.
    public func deletePack(id: String) {
        guard let pack = availablePacks.first(where: { $0.id == id }) ?? resolvePack(for: id),
              !pack.isBundled,
              pack.isDownloaded,
              let folderPath = pack.folderPath else { return }
        let localRootPath = customPadsDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let folderCanonPath = URL(fileURLWithPath: folderPath).resolvingSymlinksInPath().standardizedFileURL.path
        guard folderCanonPath.hasPrefix(localRootPath + "/") else { return }
        try? FileManager.default.removeItem(atPath: folderPath)
        if activePackId == id || activePackId == pack.id {
            activePackId = "simple"
        }
        let savedDefault = UserDefaults.standard.string(forKey: "Playback_DefaultAmbientPadId")
        if savedDefault == id || savedDefault == pack.id || savedDefault == pack.folderPath {
            UserDefaults.standard.set("simple", forKey: "Playback_DefaultAmbientPadId")
        }
        reloadPacks()
    }

    /// Renames a custom (non-bundled) pad pack folder on disk and returns its new pack ID, or nil if invalid/failed.
    @discardableResult
    public func renamePack(id: String, newName: String) -> String? {
        if case .success(let newId) = renamePackWithResult(id: id, newName: newName) {
            return newId
        }
        return nil
    }

    /// Renames a custom (non-bundled) pad pack folder on disk and returns either its new pack ID or a structured error.
    public func renamePackWithResult(id: String, newName: String) -> Result<String, PadRenameError> {
        let trimmed = newName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let sanitized = String(trimmed.drop(while: { $0 == "." }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty else { return .failure(.emptyName) }

        let lowerSanitized = sanitized.lowercased()
        if lowerSanitized == "simple" || lowerSanitized == "soft" {
            return .failure(.reservedName)
        }

        guard let pack = resolvePack(for: id),
              !pack.isBundled,
              let folderPath = pack.folderPath else {
            return .failure(.notFound)
        }

        let oldURL = URL(fileURLWithPath: folderPath)
        let fm = FileManager.default
        guard fm.fileExists(atPath: oldURL.path) else {
            return .failure(.notFound)
        }

        if oldURL.lastPathComponent == sanitized {
            return .failure(.unchanged)
        }

        let hasExistingPackConflict = availablePacks.contains { other in
            other.id != pack.id && !other.isBundled && other.name.lowercased() == lowerSanitized
        }
        if hasExistingPackConflict {
            return .failure(.duplicateName(sanitized))
        }

        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(sanitized)
        let isCaseOnlyRename = oldURL.lastPathComponent.lowercased() == lowerSanitized
        if !isCaseOnlyRename && fm.fileExists(atPath: newURL.path) {
            return .failure(.duplicateName(sanitized))
        }

        do {
            if isCaseOnlyRename {
                let tempURL = oldURL.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)_\(sanitized)")
                try fm.moveItem(at: oldURL, to: tempURL)
                try fm.moveItem(at: tempURL, to: newURL)
            } else {
                try fm.moveItem(at: oldURL, to: newURL)
            }
        } catch {
            return .failure(.moveFailed(error.localizedDescription))
        }

        let newId = Self.readPackMetadata(in: newURL)?.id ?? Self.opaqueCustomPackId(forFolderPath: newURL.path)
        if Self.readPackMetadata(in: newURL) != nil {
            Self.writePackMetadata(id: newId, name: newURL.lastPathComponent, in: newURL)
        }
        if activePackId == id || activePackId == pack.id {
            activePackId = newId
        }
        let savedDefault = UserDefaults.standard.string(forKey: "Playback_DefaultAmbientPadId")
        if savedDefault == id || savedDefault == pack.id || savedDefault == folderPath {
            UserDefaults.standard.set(newId, forKey: "Playback_DefaultAmbientPadId")
        }
        reloadPacks()
        return .success(newId)
    }

    private func findCloudFolder(matching id: String, fallbackName: String? = nil, in cloudRoot: URL) -> URL? {
        let fm = FileManager.default
        let fallbackLower = fallbackName?.lowercased()
        for sub in Self.listFilesUnwrappingICloud(in: cloudRoot) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let folderName = sub.lastPathComponent
            let metaId = Self.readPackMetadata(in: sub)?.id
            let fallbackId = Self.cloudCustomPackId(forFolderName: folderName)
            if metaId == id || fallbackId == id {
                return sub
            }
            if let fallbackLower, folderName.lowercased() == fallbackLower {
                return sub
            }
        }
        return nil
    }

    private static func materializeCloudFolderFiles(at folderURL: URL) {
        let fm = FileManager.default
        // Explicitly materialize hidden metadata file if evicted in iCloud
        let metaURL = folderURL.appendingPathComponent(metadataFilename)
        if PlaybackFileManager.cloudItemOrPlaceholderExists(at: metaURL)
            && LibraryBrowserManager.isCloudStorageURL(metaURL)
            && !LibraryBrowserManager.checkIsDownloaded(at: metaURL) {
            _ = LibraryBrowserManager.materializeCloudFilePinned(
                at: metaURL,
                stallTimeout: 15.0,
                maxTotalTimeout: 60.0,
                openPinnedFD: false
            )
        }
        for file in listFilesUnwrappingICloud(in: folderURL) {
            let isDir = (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir { continue }
            if fm.fileExists(atPath: file.path) && LibraryBrowserManager.isCloudStorageURL(file) && !LibraryBrowserManager.checkIsDownloaded(at: file) {
                _ = LibraryBrowserManager.materializeCloudFilePinned(
                    at: file,
                    stallTimeout: 30.0,
                    maxTotalTimeout: 120.0,
                    openPinnedFD: false
                )
            }
        }
    }

    /// Copies a downloaded local pad pack into Cloud Library `Pads/` without deleting the local copy.
    /// Writes `.pbpad.json` so other Macs download it with the exact same pack ID.
    public func savePackToCloud(id: String) -> Result<PadSoundPack, PadCloudError> {
        guard let pack = availablePacks.first(where: { $0.id == id }) ?? resolvePack(for: id) else {
            return .failure(.notFound)
        }
        guard !pack.isBundled else {
            return .failure(.bundledNotSupported)
        }
        guard pack.isDownloaded, let folderPath = pack.folderPath else {
            return .failure(.notFound)
        }
        guard let cloudRoot = effectiveCloudPadsDirectory else {
            return .failure(.cloudNotConnected)
        }

        let fm = FileManager.default
        let localURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        guard fm.fileExists(atPath: localURL.path) else {
            return .failure(.notFound)
        }

        // Persist the pack's ID inside the local folder so Cloud and all downloading Macs share it.
        Self.writePackMetadata(id: pack.id, name: localURL.lastPathComponent, in: localURL)

        let folderName = localURL.lastPathComponent
        let destURL = cloudRoot.appendingPathComponent(folderName, isDirectory: true)
        let stagingURL = cloudRoot.appendingPathComponent(".\(UUID().uuidString)_\(folderName)", isDirectory: true)
        let existingCloudMatch = findCloudFolder(matching: pack.id, fallbackName: folderName, in: cloudRoot)

        do {
            try fm.createDirectory(at: cloudRoot, withIntermediateDirectories: true)
            try fm.copyItem(at: localURL, to: stagingURL)
            if let existingCloudMatch,
               existingCloudMatch.resolvingSymlinksInPath().standardizedFileURL.path != destURL.resolvingSymlinksInPath().standardizedFileURL.path {
                try? fm.removeItem(at: existingCloudMatch)
            }
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            try fm.moveItem(at: stagingURL, to: destURL)
        } catch {
            try? fm.removeItem(at: stagingURL)
            return .failure(.operationFailed("Could not save pad pack to Cloud: \(error.localizedDescription)"))
        }

        reloadPacks()
        return .success(
            PadSoundPack(
                id: pack.id,
                name: pack.name,
                subtitle: "Custom Pad",
                folderPath: pack.folderPath,
                isBundled: false,
                isCloud: true,
                isDownloaded: true
            )
        )
    }

    /// Downloads a pad pack from Cloud Library `Pads/` into Local Application Support without deleting the Cloud copy.
    public func downloadCloudPack(id: String) -> Result<PadSoundPack, PadCloudError> {
        guard let cloudRoot = effectiveCloudPadsDirectory else {
            return .failure(.cloudNotConnected)
        }
        let knownPack = resolvePack(for: id)
        guard let cloudFolder = findCloudFolder(matching: id, fallbackName: knownPack?.name, in: cloudRoot) else {
            return .failure(.notFound)
        }

        Self.materializeCloudFolderFiles(at: cloudFolder)

        let fm = FileManager.default
        let folderName = cloudFolder.lastPathComponent
        let effectiveId = Self.readPackMetadata(in: cloudFolder)?.id ?? Self.cloudCustomPackId(forFolderName: folderName)
        let destURL = customPadsDirectory.appendingPathComponent(folderName, isDirectory: true)
        let stagingURL = customPadsDirectory.appendingPathComponent(".\(UUID().uuidString)_\(folderName)", isDirectory: true)

        do {
            try fm.createDirectory(at: customPadsDirectory, withIntermediateDirectories: true)
            try fm.copyItem(at: cloudFolder, to: stagingURL)
            Self.writePackMetadata(id: effectiveId, name: folderName, in: stagingURL)
            if fm.fileExists(atPath: destURL.path) {
                try fm.removeItem(at: destURL)
            }
            try fm.moveItem(at: stagingURL, to: destURL)
        } catch {
            try? fm.removeItem(at: stagingURL)
            return .failure(.operationFailed("Could not download pad pack: \(error.localizedDescription)"))
        }

        customPadCacheLock.lock()
        customPadBufferCache.removeAll()
        customPadCacheLock.unlock()

        reloadPacks()
        return .success(
            PadSoundPack(
                id: effectiveId,
                name: folderName,
                subtitle: "Custom Pad",
                folderPath: destURL.path,
                isBundled: false,
                isCloud: true,
                isDownloaded: true
            )
        )
    }

    /// Removes a pad pack ONLY from Cloud Library `Pads/`. Any local downloaded copy stays intact.
    public func removePackFromCloud(id: String) -> Result<Void, PadCloudError> {
        guard let cloudRoot = effectiveCloudPadsDirectory else {
            return .failure(.cloudNotConnected)
        }
        let knownPack = resolvePack(for: id)
        if knownPack?.isBundled == true {
            return .failure(.bundledNotSupported)
        }
        guard let cloudFolder = findCloudFolder(matching: id, fallbackName: knownPack?.name, in: cloudRoot) else {
            return .failure(.notFound)
        }
        do {
            try FileManager.default.removeItem(at: cloudFolder)
        } catch {
            return .failure(.operationFailed("Could not remove pad pack from Cloud: \(error.localizedDescription)"))
        }
        reloadPacks()
        return .success(())
    }

    @discardableResult
    public func importPadPack(from urls: [URL], saveToCloud: Bool = false) -> PadSoundPack? {
        guard !urls.isEmpty else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: customPadsDirectory, withIntermediateDirectories: true)

        let firstURL = urls[0]
        var isDir: ObjCBool = false
        let dest: URL
        if urls.count == 1 && fm.fileExists(atPath: firstURL.path, isDirectory: &isDir) && isDir.boolValue {
            let packName = firstURL.lastPathComponent
            dest = customPadsDirectory.appendingPathComponent(packName, isDirectory: true)
            try? fm.removeItem(at: dest)
            try? fm.copyItem(at: firstURL, to: dest)
        } else {
            let packName = "Custom Pad \(DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-"))"
            dest = customPadsDirectory.appendingPathComponent(packName, isDirectory: true)
            try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for url in urls {
                let target = dest.appendingPathComponent(url.lastPathComponent)
                try? fm.copyItem(at: url, to: target)
            }
        }

        let newId = Self.readPackMetadata(in: dest)?.id ?? Self.opaqueCustomPackId(forFolderPath: dest.path)
        reloadPacks()
        activePackId = newId
        var isCloudSaved = false
        if saveToCloud && effectiveCloudPadsDirectory != nil {
            if case .success = savePackToCloud(id: newId) {
                isCloudSaved = true
            }
        }
        return availablePacks.first(where: { $0.id == newId }) ?? PadSoundPack(
            id: newId,
            name: dest.lastPathComponent,
            subtitle: "Custom Pad",
            folderPath: dest.path,
            isBundled: false,
            isCloud: isCloudSaved,
            isDownloaded: true
        )
    }
    
    public func promptUploadPadPack(saveToCloud: Bool = false, completion: @escaping (Bool) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.title = "Import Ambient Pad Sound Pack"
        panel.prompt = "Import"
        panel.allowedContentTypes = [.audio, .folder]
        
        panel.begin { [weak self] response in
            guard let self = self, response == .OK, !panel.urls.isEmpty else {
                completion(false)
                return
            }
            let imported = self.importPadPack(from: panel.urls, saveToCloud: saveToCloud)
            completion(imported != nil)
        }
    }
    
    static func findPadFileURL(for normalizedKey: String, in folderURL: URL) -> URL? {
        let targetLower = normalizedKey.lowercased()
        let files = listFilesUnwrappingICloud(in: folderURL)
        for file in files {
            let fname = file.deletingPathExtension().lastPathComponent.lowercased()
            let tokens = fname.components(separatedBy: CharacterSet(charactersIn: " _-."))
            if tokens.contains(targetLower) || fname.hasPrefix("\(targetLower) ") || fname.hasPrefix("\(targetLower)_") || fname == targetLower {
                return file
            }
        }
        return nil
    }

    public func padBufferOrTriggerAsyncDownload(
        for key: String,
        packId: String? = nil,
        format: AVAudioFormat,
        onReady: @escaping @Sendable (AVAudioPCMBuffer) -> Void
    ) -> AVAudioPCMBuffer? {
        let chosenId = packId ?? activePackId
        let pack = resolvePack(for: chosenId) ?? activePack
        let normKey = AudioSampleBank.normalizeKeyForPad(key)

        if pack.isBundled || pack.folderPath == nil {
            return AudioSampleBank.shared.getPadSample(for: normKey, packId: pack.id, format: format)
        }
        guard let folderPath = pack.folderPath else {
            return AudioSampleBank.shared.getPadSample(for: normKey, packId: "simple", format: format)
        }

        let cacheKey = "\(pack.id)|\(normKey)|\(Int(format.sampleRate))|\(format.channelCount)"
        customPadCacheLock.lock()
        if let cached = customPadBufferCache[cacheKey] {
            customPadCacheLock.unlock()
            return cached
        }
        customPadCacheLock.unlock()

        let folderURL = URL(fileURLWithPath: folderPath)
        guard let file = Self.findPadFileURL(for: normKey, in: folderURL) else {
            return AudioSampleBank.shared.getPadSample(for: normKey, packId: "simple", format: format)
        }

        if LibraryBrowserManager.isCloudStorageURL(file) && !LibraryBrowserManager.checkIsDownloaded(at: file) && Thread.isMainThread {
            let fmtCopy = format
            Task.detached(priority: .userInitiated) { [weak self] in
                let mat = LibraryBrowserManager.materializeCloudFilePinned(
                    at: file,
                    stallTimeout: 30.0,
                    maxTotalTimeout: 120.0,
                    openPinnedFD: false
                )
                guard mat.success,
                      let buf = AudioSampleBank.shared.loadAndConvertBuffer(at: file, targetFormat: fmtCopy) else {
                    return
                }
                let normalized = AudioSampleBank.normalizePadBufferRMS(buf)
                self?.customPadCacheLock.withLock {
                    self?.customPadBufferCache[cacheKey] = normalized
                }
                onReady(normalized)
            }
            return AudioSampleBank.shared.getPadSample(for: normKey, packId: "simple", format: format)
        }

        if let buf = AudioSampleBank.shared.loadAndConvertBuffer(at: file, targetFormat: format) {
            let normalized = AudioSampleBank.normalizePadBufferRMS(buf)
            customPadCacheLock.lock()
            customPadBufferCache[cacheKey] = normalized
            customPadCacheLock.unlock()
            return normalized
        }

        return AudioSampleBank.shared.getPadSample(for: normKey, packId: "simple", format: format)
    }

    public func getPadBuffer(for key: String, packId: String? = nil, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        return padBufferOrTriggerAsyncDownload(for: key, packId: packId, format: format) { _ in }
    }
}
