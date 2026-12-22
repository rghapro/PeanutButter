import Foundation
import Network
import CryptoKit
import CommonCrypto
import Darwin
import Combine
import JellyChartKit
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import SystemConfiguration

// MARK: - Bi-Directional JSON Protocol

public struct RemoteSectionInfo: Codable, Sendable {
    public let id: String
    public let name: String
    public let abbreviation: String
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let isActive: Bool
    public let isQueued: Bool
    public let colorHex: String
}

public struct RemoteMIDICueInfo: Codable, Sendable {
    public let id: String
    public let time: TimeInterval
    public let bus: String
    public let colorHex: String
    public let label: String
}

public struct RemoteAutomationCueInfo: Codable, Sendable {
    public let id: String
    public let time: TimeInterval
    public let durationSeconds: TimeInterval
    public let name: String
    public let detail: String
    public let description: String
}

public struct RemoteDirectionalCueInfo: Codable, Sendable {
    public let id: String
    public let time: TimeInterval
    public let label: String
}

public struct RemoteSMPTECueInfo: Codable, Sendable {
    public let id: String
    public let time: TimeInterval
    public let timeStart: String
}

public struct RemoteSongInfo: Codable, Sendable {
    public let index: Int
    public let id: String
    public let title: String
    public let artist: String
    public let bpm: Double
    public let musicalKey: String
    public let timeSignature: String
    public let hasArtwork: Bool
    public let artworkKey: String
    public let isActive: Bool
    public let transitionType: String
    public let continuePad: Bool
    public let continueClick: Bool
    public let continuePadKeySource: String
    public let autoLinkClickTempoSource: String
    public let autoLinkDelaySeconds: TimeInterval
    public let autoLinkDelayMeasures: Int
    public let cueNextSongSection: Bool
    public let excludesClickAndGuide: Bool
}

public struct RemoteTrackInfo: Codable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let role: String
    public let volume: Float
    public let pan: Float
    public let isMuted: Bool
    public let isSoloed: Bool
    public let isSoloSafe: Bool
    public let assignedBusName: String
}

public struct RemoteBusInfo: Codable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let volume: Float
    public let isMuted: Bool
    public let isSoloed: Bool
    public let isSoloSafe: Bool
    public let physicalOutputChannel: String
    public let isMono: Bool
}

public struct RemotePadPackInfo: Codable, Sendable {
    public let id: String
    public let name: String
}

public struct RemotePadState: Codable, Sendable {
    public let isActive: Bool
    public let isLinked: Bool
    public let currentKey: String
    public let lockedKey: String?
    public let activePackId: String
    public let volume: Float
    public let pan: Float
    public let isMuted: Bool
    public let isSoloed: Bool
    public let packs: [RemotePadPackInfo]
}

public struct RemoteStateSnapshot: Codable, Sendable {
    public let type: String
    public let setlistName: String
    public let songTitle: String
    public let artist: String
    public let bpm: Double
    public let musicalKey: String
    public let timeSignatureNumerator: Int
    public let timeSignatureDenominator: Int
    public let currentBar: Int
    public let currentBeat: Int
    public let isPlaying: Bool
    public let isFadedOut: Bool
    public let isMIDIMuted: Bool
    public let hasAnySolo: Bool
    public let loopedSectionId: String?
    public let currentTime: TimeInterval
    public let duration: TimeInterval
    public let masterVolume: Float
    public let defaultFaderLevel: Float
    public let currentSongIndex: Int
    public let isLoopActive: Bool
    public let loopMode: String
    public let isPostSongClickActive: Bool
    public let waveformVersion: UInt64
    public let pad: RemotePadState
    public let sections: [RemoteSectionInfo]
    public let midiCues: [RemoteMIDICueInfo]
    public let automationPoints: [RemoteAutomationCueInfo]
    public let directionalCues: [RemoteDirectionalCueInfo]
    public let smpteCue: RemoteSMPTECueInfo?
    public let setlist: [RemoteSongInfo]
    public let tracks: [RemoteTrackInfo]
    public let buses: [RemoteBusInfo]
}

public struct RemoteWaveformPacket: Codable, Sendable {
    public let type: String
    public let version: UInt64
    public let duration: TimeInterval
    public let peaks: [Int]
}

public struct RemoteArtworkPacket: Codable, Sendable {
    public let type: String
    public let signature: String
    public let images: [String: String]
}

public struct RemoteMetersPacket: Codable, Sendable {
    public let type: String
    public let master: [Int]
    public let pad: [Int]
    public let tracks: [String: [Int]]
    public let buses: [String: [Int]]
}

public struct RemoteCommand: Codable, Sendable {
    public let type: String
    public let sectionIndex: Int?
    public let songIndex: Int?
    public let trackId: String?
    public let busId: String?
    public let volume: Float?
    public let pan: Float?
    public let time: TimeInterval?
    public let password: String?
    public let padKey: String?
    public let padPackId: String?
    public let transitionType: String?
    public let boolValue: Bool?
    public let targetSource: String?
    public let delaySeconds: TimeInterval?
    public let delayMeasures: Int?
}

// MARK: - Network Interface Model

public struct RemoteNetworkInterface: Identifiable, Hashable, Sendable {
    public var id: String { bsdName }
    public let bsdName: String          // e.g. "en0", "en19", "utun3"
    public let displayName: String      // e.g. "Wi-Fi", "USB 10/100/1000 LAN", "VPN / Tunnel"
    public let ipv4Address: String      // e.g. "192.168.12.71"
    public let isPhysical: Bool         // true for physical Ethernet / Wi-Fi (en*), false for virtual/bridge/utun
    public let isWiFi: Bool             // true for IEEE80211 / Wi-Fi

    public var menuLabel: String {
        "\(displayName) (\(bsdName)) - \(ipv4Address)"
    }
}

// MARK: - PeanutButter Remote Server (Network.framework + Bonjour + WebSocket + HTTP)

/// Hosts a local HTTP + WebSocket server advertised via Bonjour (`_peanutbutter._tcp`)
/// so band members and engineers can control Transport, Mixer, and Setlist from any browser or iOS/Mac client.
@MainActor
public final class RemoteControlServer: ObservableObject {
    private static let passwordRequiredDefaultsKey = "Playback_RemotePasswordRequired"
    private static let passwordSaltDefaultsKey = "Playback_RemotePasswordSalt"
    private static let passwordHashDefaultsKey = "Playback_RemotePasswordHash"
    private static let passwordKDFDefaultsKey = "Playback_RemotePasswordKDF"
    private static let chartsPasscodeRequiredDefaultsKey = "Playback_ChartsPasscodeRequired"
    private static let chartsPasscodeSaltDefaultsKey = "Playback_ChartsPasscodeSalt"
    private static let chartsPasscodeHashDefaultsKey = "Playback_ChartsPasscodeHash"
    private static let chartsPasscodeKDFDefaultsKey = "Playback_ChartsPasscodeKDF"
    private static let hostPeerUUIDDefaultsKey = "Playback_HostPeerUUID"
    private static let preferredInterfaceDefaultsKey = "Playback_RemotePreferredInterface"
    private static let preferredInterfaceDisplayNameDefaultsKey = "Playback_RemotePreferredInterfaceDisplayName"
    private static let pbkdf2Identifier = "pbkdf2-sha256-100000"
    private nonisolated static let pbkdf2Rounds: UInt32 = 100_000
    private static let passwordDebounceNanoseconds: UInt64 = 300_000_000
    private static let legacyPlaintextPasswordDefaultsKey = "Playback_RemotePassword"

    private static let maxWebSocketClients = 32
    private static let maxFailedAuthAttempts = 5
    private static let authLockoutSeconds: TimeInterval = 30.0
    private static let maxAuthFailureRecords = 512
    private static let maxUnauthenticatedFrames = 8
    private static let maxInFlightAuthVerifications = 16
    private static let httpHeaderTimeoutSeconds: TimeInterval = 5.0

