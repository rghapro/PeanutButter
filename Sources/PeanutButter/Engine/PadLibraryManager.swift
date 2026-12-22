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
    
    public init(id: String, name: String, subtitle: String, folderPath: String? = nil, isBundled: Bool = false) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.folderPath = folderPath
        self.isBundled = isBundled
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
    @Published public var activePackId: String = "simple"
    
    private let customPadsDirectory: URL
    private let includeCloudPads: Bool
    private let customPadCacheLock = NSLock()
    private var customPadBufferCache: [String: AVAudioPCMBuffer] = [:]
    
    public static func opaqueCustomPackId(forFolderPath path: String) -> String {
        let canonical = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data(canonical.utf8))
        let prefix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "custom-\(prefix)"
    }

    public func resolvePack(for idOrLegacyPath: String?) -> PadSoundPack? {
        guard let target = idOrLegacyPath, !target.isEmpty else { return nil }
        if target == "fundamental" {
            return availablePacks.first(where: { $0.id == "simple" })
        }
        if let exact = availablePacks.first(where: { $0.id == target }) {
            return exact
        }
        let canonicalTarget = URL(fileURLWithPath: target).resolvingSymlinksInPath().standardizedFileURL.path
        if let byLegacyPath = availablePacks.first(where: { pack in
            guard let fp = pack.folderPath else { return false }
            return fp == target || URL(fileURLWithPath: fp).resolvingSymlinksInPath().standardizedFileURL.path == canonicalTarget
        }) {
            return byLegacyPath
        }
        let legacyHashedId = Self.opaqueCustomPackId(forFolderPath: canonicalTarget)
        if let byHashedPath = availablePacks.first(where: { $0.id == legacyHashedId }) {
            return byHashedPath
        }
        return availablePacks.first(where: { $0.name.caseInsensitiveCompare(target) == .orderedSame })
    }

    public init(customPadsDirectoryOverride: URL? = nil) {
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
        var packs: [PadSoundPack] = Self.bundledPacks
        
        // Scan custom pads folder (Local Application Support + optional Cloud Pads)
        let fm = FileManager.default
        var customFoldersScanned: Set<String> = []
        let scanDirectories: [(url: URL, subtitle: String)] = {
            var dirs: [(URL, String)] = [(customPadsDirectory, "Custom Pad")]
            if includeCloudPads, let cloudPadsDir = LibraryBrowserManager.cloudPadsDirectoryURL {
                dirs.append((cloudPadsDir, "Cloud Custom Pad"))
            }
            return dirs
        }()
        for entry in scanDirectories {
            for sub in Self.listFilesUnwrappingICloud(in: entry.url) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue {
                    let folderName = sub.lastPathComponent
                    guard !customFoldersScanned.contains(folderName.lowercased()) else { continue }
                    customFoldersScanned.insert(folderName.lowercased())
                    let pack = PadSoundPack(
                        id: Self.opaqueCustomPackId(forFolderPath: sub.path),
                        name: folderName,
                        subtitle: entry.subtitle,
                        folderPath: sub.path,
                        isBundled: false
                    )
                    packs.append(pack)
                }
            }
        }
        
        let applyPacks = {
            self.availablePacks = packs
            if !packs.contains(where: { $0.id == self.activePackId }) {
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
    
    /// Deletes a custom (non-bundled) pad pack from Application Support and falls back to Fundamental if active (4.7).
    public func deletePack(id: String) {
        guard let pack = resolvePack(for: id), !pack.isBundled else { return }
        if let folderPath = pack.folderPath {
            try? FileManager.default.removeItem(atPath: folderPath)
        }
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

        let newId = Self.opaqueCustomPackId(forFolderPath: newURL.path)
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
    
    public func promptUploadPadPack(completion: @escaping (Bool) -> Void) {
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
            
            let fm = FileManager.default
            let firstURL = panel.urls[0]
            var isDir: ObjCBool = false
            
            if panel.urls.count == 1 && fm.fileExists(atPath: firstURL.path, isDirectory: &isDir) && isDir.boolValue {
                // User picked a directory of pad files
                let packName = firstURL.lastPathComponent
                let dest = self.customPadsDirectory.appendingPathComponent(packName)
                try? fm.removeItem(at: dest)
                try? fm.copyItem(at: firstURL, to: dest)
                
                self.reloadPacks()
                self.activePackId = Self.opaqueCustomPackId(forFolderPath: dest.path)
                completion(true)
            } else {
                // User picked multiple audio files
                let packName = "Custom Pad \(DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-"))"
                let dest = self.customPadsDirectory.appendingPathComponent(packName)
                try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
                
                for url in panel.urls {
                    let target = dest.appendingPathComponent(url.lastPathComponent)
                    try? fm.copyItem(at: url, to: target)
                }
                
                self.reloadPacks()
                self.activePackId = Self.opaqueCustomPackId(forFolderPath: dest.path)
                completion(true)
            }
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