    @Published public private(set) var isRunning: Bool = false
    @Published public var isRemoteFeatureEnabled: Bool = true
    @Published public var isChartsSyncEnabled: Bool = true
    @Published public private(set) var port: UInt16 = 8085
    @Published public private(set) var connectedClientCount: Int = 0
    @Published public private(set) var connectedChartsClientCount: Int = 0
    @Published public private(set) var localURLString: String = ""
    @Published public private(set) var lastError: String? = nil
    @Published public private(set) var hasConfiguredPassword: Bool = false
    @Published public private(set) var hasConfiguredChartsPasscode: Bool = false
    @Published public private(set) var availableInterfaces: [RemoteNetworkInterface] = []
    @Published public private(set) var activeBoundInterfaceName: String? = nil
    @Published public private(set) var activeBoundIPv4: String? = nil
    @Published public private(set) var isUsingFallbackInterface: Bool = false
    @Published public var preferredInterfaceName: String {
        didSet {
            guard !isInitializing else { return }
            let trimmed = preferredInterfaceName.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != preferredInterfaceName {
                preferredInterfaceName = trimmed
                return
            }
            userDefaults.set(trimmed, forKey: Self.preferredInterfaceDefaultsKey)
            if trimmed.isEmpty {
                userDefaults.removeObject(forKey: Self.preferredInterfaceDisplayNameDefaultsKey)
            } else if let matched = availableInterfaces.first(where: { $0.bsdName == trimmed }) {
                userDefaults.set(matched.displayName, forKey: Self.preferredInterfaceDisplayNameDefaultsKey)
            }
            handlePreferredInterfaceSelectionChanged()
        }
    }
    public var preferredInterfaceFallbackLabel: String {
        if let savedName = userDefaults.string(forKey: Self.preferredInterfaceDisplayNameDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !savedName.isEmpty {
            return "\(savedName) (\(preferredInterfaceName))"
        }
        return preferredInterfaceName
    }
    public var activeBoundInterfaceLabel: String? {
        guard let bsd = activeBoundInterfaceName else { return nil }
        if let matched = availableInterfaces.first(where: { $0.bsdName == bsd }) {
            return "\(matched.displayName) (\(matched.bsdName))"
        }
        return bsd
    }
    public private(set) var pbkdf2DerivationCountForTesting: Int = 0
    public let hostPeerUUID: String

    @Published public var isPasswordRequired: Bool {
        didSet {
            guard !isInitializing else { return }
            userDefaults.set(isPasswordRequired, forKey: Self.passwordRequiredDefaultsKey)
            if isPasswordRequired {
                invalidateAuthenticatedClients()
            } else {
                for client in webSocketClients.values where client.role == .remote {
                    client.isAuthenticated = true
                    client.unauthenticatedMessageCount = 0
                }
                broadcastStateIfNeeded()
            }
        }
    }
    @Published public var isChartsPasscodeRequired: Bool {
        didSet {
            guard !isInitializing else { return }
            userDefaults.set(isChartsPasscodeRequired, forKey: Self.chartsPasscodeRequiredDefaultsKey)
            updateListenerServiceRecord()
            if isChartsPasscodeRequired {
                invalidateAuthenticatedChartsClients()
            } else {
                for client in webSocketClients.values where client.role == .charts {
                    client.isAuthenticated = true
                    client.unauthenticatedMessageCount = 0
                    sendChartsWelcomeAndInitialEvents(to: client)
                }
                updateClientCounts()
            }
        }
    }
    @Published public var chartsPasscode: String {
        didSet {
            guard !isInitializing && !isClearingChartsPasscode else { return }
            chartsPasscodeCommitTask?.cancel()
            chartsPasscodeCommitTask = nil
            if chartsPasscode.isEmpty {
                hasUncommittedChartsPasscodeDraft = false
                return
            }
            hasUncommittedChartsPasscodeDraft = true
            chartsPasscodeCommitTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(nanoseconds: Self.passwordDebounceNanoseconds)
                } catch {
                    return
                }
                self?.commitPendingChartsPasscode()
            }
        }
    }
    @Published public var remotePassword: String {
        didSet {
            guard !isInitializing && !isClearingPassword else { return }
            passwordCommitTask?.cancel()
            passwordCommitTask = nil
            if remotePassword.isEmpty {
                hasUncommittedPasswordDraft = false
                return
            }
            hasUncommittedPasswordDraft = true
            passwordCommitTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(nanoseconds: Self.passwordDebounceNanoseconds)
                } catch {
                    return
                }
                self?.commitPendingPassword()
            }
        }
    }

    private struct AuthFailureRecord {
        var failedCount: Int
        var lockedUntil: Date?
    }

    private weak var engine: MultitrackAudioEngine?
    private let userDefaults: UserDefaults
    private let padLibrary: PadLibraryManager
    private var isInitializing: Bool = true
    private var isClearingPassword: Bool = false
    private var hasUncommittedPasswordDraft: Bool = false
    private var passwordCommitTask: Task<Void, Never>?
    private var isClearingChartsPasscode: Bool = false
    private var hasUncommittedChartsPasscodeDraft: Bool = false
    private var chartsPasscodeCommitTask: Task<Void, Never>?
    private var listener: NWListener?
    private var shouldBeRunning: Bool = false
    private var desiredPort: UInt16 = 8085
    private var activeBoundHasNWInterface: Bool = false
    private var latestNWInterfacesByName: [String: NWInterface] = [:]
    private nonisolated(unsafe) var pathMonitor: NWPathMonitor?
    private var topologyDebounceTask: Task<Void, Never>?
    private let interfaceProvider: () -> [RemoteNetworkInterface]
    private var webSocketClients: [ObjectIdentifier: WebSocketClient] = [:]
    private var authFailuresByIP: [String: AuthFailureRecord] = [:]
    private var inFlightAuthVerifications: Int = 0
    private var authConfigurationEpoch: UInt64 = 0
    private var cancellables: Set<AnyCancellable> = []
    private var broadcastTimer: Timer?
    private var meterTimer: Timer?
    private var chartsSyncTimer: Timer?
    private var lastMetersWereNonZero: Bool = false
    private var artworkThumbnailCache: [String: (fingerprint: String, dataURL: String)] = [:]
    private var artworkEncodeTask: Task<Void, Never>?

    // Event-driven Charts Sync state tracking
    private var lastChartSetlistSignature: String = ""
    private var lastChartSongId: UUID?
    private var lastChartSectionId: UUID?
    private var lastChartNextSectionId: UUID?
    private var lastChartQueuedSectionId: UUID?
    private var lastChartLoopSignature: String = ""
    private var lastChartKeySignature: String = ""
    private var lastChartTempoSignature: String = ""
    private var lastChartIsPlaying: Bool = false
    private var lastChartBar: Int = -1
    private var lastChartBeat: Int = -1
    private var lastChartTickSentAt: TimeInterval = 0
    private var lastChartHeartbeatSentAt: TimeInterval = 0

    private let serverQueue = DispatchQueue(label: "com.peanutbutter.remote.server", qos: .userInitiated)
    private nonisolated static let authWorkerQueue = DispatchQueue(label: "com.peanutbutter.remote.auth", qos: .userInitiated)

    public init(
        engine: MultitrackAudioEngine? = nil,
        userDefaults: UserDefaults = .standard,
        padLibrary: PadLibraryManager = .shared,
        interfaceProvider: (() -> [RemoteNetworkInterface])? = nil,
        enablePathMonitor: Bool = true
    ) {
        self.engine = engine
        self.userDefaults = userDefaults
        self.padLibrary = padLibrary
        let resolvedProvider = interfaceProvider ?? Self.enumerateNetworkInterfaces
        self.interfaceProvider = resolvedProvider
        if let existingPeerUUID = userDefaults.string(forKey: Self.hostPeerUUIDDefaultsKey), !existingPeerUUID.isEmpty {
            self.hostPeerUUID = existingPeerUUID
        } else {
            let newPeerUUID = UUID().uuidString
            userDefaults.set(newPeerUUID, forKey: Self.hostPeerUUIDDefaultsKey)
            self.hostPeerUUID = newPeerUUID
        }
        self.preferredInterfaceName = userDefaults.string(forKey: Self.preferredInterfaceDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.availableInterfaces = resolvedProvider()
        self.isPasswordRequired = userDefaults.bool(forKey: Self.passwordRequiredDefaultsKey)
        self.remotePassword = ""
        self.isChartsPasscodeRequired = userDefaults.bool(forKey: Self.chartsPasscodeRequiredDefaultsKey)
        self.chartsPasscode = ""

        if let legacyPlaintext = userDefaults.string(forKey: Self.legacyPlaintextPasswordDefaultsKey) {
            if !legacyPlaintext.isEmpty {
                storePasswordHash(legacyPlaintext)
            }
            userDefaults.removeObject(forKey: Self.legacyPlaintextPasswordDefaultsKey)
        }
        self.hasConfiguredPassword = Self.hasStoredHash(in: userDefaults, saltKey: Self.passwordSaltDefaultsKey, hashKey: Self.passwordHashDefaultsKey)
        self.hasConfiguredChartsPasscode = Self.hasStoredHash(in: userDefaults, saltKey: Self.chartsPasscodeSaltDefaultsKey, hashKey: Self.chartsPasscodeHashDefaultsKey)
        self.isInitializing = false

        if enablePathMonitor {
            startNetworkPathMonitor()
        }
    }

    deinit {
        pathMonitor?.cancel()
    }

    private var requiresAuthCheck: Bool {
        isPasswordRequired
    }

    private static func hasStoredHash(in defaults: UserDefaults, saltKey: String, hashKey: String) -> Bool {
        guard let saltB64 = defaults.string(forKey: saltKey),
              let hashB64 = defaults.string(forKey: hashKey),
              let salt = Data(base64Encoded: saltB64),
              let hash = Data(base64Encoded: hashB64) else {
            return false
        }
        return !salt.isEmpty && hash.count == 32
    }

    private nonisolated static func randomBytes(count: Int) -> Data {
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            bytes[i] = UInt8.random(in: UInt8.min...UInt8.max, using: &rng)
        }
        return Data(bytes)
    }

    private nonisolated static func derivePBKDF2SHA256(
        password: String,
        salt: Data,
        rounds: UInt32 = RemoteControlServer.pbkdf2Rounds
    ) -> Data? {
        var derived = [UInt8](repeating: 0, count: 32)
        let passwordData = Array(password.utf8)
        let status = passwordData.withUnsafeBufferPointer { pwBuf in
            salt.withUnsafeBytes { saltBuf in
                let pwPtr = pwBuf.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: Int8.self) }
                let saltPtr = saltBuf.bindMemory(to: UInt8.self).baseAddress
                return CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwPtr,
                    passwordData.count,
                    saltPtr,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    rounds,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(derived)
    }

    private nonisolated static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<lhs.count {
            diff |= lhs[lhs.startIndex + i] ^ rhs[rhs.startIndex + i]
        }
        return diff == 0
    }

    private func storePasswordHash(_ password: String) {
        let salt = Self.randomBytes(count: 16)
        guard let digest = Self.derivePBKDF2SHA256(password: password, salt: salt) else { return }
        pbkdf2DerivationCountForTesting += 1
        authConfigurationEpoch &+= 1

        userDefaults.set(salt.base64EncodedString(), forKey: Self.passwordSaltDefaultsKey)
        userDefaults.set(digest.base64EncodedString(), forKey: Self.passwordHashDefaultsKey)
        userDefaults.set(Self.pbkdf2Identifier, forKey: Self.passwordKDFDefaultsKey)
        userDefaults.removeObject(forKey: Self.legacyPlaintextPasswordDefaultsKey)
        hasConfiguredPassword = true
    }

    public func commitPendingPassword() {
        passwordCommitTask?.cancel()
        passwordCommitTask = nil
        guard hasUncommittedPasswordDraft, !remotePassword.isEmpty else {
            hasUncommittedPasswordDraft = false
            return
        }
        hasUncommittedPasswordDraft = false
        storePasswordHash(remotePassword)
        if isPasswordRequired {
            invalidateAuthenticatedClients()
        }
    }

    public func setPassword(_ password: String) {
        passwordCommitTask?.cancel()
        passwordCommitTask = nil
        hasUncommittedPasswordDraft = false
        isClearingPassword = true
        remotePassword = password
        isClearingPassword = false
        if password.isEmpty {
            clearPassword()
            return
        }
        storePasswordHash(password)
        if isPasswordRequired {
            invalidateAuthenticatedClients()
        }
    }

    public func clearPassword() {
        passwordCommitTask?.cancel()
        passwordCommitTask = nil
        hasUncommittedPasswordDraft = false
        authConfigurationEpoch &+= 1
        isClearingPassword = true
        remotePassword = ""
        isClearingPassword = false
        userDefaults.removeObject(forKey: Self.passwordSaltDefaultsKey)
        userDefaults.removeObject(forKey: Self.passwordHashDefaultsKey)
        userDefaults.removeObject(forKey: Self.passwordKDFDefaultsKey)
        userDefaults.removeObject(forKey: Self.legacyPlaintextPasswordDefaultsKey)
        hasConfiguredPassword = false
        isPasswordRequired = false
        userDefaults.set(false, forKey: Self.passwordRequiredDefaultsKey)
    }

    public func verifyPassword(_ candidate: String) -> Bool {
        guard let saltB64 = userDefaults.string(forKey: Self.passwordSaltDefaultsKey),
              let hashB64 = userDefaults.string(forKey: Self.passwordHashDefaultsKey),
              let salt = Data(base64Encoded: saltB64),
              let storedHash = Data(base64Encoded: hashB64),
              !salt.isEmpty,
              storedHash.count == 32 else {
            return false
        }

        let kdf = userDefaults.string(forKey: Self.passwordKDFDefaultsKey)
        if kdf == Self.pbkdf2Identifier {
            guard let candidateDigest = Self.derivePBKDF2SHA256(password: candidate, salt: salt) else {
                return false
            }
            return Self.constantTimeEqual(candidateDigest, storedHash)
        } else {
            // Migrate Pass-2 unslowed SHA-256 hash seamlessly upon valid login
            var payload = Data()
            payload.reserveCapacity(salt.count + candidate.utf8.count)
            payload.append(salt)
            payload.append(contentsOf: candidate.utf8)
            let candidateDigest = Data(SHA256.hash(data: payload))
            let matched = Self.constantTimeEqual(candidateDigest, storedHash)
            if matched {
                storePasswordHash(candidate)
            }
            return matched
        }
    }

    /// Runs 100k-round PBKDF2 verification off `@MainActor` so concurrent or repeated network auth
    /// requests cannot stall the UI thread or `@MainActor` MIDI cue dispatch.
    public func verifyPasswordAsync(_ candidate: String) async -> Bool {
        let epoch = authConfigurationEpoch
        guard let saltB64 = userDefaults.string(forKey: Self.passwordSaltDefaultsKey),
              let hashB64 = userDefaults.string(forKey: Self.passwordHashDefaultsKey),
              let salt = Data(base64Encoded: saltB64),
              let storedHash = Data(base64Encoded: hashB64),
              !salt.isEmpty,
              storedHash.count == 32 else {
            return false
        }

        let kdf = userDefaults.string(forKey: Self.passwordKDFDefaultsKey)
        if kdf == Self.pbkdf2Identifier {
            let matched: Bool = await withCheckedContinuation { continuation in
                Self.authWorkerQueue.async {
                    guard let candidateDigest = Self.derivePBKDF2SHA256(password: candidate, salt: salt) else {
                        continuation.resume(returning: false)
                        return
                    }
                    continuation.resume(returning: Self.constantTimeEqual(candidateDigest, storedHash))
                }
            }
            return matched && self.authConfigurationEpoch == epoch
        } else {
            var payload = Data()
            payload.reserveCapacity(salt.count + candidate.utf8.count)
            payload.append(salt)
            payload.append(contentsOf: candidate.utf8)
            let candidateDigest = Data(SHA256.hash(data: payload))
            let matched = Self.constantTimeEqual(candidateDigest, storedHash)
            guard matched else { return false }

            let newSalt = Self.randomBytes(count: 16)
            let newDigest: Data? = await withCheckedContinuation { continuation in
                Self.authWorkerQueue.async {
                    continuation.resume(returning: Self.derivePBKDF2SHA256(password: candidate, salt: newSalt))
                }
            }
            guard self.authConfigurationEpoch == epoch else { return false }
            if let digest = newDigest {
                pbkdf2DerivationCountForTesting += 1
                userDefaults.set(newSalt.base64EncodedString(), forKey: Self.passwordSaltDefaultsKey)
                userDefaults.set(digest.base64EncodedString(), forKey: Self.passwordHashDefaultsKey)
                userDefaults.set(Self.pbkdf2Identifier, forKey: Self.passwordKDFDefaultsKey)
                userDefaults.removeObject(forKey: Self.legacyPlaintextPasswordDefaultsKey)
                hasConfiguredPassword = true
            }
            return true
        }
    }

    private func invalidateAuthenticatedClients() {
        authConfigurationEpoch &+= 1
        for client in webSocketClients.values where client.role == .remote {
            client.isAuthenticated = false
            client.unauthenticatedMessageCount = 0
            client.lastSentWaveformVersion = nil
            client.lastSentArtworkSignature = nil
            client.sendText("{\"type\":\"authRequired\"}")
        }
    }

    private func storeChartsPasscodeHash(_ passcode: String) {
        let salt = Self.randomBytes(count: 16)
        guard let digest = Self.derivePBKDF2SHA256(password: passcode, salt: salt) else { return }
        pbkdf2DerivationCountForTesting += 1
        authConfigurationEpoch &+= 1
        userDefaults.set(salt.base64EncodedString(), forKey: Self.chartsPasscodeSaltDefaultsKey)
        userDefaults.set(digest.base64EncodedString(), forKey: Self.chartsPasscodeHashDefaultsKey)
        userDefaults.set(Self.pbkdf2Identifier, forKey: Self.chartsPasscodeKDFDefaultsKey)
        hasConfiguredChartsPasscode = true
    }

    public func commitPendingChartsPasscode() {
        chartsPasscodeCommitTask?.cancel()
        chartsPasscodeCommitTask = nil
        guard hasUncommittedChartsPasscodeDraft, !chartsPasscode.isEmpty else {
            hasUncommittedChartsPasscodeDraft = false
            return
        }
        hasUncommittedChartsPasscodeDraft = false
        storeChartsPasscodeHash(chartsPasscode)
        if isChartsPasscodeRequired {
            invalidateAuthenticatedChartsClients()
        }
    }

    public func setChartsPasscode(_ passcode: String) {
        chartsPasscodeCommitTask?.cancel()
        chartsPasscodeCommitTask = nil
        hasUncommittedChartsPasscodeDraft = false
        isClearingChartsPasscode = true
        chartsPasscode = passcode
        isClearingChartsPasscode = false
        if passcode.isEmpty {
            clearChartsPasscode()
            return
        }
        storeChartsPasscodeHash(passcode)
        if isChartsPasscodeRequired {
            invalidateAuthenticatedChartsClients()
        }
    }

    public func clearChartsPasscode() {
        chartsPasscodeCommitTask?.cancel()
        chartsPasscodeCommitTask = nil
        hasUncommittedChartsPasscodeDraft = false
        authConfigurationEpoch &+= 1
        isClearingChartsPasscode = true
        chartsPasscode = ""
        isClearingChartsPasscode = false
        userDefaults.removeObject(forKey: Self.chartsPasscodeSaltDefaultsKey)
        userDefaults.removeObject(forKey: Self.chartsPasscodeHashDefaultsKey)
        userDefaults.removeObject(forKey: Self.chartsPasscodeKDFDefaultsKey)
        hasConfiguredChartsPasscode = false
        isChartsPasscodeRequired = false
        userDefaults.set(false, forKey: Self.chartsPasscodeRequiredDefaultsKey)
        updateListenerServiceRecord()
    }

    public func verifyChartsPasscodeAsync(_ candidate: String) async -> Bool {
        let epoch = authConfigurationEpoch
        guard let saltB64 = userDefaults.string(forKey: Self.chartsPasscodeSaltDefaultsKey),
              let hashB64 = userDefaults.string(forKey: Self.chartsPasscodeHashDefaultsKey),
              let salt = Data(base64Encoded: saltB64),
              let storedHash = Data(base64Encoded: hashB64),
              !salt.isEmpty,
              storedHash.count == 32 else {
            return false
        }
        let matched: Bool = await withCheckedContinuation { continuation in
            Self.authWorkerQueue.async {
                guard let candidateDigest = Self.derivePBKDF2SHA256(password: candidate, salt: salt) else {
                    continuation.resume(returning: false)
                    return
                }
                continuation.resume(returning: Self.constantTimeEqual(candidateDigest, storedHash))
            }
        }
        return matched && self.authConfigurationEpoch == epoch
    }

    private func invalidateAuthenticatedChartsClients() {
        authConfigurationEpoch &+= 1
        for client in webSocketClients.values where client.role == .charts {
            client.isAuthenticated = false
            client.unauthenticatedMessageCount = 0
            client.sendText("{\"type\":\"authRequired\"}")
        }
        updateClientCounts()
    }

    private func updateClientCounts() {
        connectedClientCount = webSocketClients.values.filter { $0.role == .remote }.count
        connectedChartsClientCount = webSocketClients.values.filter { $0.role == .charts && $0.isAuthenticated }.count
        updateChartsSyncTimer()
    }

    public func isIPRateLimited(_ ip: String, now: Date = Date()) -> Bool {
        guard var record = authFailuresByIP[ip] else { return false }
        if let until = record.lockedUntil {
            if now < until {
                return true
            }
            record.failedCount = 0
            record.lockedUntil = nil
            authFailuresByIP[ip] = record
        }
        return false
    }

    public func recordAuthResult(success: Bool, forIP ip: String, now: Date = Date()) {
        if success {
            authFailuresByIP.removeValue(forKey: ip)
            return
        }
        var record = authFailuresByIP[ip] ?? AuthFailureRecord(failedCount: 0, lockedUntil: nil)
        if let until = record.lockedUntil, now >= until {
            record.failedCount = 0
            record.lockedUntil = nil
        }
        record.failedCount += 1
        if record.failedCount >= Self.maxFailedAuthAttempts {
            record.lockedUntil = now.addingTimeInterval(Self.authLockoutSeconds)
        }
        if authFailuresByIP[ip] == nil && authFailuresByIP.count >= Self.maxAuthFailureRecords {
            let expiredKeys = authFailuresByIP.compactMap { key, rec -> String? in
                if let until = rec.lockedUntil, now >= until { return key }
                return nil
            }
            for k in expiredKeys {
                authFailuresByIP.removeValue(forKey: k)
            }
            if authFailuresByIP.count >= Self.maxAuthFailureRecords, let victim = authFailuresByIP.keys.first {
                authFailuresByIP.removeValue(forKey: victim)
            }
        }
        authFailuresByIP[ip] = record
    }

    private nonisolated static func activeLocalInterfaceIPs() -> Set<String> {
        var ips: Set<String> = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return ips }
        defer { freeifaddrs(first) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let sa = current.pointee.ifa_addr {
                let family = sa.pointee.sa_family
                if family == UInt8(AF_INET) || family == UInt8(AF_INET6) {
                    var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostBuf, socklen_t(hostBuf.count), nil, 0, NI_NUMERICHOST) == 0 {
                        var ip = String(cString: hostBuf).lowercased()
                        if let pct = ip.firstIndex(of: "%") {
                            ip = String(ip[..<pct])
                        }
                        if !ip.isEmpty {
                            ips.insert(ip)
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return ips
    }

    public nonisolated static func isAllowedLocalHost(
        _ rawHost: String,
        extraAllowedHosts: Set<String> = []
    ) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return false }
        if host == "localhost" || extraAllowedHosts.contains(host) {
            return true
        }

        // Allow .local mDNS hostnames belonging to this Mac (Bonjour _peanutbutter._tcp)
        if host.hasSuffix(".local") {
            let processHost = ProcessInfo.processInfo.hostName.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if host == processHost || host == "\(processHost).local" {
                return true
            }
            if let shortHost = processHost.split(separator: ".").first, !shortHost.isEmpty,
               host == "\(shortHost).local" {
                return true
            }
        }

        // Numeric IPv4 check: loopback, RFC1918 private LAN, link-local, CGNAT, or active interface IP
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            let val = UInt32(bigEndian: ipv4.s_addr)
            let b0 = (val >> 24) & 0xFF
            let b1 = (val >> 16) & 0xFF
            if b0 == 127 { return true }                              // 127.0.0.0/8 loopback
            if b0 == 10 { return true }                               // 10.0.0.0/8 private
            if b0 == 172 && (16...31).contains(b1) { return true }    // 172.16.0.0/12 private
            if b0 == 192 && b1 == 168 { return true }                 // 192.168.0.0/16 private
            if b0 == 169 && b1 == 254 { return true }                 // 169.254.0.0/16 link-local
            if b0 == 100 && (64...127).contains(b1) { return true }   // 100.64.0.0/10 CGNAT
            return activeLocalInterfaceIPs().contains(host)
        }

        // Numeric IPv6 check: ::1 loopback, link-local fe80::/10, ULA fc00::/7, or active interface IP
        let ipv6NoZone = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, ipv6NoZone, &ipv6) == 1 {
            let bytes = withUnsafeBytes(of: &ipv6) { Array($0) }
            let isLoopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
            let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80
            let isULA = (bytes[0] & 0xFE) == 0xFC
            if isLoopback || isLinkLocal || isULA { return true }
            return activeLocalInterfaceIPs().contains(ipv6NoZone)
        }

        return false
    }

    nonisolated static func isAllowedWebSocketOrigin(
        _ originHeader: String?,
        hostHeader: String?,
        serverPort: UInt16
    ) -> Bool {
        guard let rawOrigin = originHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawOrigin.isEmpty,
              rawOrigin.lowercased() != "null",
              let originComps = URLComponents(string: rawOrigin),
              let originScheme = originComps.scheme?.lowercased(),
              (originScheme == "http" || originScheme == "https"),
              let originHost = originComps.host?.lowercased(),
              !originHost.isEmpty else {
            return false
        }

        let originPort = originComps.port ?? (originScheme == "https" ? 443 : 80)

        guard let parsedHost = parseHostHeader(hostHeader, defaultPort: serverPort),
              isAllowedLocalHost(parsedHost.host),
              isAllowedLocalHost(originHost) else {
            return false
        }
        return originHost == parsedHost.host && originPort == parsedHost.port
    }

    private nonisolated static func parseHostHeader(
        _ hostHeader: String?,
        defaultPort: UInt16
    ) -> (host: String, port: Int)? {
        guard let raw = hostHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("[") {
            guard let closeIdx = raw.firstIndex(of: "]") else { return nil }
            let host = String(raw[raw.index(after: raw.startIndex)..<closeIdx]).lowercased()
            guard !host.isEmpty else { return nil }
            let afterBracket = raw[raw.index(after: closeIdx)...]
            if afterBracket.isEmpty {
                return (host, Int(defaultPort))
            }
            guard afterBracket.hasPrefix(":"),
                  let port = Int(afterBracket.dropFirst()),
                  (1...65535).contains(port) else {
                return nil
            }
            return (host, port)
        }

        if let colon = raw.firstIndex(of: ":") {
            let afterColon = raw[raw.index(after: colon)...]
            if afterColon.contains(":") {
                // Unbracketed IPv6 host without explicit port
                return (raw.lowercased(), Int(defaultPort))
            }
            let host = String(raw[..<colon]).lowercased()
            guard !host.isEmpty,
                  let port = Int(afterColon),
                  (1...65535).contains(port) else {
                return nil
            }
            return (host, port)
        }

        return (raw.lowercased(), Int(defaultPort))
    }

    private nonisolated static func remoteIPKey(for connection: NWConnection) -> String {
        switch connection.endpoint {
        case .hostPort(let host, _):
            return "\(host)"
        default:
            return connection.endpoint.debugDescription
        }
    }

    public func attach(to engine: MultitrackAudioEngine) {
        self.engine = engine
        cancellables.removeAll()

        engine.objectWillChange
            .throttle(for: .milliseconds(150), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                self?.broadcastStateIfNeeded()
            }
            .store(in: &cancellables)

        MIDICueEngine.shared.$disabledBuses
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.broadcastStateIfNeeded()
            }
            .store(in: &cancellables)
    }

    public func start(preferredPort: UInt16 = 8085) {
        guard !shouldBeRunning else { return }
        shouldBeRunning = true
        desiredPort = preferredPort
        lastError = nil
        availableInterfaces = interfaceProvider()
        if !preferredInterfaceName.isEmpty,
           let matched = availableInterfaces.first(where: { $0.bsdName == preferredInterfaceName }) {
            userDefaults.set(matched.displayName, forKey: Self.preferredInterfaceDisplayNameDefaultsKey)
        }
        startListener(on: preferredPort, allowEphemeralFallback: preferredPort != 0, allowStrictBind: true)
    }

    private func makeListenerService() -> NWListener.Service {
        let serviceName = Host.current().localizedName ?? "PeanutButter"
        let txt = NWTXTRecord([
            "proto": "\(ChartSyncProtocolVersion)",
            "charts": "1",
            "deviceNickname": serviceName,
            "peerUUID": hostPeerUUID,
            "chartsAuth": isChartsPasscodeRequired ? "1" : "0"
        ])
        return NWListener.Service(name: serviceName, type: "_peanutbutter._tcp", txtRecord: txt)
    }

    private func updateListenerServiceRecord() {
        listener?.service = makeListenerService()
    }

    private func startListener(on requestedPort: UInt16, allowEphemeralFallback: Bool, allowStrictBind: Bool) {
        let strictTarget: RemoteNetworkInterface? = {
            guard allowStrictBind, !preferredInterfaceName.isEmpty else { return nil }
            return availableInterfaces.first(where: { $0.bsdName == preferredInterfaceName })
        }()
        let matchedNWIf: NWInterface? = strictTarget.flatMap { latestNWInterfacesByName[$0.bsdName] }

        do {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            tcpOptions.enableKeepalive = true
            tcpOptions.keepaliveIdle = 15
            tcpOptions.keepaliveInterval = 5
            tcpOptions.keepaliveCount = 3
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.allowLocalEndpointReuse = true
            let newListener: NWListener
            if let strictTarget {
                let targetPort: NWEndpoint.Port = (requestedPort == 0)
                    ? .any
                    : (NWEndpoint.Port(rawValue: requestedPort) ?? 8085)
                params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(strictTarget.ipv4Address), port: targetPort)
                if let matchedNWIf {
                    params.requiredInterface = matchedNWIf
                }
                newListener = try NWListener(using: params)
            } else if requestedPort == 0 {
                newListener = try NWListener(using: params)
            } else {
                let nwPort = NWEndpoint.Port(rawValue: requestedPort) ?? 8085
                newListener = try NWListener(using: params, on: nwPort)
            }

            newListener.service = makeListenerService()

            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self = self, self.listener === newListener else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        self.lastError = nil
                        if let boundPort = newListener.port?.rawValue {
                            self.port = boundPort
                        } else {
                            self.port = requestedPort
                        }
                        self.activeBoundInterfaceName = strictTarget?.bsdName
                        self.activeBoundIPv4 = strictTarget?.ipv4Address
                        self.activeBoundHasNWInterface = (strictTarget != nil && matchedNWIf != nil)
                        self.isUsingFallbackInterface = (!self.preferredInterfaceName.isEmpty && strictTarget == nil)
                        self.localURLString = self.computeLocalURL(port: self.port)
                        self.startBroadcastTimer()
                    case .failed(let error):
                        if strictTarget != nil {
                            newListener.cancel()
                            self.listener = nil
                            self.startListener(on: requestedPort, allowEphemeralFallback: allowEphemeralFallback, allowStrictBind: false)
                        } else if allowEphemeralFallback {
                            newListener.cancel()
                            self.listener = nil
                            self.startListener(on: 0, allowEphemeralFallback: false, allowStrictBind: false)
                        } else {
                            self.lastError = error.localizedDescription
                            self.stop()
                        }
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.handleNewConnection(connection)
                }
            }

            self.listener = newListener
            newListener.start(queue: serverQueue)
        } catch {
            if strictTarget != nil {
                startListener(on: requestedPort, allowEphemeralFallback: allowEphemeralFallback, allowStrictBind: false)
            } else if allowEphemeralFallback {
                startListener(on: 0, allowEphemeralFallback: false, allowStrictBind: false)
            } else {
                lastError = error.localizedDescription
                isRunning = false
            }
        }
    }

    private func restartListenerForInterfaceChange() {
        guard shouldBeRunning else { return }
        let oldListener = listener
        listener = nil
        oldListener?.cancel()

        for client in webSocketClients.values {
            client.close()
        }
        webSocketClients.removeAll()
        updateClientCounts()

        lastError = nil
        isRunning = false
        startListener(on: desiredPort, allowEphemeralFallback: desiredPort != 0, allowStrictBind: true)
    }

    private func handlePreferredInterfaceSelectionChanged() {
        guard shouldBeRunning else {
            isUsingFallbackInterface = false
            return
        }
        availableInterfaces = interfaceProvider()
        restartListenerForInterfaceChange()
    }

    private func startNetworkPathMonitor() {
        let monitor = NWPathMonitor()
        self.pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            var map: [String: NWInterface] = [:]
            for iface in path.availableInterfaces where map[iface.name] == nil {
                map[iface.name] = iface
            }
            Task { @MainActor [weak self] in
                self?.handlePathMonitorUpdate(nwInterfaces: map)
            }
        }
        monitor.start(queue: serverQueue)
    }

    private func handlePathMonitorUpdate(nwInterfaces: [String: NWInterface]) {
        self.latestNWInterfacesByName = nwInterfaces
        topologyDebounceTask?.cancel()
        topologyDebounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.evaluateNetworkTopologyChange()
        }
    }

    public func refreshAvailableInterfaces() {
        availableInterfaces = interfaceProvider()
        evaluateNetworkTopologyChange()
    }

    public func evaluateNetworkTopologyChange() {
        let latest = interfaceProvider()
        self.availableInterfaces = latest
        if !preferredInterfaceName.isEmpty,
           let matched = latest.first(where: { $0.bsdName == preferredInterfaceName }) {
            userDefaults.set(matched.displayName, forKey: Self.preferredInterfaceDisplayNameDefaultsKey)
        }

        guard shouldBeRunning else {
            isUsingFallbackInterface = false
            return
        }

        if preferredInterfaceName.isEmpty {
            if activeBoundInterfaceName != nil || isUsingFallbackInterface {
                restartListenerForInterfaceChange()
            } else if isRunning {
                localURLString = computeLocalURL(port: port)
            }
            return
        }

        if let matched = latest.first(where: { $0.bsdName == preferredInterfaceName }) {
            let needsRebind = isUsingFallbackInterface
                || activeBoundInterfaceName != matched.bsdName
                || activeBoundIPv4 != matched.ipv4Address
                || (!activeBoundHasNWInterface && latestNWInterfacesByName[matched.bsdName] != nil)
            if needsRebind {
                restartListenerForInterfaceChange()
            }
        } else {
            if !isUsingFallbackInterface || activeBoundInterfaceName != nil {
                restartListenerForInterfaceChange()
            } else if isRunning {
                localURLString = computeLocalURL(port: port)
            }
        }
    }

    public func stop() {
        shouldBeRunning = false
        topologyDebounceTask?.cancel()
        topologyDebounceTask = nil

        broadcastTimer?.invalidate()
        broadcastTimer = nil
        meterTimer?.invalidate()
        meterTimer = nil
        chartsSyncTimer?.invalidate()
        chartsSyncTimer = nil
        lastMetersWereNonZero = false

        let oldListener = listener
        listener = nil
        oldListener?.cancel()

        for client in webSocketClients.values {
            client.close()
        }
        webSocketClients.removeAll()
        connectedClientCount = 0
        connectedChartsClientCount = 0
        activeBoundInterfaceName = nil
        activeBoundIPv4 = nil
        activeBoundHasNWInterface = false
        isUsingFallbackInterface = false
        isRunning = false
        localURLString = ""
    }

    public func disconnectRemoteClients() {
        let remoteEntries = webSocketClients.filter { $0.value.role == .remote }
        guard !remoteEntries.isEmpty else { return }
        for (id, client) in remoteEntries {
            client.close()
            webSocketClients.removeValue(forKey: id)
        }
        updateClientCounts()
    }

    public func disconnectChartsClients() {
        let chartsEntries = webSocketClients.filter { $0.value.role == .charts }
        guard !chartsEntries.isEmpty else { return }
        for (id, client) in chartsEntries {
            client.close()
            webSocketClients.removeValue(forKey: id)
        }
        updateClientCounts()
    }

    private func startBroadcastTimer() {
        broadcastTimer?.invalidate()
        meterTimer?.invalidate()
        guard !webSocketClients.isEmpty else {
            broadcastTimer = nil
            meterTimer = nil
            chartsSyncTimer?.invalidate()
            chartsSyncTimer = nil
            lastMetersWereNonZero = false
            return
        }
        broadcastTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRunning, !self.webSocketClients.isEmpty else { return }
                if self.engine?.playbackState == .playing {
                    self.broadcastStateIfNeeded()
                } else {
                    self.broadcastChartsEventsIfNeeded()
                }
            }
        }
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.055, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.broadcastMetersIfNeeded()
            }
        }
        updateChartsSyncTimer()
    }

    private func updateChartsSyncTimer() {
        let hasChartsClient = isRunning && webSocketClients.values.contains { $0.role == .charts }
        if hasChartsClient {
            if chartsSyncTimer == nil {
                chartsSyncTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.broadcastChartsEventsIfNeeded()
                    }
                }
            }
        } else {
            chartsSyncTimer?.invalidate()
            chartsSyncTimer = nil
        }
    }

    // MARK: - Connection Handling (HTTP + RFC 6455 WebSocket Upgrade)

    private final class HeaderDeadlineState: @unchecked Sendable {
        var completed = false
        var workItem: DispatchWorkItem?
    }

    private func handleNewConnection(_ connection: NWConnection) {
        let deadline = HeaderDeadlineState()
        let timeoutItem = DispatchWorkItem { [weak connection] in
            guard !deadline.completed else { return }
            deadline.completed = true
            connection?.cancel()
        }
        deadline.workItem = timeoutItem
        connection.start(queue: serverQueue)
        serverQueue.asyncAfter(deadline: .now() + Self.httpHeaderTimeoutSeconds, execute: timeoutItem)
        receiveHTTPRequest(on: connection, accumulated: Data(), deadline: deadline)
    }

    private nonisolated func receiveHTTPRequest(
        on connection: NWConnection,
        accumulated: Data,
        deadline: HeaderDeadlineState
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if error != nil {
                deadline.completed = true
                deadline.workItem?.cancel()
                deadline.workItem = nil
                connection.cancel()
                return
            }
            var buffer = accumulated
            if let data = data {
                buffer.append(data)
            }
            if let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                deadline.completed = true
                deadline.workItem?.cancel()
                deadline.workItem = nil
                let headerData = buffer.subdata(in: buffer.startIndex..<headerRange.lowerBound)
                let headerString = String(data: headerData, encoding: .utf8) ?? ""
                Task { @MainActor [weak self] in
                    await self?.routeHTTPRequest(headerString, on: connection)
                }
                return
            }
            if isComplete || buffer.count > 32768 {
                deadline.completed = true
                deadline.workItem?.cancel()
                deadline.workItem = nil
                connection.cancel()
                return
            }
            self.receiveHTTPRequest(on: connection, accumulated: buffer, deadline: deadline)
        }
    }

    static func isClassicRemoteRequest(rawPath: String) -> Bool {
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
        return path == "/classic" || rawPath.contains("view=classic")
    }

    static func isSimpleRemoteRequest(rawPath: String) -> Bool {
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
        return path == "/simple" || rawPath.contains("view=simple")
    }

    private func routeHTTPRequest(_ headerString: String, on connection: NWConnection) async {
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            connection.cancel()
            return
        }
        let parts = requestLine.split(separator: " ")
        let method = parts.first.map { String($0).uppercased() } ?? "GET"
        let rawPath = parts.count >= 2 ? String(parts[1]) : "/"
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = val
            }
        }

        guard let hostHdr = headers["host"],
              let parsedHost = Self.parseHostHeader(hostHdr, defaultPort: port),
              Self.isAllowedLocalHost(parsedHost.host) else {
            sendHTTPResponse(
                status: "403 Forbidden",
                contentType: "text/plain; charset=utf-8",
                body: Data("Forbidden Host".utf8),
                on: connection
            )
            return
        }

        if headers["upgrade"]?.lowercased() == "websocket",
           let secKey = headers["sec-websocket-key"] {
            let rawOrigin = headers["origin"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let isNativeClient = rawOrigin.isEmpty
            if !isNativeClient && !isRemoteFeatureEnabled {
                sendHTTPResponse(
                    status: "403 Forbidden",
                    contentType: "text/plain; charset=utf-8",
                    body: Data("PeanutButter Remote is disabled".utf8),
                    on: connection
                )
                return
            }
            if isNativeClient && !isRemoteFeatureEnabled && !isChartsSyncEnabled {
                sendHTTPResponse(
                    status: "403 Forbidden",
                    contentType: "text/plain; charset=utf-8",
                    body: Data("Remote and Jelly Charts Sync are disabled".utf8),
                    on: connection
                )
                return
            }
            if !isNativeClient {
                guard Self.isAllowedWebSocketOrigin(rawOrigin, hostHeader: headers["host"], serverPort: port) else {
                    sendHTTPResponse(
                        status: "403 Forbidden",
                        contentType: "text/plain; charset=utf-8",
                        body: Data("Forbidden Origin".utf8),
                        on: connection
                    )
                    return
                }
            }
            guard webSocketClients.count < Self.maxWebSocketClients else {
                sendHTTPResponse(
                    status: "503 Service Unavailable",
                    contentType: "text/plain; charset=utf-8",
                    body: Data("Too many connected clients".utf8),
                    on: connection
                )
                return
            }
            upgradeToWebSocket(secKey: secKey, isNativeClient: isNativeClient, on: connection)
            return
        }

        if path == "/api/charts/setlist" || path.hasPrefix("/api/charts/song/") || path.hasPrefix("/api/charts/practice/") {
            await handleChartsHTTPRequest(method: method, path: path, headers: headers, on: connection)
            return
        }

        if path == "/api/state" {
            guard isRemoteFeatureEnabled else {
                sendHTTPResponse(
                    status: "403 Forbidden",
                    contentType: "application/json",
                    body: Data("{\"error\":\"PeanutButter Remote is disabled\"}".utf8),
                    on: connection
                )
                return
            }
            if requiresAuthCheck {
                let ip = Self.remoteIPKey(for: connection)
                if isIPRateLimited(ip) {
                    sendHTTPResponse(
                        status: "429 Too Many Requests",
                        contentType: "application/json",
                        body: Data("{\"error\":\"Too many attempts\"}".utf8),
                        on: connection
                    )
                    return
                }
                guard inFlightAuthVerifications < Self.maxInFlightAuthVerifications else {
                    sendHTTPResponse(
                        status: "429 Too Many Requests",
                        contentType: "application/json",
                        body: Data("{\"error\":\"Auth busy\"}".utf8),
                        on: connection
                    )
                    return
                }
                inFlightAuthVerifications += 1
                defer { inFlightAuthVerifications = max(0, inFlightAuthVerifications - 1) }

                let supplied = headers["x-remote-password"] ?? ""
                let ok = await verifyPasswordAsync(supplied)
                if requiresAuthCheck {
                    if isIPRateLimited(ip) {
                        sendHTTPResponse(
                            status: "429 Too Many Requests",
                            contentType: "application/json",
                            body: Data("{\"error\":\"Too many attempts\"}".utf8),
                            on: connection
                        )
                        return
                    }
                    recordAuthResult(success: ok, forIP: ip)
                    if !ok {
                        sendHTTPResponse(
                            status: "401 Unauthorized",
                            contentType: "application/json",
                            body: Data("{\"error\":\"Unauthorized\"}".utf8),
                            on: connection
                        )
                        return
                    }
                }
            }
            if let snapshot = buildStateSnapshot(),
               let json = try? JSONEncoder().encode(snapshot) {
                sendHTTPResponse(
                    status: "200 OK",
                    contentType: "application/json; charset=utf-8",
                    body: json,
                    on: connection
                )
            } else {
                sendHTTPResponse(
                    status: "503 Service Unavailable",
                    contentType: "text/plain",
                    body: Data("Engine unavailable".utf8),
                    on: connection
                )
            }
            return
        }

        guard isRemoteFeatureEnabled else {
            sendHTTPResponse(
                status: "403 Forbidden",
                contentType: "text/plain; charset=utf-8",
                body: Data("PeanutButter Remote is disabled on this host.".utf8),
                on: connection
            )
            return
        }

        let cspNonce = Self.randomBytes(count: 16).base64EncodedString()
        let cspHeader = "default-src 'self'; script-src 'nonce-\(cspNonce)'; style-src 'unsafe-inline'; connect-src 'self' ws: wss:; img-src 'self' data:; base-uri 'none'; frame-ancestors 'none'"
        let htmlString: String
        if Self.isSimpleRemoteRequest(rawPath: rawPath) {
            htmlString = Self.buildSimpleRemoteWebClientHTML(cspNonce: cspNonce)
        } else if Self.isClassicRemoteRequest(rawPath: rawPath) {
            htmlString = Self.buildClassicRemoteWebClientHTML(cspNonce: cspNonce)
        } else {
            htmlString = Self.buildRemoteWebClientHTML(cspNonce: cspNonce)
        }
        let htmlData = Data(htmlString.utf8)
        sendHTTPResponse(
            status: "200 OK",
            contentType: "text/html; charset=utf-8",
            body: htmlData,
            extraHeaders: [
                "Content-Security-Policy": cspHeader,
                "X-Content-Type-Options": "nosniff"
            ],
            on: connection
        )
    }

    private func sendHTTPResponse(
        status: String,
        contentType: String,
        body: Data,
        extraHeaders: [String: String] = [:],
        on connection: NWConnection
    ) {
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Connection: close",
            "Cache-Control: no-store"
        ]
        for (k, v) in extraHeaders {
            headerLines.append("\(k): \(v)")
        }
        let header = headerLines.joined(separator: "\r\n") + "\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func upgradeToWebSocket(secKey: String, isNativeClient: Bool = false, on connection: NWConnection) {
        let magic = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data((secKey + magic).utf8))
        let accept = Data(digest).base64EncodedString()

        let handshake = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
        let client = WebSocketClient(
            connection: connection,
            queue: serverQueue,
            ipAddress: Self.remoteIPKey(for: connection),
            isAuthenticated: isNativeClient ? false : !requiresAuthCheck,
            isNativeClient: isNativeClient
        )
        let clientId = ObjectIdentifier(client)
        webSocketClients[clientId] = client
        updateClientCounts()
        if broadcastTimer == nil {
            startBroadcastTimer()
        }

        client.onMessage = { [weak self, weak client] text in
            Task { @MainActor [weak self, weak client] in
                guard let self = self, let client = client else { return }
                await self.handleIncomingMessage(text, from: client)
            }
        }
        client.onClose = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.webSocketClients.removeValue(forKey: clientId)
                self.updateClientCounts()
                if self.webSocketClients.isEmpty {
                    self.broadcastTimer?.invalidate()
                    self.broadcastTimer = nil
                    self.meterTimer?.invalidate()
                    self.meterTimer = nil
                    self.chartsSyncTimer?.invalidate()
                    self.chartsSyncTimer = nil
                    self.lastMetersWereNonZero = false
                }
            }
        }

        connection.send(content: Data(handshake.utf8), completion: .contentProcessed { [weak self, weak client] error in
            if error != nil {
                client?.close()
                return
            }
            client?.startReading()
            Task { @MainActor [weak self, weak client] in
                guard let self = self, let client = client else { return }
                if client.isNativeClient {
                    // Native clients identify their role (`charts` vs `remote`) via `hello`.
                    return
                }
                if client.isAuthenticated {
                    self.sendInitialStateAndWaveform(to: client)
                } else {
                    client.sendText("{\"type\":\"authRequired\"}")
                }
            }
        })
    }

    // MARK: - State & Command Dispatch

    public func buildStateSnapshot() -> RemoteStateSnapshot? {
        guard let engine = engine else { return nil }
        let song = engine.currentSong
        let currentTime = engine.playbackOffsetSeconds

        let queuedId = engine.queuedNextSection?.id
        let sections = song.sections.map { sec in
            RemoteSectionInfo(
                id: sec.id.uuidString,
                name: sec.name,
                abbreviation: sec.displayAbbreviation.trimmingCharacters(in: .whitespacesAndNewlines),
                startTime: sec.startTime,
                endTime: sec.endTime,
                isActive: currentTime >= sec.startTime && currentTime < sec.endTime,
                isQueued: queuedId == sec.id,
                colorHex: sec.colorHex
            )
        }

        let setlist = engine.currentSetlist.songs.enumerated().map { idx, item in
            let fp = Self.artworkFingerprint(for: item.artworkData)
            return RemoteSongInfo(
                index: idx,
                id: item.id.uuidString,
                title: item.title,
                artist: item.artist,
                bpm: item.bpm,
                musicalKey: item.currentTransposedKey,
                timeSignature: "\(max(1, item.timeSignatureNumerator))/\(max(1, item.timeSignatureDenominator))",
                hasArtwork: !fp.isEmpty,
                artworkKey: fp,
                isActive: idx == engine.currentSongIndex,
                transitionType: item.transitionType.rawValue,
                continuePad: item.continuePad,
                continueClick: item.continueClick,
                continuePadKeySource: item.continuePadKeySource.rawValue,
                autoLinkClickTempoSource: item.autoLinkClickTempoSource.rawValue,
                autoLinkDelaySeconds: item.autoLinkDelaySeconds,
                autoLinkDelayMeasures: item.autoLinkDelayMeasures,
                cueNextSongSection: item.cueNextSongSection,
                excludesClickAndGuide: item.excludesClickAndGuide
            )
        }

        let tracks = engine.tracks.filter { $0.isIncluded }.map { track in
            RemoteTrackInfo(
                id: track.id.uuidString,
                name: track.name,
                shortName: StemCategory.abbreviatedName(for: track.name, role: track.role),
                role: track.role.rawValue,
                volume: track.volume,
                pan: track.pan,
                isMuted: track.isMuted,
                isSoloed: track.isSoloed,
                isSoloSafe: track.isSoloSafe,
                assignedBusName: track.assignedBusName
            )
        }

        let buses = engine.busses.map { bus in
            RemoteBusInfo(
                id: bus.id.uuidString,
                name: bus.name,
                shortName: bus.abbreviatedName,
                volume: bus.volume,
                isMuted: bus.isMuted,
                isSoloed: bus.isSoloed,
                isSoloSafe: bus.isSoloSafe,
                physicalOutputChannel: bus.physicalOutputChannel,
                isMono: bus.isMono
            )
        }

        let padPacks = padLibrary.availablePacks.map {
            RemotePadPackInfo(id: $0.id, name: $0.name)
        }
        let rawActivePackId = (engine.padPlayer.isPlaying ? engine.padPlayer.activePackId : nil)
            ?? engine.manualPadPackId
            ?? engine.currentSong.padPresetId
            ?? engine.padPlayer.activePackId
            ?? padLibrary.activePackId
        let activePackId = padLibrary.resolvePack(for: rawActivePackId)?.id ?? "simple"

        let padState = RemotePadState(
            isActive: engine.isPadActive,
            isLinked: engine.isPadLinked,
            currentKey: engine.currentPadKey,
            lockedKey: engine.isPadKeyLockedToSong ? engine.linkedSongPadKey : nil,
            activePackId: activePackId,
            volume: engine.padChannelVolume,
            pan: engine.padChannelPan,
            isMuted: engine.padChannelMuted,
            isSoloed: engine.padChannelSoloed,
            packs: padPacks
        )

        let loopModeStr: String = {
            guard engine.isLoopActive else { return "none" }
            switch engine.loopMode {
            case .single: return "single"
            case .infinite: return "infinite"
            case .none: return "none"
            }
        }()

        let trimmedSetlistName = engine.currentSetlist.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let tsNum = engine.transportPosition.currentTimeSignatureNumerator > 0
            ? engine.transportPosition.currentTimeSignatureNumerator
            : max(1, song.timeSignatureNumerator)
        let tsDen = engine.transportPosition.currentTimeSignatureDenominator > 0
            ? engine.transportPosition.currentTimeSignatureDenominator
            : max(1, song.timeSignatureDenominator)

        let disabledBuses = MIDICueEngine.shared.disabledBuses
        let midiCues: [RemoteMIDICueInfo] = song.midiCues
            .filter { !disabledBuses.contains($0.bus) && !engine.isMIDICueTrimmedOut($0) }
            .sorted { $0.time < $1.time }
            .map { cue in
                let desc = cue.cueDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = desc.isEmpty
                    ? "\(cue.bus.rawValue) · \(cue.pillBadgeText)"
                    : "\(cue.bus.rawValue) · \(desc) (\(cue.pillBadgeText))"
                return RemoteMIDICueInfo(
                    id: cue.id.uuidString,
                    time: engine.displayTime(forMIDICue: cue),
                    bus: cue.bus.rawValue,
                    colorHex: Self.midiBusColorHex(cue.bus),
                    label: label
                )
            }

        let secPerBeat = (60.0 / max(20.0, song.bpm)) * (4.0 / Double(max(1, song.timeSignatureDenominator)))
        let beatsPerMeasure = max(1, tsNum)
        let automationPoints: [RemoteAutomationCueInfo] = song.automationPoints
            .filter { !engine.isAutomationPointTrimmedOut($0) }
            .sorted { $0.time < $1.time }
            .map { point in
                let trimmedName = point.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = trimmedName.isEmpty ? "Automation" : trimmedName
                let dur = point.transitionBeats > 0 ? Double(point.transitionBeats) * secPerBeat : 0.0
                let beats = max(0, point.transitionBeats)
                let lengthLabel: String
                if beats == 0 {
                    lengthLabel = "Instant"
                } else if beats == 1 {
                    lengthLabel = "1 Beat"
                } else if beats % beatsPerMeasure == 0 {
                    let bars = beats / beatsPerMeasure
                    lengthLabel = "\(beats) Beats (\(bars) Bar\(bars > 1 ? "s" : ""))"
                } else {
                    lengthLabel = "\(beats) Beats"
                }
                let desc = point.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
                return RemoteAutomationCueInfo(
                    id: point.id.uuidString,
                    time: engine.displayTime(forAutomationPoint: point),
                    durationSeconds: dur,
                    name: name,
                    detail: lengthLabel,
                    description: desc
                )
            }

        let directionalCues: [RemoteDirectionalCueInfo] = song.directionalCues
            .filter { !engine.isDirectionalCueTrimmedOut($0) }
            .sorted { $0.time < $1.time }
            .map { cue in
                RemoteDirectionalCueInfo(
                    id: cue.id.uuidString,
                    time: engine.displayTime(forDirectionalCue: cue),
                    label: cue.label
                )
            }

        let smpteCue: RemoteSMPTECueInfo? = {
            guard engine.isSMPTEEnabled, let smpte = song.smpteCue else { return nil }
            let startStr = String(
                format: "%02d:%02d:%02d:%02d",
                smpte.timeStartHours,
                smpte.timeStartMinutes,
                smpte.timeStartSeconds,
                smpte.timeStartFrames
            )
            return RemoteSMPTECueInfo(
                id: smpte.id.uuidString,
                time: smpte.time,
                timeStart: startStr
            )
        }()

        return RemoteStateSnapshot(
            type: "state",
            setlistName: trimmedSetlistName.isEmpty ? "New Setlist" : trimmedSetlistName,
            songTitle: song.title,
            artist: song.artist,
            bpm: (engine.transportPosition.currentBPM > 20 ? engine.transportPosition.currentBPM : song.bpm),
            musicalKey: song.currentTransposedKey,
            timeSignatureNumerator: tsNum,
            timeSignatureDenominator: tsDen,
            currentBar: max(1, engine.transportPosition.bar),
            currentBeat: max(1, engine.transportPosition.beat),
            isPlaying: engine.playbackState == .playing,
            isFadedOut: engine.isFadedOut,
            isMIDIMuted: engine.isMIDIMuted,
            hasAnySolo: engine.hasAnySolo,
            loopedSectionId: engine.loopedSection?.id.uuidString,
            currentTime: currentTime,
            duration: engine.currentSongDuration,
            masterVolume: engine.masterVolume,
            defaultFaderLevel: engine.defaultChannelFaderLevel,
            currentSongIndex: engine.currentSongIndex,
            isLoopActive: engine.isLoopActive,
            loopMode: loopModeStr,
            isPostSongClickActive: engine.isPostSongClickActive,
            waveformVersion: engine.waveformVersion,
            pad: padState,
            sections: sections,
            midiCues: midiCues,
            automationPoints: automationPoints,
            directionalCues: directionalCues,
            smpteCue: smpteCue,
            setlist: setlist,
            tracks: tracks,
            buses: buses
        )
    }

    private static func midiBusColorHex(_ bus: MIDIBus) -> String {
        switch bus {
        case .lyrics:   return "#F7941D"
        case .lights1:  return "#FFF067"
        case .lights2:  return "#45916B"
        case .patches1: return "#92278F"
        case .patches2: return "#AB2929"
        case .guitar:   return "#5DA4B5"
        case .aux1:     return "#FF556B"
        case .aux2:     return "#91B740"
        }
    }

    public func buildWaveformPacket(targetBuckets: Int = 1400) -> RemoteWaveformPacket? {
        guard let engine = engine else { return nil }
        let source = engine.aggregateWaveform
        let duration = engine.currentSongDuration
        let version = engine.waveformVersion

        guard !source.isEmpty, targetBuckets > 0 else {
            return RemoteWaveformPacket(type: "waveform", version: version, duration: duration, peaks: [])
        }

        let bucketCount = min(targetBuckets, source.count)
        var peaks: [Int] = []
        peaks.reserveCapacity(bucketCount)

        for b in 0..<bucketCount {
            let start = (b * source.count) / bucketCount
            let end = max(start + 1, ((b + 1) * source.count) / bucketCount)
            var peak: Float = 0.0
            for idx in start..<min(end, source.count) {
                let v = abs(source[idx])
                if v.isFinite && v > peak {
                    peak = v
                }
            }
            let clamped = max(0.0, min(1.0, peak))
            peaks.append(Int(round(clamped * 100.0)))
        }

        return RemoteWaveformPacket(
            type: "waveform",
            version: version,
            duration: duration,
            peaks: peaks
        )
    }

    private func encodedWaveformTextIfAvailable() -> (version: UInt64, text: String)? {
        guard let engine = engine,
              let packet = buildWaveformPacket(),
              let data = try? JSONEncoder().encode(packet),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return (engine.waveformVersion, text)
    }

    private func sendWaveformIfNeeded(to client: WebSocketClient, cached: (version: UInt64, text: String)? = nil) {
        guard let engine = engine, client.isAuthenticated else { return }
        let version = engine.waveformVersion
        guard client.lastSentWaveformVersion != version else { return }
        guard let resolved = cached ?? encodedWaveformTextIfAvailable() else { return }
        client.lastSentWaveformVersion = resolved.version
        client.sendText(resolved.text)
    }

    public nonisolated static func artworkFingerprint(for data: Data?) -> String {
        guard let data, !data.isEmpty else { return "" }
        let digest = SHA256.hash(data: data)
        let prefix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(data.count)-\(prefix)"
    }

    public nonisolated static func makeArtworkThumbnailDataURL(
        from rawData: Data,
        maxPixelSize: Int = 240,
        jpegQuality: CGFloat = 0.65
    ) -> String? {
        guard !rawData.isEmpty,
              let source = CGImageSourceCreateWithData(rawData as CFData, nil) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(32, maxPixelSize)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let destOptions: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.2, min(0.95, jpegQuality))
        ]
        CGImageDestinationAddImage(dest, cgImage, destOptions as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return "data:image/jpeg;base64,\((outData as Data).base64EncodedString())"
    }

    private func currentArtworkSignatureAndItems() -> (signature: String, items: [(songId: String, fingerprint: String, data: Data)]) {
        guard let engine = engine else { return ("", []) }
        var items: [(songId: String, fingerprint: String, data: Data)] = []
        var sigParts: [String] = []
        var liveIds = Set<String>()
        for song in engine.currentSetlist.songs {
            let sid = song.id.uuidString
            liveIds.insert(sid)
            let fp = Self.artworkFingerprint(for: song.artworkData)
            if !fp.isEmpty, let raw = song.artworkData {
                items.append((songId: sid, fingerprint: fp, data: raw))
                sigParts.append("\(sid):\(fp)")
            }
        }
        artworkThumbnailCache = artworkThumbnailCache.filter { liveIds.contains($0.key) }
        return (sigParts.joined(separator: "|"), items)
    }

    public func buildArtworkPacket() -> RemoteArtworkPacket? {
        guard engine != nil else { return nil }
        let (signature, items) = currentArtworkSignatureAndItems()
        var images: [String: String] = [:]
        for item in items {
            if let cached = artworkThumbnailCache[item.songId], cached.fingerprint == item.fingerprint {
                images[item.songId] = cached.dataURL
            } else if let encoded = Self.makeArtworkThumbnailDataURL(from: item.data) {
                artworkThumbnailCache[item.songId] = (fingerprint: item.fingerprint, dataURL: encoded)
                images[item.songId] = encoded
            }
        }
        return RemoteArtworkPacket(type: "artwork", signature: signature, images: images)
    }

    private func sendArtworkIfNeeded(to clients: [WebSocketClient]) {
        let targets = clients.filter { $0.isAuthenticated && $0.role == .remote }
        guard !targets.isEmpty, engine != nil else { return }

        let (signature, items) = currentArtworkSignatureAndItems()
        let needy = targets.filter { $0.lastSentArtworkSignature != signature }
        guard !needy.isEmpty else { return }

        var missing: [(songId: String, fingerprint: String, data: Data)] = []
        var images: [String: String] = [:]
        for item in items {
            if let cached = artworkThumbnailCache[item.songId], cached.fingerprint == item.fingerprint {
                images[item.songId] = cached.dataURL
            } else {
                missing.append(item)
            }
        }

        if missing.isEmpty {
            let packet = RemoteArtworkPacket(type: "artwork", signature: signature, images: images)
            guard let data = try? JSONEncoder().encode(packet),
                  let text = String(data: data, encoding: .utf8) else { return }
            for client in needy where client.isAuthenticated && client.role == .remote {
                client.lastSentArtworkSignature = signature
                client.sendText(text)
            }
            return
        }

        guard artworkEncodeTask == nil else { return }
        artworkEncodeTask = Task.detached(priority: .utility) { [weak self] in
            var encodedPairs: [(songId: String, fingerprint: String, dataURL: String)] = []
            for item in missing {
                if let url = RemoteControlServer.makeArtworkThumbnailDataURL(from: item.data) {
                    encodedPairs.append((songId: item.songId, fingerprint: item.fingerprint, dataURL: url))
                }
            }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.artworkEncodeTask = nil
                for pair in encodedPairs {
                    self.artworkThumbnailCache[pair.songId] = (fingerprint: pair.fingerprint, dataURL: pair.dataURL)
                }
                let (latestSig, latestItems) = self.currentArtworkSignatureAndItems()
                let pendingTargets = self.webSocketClients.values.filter {
                    $0.isAuthenticated && $0.role == .remote && $0.lastSentArtworkSignature != latestSig
                }
                guard !pendingTargets.isEmpty else { return }
                var latestImages: [String: String] = [:]
                for item in latestItems {
                    if let cached = self.artworkThumbnailCache[item.songId], cached.fingerprint == item.fingerprint {
                        latestImages[item.songId] = cached.dataURL
                    }
                }
                let packet = RemoteArtworkPacket(type: "artwork", signature: latestSig, images: latestImages)
                guard let data = try? JSONEncoder().encode(packet),
                      let text = String(data: data, encoding: .utf8) else { return }
                for client in pendingTargets {
                    client.lastSentArtworkSignature = latestSig
                    client.sendText(text)
                }
            }
        }
    }

    private func sendInitialStateAndWaveform(to client: WebSocketClient) {
        if let snapshot = buildStateSnapshot(),
           let json = try? JSONEncoder().encode(snapshot),
           let snapText = String(data: json, encoding: .utf8) {
            client.sendText(snapText)
        }
        sendWaveformIfNeeded(to: client)
        sendArtworkIfNeeded(to: [client])
    }

    public func buildMetersPacket() -> (packet: RemoteMetersPacket, isNonZero: Bool)? {
        guard let engine = engine else { return nil }
        func quantize(_ level: Float) -> Int {
            let clamped = max(0.0, min(1.0, level))
            return Int(round(clamped * 100.0))
        }

        let master = [quantize(engine.masterPeakLeft), quantize(engine.masterPeakRight)]
        let pad: [Int] = engine.padChannelMuted
            ? [0, 0]
            : [quantize(engine.padMeterPeakL), quantize(engine.padMeterPeakR)]

        var tracksDict: [String: [Int]] = [:]
        for track in engine.tracks where track.isIncluded {
            if track.isMuted { continue }
            let l = quantize(track.peakLevelLeft)
            let r = quantize(track.peakLevelRight)
            if l > 0 || r > 0 {
                tracksDict[track.id.uuidString] = [l, r]
            }
        }

        var busesDict: [String: [Int]] = [:]
        for bus in engine.busses {
            if bus.isMuted { continue }
            let l = quantize(bus.peakLevelLeft)
            let r = quantize(bus.peakLevelRight)
            if l > 0 || r > 0 {
                busesDict[bus.id.uuidString] = [l, r]
            }
        }

        let isNonZero = master[0] > 0 || master[1] > 0 || pad[0] > 0 || pad[1] > 0 || !tracksDict.isEmpty || !busesDict.isEmpty
        let packet = RemoteMetersPacket(
            type: "meters",
            master: master,
            pad: pad,
            tracks: tracksDict,
            buses: busesDict
        )
        return (packet, isNonZero)
    }

    public func broadcastStateIfNeeded() {
        guard isRunning, !webSocketClients.isEmpty else { return }

        let authenticatedRemote = webSocketClients.values.filter { $0.isAuthenticated && $0.role == .remote }
        if !authenticatedRemote.isEmpty,
           let snapshot = buildStateSnapshot(),
           let data = try? JSONEncoder().encode(snapshot),
           let text = String(data: data, encoding: .utf8) {
            let needsWaveform = authenticatedRemote.contains { $0.lastSentWaveformVersion != snapshot.waveformVersion }
            let cachedWaveform = needsWaveform ? encodedWaveformTextIfAvailable() : nil

            for client in authenticatedRemote {
                client.sendText(text)
                if let wf = cachedWaveform, client.lastSentWaveformVersion != wf.version {
                    client.lastSentWaveformVersion = wf.version
                    client.sendText(wf.text)
                }
            }
            sendArtworkIfNeeded(to: authenticatedRemote)
        }

        broadcastChartsEventsIfNeeded()
    }

    private func broadcastMetersIfNeeded() {
        guard isRunning, !webSocketClients.isEmpty else { return }
        let authenticatedClients = webSocketClients.values.filter { $0.isAuthenticated && $0.role == .remote }
        guard !authenticatedClients.isEmpty,
              let (packet, isNonZero) = buildMetersPacket() else { return }
        if !isNonZero && !lastMetersWereNonZero {
            return
        }
        lastMetersWereNonZero = isNonZero
        guard let data = try? JSONEncoder().encode(packet),
              let text = String(data: data, encoding: .utf8) else { return }
        for client in authenticatedClients {
            client.sendText(text)
        }
    }

    private func handleIncomingMessage(_ text: String) {
        guard !requiresAuthCheck else { return }
        guard let data = text.data(using: .utf8),
              let cmd = try? JSONDecoder().decode(RemoteCommand.self, from: data) else { return }
        applyCommand(cmd)
    }

    private func handleIncomingMessage(_ text: String, from client: WebSocketClient) async {
        guard let data = text.data(using: .utf8),
              let cmd = try? JSONDecoder().decode(RemoteCommand.self, from: data) else { return }

        if cmd.type == "hello" {
            if let hello = try? JSONDecoder().decode(ChartClientHello.self, from: data),
               hello.role == .charts {
                await handleChartsHello(hello, from: client)
                return
            }
        }

        // Read-only guarantee: charts clients cannot trigger transport, mixer, or pad mutations.
        if client.role == .charts {
            return
        }

        guard isRemoteFeatureEnabled else {
            client.close()
            return
        }

        if cmd.type == "auth" {
            if !requiresAuthCheck {
                client.isAuthenticated = true
                client.unauthenticatedMessageCount = 0
                sendInitialStateAndWaveform(to: client)
                return
            }

            if client.isAuthenticating || inFlightAuthVerifications >= Self.maxInFlightAuthVerifications {
                client.unauthenticatedMessageCount += 1
                client.sendText("{\"type\":\"authFailed\",\"locked\":false}")
                if client.unauthenticatedMessageCount > Self.maxUnauthenticatedFrames {
                    client.close()
                }
                return
            }

            if isIPRateLimited(client.ipAddress) {
                client.unauthenticatedMessageCount += 1
                client.sendText("{\"type\":\"authFailed\",\"locked\":true}")
                if client.unauthenticatedMessageCount > Self.maxUnauthenticatedFrames {
                    client.close()
                }
                return
            }

            client.isAuthenticating = true
            inFlightAuthVerifications += 1
            defer {
                client.isAuthenticating = false
                inFlightAuthVerifications = max(0, inFlightAuthVerifications - 1)
            }

            let ok = await verifyPasswordAsync(cmd.password ?? "")
            guard webSocketClients[ObjectIdentifier(client)] != nil else { return }
            if !requiresAuthCheck {
                client.isAuthenticated = true
                client.unauthenticatedMessageCount = 0
                sendInitialStateAndWaveform(to: client)
                return
            }
            if isIPRateLimited(client.ipAddress) {
                client.unauthenticatedMessageCount += 1
                client.sendText("{\"type\":\"authFailed\",\"locked\":true}")
                if client.unauthenticatedMessageCount > Self.maxUnauthenticatedFrames {
                    client.close()
                }
                return
            }

            recordAuthResult(success: ok, forIP: client.ipAddress)
            if ok {
                client.isAuthenticated = true
                client.unauthenticatedMessageCount = 0
                sendInitialStateAndWaveform(to: client)
            } else {
                client.unauthenticatedMessageCount += 1
                let locked = isIPRateLimited(client.ipAddress)
                client.sendText(locked ? "{\"type\":\"authFailed\",\"locked\":true}" : "{\"type\":\"authFailed\",\"locked\":false}")
                if client.unauthenticatedMessageCount > Self.maxUnauthenticatedFrames {
                    client.close()
                }
            }
            return
        }

        guard client.isAuthenticated else {
            client.unauthenticatedMessageCount += 1
            if client.unauthenticatedMessageCount > Self.maxUnauthenticatedFrames {
                client.close()
                return
            }
            client.sendText("{\"type\":\"authRequired\"}")
            return
        }

        applyCommand(cmd)
    }

    public func applyCommand(_ cmd: RemoteCommand) {
        guard let engine = engine else { return }
        var shouldBroadcastNow = true

        switch cmd.type {
        case "playPause":
            engine.togglePlayPause()
        case "play":
            if engine.playbackState != .playing { engine.play() }
        case "pause":
            if engine.playbackState == .playing { engine.pause() }
        case "rtz":
            engine.returnToZero()
        case "fade":
            engine.toggleFade()
        case "toggleSingleLoop":
            engine.toggleSingleLoop()
        case "toggleInfiniteLoop":
            engine.toggleInfiniteLoop()
        case "seek":
            if let targetTime = cmd.time, targetTime.isFinite, engine.playbackState != .playing {
                engine.seek(to: max(0.0, targetTime))
            }
        case "jumpSection":
            if let idx = cmd.sectionIndex,
               idx >= 0,
               idx < engine.currentSong.sections.count {
                let sec = engine.currentSong.sections[idx]
                if engine.playbackState == .playing {
                    engine.queueNextSection(sec)
                } else {
                    engine.seek(to: sec.startTime)
                }
            }
        case "selectSong":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count {
                engine.selectSongInSetlist(at: idx)
            }
        case "nextSong":
            let nextIdx = engine.currentSongIndex + 1
            if nextIdx < engine.currentSetlist.songs.count {
                engine.selectSongInSetlist(at: nextIdx)
            }
        case "prevSong":
            let prevIdx = engine.currentSongIndex - 1
            if prevIdx >= 0 {
                engine.selectSongInSetlist(at: prevIdx)
            }
        case "setMasterVolume":
            if let vol = cmd.volume {
                engine.setMasterVolumeContinuous(vol)
                shouldBroadcastNow = false
            }
        case "setTrackVolume":
            if let idStr = cmd.trackId,
               let vol = cmd.volume,
               let track = engine.tracks.first(where: { $0.id.uuidString == idStr }) {
                track.volume = max(0.0, min(1.0, vol))
                engine.applyDirectTrackVolume(track)
                shouldBroadcastNow = false
            }
        case "setTrackPan":
            if let idStr = cmd.trackId,
               let pan = cmd.pan,
               let track = engine.tracks.first(where: { $0.id.uuidString == idStr }) {
                track.pan = max(-1.0, min(1.0, pan))
                engine.updateSingleTrackGain(track)
                shouldBroadcastNow = false
            }
        case "commitTrackMix":
            engine.updateMatrix()
        case "toggleMute":
            if let idStr = cmd.trackId,
               let track = engine.tracks.first(where: { $0.id.uuidString == idStr }) {
                track.isMuted.toggle()
                engine.updateMatrix()
            }
        case "toggleSolo":
            if let idStr = cmd.trackId,
               let track = engine.tracks.first(where: { $0.id.uuidString == idStr }) {
                track.isSoloed.toggle()
                engine.updateMatrix()
            }
        case "setBusVolume":
            if let idStr = cmd.busId,
               let vol = cmd.volume,
               let bus = engine.busses.first(where: { $0.id.uuidString == idStr }) {
                bus.volume = max(0.0, min(1.0, vol))
                engine.updateSingleBusGain(bus)
                shouldBroadcastNow = false
            }
        case "commitBusMix":
            if let idStr = cmd.busId,
               let bus = engine.busses.first(where: { $0.id.uuidString == idStr }) {
                engine.updateBusParameters(bus: bus)
            } else {
                engine.updateMatrix()
                engine.markSessionChanged()
            }
        case "toggleBusMute":
            if let idStr = cmd.busId,
               let bus = engine.busses.first(where: { $0.id.uuidString == idStr }) {
                bus.isMuted.toggle()
                engine.updateBusParameters(bus: bus)
            }
        case "toggleBusSolo":
            if let idStr = cmd.busId,
               let bus = engine.busses.first(where: { $0.id.uuidString == idStr }) {
                bus.isSoloed.toggle()
                engine.updateBusParameters(bus: bus)
            }
        case "togglePad":
            if engine.isPadActive {
                engine.stopPadPlayer()
            } else {
                let packId = engine.manualPadPackId ?? engine.currentSong.padPresetId ?? padLibrary.activePackId
                engine.startPadPlayer(packId: packId)
            }
        case "togglePadLink":
            engine.togglePadLink()
        case "setPadKey":
            if let key = cmd.padKey, !key.isEmpty {
                let normalized = AudioSampleBank.normalizeKeyForPad(key)
                if engine.isPadKeyLockedToSong, let lockedKey = engine.linkedSongPadKey, normalized != lockedKey {
                    break
                }
                if engine.isPadActive && engine.currentPadKey == normalized {
                    engine.stopPadPlayer()
                } else {
                    let packId = engine.manualPadPackId ?? engine.currentSong.padPresetId ?? padLibrary.activePackId
                    engine.startPadPlayer(key: normalized, packId: packId)
                }
            }
        case "setPadPack":
            if let packId = cmd.padPackId, !packId.isEmpty {
                engine.selectManualPadPack(id: packId)
            }
        case "setPadVolume":
            if let vol = cmd.volume {
                engine.padChannelVolume = max(0.0, min(1.0, vol))
                engine.updateMatrix()
                shouldBroadcastNow = false
            }
        case "setPadPan":
            if let pan = cmd.pan {
                engine.padChannelPan = max(-1.0, min(1.0, pan))
                engine.padPlayer.setPan(engine.padChannelPan)
                shouldBroadcastNow = false
            }
        case "commitPadMix":
            engine.updateMatrix()
            engine.markSessionChanged()
        case "togglePadMute":
            engine.padChannelMuted.toggle()
            engine.updateMatrix()
        case "togglePadSolo":
            engine.padChannelSoloed.toggle()
            engine.updateMatrix()
        case "clearAllSolos":
            engine.clearAllSolos()
        case "toggleMuteMIDI":
            engine.isMIDIMuted.toggle()
        case "setSongTransition":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count,
               let rawType = cmd.transitionType,
               let t = SongTransitionType(rawValue: rawType) {
                engine.updateSongTransition(at: idx, type: t)
            }
        case "setSongContinuePad":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count,
               let val = cmd.boolValue {
                let song = engine.currentSetlist.songs[idx]
                let isLastSong = idx >= engine.currentSetlist.songs.count - 1
                let isAvailable = isLastSong
                    || song.transitionType == .cueNextSong
                    || song.transitionType == .stayInSong
                    || song.isDelayedAutoLink(isLastSongInSetlist: isLastSong)
                if isAvailable {
                    engine.updateSongContinuePad(at: idx, continuePad: val)
                }
            }
        case "setSongContinueClick":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count,
               let val = cmd.boolValue {
                engine.updateSongContinueClick(at: idx, continueClick: val)
            }
        case "setSongCueNextSection":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count,
               let val = cmd.boolValue {
                engine.updateSongCueNextSongSection(at: idx, enabled: val)
            }
        case "setSongAutoLinkDelaySeconds":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count,
               let secs = cmd.delaySeconds,
               secs.isFinite {
                engine.updateSongAutoLinkDelaySeconds(at: idx, seconds: secs)
            }
        case "setSongAutoLinkDelayMeasures":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count,
               let measures = cmd.delayMeasures {
                engine.updateSongAutoLinkDelayMeasures(at: idx, measures: measures)
            }
        case "setSongContinuePadKeySource":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count,
               let rawSource = cmd.targetSource,
               let src = TransitionTargetSource(rawValue: rawSource) {
                engine.updateSongContinuePadKeySource(at: idx, source: src)
            }
        case "setSongAutoLinkClickTempoSource":
            if let idx = cmd.songIndex,
               idx >= 0,
               idx < engine.currentSetlist.songs.count,
               let rawSource = cmd.targetSource,
               let src = TransitionTargetSource(rawValue: rawSource) {
                engine.updateSongAutoLinkClickTempoSource(at: idx, source: src)
            }
        default:
            break
        }

        if shouldBroadcastNow {
            broadcastStateIfNeeded()
        }
    }

    public nonisolated static func sortNetworkInterfaces(_ interfaces: [RemoteNetworkInterface]) -> [RemoteNetworkInterface] {
        func priorityTier(for iface: RemoteNetworkInterface) -> Int {
            if iface.isPhysical && !iface.isWiFi { return 0 }
            if iface.isPhysical && iface.isWiFi { return 1 }
            return 2
        }
        return interfaces.sorted { lhs, rhs in
            let lt = priorityTier(for: lhs)
            let rt = priorityTier(for: rhs)
            if lt != rt {
                return lt < rt
            }
            return lhs.bsdName.localizedStandardCompare(rhs.bsdName) == .orderedAscending
        }
    }

    public nonisolated static func enumerateNetworkInterfaces() -> [RemoteNetworkInterface] {
        var scMetadata: [String: (displayName: String, isWiFi: Bool, isPhysicalHardware: Bool)] = [:]
        if let scList = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for scIf in scList {
                guard let bsd = SCNetworkInterfaceGetBSDName(scIf) as String?, !bsd.isEmpty else { continue }
                let displayName = (SCNetworkInterfaceGetLocalizedDisplayName(scIf) as String?)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let ifaceType = SCNetworkInterfaceGetInterfaceType(scIf)
                let isWiFi = (ifaceType == kSCNetworkInterfaceTypeIEEE80211)
                let isPhysicalHardware: Bool = (ifaceType == kSCNetworkInterfaceTypeIEEE80211
                    || ifaceType == kSCNetworkInterfaceTypeEthernet
                    || ifaceType == kSCNetworkInterfaceTypeFireWire)
                scMetadata[bsd] = (displayName: displayName, isWiFi: isWiFi, isPhysicalHardware: isPhysicalHardware)
            }
        }

        let skippedPrefixes = ["lo", "awdl", "llw", "anpi", "ap"]
        var seenBSDNames: Set<String> = []
        var collected: [RemoteNetworkInterface] = []

        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr {
            defer { freeifaddrs(ifaddr) }
            var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
            while let current = ptr {
                let flags = Int32(current.pointee.ifa_flags)
                if (flags & (IFF_UP | IFF_RUNNING | IFF_LOOPBACK)) == (IFF_UP | IFF_RUNNING),
                   let sa = current.pointee.ifa_addr,
                   sa.pointee.sa_family == UInt8(AF_INET) {
                    let bsdName = String(cString: current.pointee.ifa_name)
                    if !seenBSDNames.contains(bsdName),
                       !skippedPrefixes.contains(where: { bsdName.hasPrefix($0) }) {
                        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                            let ip = String(cString: hostname)
                            if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                                seenBSDNames.insert(bsdName)
                                let displayName: String
                                let isWiFi: Bool
                                let isPhysical: Bool
                                if let meta = scMetadata[bsdName] {
                                    isWiFi = meta.isWiFi
                                    isPhysical = meta.isPhysicalHardware
                                    if !meta.displayName.isEmpty {
                                        displayName = meta.displayName
                                    } else if isWiFi {
                                        displayName = "Wi-Fi"
                                    } else if isPhysical {
                                        displayName = "Ethernet"
                                    } else {
                                        displayName = bsdName
                                    }
                                } else if bsdName.hasPrefix("utun") {
                                    displayName = "VPN / Tunnel"
                                    isWiFi = false
                                    isPhysical = false
                                } else if bsdName.hasPrefix("bridge") {
                                    displayName = "Bridge"
                                    isWiFi = false
                                    isPhysical = false
                                } else if bsdName.hasPrefix("en") {
                                    displayName = "Ethernet"
                                    isWiFi = false
                                    isPhysical = true
                                } else {
                                    displayName = bsdName
                                    isWiFi = false
                                    isPhysical = false
                                }
                                collected.append(RemoteNetworkInterface(
                                    bsdName: bsdName,
                                    displayName: displayName,
                                    ipv4Address: ip,
                                    isPhysical: isPhysical,
                                    isWiFi: isWiFi
                                ))
                            }
                        }
                    }
                }
                ptr = current.pointee.ifa_next
            }
        }
        return sortNetworkInterfaces(collected)
    }

    public nonisolated static func resolveAutomaticURLHost(from interfaces: [RemoteNetworkInterface]) -> String {
        sortNetworkInterfaces(interfaces).first?.ipv4Address ?? "localhost"
    }

    private func computeLocalURL(port: UInt16) -> String {
        if let boundIP = activeBoundIPv4, !boundIP.isEmpty {
            return "http://\(boundIP):\(port)"
        }
        let interfaces = availableInterfaces.isEmpty ? interfaceProvider() : availableInterfaces
        let address = Self.resolveAutomaticURLHost(from: interfaces)
        return "http://\(address):\(port)"
    }

    // MARK: - Jelly Charts Sync (v1)

    nonisolated static func chartsTransitionTypeString(_ type: SongTransitionType) -> String {
        switch type {
        case .autoLink: return "autoLink"
        case .overlap: return "overlap"
        case .crossfade: return "crossfade"
        case .cueNextSong: return "cueNextSong"
        case .stayInSong: return "stayInSong"
        case .cueFirstSong: return "cueFirstSong"
        }
    }

    public func buildChartsSetlistResponse() -> ChartSetlistResponse? {
        guard let engine = engine else { return nil }
        let songs = engine.currentSetlist.songs
        let summaries: [ChartSetlistSongSummary] = songs.enumerated().map { idx, song in
            let nextSong: Song? = (idx + 1 < songs.count) ? songs[idx + 1] : nil
            let transitionTypeStr = Self.chartsTransitionTypeString(song.transitionType)
            let transitionStartTime: TimeInterval? = {
                guard let nextSong = nextSong else { return nil }
                let secMax = song.sections.map(\.endTime).max() ?? 0.0
                let fallbackDur = (idx == engine.currentSongIndex && engine.currentSongDuration > 0) ? engine.currentSongDuration : song.totalDuration
                let songDuration = secMax > 0 ? secMax : fallbackDur
                guard songDuration > 0 else { return nil }
                switch song.transitionType {
                case .autoLink:
                    return song.sections.sorted { $0.startTime < $1.startTime }.last?.endTime ?? songDuration
                case .overlap:
                    return MultitrackAudioEngine.overlapTransitionStartTime(
                        from: song,
                        currentDuration: songDuration,
                        to: nextSong
                    )
                case .crossfade:
                    let nextBPM = nextSong.bpm > 20.0 ? nextSong.bpm : 120.0
                    let twoBarsSec = max(0.5, (60.0 / nextBPM) * (4.0 / Double(max(1, nextSong.timeSignatureDenominator))) * Double(max(1, nextSong.timeSignatureNumerator)) * 2.0)
                    return max(0.0, songDuration - min(songDuration, twoBarsSec))
                case .cueNextSong, .stayInSong, .cueFirstSong:
                    return nil
                }
            }()
            let arrSections = song.jellyArrangementSectionRefs()
            let cues = song.directionalCues.map { cue in
                DirectionalCueSummary(
                    id: cue.id,
                    time: cue.time,
                    label: cue.label,
                    sectionId: cue.sectionId
                )
            }
            let variants = song.resolvedChartVariants
            let defaultVariant = variants.first(where: { $0.isDefault }) ?? variants.first
            let variantSummaries: [ChartVariantSummary] = variants.map { variant in
                var chartCopy = variant.chart
                chartCopy.refreshRevisionHash()
                return ChartVariantSummary(
                    id: variant.id,
                    name: variant.name,
                    instrumentRole: variant.instrumentRole,
                    sourceFormat: chartCopy.sourceFormat,
                    revisionHash: chartCopy.revisionHash,
                    hasPdf: variant.pdfData != nil && chartCopy.sourceFormat == .pdf,
                    hasMusicXml: variant.musicXmlData != nil && chartCopy.sourceFormat == .musicXml,
                    partNames: variant.partNames,
                    isDefault: variant.isDefault
                )
            }
            return ChartSetlistSongSummary(
                songId: song.id,
                sourceSongId: song.sourceSongId,
                title: song.title,
                artist: song.artist,
                bpm: song.bpm,
                originalKey: song.musicalKey,
                effectiveKey: song.currentTransposedKey,
                transposeSemitones: song.transposeSemitones,
                timeSignatureNumerator: song.timeSignatureNumerator,
                timeSignatureDenominator: song.timeSignatureDenominator,
                sections: arrSections,
                directionalCues: cues,
                chartRevisionHash: resolvedDefaultChartRevisionHash(for: song),
                hasPdf: ((defaultVariant?.pdfData ?? song.chartPdfData) != nil) && (defaultVariant?.chart.sourceFormat ?? song.chart?.sourceFormat) == .pdf,
                skipInCharts: song.skipInJellyCharts,
                transitionType: transitionTypeStr,
                transitionStartTime: transitionStartTime,
                chartVariants: variantSummaries
            )
        }
        return ChartSetlistResponse(
            protocolVersion: ChartSyncProtocolVersion,
            setlistId: engine.currentSetlist.id,
            setlistName: engine.currentSetlist.name,
            activeSongIndex: engine.currentSongIndex,
            songs: summaries
        )
    }

    private func findSongForCharts(songId: UUID) -> Song? {
        guard let engine = engine else { return nil }
        if engine.currentSong.id == songId || engine.currentSong.sourceSongId == songId {
            return engine.currentSong
        }
        return engine.currentSetlist.songs.first(where: { $0.id == songId || $0.sourceSongId == songId })
    }

    public func chart(forSongId songId: UUID) -> SongChart? {
        guard let song = findSongForCharts(songId: songId) else { return nil }
        return song.defaultChartVariant?.chart ?? song.chart
    }

    public func chartPdfData(forSongId songId: UUID) -> Data? {
        guard let song = findSongForCharts(songId: songId) else { return nil }
        return song.defaultChartVariant?.pdfData ?? song.chartPdfData
    }

    public func chartMusicXmlData(forSongId songId: UUID) -> Data? {
        guard let song = findSongForCharts(songId: songId) else { return nil }
        return song.defaultChartVariant?.musicXmlData
    }

    public func chartVariant(forSongId songId: UUID, variantId: UUID) -> SongChart? {
        guard let song = findSongForCharts(songId: songId) else { return nil }
        return song.resolvedChartVariants.first(where: { $0.id == variantId })?.chart
    }

    public func chartVariantPdfData(forSongId songId: UUID, variantId: UUID) -> Data? {
        guard let song = findSongForCharts(songId: songId) else { return nil }
        return song.resolvedChartVariants.first(where: { $0.id == variantId })?.pdfData
    }

    public func chartVariantMusicXmlData(forSongId songId: UUID, variantId: UUID) -> Data? {
        guard let song = findSongForCharts(songId: songId) else { return nil }
        return song.resolvedChartVariants.first(where: { $0.id == variantId })?.musicXmlData
    }

    public func broadcastChartsSetlistUpdated() {
        guard isRunning, let engine = engine else { return }
        let event = ChartSyncEvent.setlistUpdated(
            setlistId: engine.currentSetlist.id,
            setlistName: engine.currentSetlist.name,
            activeSongIndex: engine.currentSongIndex
        )
        sendChartsEventToAll(event)
        lastChartSetlistSignature = currentSetlistChartsSignature(for: engine)
        broadcastChartsEventsIfNeeded()
    }

    public func broadcastDirectionalCueFired(songId: UUID, cue: DirectionalCue) {
        guard isRunning else { return }
        let event = ChartSyncEvent.directionalCueFired(
            songId: songId,
            cueId: cue.id,
            label: cue.label,
            sectionId: cue.sectionId
        )
        sendChartsEventToAll(event)
    }

    private func handleChartsHTTPRequest(
        method: String,
        path: String,
        headers: [String: String],
        on connection: NWConnection
    ) async {
        guard isChartsSyncEnabled else {
            sendHTTPResponse(
                status: "403 Forbidden",
                contentType: "application/json",
                body: Data("{\"error\":\"Jelly Charts Sync is disabled\"}".utf8),
                on: connection
            )
            return
        }
        if isChartsPasscodeRequired {
            let ip = Self.remoteIPKey(for: connection)
            if isIPRateLimited(ip) {
                sendHTTPResponse(
                    status: "429 Too Many Requests",
                    contentType: "application/json",
                    body: Data("{\"error\":\"Too many attempts\"}".utf8),
                    on: connection
                )
                return
            }
            guard inFlightAuthVerifications < Self.maxInFlightAuthVerifications else {
                sendHTTPResponse(
                    status: "429 Too Many Requests",
                    contentType: "application/json",
                    body: Data("{\"error\":\"Auth busy\"}".utf8),
                    on: connection
                )
                return
            }
            inFlightAuthVerifications += 1
            defer { inFlightAuthVerifications = max(0, inFlightAuthVerifications - 1) }

            let supplied = headers["x-charts-passcode"] ?? ""
            let ok = await verifyChartsPasscodeAsync(supplied)
            if isChartsPasscodeRequired {
                recordAuthResult(success: ok, forIP: ip)
                if !ok {
                    sendHTTPResponse(
                        status: "401 Unauthorized",
                        contentType: "application/json",
                        body: Data("{\"error\":\"Unauthorized\"}".utf8),
                        on: connection
                    )
                    return
                }
            }
        }

        if path == "/api/charts/practice/prepare" {
            guard method == "POST" else {
                sendHTTPResponse(status: "405 Method Not Allowed", contentType: "text/plain", body: Data("Method Not Allowed".utf8), on: connection)
                return
            }
            guard let engine else {
                sendHTTPResponse(status: "503 Service Unavailable", contentType: "text/plain", body: Data("Engine unavailable".utf8), on: connection)
                return
            }
            let status: PracticePrepareStatus = await MainActor.run {
                let bouncer = PracticeAudioBouncer.shared
                bouncer.startPreparingIfNeeded(engine: engine)
                return bouncer.currentStatus
            }
            if let json = try? PracticeManifestJSON.encoder.encode(status) {
                sendHTTPResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json, on: connection)
            } else {
                sendHTTPResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data("Encoding error".utf8), on: connection)
            }
            return
        }

        if path == "/api/charts/practice/manifest" {
            guard let engine else {
                sendHTTPResponse(status: "503 Service Unavailable", contentType: "text/plain", body: Data("Engine unavailable".utf8), on: connection)
                return
            }
            let outcome: (manifest: PracticeSetManifest?, status: PracticePrepareStatus) = await MainActor.run {
                let bouncer = PracticeAudioBouncer.shared
                bouncer.startPreparingIfNeeded(engine: engine)
                let sig = bouncer.setlistSignature(for: engine.currentSetlist, engine: engine)
                if bouncer.currentStatus.status == "ready",
                   bouncer.preparedSetlistSignature == sig,
                   let manifest = bouncer.preparedManifest {
                    return (manifest, bouncer.currentStatus)
                }
                return (nil, bouncer.currentStatus)
            }
            if let manifest = outcome.manifest,
               let json = try? PracticeManifestJSON.encoder.encode(manifest) {
                sendHTTPResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json, on: connection)
            } else if let json = try? PracticeManifestJSON.encoder.encode(outcome.status) {
                sendHTTPResponse(status: "202 Accepted", contentType: "application/json; charset=utf-8", body: json, on: connection)
            } else {
                sendHTTPResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data("Encoding error".utf8), on: connection)
            }
            return
        }

        if path.hasPrefix("/api/charts/practice/song/") {
            let suffix = String(path.dropFirst("/api/charts/practice/song/".count))
            let parts = suffix.split(separator: "/", omittingEmptySubsequences: true)
            guard parts.count == 3,
                  parts[1] == "stem",
                  let songId = UUID(uuidString: String(parts[0])) else {
                sendHTTPResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Invalid practice stem path".utf8), on: connection)
                return
            }
            let rawStemId = String(parts[2])
            let stemId = rawStemId.removingPercentEncoding ?? rawStemId
            guard !stemId.isEmpty, !stemId.contains(".."), !stemId.contains("/") else {
                sendHTTPResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Invalid stem ID".utf8), on: connection)
                return
            }
            let fileURL: URL? = await MainActor.run {
                PracticeAudioBouncer.shared.stemFileURL(songId: songId, stemId: stemId)
            }
            if let fileURL {
                let data: Data? = await Task.detached(priority: .userInitiated) {
                    try? Data(contentsOf: fileURL)
                }.value
                if let data {
                    sendHTTPResponse(status: "200 OK", contentType: "audio/mp4", body: data, on: connection)
                } else {
                    sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Practice stem not found".utf8), on: connection)
                }
            } else {
                sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Practice stem not found".utf8), on: connection)
            }
            return
        }

        if path == "/api/charts/setlist" {
            if let resp = buildChartsSetlistResponse(),
               let json = try? JSONEncoder().encode(resp) {
                sendHTTPResponse(
                    status: "200 OK",
                    contentType: "application/json; charset=utf-8",
                    body: json,
                    on: connection
                )
            } else {
                sendHTTPResponse(
                    status: "503 Service Unavailable",
                    contentType: "text/plain",
                    body: Data("Engine unavailable".utf8),
                    on: connection
                )
            }
            return
        }

        let suffix = String(path.dropFirst("/api/charts/song/".count))
        let parts = suffix.split(separator: "/", omittingEmptySubsequences: true)
        guard let rawId = parts.first, let songId = UUID(uuidString: String(rawId)) else {
            sendHTTPResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Invalid song ID".utf8), on: connection)
            return
        }

        if parts.count == 2 && parts[1] == "pdf" {
            if let pdf = chartPdfData(forSongId: songId) {
                sendHTTPResponse(status: "200 OK", contentType: "application/pdf", body: pdf, on: connection)
            } else {
                sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("PDF not found".utf8), on: connection)
            }
            return
        }

        if parts.count == 2 && parts[1] == "musicxml" {
            if let xml = chartMusicXmlData(forSongId: songId) {
                sendHTTPResponse(status: "200 OK", contentType: "application/vnd.recordare.musicxml+xml; charset=utf-8", body: xml, on: connection)
            } else {
                sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("MusicXML not found".utf8), on: connection)
            }
            return
        }

        if parts.count >= 3 && parts[1] == "variant" {
            guard let variantId = UUID(uuidString: String(parts[2])) else {
                sendHTTPResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Invalid variant ID".utf8), on: connection)
                return
            }
            if parts.count == 3 {
                if let chart = chartVariant(forSongId: songId, variantId: variantId),
                   let json = try? JSONEncoder().encode(chart) {
                    sendHTTPResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json, on: connection)
                } else {
                    sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Variant chart not found".utf8), on: connection)
                }
                return
            }
            if parts.count == 4 && parts[3] == "pdf" {
                if let pdf = chartVariantPdfData(forSongId: songId, variantId: variantId) {
                    sendHTTPResponse(status: "200 OK", contentType: "application/pdf", body: pdf, on: connection)
                } else {
                    sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Variant PDF not found".utf8), on: connection)
                }
                return
            }
            if parts.count == 4 && parts[3] == "musicxml" {
                if let xml = chartVariantMusicXmlData(forSongId: songId, variantId: variantId) {
                    sendHTTPResponse(status: "200 OK", contentType: "application/vnd.recordare.musicxml+xml; charset=utf-8", body: xml, on: connection)
                } else {
                    sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Variant MusicXML not found".utf8), on: connection)
                }
                return
            }
        }

        if parts.count == 1 {
            if let chart = chart(forSongId: songId),
               let json = try? JSONEncoder().encode(chart) {
                sendHTTPResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json, on: connection)
            } else {
                sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Chart not found".utf8), on: connection)
            }
            return
        }

        sendHTTPResponse(status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8), on: connection)
    }

    private func handleChartsHello(_ hello: ChartClientHello, from client: WebSocketClient) async {
        client.role = .charts
        client.deviceName = hello.deviceName

        guard isChartsSyncEnabled else {
            client.isAuthenticated = false
            client.sendText(encodeChartsEventText(.authFailed(locked: false)) ?? "{\"type\":\"authFailed\",\"locked\":false}")
            client.close()
            return
        }

        if !isChartsPasscodeRequired {
            client.isAuthenticated = true
            client.unauthenticatedMessageCount = 0
            updateClientCounts()
            sendChartsWelcomeAndInitialEvents(to: client)
            return
        }

        guard let passcode = hello.passcode, !passcode.isEmpty else {
            client.isAuthenticated = false
            client.sendText(encodeChartsEventText(.authRequired) ?? "{\"type\":\"authRequired\"}")
            return
        }

        if client.isAuthenticating || inFlightAuthVerifications >= Self.maxInFlightAuthVerifications {
            client.unauthenticatedMessageCount += 1
            client.sendText(encodeChartsEventText(.authFailed(locked: false)) ?? "{\"type\":\"authFailed\",\"locked\":false}")
            if client.unauthenticatedMessageCount > Self.maxUnauthenticatedFrames {
                client.close()
            }
            return
        }

        if isIPRateLimited(client.ipAddress) {
            client.unauthenticatedMessageCount += 1
            client.sendText(encodeChartsEventText(.authFailed(locked: true)) ?? "{\"type\":\"authFailed\",\"locked\":true}")
            if client.unauthenticatedMessageCount > Self.maxUnauthenticatedFrames {
                client.close()
            }
            return
        }

        client.isAuthenticating = true
        inFlightAuthVerifications += 1
        defer {
            client.isAuthenticating = false
            inFlightAuthVerifications = max(0, inFlightAuthVerifications - 1)
        }

        let ok = await verifyChartsPasscodeAsync(passcode)
        guard webSocketClients[ObjectIdentifier(client)] != nil else { return }

        if !isChartsPasscodeRequired {
            client.isAuthenticated = true
            client.unauthenticatedMessageCount = 0
            updateClientCounts()
            sendChartsWelcomeAndInitialEvents(to: client)
            return
        }

        recordAuthResult(success: ok, forIP: client.ipAddress)
        if ok {
            client.isAuthenticated = true
            client.unauthenticatedMessageCount = 0
            updateClientCounts()
            sendChartsWelcomeAndInitialEvents(to: client)
        } else {
            client.unauthenticatedMessageCount += 1
            let locked = isIPRateLimited(client.ipAddress)
            client.sendText(encodeChartsEventText(.authFailed(locked: locked)) ?? "{\"type\":\"authFailed\",\"locked\":\(locked)}")
            if client.unauthenticatedMessageCount > Self.maxUnauthenticatedFrames {
                client.close()
            }
        }
    }

    public func evaluateChartsHelloForTesting(
        _ hello: ChartClientHello,
        ipAddress: String = "127.0.0.1"
    ) async -> (accepted: Bool, responseText: String) {
        if !isChartsPasscodeRequired {
            let welcome = ChartServerWelcome(
                hostName: Host.current().localizedName ?? "PeanutButter",
                peerUUID: hostPeerUUID,
                setlistId: engine?.currentSetlist.id ?? UUID(),
                activeSongIndex: engine?.currentSongIndex ?? 0
            )
            let text = (try? JSONEncoder().encode(welcome)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            return (true, text)
        }
        guard let passcode = hello.passcode, !passcode.isEmpty else {
            return (false, encodeChartsEventText(.authRequired) ?? "{\"type\":\"authRequired\"}")
        }
        if isIPRateLimited(ipAddress) {
            return (false, encodeChartsEventText(.authFailed(locked: true)) ?? "{\"type\":\"authFailed\",\"locked\":true}")
        }
        let ok = await verifyChartsPasscodeAsync(passcode)
        recordAuthResult(success: ok, forIP: ipAddress)
        if ok {
            let welcome = ChartServerWelcome(
                hostName: Host.current().localizedName ?? "PeanutButter",
                peerUUID: hostPeerUUID,
                setlistId: engine?.currentSetlist.id ?? UUID(),
                activeSongIndex: engine?.currentSongIndex ?? 0
            )
            let text = (try? JSONEncoder().encode(welcome)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            return (true, text)
        }
        let locked = isIPRateLimited(ipAddress)
        return (false, encodeChartsEventText(.authFailed(locked: locked)) ?? "{\"type\":\"authFailed\",\"locked\":\(locked)}")
    }

    private func sendChartsWelcomeAndInitialEvents(to client: WebSocketClient) {
        guard let engine = engine else { return }
        let hostName = Host.current().localizedName ?? "PeanutButter"
        let welcome = ChartServerWelcome(
            protocolVersion: ChartSyncProtocolVersion,
            hostName: hostName,
            peerUUID: hostPeerUUID,
            setlistId: engine.currentSetlist.id,
            activeSongIndex: engine.currentSongIndex
        )
        if let data = try? JSONEncoder().encode(welcome),
           let text = String(data: data, encoding: .utf8) {
            client.sendText(text)
        }

        let song = engine.currentSong
        let currentTime = engine.playbackOffsetSeconds
        let pos = engine.transportPosition
        let bpm = pos.currentBPM > 20 ? pos.currentBPM : song.bpm
        let liveEffectiveKey = liveChartsEffectiveKey(for: song, arrangementTime: currentTime, engine: engine)

        let songChanged = ChartSyncEvent.songChanged(
            songIndex: engine.currentSongIndex,
            songId: song.id,
            sourceSongId: song.sourceSongId,
            title: song.title,
            effectiveKey: liveEffectiveKey,
            originalKey: song.musicalKey,
            transposeSemitones: song.transposeSemitones,
            bpm: bpm,
            timeSignatureNumerator: pos.currentTimeSignatureNumerator,
            timeSignatureDenominator: pos.currentTimeSignatureDenominator,
            chartRevisionHash: resolvedDefaultChartRevisionHash(for: song)
        )
        if let txt = encodeChartsEventText(songChanged) { client.sendText(txt) }

        if let activeIdx = song.sections.firstIndex(where: { currentTime >= $0.startTime && currentTime < $0.endTime }) {
            let activeSec = song.sections[activeIdx]
            if let txt = encodeChartsEventText(.sectionStarted(
                songId: song.id,
                sectionId: activeSec.id,
                sectionIndex: activeIdx,
                sectionName: activeSec.name,
                startTime: activeSec.startTime
            )) {
                client.sendText(txt)
            }
            let nextIdx = activeIdx + 1
            let nextSec = nextIdx < song.sections.count ? song.sections[nextIdx] : nil
            if let txt = encodeChartsEventText(.sectionNext(
                songId: song.id,
                sectionId: nextSec?.id,
                sectionIndex: nextSec != nil ? nextIdx : nil,
                sectionName: nextSec?.name
            )) {
                client.sendText(txt)
            }
        }

        if let queued = engine.queuedNextSection,
           let qIdx = song.sections.firstIndex(where: { $0.id == queued.id }),
           let txt = encodeChartsEventText(.sectionEnqueued(
            songId: song.id,
            sectionId: queued.id,
            sectionIndex: qIdx,
            sectionName: queued.name
           )) {
            client.sendText(txt)
        }

        let loopModeStr = currentLoopModeString(for: engine)
        if let txt = encodeChartsEventText(.loopChanged(
            songId: song.id,
            isLoopActive: engine.isLoopActive,
            loopMode: loopModeStr,
            loopedSectionId: engine.loopedSection?.id
        )) {
            client.sendText(txt)
        }

        if let txt = encodeChartsEventText(.transportTick(
            songId: song.id,
            isPlaying: engine.playbackState == .playing,
            currentTime: currentTime,
            bar: pos.bar,
            beat: pos.beat,
            hostTimestamp: Date().timeIntervalSince1970
        )) {
            client.sendText(txt)
        }
    }

    private func currentLoopModeString(for engine: MultitrackAudioEngine) -> String {
        guard engine.isLoopActive else { return "none" }
        switch engine.loopMode {
        case .single: return "single"
        case .infinite: return "infinite"
        case .none: return "none"
        }
    }

    private func currentSetlistChartsSignature(for engine: MultitrackAudioEngine) -> String {
        let items = engine.currentSetlist.songs.map { song in
            let secSig = song.sections.map {
                "\($0.id.uuidString):\($0.name):\(Int(($0.leadingTrimDuration * 100).rounded())):\(Int(($0.trailingTrimDuration * 100).rounded())):\(Int(($0.duration * 100).rounded())):\(Int(($0.sourceAudioStartTime * 100).rounded())):\($0.startMeasure):\($0.measureCount)"
            }.joined(separator: ",")
            let varSig = song.resolvedChartVariants.map {
                "\($0.id.uuidString):\($0.isDefault):\($0.name):\($0.instrumentRole.rawValue):\($0.chart.revisionHash)"
            }.joined(separator: ";")
            return "\(song.id.uuidString):\(resolvedDefaultChartRevisionHash(for: song) ?? ""):\(song.skipInJellyCharts):\(song.transitionType.rawValue):\(secSig):\(varSig)"
        }.joined(separator: "|")
        return "\(engine.currentSetlist.id.uuidString)|\(engine.currentSetlist.name)|\(items)"
    }

    private func resolvedDefaultChartRevisionHash(for song: Song) -> String? {
        let variants = song.resolvedChartVariants
        if let defaultVariant = variants.first(where: { $0.isDefault }) ?? variants.first {
            var copy = defaultVariant.chart
            copy.refreshRevisionHash()
            return copy.revisionHash
        }
        if var legacy = song.chart {
            legacy.refreshRevisionHash()
            return legacy.revisionHash
        }
        return nil
    }

    private func encodeChartsEventText(_ event: ChartSyncEvent) -> String? {
        guard let data = try? JSONEncoder().encode(event) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func sendChartsEventToAll(_ event: ChartSyncEvent) {
        let chartsClients = webSocketClients.values.filter { $0.isAuthenticated && $0.role == .charts }
        guard !chartsClients.isEmpty, let text = encodeChartsEventText(event) else { return }
        for client in chartsClients {
            client.sendText(text)
        }
    }

    public func broadcastSongHandoverImmediate(
        songIndex: Int,
        song: Song,
        currentTime: TimeInterval,
        isPlaying: Bool
    ) {
        guard isRunning else { return }
        let hasChartsClients = webSocketClients.values.contains { $0.isAuthenticated && $0.role == .charts }
        guard hasChartsClients else { return }

        let now = Date().timeIntervalSince1970
        let bpm = song.bpm > 20 ? song.bpm : 120.0
        let tsNum = max(1, song.timeSignatureNumerator)
        let tsDen = max(1, song.timeSignatureDenominator)
        let liveEffectiveKey = liveChartsEffectiveKey(for: song, arrangementTime: currentTime, engine: engine)

        // Update tracking state first so the next chartsSyncTimer tick does not emit duplicates
        lastChartSongId = song.id
        lastChartQueuedSectionId = nil
        lastChartKeySignature = "\(song.id.uuidString):\(song.musicalKey):\(song.transposeSemitones):\(liveEffectiveKey)"
        lastChartTempoSignature = String(format: "%.2f:%d/%d", bpm, tsNum, tsDen)
        lastChartIsPlaying = isPlaying
        lastChartBar = 1
        lastChartBeat = 1
        lastChartTickSentAt = now
        lastChartHeartbeatSentAt = now

        // 1. Song changed
        sendChartsEventToAll(.songChanged(
            songIndex: songIndex,
            songId: song.id,
            sourceSongId: song.sourceSongId,
            title: song.title,
            effectiveKey: liveEffectiveKey,
            originalKey: song.musicalKey,
            transposeSemitones: song.transposeSemitones,
            bpm: bpm,
            timeSignatureNumerator: tsNum,
            timeSignatureDenominator: tsDen,
            chartRevisionHash: resolvedDefaultChartRevisionHash(for: song)
        ))

        // 2. Active section & lookahead next section
        let activeIdx = song.sections.firstIndex(where: { currentTime >= $0.startTime && currentTime < $0.endTime })
            ?? ((currentTime < 0.05 && !song.sections.isEmpty) ? 0 : nil)
        if let activeIdx = activeIdx {
            let activeSec = song.sections[activeIdx]
            lastChartSectionId = activeSec.id
            sendChartsEventToAll(.sectionStarted(
                songId: song.id,
                sectionId: activeSec.id,
                sectionIndex: activeIdx,
                sectionName: activeSec.name,
                startTime: activeSec.startTime
            ))
            let nextIdx = activeIdx + 1
            let nextSec = nextIdx < song.sections.count ? song.sections[nextIdx] : nil
            lastChartNextSectionId = nextSec?.id
            sendChartsEventToAll(.sectionNext(
                songId: song.id,
                sectionId: nextSec?.id,
                sectionIndex: nextSec != nil ? nextIdx : nil,
                sectionName: nextSec?.name
            ))
        } else {
            lastChartSectionId = nil
            lastChartNextSectionId = nil
        }

        // 3. Initial transport tick
        sendChartsEventToAll(.transportTick(
            songId: song.id,
            isPlaying: isPlaying,
            currentTime: currentTime,
            bar: 1,
            beat: 1,
            hostTimestamp: now
        ))
    }

    internal func liveChartsEffectiveKey(for song: Song, arrangementTime: TimeInterval, engine: MultitrackAudioEngine?) -> String {
        guard !song.keyChanges.isEmpty else { return song.currentTransposedKey }
        let srcTime: TimeInterval
        if let engine, engine.currentSong.id == song.id {
            srcTime = engine.audioTime(forArrangementTime: arrangementTime)
        } else if let sec = song.sections.first(where: { arrangementTime >= $0.startTime && arrangementTime < $0.endTime }) {
            srcTime = sec.sourceAudioStartTime + (arrangementTime - sec.startTime)
        } else {
            srcTime = arrangementTime
        }
        let eff = song.effectiveKey(atSourceTime: srcTime).trimmingCharacters(in: .whitespacesAndNewlines)
        return eff.isEmpty ? song.currentTransposedKey : eff
    }

    private func broadcastChartsEventsIfNeeded() {
        guard isRunning, let engine = engine else { return }
        let chartsClients = webSocketClients.values.filter { $0.isAuthenticated && $0.role == .charts }
        guard !chartsClients.isEmpty else { return }

        let now = Date().timeIntervalSince1970
        let song = engine.currentSong
        let currentTime = engine.playbackOffsetSeconds
        let pos = engine.transportPosition
        let bpm = pos.currentBPM > 20 ? pos.currentBPM : song.bpm
        let isPlaying = engine.playbackState == .playing
        let liveEffectiveKey = liveChartsEffectiveKey(for: song, arrangementTime: currentTime, engine: engine)

        // 1. Setlist structure / chart revisions changed
        let setlistSig = currentSetlistChartsSignature(for: engine)
        if !lastChartSetlistSignature.isEmpty && setlistSig != lastChartSetlistSignature {
            sendChartsEventToAll(.setlistUpdated(
                setlistId: engine.currentSetlist.id,
                setlistName: engine.currentSetlist.name,
                activeSongIndex: engine.currentSongIndex
            ))
        }
        lastChartSetlistSignature = setlistSig

        // 2. Song changed
        let songChanged = lastChartSongId != song.id
        if songChanged {
            lastChartSongId = song.id
            lastChartSectionId = nil
            lastChartNextSectionId = nil
            lastChartQueuedSectionId = nil
            sendChartsEventToAll(.songChanged(
                songIndex: engine.currentSongIndex,
                songId: song.id,
                sourceSongId: song.sourceSongId,
                title: song.title,
                effectiveKey: liveEffectiveKey,
                originalKey: song.musicalKey,
                transposeSemitones: song.transposeSemitones,
                bpm: bpm,
                timeSignatureNumerator: pos.currentTimeSignatureNumerator,
                timeSignatureDenominator: pos.currentTimeSignatureDenominator,
                chartRevisionHash: resolvedDefaultChartRevisionHash(for: song)
            ))
        }

        // 3. Key changed
        let keySig = "\(song.id.uuidString):\(song.musicalKey):\(song.transposeSemitones):\(liveEffectiveKey)"
        if !songChanged && keySig != lastChartKeySignature {
            sendChartsEventToAll(.keyChanged(
                songId: song.id,
                originalKey: song.musicalKey,
                effectiveKey: liveEffectiveKey,
                transposeSemitones: song.transposeSemitones
            ))
        }
        lastChartKeySignature = keySig

        // 4. Tempo / time signature changed
        let tempoSig = String(format: "%.2f:%d/%d", bpm, pos.currentTimeSignatureNumerator, pos.currentTimeSignatureDenominator)
        if !songChanged && tempoSig != lastChartTempoSignature {
            sendChartsEventToAll(.tempoChanged(
                songId: song.id,
                bpm: bpm,
                timeSignatureNumerator: pos.currentTimeSignatureNumerator,
                timeSignatureDenominator: pos.currentTimeSignatureDenominator
            ))
        }
        lastChartTempoSignature = tempoSig

        // 5. Active section & lookahead next section
        let activeIdx = song.sections.firstIndex(where: { currentTime >= $0.startTime && currentTime < $0.endTime })
        let activeSec = activeIdx.map { song.sections[$0] }
        if activeSec?.id != lastChartSectionId, let activeIdx = activeIdx, let activeSec = activeSec {
            lastChartSectionId = activeSec.id
            sendChartsEventToAll(.sectionStarted(
                songId: song.id,
                sectionId: activeSec.id,
                sectionIndex: activeIdx,
                sectionName: activeSec.name,
                startTime: activeSec.startTime
            ))
            let nextIdx = activeIdx + 1
            let nextSec = nextIdx < song.sections.count ? song.sections[nextIdx] : nil
            if nextSec?.id != lastChartNextSectionId {
                lastChartNextSectionId = nextSec?.id
                sendChartsEventToAll(.sectionNext(
                    songId: song.id,
                    sectionId: nextSec?.id,
                    sectionIndex: nextSec != nil ? nextIdx : nil,
                    sectionName: nextSec?.name
                ))
            }
        }

        // 6. Queued amber section jump
        let queued = engine.queuedNextSection
        if queued?.id != lastChartQueuedSectionId {
            lastChartQueuedSectionId = queued?.id
            let qIdx = queued.flatMap { q in song.sections.firstIndex(where: { $0.id == q.id }) }
            sendChartsEventToAll(.sectionEnqueued(
                songId: song.id,
                sectionId: queued?.id,
                sectionIndex: qIdx,
                sectionName: queued?.name
            ))
        }

        // 7. Loop state
        let loopModeStr = currentLoopModeString(for: engine)
        let loopSig = "\(engine.isLoopActive):\(loopModeStr):\(engine.loopedSection?.id.uuidString ?? "")"
        if loopSig != lastChartLoopSignature {
            lastChartLoopSignature = loopSig
            sendChartsEventToAll(.loopChanged(
                songId: song.id,
                isLoopActive: engine.isLoopActive,
                loopMode: loopModeStr,
                loopedSectionId: engine.loopedSection?.id
            ))
        }

        // 8. Beat-accurate transportTick on play/pause or bar/beat change (with 1 Hz fallback) & idle heartbeat (~5 s)
        let beatChanged = pos.bar != lastChartBar || pos.beat != lastChartBeat
        if isPlaying != lastChartIsPlaying || (isPlaying && (beatChanged || now - lastChartTickSentAt >= 1.0)) {
            lastChartIsPlaying = isPlaying
            lastChartBar = pos.bar
            lastChartBeat = pos.beat
            lastChartTickSentAt = now
            lastChartHeartbeatSentAt = now
            sendChartsEventToAll(.transportTick(
                songId: song.id,
                isPlaying: isPlaying,
                currentTime: currentTime,
                bar: pos.bar,
                beat: pos.beat,
                hostTimestamp: now
            ))
        } else if !isPlaying && now - lastChartHeartbeatSentAt >= 5.0 {
            lastChartHeartbeatSentAt = now
            sendChartsEventToAll(.heartbeat(hostTimestamp: now))
        }
    }
}

// MARK: - Thread-Safe RFC 6455 WebSocket Client Framing

private final class WebSocketClient: @unchecked Sendable {
    enum ClientRole {
        case remote
        case charts
    }

    private let connection: NWConnection
    private let queue: DispatchQueue
    private var buffer = Data()
    private var isClosed = false
    let ipAddress: String
    var isAuthenticated: Bool
    var isAuthenticating: Bool = false
    var unauthenticatedMessageCount: Int = 0
    var lastSentWaveformVersion: UInt64? = nil
    var lastSentArtworkSignature: String? = nil
    var role: ClientRole = .remote
    var isNativeClient: Bool
    var deviceName: String = ""

    var onMessage: ((String) -> Void)?
    var onClose: (() -> Void)?

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        ipAddress: String,
        isAuthenticated: Bool,
        isNativeClient: Bool = false
    ) {
        self.connection = connection
        self.queue = queue
        self.ipAddress = ipAddress
        self.isAuthenticated = isAuthenticated
        self.isNativeClient = isNativeClient
    }

    func startReading() {
        queue.async { [weak self] in
            self?.receiveLoop()
        }
    }

    private func receiveLoop() {
        guard !isClosed else { return }
        connection.receive(minimumIncompleteLength: 2, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self, !self.isClosed else { return }
            if let data = data, !data.isEmpty {
                self.buffer.append(data)
                self.parseFrames()
            }
            if isComplete || error != nil {
                let reason = error.map { "receive error: \($0.localizedDescription)" } ?? "receive EOF (isComplete)"
                self.closeOnQueue(reason: reason)
                return
            }
            self.receiveLoop()
        }
    }

    private func parseFrames() {
        while buffer.count >= 2 {
            // Rebase to 0-indexed Data so offset math is always safe across multiple frames per packet
            if buffer.startIndex != 0 {
                buffer = Data(buffer)
            }

            let b0 = buffer[0]
            let b1 = buffer[1]
            let opcode = b0 & 0x0F
            let masked = (b1 & 0x80) != 0
            var length = UInt64(b1 & 0x7F)
            var offset = 2

            if length == 126 {
                guard buffer.count >= 4 else { return }
                length = (UInt64(buffer[2]) << 8) | UInt64(buffer[3])
                offset = 4
            } else if length == 127 {
                guard buffer.count >= 10 else { return }
                length = 0
                for i in 0..<8 {
                    length = (length << 8) | UInt64(buffer[2 + i])
                }
                offset = 10
            }

            guard length <= 1_048_576 else {
                closeOnQueue(reason: "frame > 1MB (\(length) bytes)")
                return
            }

            let maskLen = masked ? 4 : 0
            let totalNeeded = offset + maskLen + Int(length)
            guard buffer.count >= totalNeeded else { return }

            var payload = Data(buffer[(offset + maskLen)..<totalNeeded])
            if masked {
                let maskKey = [buffer[offset], buffer[offset + 1], buffer[offset + 2], buffer[offset + 3]]
                for i in 0..<payload.count {
                    payload[i] ^= maskKey[i % 4]
                }
            }
            buffer = Data(buffer.dropFirst(totalNeeded))

            if opcode == 0x8 {
                closeOnQueue(reason: "received close opcode (0x8)")
                return
            } else if opcode == 0x9 {
                sendFrameOnQueue(opcode: 0xA, payload: payload) // Pong
            } else if opcode == 0x1, let text = String(data: payload, encoding: .utf8) {
                onMessage?(text)
            }
        }
    }

    func sendText(_ text: String) {
        let payload = Data(text.utf8)
        queue.async { [weak self] in
            self?.sendFrameOnQueue(opcode: 0x1, payload: payload)
        }
    }

    private func sendFrameOnQueue(opcode: UInt8, payload: Data) {
        guard !isClosed else { return }
        var frame = Data([0x80 | opcode])
        let len = payload.count
        if len < 126 {
            frame.append(UInt8(len))
        } else if len <= 65535 {
            frame.append(126)
            frame.append(UInt8((len >> 8) & 0xFF))
            frame.append(UInt8(len & 0xFF))
        } else {
            frame.append(127)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((len >> shift) & 0xFF))
            }
        }
        frame.append(payload)
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if let error = error {
                self?.closeOnQueue(reason: "send error: \(error.localizedDescription)")
            }
        })
    }

    func close(reason: String = "explicit close()") {
        queue.async { [weak self] in
            self?.closeOnQueue(reason: reason)
        }
    }

    private func closeOnQueue(reason: String) {
        guard !isClosed else { return }
        isClosed = true
        let roleName = (role == .charts) ? "charts" : "remote"
        PeanutButterLog.remote.info("WebSocketClient closing (ip=\(self.ipAddress, privacy: .public), role=\(roleName, privacy: .public), device=\(self.deviceName, privacy: .public)): \(reason, privacy: .public)")
        connection.cancel()
        onClose?()
    }
}

