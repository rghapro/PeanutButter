import Foundation
import CoreMIDI
import Combine
import Darwin

/// Represents an available MIDI Output destination on macOS (hardware MIDI port, IAC Driver, Network MIDI, or Virtual Source)
public struct MIDIOutputDestination: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let endpointRef: MIDIEndpointRef
    public let isVirtual: Bool
    
    public init(id: String, name: String, endpointRef: MIDIEndpointRef, isVirtual: Bool = false) {
        self.id = id
        self.name = name
        self.endpointRef = endpointRef
        self.isVirtual = isVirtual
    }
}

/// Synchronization mode for MIDI Clock Out
public enum MIDIClockMode: String, CaseIterable, Codable, Sendable {
    case beatClock = "beatClock"
    case tapTempoCC = "tapTempoCC"
}

/// Per-device configuration for MIDI Clock Out (continuous 24 PPQN Beat Clock vs. Tap Tempo CC burst)
public struct MIDIClockDeviceConfig: Codable, Equatable, Sendable {
    public var mode: MIDIClockMode
    public var channel: Int
    public var ccNumber: Int
    public var burstCount: Int

    public init(
        mode: MIDIClockMode = .beatClock,
        channel: Int = 1,
        ccNumber: Int = 64,
        burstCount: Int = 4
    ) {
        self.mode = mode
        self.channel = max(1, min(16, channel))
        self.ccNumber = max(0, min(127, ccNumber))
        self.burstCount = max(2, min(8, burstCount))
    }

    public func clamped() -> MIDIClockDeviceConfig {
        MIDIClockDeviceConfig(
            mode: mode,
            channel: max(1, min(16, channel)),
            ccNumber: max(0, min(127, ccNumber)),
            burstCount: max(2, min(8, burstCount))
        )
    }
}

/// CoreMIDI Output Engine that discovers connected MIDI output devices, exposes Virtual MIDI Sources,
/// and transmits MIDI Cues & ProPresenter Playlist/Item triggers across the 8 MultiTracks Playback buses.
public final class MIDICueEngine: ObservableObject, @unchecked Sendable {
    public static let shared = MIDICueEngine()
    
    public static let allOutputsID = "all_outputs"
    public static let virtualOnlyID = "virtual_source_only"
    
    @Published public private(set) var availableDestinations: [MIDIOutputDestination] = []
    
    /// Global target MIDI output destination ID (`all_outputs`, `virtual_source_only`, or a specific CoreMIDI destination ID)
    @Published public var selectedDestinationID: String = MIDICueEngine.allOutputsID {
        didSet {
            UserDefaults.standard.set(selectedDestinationID, forKey: "PeanutButter_SelectedMIDIDestinationID")
        }
    }
    
    /// Optional per-bus MIDI output destination override (defaults to `nil` = use `selectedDestinationID`)
    @Published public var busDestinationOverrides: [MIDIBus: String] = [:] {
        didSet {
            let rawMap = Dictionary(uniqueKeysWithValues: busDestinationOverrides.map { ($0.key.rawValue, $0.value) })
            UserDefaults.standard.set(rawMap, forKey: "PeanutButter_MIDIBusDestinationOverrides")
        }
    }
    
    /// Per-bus mute/disable state: disabled buses hide their cues on the timeline and do not transmit MIDI
    @Published public var disabledBuses: Set<MIDIBus> = [] {
        didSet {
            UserDefaults.standard.set(disabledBuses.map(\.rawValue), forKey: "PeanutButter_DisabledMIDIBuses")
        }
    }
    
    public func isBusEnabled(_ bus: MIDIBus) -> Bool {
        !disabledBuses.contains(bus)
    }
    
    public func setBusEnabled(_ bus: MIDIBus, enabled: Bool) {
        if enabled {
            disabledBuses.remove(bus)
        } else {
            disabledBuses.insert(bus)
        }
    }
    
    /// Configurable 1-based MIDI channel (1..16) for each of the 8 MIDI buses
    @Published public var busChannels: [MIDIBus: Int] = {
        var map: [MIDIBus: Int] = [:]
        for bus in MIDIBus.allCases {
            map[bus] = Int(bus.defaultChannel)
        }
        return map
    }() {
        didSet {
            let rawMap = Dictionary(uniqueKeysWithValues: busChannels.map { ($0.key.rawValue, max(1, min(16, $0.value))) })
            UserDefaults.standard.set(rawMap, forKey: "PeanutButter_MIDIBusChannels")
        }
    }
    
    /// Enables transmitting 24 PPQN MIDI Beat Clock (`0xF8`) + Start/Continue/Stop (`0xFA`/`0xFB`/`0xFC`)
    @Published public var isMIDIClockEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(isMIDIClockEnabled, forKey: "PeanutButter_MIDIClockEnabled")
            invalidateClockSyncCache()
            if !isMIDIClockEnabled {
                stopMIDIClock()
            }
        }
    }
    
    /// Multi-select set of MIDI output destination IDs that receive MIDI Clock
    @Published public var midiClockDestinationIDs: Set<String> = [] {
        didSet {
            UserDefaults.standard.set(Array(midiClockDestinationIDs), forKey: "PeanutButter_MIDIClockDestinationIDs")
            let snapshot = midiClockDestinationIDs
            invalidateClockSyncCache()
            clockQueue.async { [weak self] in
                self?.updateMIDIClockDestinationsLocked(to: snapshot)
            }
        }
    }

    /// Per-destination MIDI Clock / Tap Tempo configuration keyed by `MIDIOutputDestination.id`
    @Published public var midiClockDeviceConfigs: [String: MIDIClockDeviceConfig] = [:] {
        didSet {
            if let encoded = try? JSONEncoder().encode(midiClockDeviceConfigs) {
                UserDefaults.standard.set(encoded, forKey: "PeanutButter_MIDIClockDeviceConfigs")
            }
            let snapshot = midiClockDeviceConfigs
            invalidateClockSyncCache()
            clockQueue.async { [weak self] in
                self?.updateClockDeviceConfigsLocked(to: snapshot)
            }
        }
    }

    /// Clock synchronization mode: continuous 24 PPQN Beat Clock (`0xF8`) or Tap Tempo CC burst
    @Published public var midiClockMode: MIDIClockMode = .beatClock {
        didSet {
            UserDefaults.standard.set(midiClockMode.rawValue, forKey: "PeanutButter_MIDIClockMode")
            let newMode = midiClockMode
            invalidateClockSyncCache()
            clockQueue.async { [weak self] in
                self?.switchClockModeLocked(to: newMode)
            }
        }
    }

    /// 1-based MIDI channel (1..16) used for Tap Tempo CC bursts
    @Published public var tapTempoChannel: Int = 1 {
        didSet {
            let clamped = max(1, min(16, tapTempoChannel))
            if clamped != tapTempoChannel {
                tapTempoChannel = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: "PeanutButter_TapTempoChannel")
            clockQueue.async { [weak self] in
                self?.clockTapChannel = clamped
            }
        }
    }

    /// MIDI CC number (0..127) used for Tap Tempo CC bursts (Helix uses CC 64)
    @Published public var tapTempoCCNumber: Int = 64 {
        didSet {
            let clamped = max(0, min(127, tapTempoCCNumber))
            if clamped != tapTempoCCNumber {
                tapTempoCCNumber = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: "PeanutButter_TapTempoCCNumber")
            clockQueue.async { [weak self] in
                self?.clockTapCCNumber = clamped
            }
        }
    }

    /// Number of quarter-note tap pulses (2..8) sent per Tap Tempo burst
    @Published public var tapTempoBurstCount: Int = 4 {
        didSet {
            let clamped = max(2, min(8, tapTempoBurstCount))
            if clamped != tapTempoBurstCount {
                tapTempoBurstCount = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: "PeanutButter_TapTempoBurstCount")
            clockQueue.async { [weak self] in
                self?.clockTapBurstCount = clamped
            }
        }
    }
    
    private var midiClient: MIDIClientRef = 0
    private var outputPort: MIDIPortRef = 0
    private var clockOutputPort: MIDIPortRef = 0
    private var masterVirtualSource: MIDIEndpointRef = 0
    private var busVirtualSources: [MIDIBus: MIDIEndpointRef] = [:]
    private let queue = DispatchQueue(label: "com.peanutbutter.midicueengine", qos: .userInteractive)
    
    // High-precision MIDI Clock scheduler state (mutated only on `clockQueue`)
    private let clockQueue = DispatchQueue(label: "com.peanutbutter.midiclock", qos: .userInteractive)
    private var clockTimer: DispatchSourceTimer?
    private var isClockRunning: Bool = false
    private var clockBPM: Double = 120.0
    private var anchorHostTime: UInt64 = 0
    private var pulseIndex: UInt64 = 0
    private var virtualNextPulseIndex: UInt64 = 0
    private var lastScheduledPulseHostTime: UInt64 = 0
    private var lastTempoUpdateHostTime: UInt64 = 0
    private var clockTargetIDs: Set<String> = []
    private var clockEndpointsCache: [MIDIOutputDestination] = []
    private var clockMode: MIDIClockMode = .beatClock
    private var clockTapChannel: Int = 1
    private var clockTapCCNumber: Int = 64
    private var clockTapBurstCount: Int = 4

    // Tap Tempo CC burst scheduler state (mutated only on `clockQueue`)
    private struct ActiveTapBurstState {
        let destinationID: String
        let config: MIDIClockDeviceConfig
        let anchorHostTime: UInt64
        let bpm: Double
        var nextHardwareIndex: Int = 0
        var nextVirtualIndex: Int = 0
    }

    private var clockDeviceConfigs: [String: MIDIClockDeviceConfig] = [:]
    private var tapBurstTimer: DispatchSourceTimer?
    private var tapDebounceWorkItem: DispatchWorkItem?
    private var activeTapBursts: [String: ActiveTapBurstState] = [:]
    private var lastCompletedOrActiveTapBPM: Double? = nil
    private var lastTapTargetBPM: Double = -1.0

    // Lock-protected debounce cache for `syncMIDIClockPlayback`
    private let syncStateLock = NSLock()
    private var lastSyncedRunning: Bool = false
    private var lastSyncedBPM: Double = -1.0
    private var syncCacheValid: Bool = false

    /// Test hook: invoked on `clockQueue` whenever clock packets are scheduled.
    public var onClockPacketsScheduledForTesting: (([(bytes: [UInt8], timestamp: MIDITimeStamp)]) -> Void)?

    private let timebaseInfo: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()
    
    private init() {
        if let saved = UserDefaults.standard.string(forKey: "PeanutButter_SelectedMIDIDestinationID") {
            self.selectedDestinationID = saved
        }
        self.isMIDIClockEnabled = UserDefaults.standard.bool(forKey: "PeanutButter_MIDIClockEnabled")
        if let savedClockIDs = UserDefaults.standard.stringArray(forKey: "PeanutButter_MIDIClockDestinationIDs") {
            let set = Set(savedClockIDs)
            self.midiClockDestinationIDs = set
            self.clockTargetIDs = set
        }
        if let savedDisabled = UserDefaults.standard.stringArray(forKey: "PeanutButter_DisabledMIDIBuses") {
            self.disabledBuses = Set(savedDisabled.compactMap { MIDIBus(rawValue: $0) })
        }
        if let savedBusOverrides = UserDefaults.standard.dictionary(forKey: "PeanutButter_MIDIBusDestinationOverrides") as? [String: String] {
            var map: [MIDIBus: String] = [:]
            for (rawBus, destID) in savedBusOverrides {
                if let bus = MIDIBus(rawValue: rawBus), !destID.isEmpty {
                    map[bus] = destID
                }
            }
            self.busDestinationOverrides = map
        }
        if let savedBusChannels = UserDefaults.standard.dictionary(forKey: "PeanutButter_MIDIBusChannels") as? [String: Int] {
            var map = self.busChannels
            for (rawBus, ch) in savedBusChannels {
                if let bus = MIDIBus(rawValue: rawBus) {
                    map[bus] = max(1, min(16, ch))
                }
            }
            self.busChannels = map
        }
        if let rawMode = UserDefaults.standard.string(forKey: "PeanutButter_MIDIClockMode"),
           let mode = MIDIClockMode(rawValue: rawMode) {
            self.midiClockMode = mode
            self.clockMode = mode
        }
        if UserDefaults.standard.object(forKey: "PeanutButter_TapTempoChannel") != nil {
            let ch = max(1, min(16, UserDefaults.standard.integer(forKey: "PeanutButter_TapTempoChannel")))
            self.tapTempoChannel = ch
            self.clockTapChannel = ch
        }
        if UserDefaults.standard.object(forKey: "PeanutButter_TapTempoCCNumber") != nil {
            let cc = max(0, min(127, UserDefaults.standard.integer(forKey: "PeanutButter_TapTempoCCNumber")))
            self.tapTempoCCNumber = cc
            self.clockTapCCNumber = cc
        }
        if UserDefaults.standard.object(forKey: "PeanutButter_TapTempoBurstCount") != nil {
            let count = max(2, min(8, UserDefaults.standard.integer(forKey: "PeanutButter_TapTempoBurstCount")))
            self.tapTempoBurstCount = count
            self.clockTapBurstCount = count
        }
        if let savedConfigsData = UserDefaults.standard.data(forKey: "PeanutButter_MIDIClockDeviceConfigs"),
           let decoded = try? JSONDecoder().decode([String: MIDIClockDeviceConfig].self, from: savedConfigsData) {
            let clampedMap = decoded.mapValues { $0.clamped() }
            self.midiClockDeviceConfigs = clampedMap
            self.clockDeviceConfigs = clampedMap
        }
        setupCoreMIDI()
        refreshDestinations()
    }
    
    deinit {
        clockTimer?.cancel()
        clockTimer = nil
        tapBurstTimer?.cancel()
        tapBurstTimer = nil
        tapDebounceWorkItem?.cancel()
        tapDebounceWorkItem = nil
        if masterVirtualSource != 0 {
            MIDIEndpointDispose(masterVirtualSource)
        }
        for (_, endpoint) in busVirtualSources {
            if endpoint != 0 {
                MIDIEndpointDispose(endpoint)
            }
        }
        if outputPort != 0 {
            MIDIPortDispose(outputPort)
        }
        if clockOutputPort != 0 {
            MIDIPortDispose(clockOutputPort)
        }
        if midiClient != 0 {
            MIDIClientDispose(midiClient)
        }
    }
    
    private func setupCoreMIDI() {
        let clientStatus = MIDIClientCreateWithBlock("PeanutButter MIDI Client" as CFString, &midiClient) { [weak self] notificationPtr in
            let msgID = notificationPtr.pointee.messageID
            if msgID == .msgSetupChanged || msgID == .msgObjectAdded || msgID == .msgObjectRemoved {
                DispatchQueue.main.async {
                    self?.refreshDestinations()
                }
            }
        }
        guard clientStatus == noErr else { return }
        
        MIDIOutputPortCreate(midiClient, "PeanutButter Output Port" as CFString, &outputPort)
        MIDIOutputPortCreate(midiClient, "PeanutButter Clock Output Port" as CFString, &clockOutputPort)
        MIDISourceCreate(midiClient, "PeanutButter MIDI Out" as CFString, &masterVirtualSource)
        
        for bus in MIDIBus.allCases {
            var endpoint: MIDIEndpointRef = 0
            let name = "PeanutButter - \(bus.rawValue)" as CFString
            if MIDISourceCreate(midiClient, name, &endpoint) == noErr {
                busVirtualSources[bus] = endpoint
            }
        }
    }
    
    /// Queries CoreMIDI for all connected hardware/software MIDI output destinations
    public func refreshDestinations() {
        var results: [MIDIOutputDestination] = [
            MIDIOutputDestination(
                id: Self.allOutputsID,
                name: "All Connected MIDI Outputs + Virtual Out",
                endpointRef: 0,
                isVirtual: true
            ),
            MIDIOutputDestination(
                id: Self.virtualOnlyID,
                name: "PeanutButter Virtual MIDI Out",
                endpointRef: masterVirtualSource,
                isVirtual: true
            )
        ]
        
        let destCount = MIDIGetNumberOfDestinations()
        for i in 0..<destCount {
            let dest = MIDIGetDestination(i)
            guard dest != 0 else { continue }
            
            let name = Self.endpointDisplayName(dest)
            if name.hasPrefix("PeanutButter") {
                continue
            }
            
            var uniqueID: MIDIUniqueID = 0
            MIDIObjectGetIntegerProperty(dest, kMIDIPropertyUniqueID, &uniqueID)
            let idString = uniqueID != 0 ? "uid_\(uniqueID)" : "dest_\(i)_\(name)"
            results.append(MIDIOutputDestination(
                id: idString,
                name: name,
                endpointRef: dest,
                isVirtual: false
            ))
        }
        
        if Thread.isMainThread {
            self.availableDestinations = results
            self.validateSelectedDestination()
        } else {
            let captured = results
            DispatchQueue.main.async { [weak self] in
                self?.availableDestinations = captured
                self?.validateSelectedDestination()
            }
        }
        let clockSnapshot = results
        invalidateClockSyncCache()
        clockQueue.async { [weak self] in
            self?.clockEndpointsCache = clockSnapshot
        }
    }
    
    private func validateSelectedDestination() {
        if !availableDestinations.contains(where: { $0.id == selectedDestinationID }) {
            // If a specific hardware destination is connected and "all_outputs" was default, keep all_outputs
            selectedDestinationID = Self.allOutputsID
        }
    }
    
    public var selectedDestinationDisplayName: String {
        if let match = availableDestinations.first(where: { $0.id == selectedDestinationID }) {
            return match.name
        }
        return "All Connected MIDI Outputs"
    }
    
    private static func endpointDisplayName(_ endpoint: MIDIEndpointRef) -> String {
        var displayNameRef: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &displayNameRef) == noErr,
           let cfStr = displayNameRef?.takeRetainedValue() {
            let s = (cfStr as String).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { return s }
        }
        var nameRef: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(endpoint, kMIDIPropertyName, &nameRef) == noErr,
           let cfStr = nameRef?.takeRetainedValue() {
            let s = (cfStr as String).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { return s }
        }
        return "MIDI Output Device"
    }
    
    /// Fires ProPresenter Playlist (`F-1` = Note 17) and/or ProPresenter Playlist Item (`F#-1` = Note 18) when a song starts.
    /// Both cues are enqueued synchronously in strict FIFO order on the MIDI queue so any downbeat cues fired right after
    /// cannot jump ahead of Playlist or Playlist Item.
    public func fireProPresenterSongStart(playlist: Int?, playlistItem: Int?) {
        let validPlaylist = (playlist != nil && playlist! >= 1 && playlist! <= 127) ? playlist! : nil
        let validItem = (playlistItem != nil && playlistItem! >= 1 && playlistItem! <= 127) ? playlistItem! : nil
        guard validPlaylist != nil || validItem != nil else { return }
        
        if let pl = validPlaylist {
            // F-1 is MIDI Note 17 (C-2 = 0 convention: C-1 = 12, D-1 = 14, E-1 = 16, F-1 = 17)
            let plCue = MIDICue(
                time: 0,
                bus: .lyrics,
                messageType: .note,
                primaryValue: 17,
                secondaryValue: pl,
                disableLoop: false,
                cueDescription: "ProPresenter Playlist \(pl)"
            )
            fire(cue: plCue)
        }
        
        if let item = validItem {
            // F#-1 is MIDI Note 18 (ProPresenter Playlist Item)
            let itemCue = MIDICue(
                time: 0,
                bus: .lyrics,
                messageType: .note,
                primaryValue: 18,
                secondaryValue: item,
                disableLoop: false,
                cueDescription: "ProPresenter Playlist Item \(item)"
            )
            fire(cue: itemCue)
        }
    }
    
    /// Fires a single `MIDICue` immediately over CoreMIDI to the selected destination(s)
    public func fire(cue: MIDICue) {
        guard !disabledBuses.contains(cue.bus) else { return }
        let chOneBased = busChannels[cue.bus] ?? Int(cue.bus.defaultChannel)
        let targetDestID = busDestinationOverrides[cue.bus] ?? selectedDestinationID
        let snapshotDestinations = availableDestinations
        
        queue.async { [weak self] in
            guard let self = self else { return }
            let channelIndex = UInt8(max(0, min(15, chOneBased - 1)))
            let data1 = UInt8(max(0, min(127, cue.primaryValue)))
            let data2 = UInt8(max(0, min(127, cue.secondaryValue)))
            
            switch cue.messageType {
            case .note:
                let velocity = max(1, data2)
                let noteOnStatus: UInt8 = 0x90 | channelIndex
                self.sendRawBytes([noteOnStatus, data1, velocity], bus: cue.bus, targetDestID: targetDestID, snapshotDestinations: snapshotDestinations)
                
                // Schedule automatic Note Off after 120ms so receiving software/hardware latches cleanly
                self.queue.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    let noteOffStatus: UInt8 = 0x80 | channelIndex
                    self?.sendRawBytes([noteOffStatus, data1, 0], bus: cue.bus, targetDestID: targetDestID, snapshotDestinations: snapshotDestinations)
                }
                
            case .controlChange:
                let ccStatus: UInt8 = 0xB0 | channelIndex
                self.sendRawBytes([ccStatus, data1, data2], bus: cue.bus, targetDestID: targetDestID, snapshotDestinations: snapshotDestinations)
                
            case .programChange:
                let pcStatus: UInt8 = 0xC0 | channelIndex
                self.sendRawBytes([pcStatus, data1], bus: cue.bus, targetDestID: targetDestID, snapshotDestinations: snapshotDestinations)
            }
        }
    }
    
    internal var onRawBytesSentForTesting: (([UInt8], MIDIBus) -> Void)?

    internal func flushQueueForTesting() {
        queue.sync {}
    }

    private func sendRawBytes(
        _ bytes: [UInt8],
        bus: MIDIBus,
        targetDestID: String,
        snapshotDestinations: [MIDIOutputDestination]
    ) {
        guard !bytes.isEmpty else { return }
        onRawBytesSentForTesting?(bytes, bus)
        var packetList = MIDIPacketList()
        let packet = MIDIPacketListInit(&packetList)
        _ = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, packet, 0, bytes.count, bytes)
        
        let sendToVirtual = (targetDestID == Self.allOutputsID || targetDestID == Self.virtualOnlyID)
        if sendToVirtual {
            if masterVirtualSource != 0 {
                MIDIReceived(masterVirtualSource, &packetList)
            }
            if let busEndpoint = busVirtualSources[bus], busEndpoint != 0 {
                MIDIReceived(busEndpoint, &packetList)
            }
        }
        
        guard outputPort != 0 else { return }
        
        if targetDestID == Self.allOutputsID {
            for dest in snapshotDestinations where !dest.isVirtual && dest.endpointRef != 0 {
                MIDISend(outputPort, dest.endpointRef, &packetList)
            }
        } else if targetDestID != Self.virtualOnlyID {
            if let matched = snapshotDestinations.first(where: { $0.id == targetDestID }), matched.endpointRef != 0 {
                MIDISend(outputPort, matched.endpointRef, &packetList)
            }
        }
    }
    
    // MARK: - MIDI Beat Clock (24 PPQN)
    
    /// Individual MIDI destinations eligible for multi-select MIDI Clock output (Virtual Out + external hardware/software ports)
    public var clockSelectableDestinations: [MIDIOutputDestination] {
        availableDestinations.filter { $0.id != Self.allOutputsID }
    }
    
    public func toggleMIDIClockDestination(_ id: String) {
        if midiClockDestinationIDs.contains(id) {
            midiClockDestinationIDs.remove(id)
        } else {
            midiClockDestinationIDs.insert(id)
        }
    }
    
    public func selectAllMIDIClockDestinations() {
        midiClockDestinationIDs = Set(clockSelectableDestinations.map { $0.id })
    }
    
    public func clearMIDIClockDestinations() {
        midiClockDestinationIDs.removeAll()
    }

    /// Returns the effective MIDI Clock / Tap Tempo configuration for a given destination ID.
    public func clockConfig(for destinationID: String) -> MIDIClockDeviceConfig {
        if let existing = midiClockDeviceConfigs[destinationID] {
            return existing.clamped()
        }
        return MIDIClockDeviceConfig(
            mode: midiClockMode,
            channel: tapTempoChannel,
            ccNumber: tapTempoCCNumber,
            burstCount: tapTempoBurstCount
        )
    }

    /// Saves per-destination MIDI Clock / Tap Tempo configuration.
    public func setClockConfig(_ config: MIDIClockDeviceConfig, for destinationID: String) {
        midiClockDeviceConfigs[destinationID] = config.clamped()
    }
    
    /// Starts (or restarts) 24 PPQN MIDI Clock transmission with `0xFA` (Start) or `0xFB` (Continue).
    public func startMIDIClock(bpm: Double, isResume: Bool) {
        guard isMIDIClockEnabled else { return }
        let clampedBPM = max(20.0, min(300.0, bpm))
        let targetIDs = midiClockDestinationIDs
        let endpoints = availableDestinations
        updateClockSyncCache(isRunning: true, bpm: clampedBPM)

        clockQueue.async { [weak self] in
            self?.startMIDIClockLocked(
                bpm: clampedBPM,
                isResume: isResume,
                targetIDs: targetIDs,
                endpoints: endpoints
            )
        }
    }

    private func startMIDIClockLocked(
        bpm: Double,
        isResume: Bool,
        targetIDs: Set<String>,
        endpoints: [MIDIOutputDestination]
    ) {
        self.clockTargetIDs = targetIDs
        self.clockEndpointsCache = endpoints
        self.clockBPM = bpm
        self.isClockRunning = true

        let beatTargets = self.activeBeatClockTargetIDsLocked()
        let wantsBeatClock = self.hasBeatClockConsumersLocked()
        let wantsTapTempo = self.hasTapTempoConsumersLocked()

        if wantsBeatClock {
            self.startBeatClockTimerLocked(
                bpm: bpm,
                isResume: isResume,
                targetIDs: beatTargets
            )
        } else {
            self.clockTimer?.cancel()
            self.clockTimer = nil
        }

        if wantsTapTempo {
            let tapTargets = self.activeTapTempoTargetIDsLocked()
            let shouldBurst = !isResume
                || self.lastCompletedOrActiveTapBPM == nil
                || abs(bpm - (self.lastCompletedOrActiveTapBPM ?? -1.0)) >= 0.05
            if shouldBurst {
                self.startTapTempoBurstLocked(
                    bpm: bpm,
                    targetIDs: tapTargets.isEmpty ? nil : tapTargets,
                    now: mach_absolute_time()
                )
            } else {
                self.lastTapTargetBPM = bpm
            }
        } else {
            self.tapBurstTimer?.cancel()
            self.tapBurstTimer = nil
            self.tapDebounceWorkItem?.cancel()
            self.tapDebounceWorkItem = nil
            self.activeTapBursts.removeAll()
        }
    }

    private func startBeatClockTimerLocked(
        bpm: Double,
        isResume: Bool,
        targetIDs: Set<String>
    ) {
        self.clockTimer?.cancel()
        self.clockTimer = nil

        if !targetIDs.isEmpty {
            self.flushHardwareDestinationsLocked(ids: targetIDs)
        }

        let now = mach_absolute_time()
        // Separate 0xFA/0xFB transport byte by 2.0 ms from Tick 0 so USB/BLE MIDI receivers don't coalesce them
        let startMsgTime = now &+ self.nanosToHostTicks(3_000_000.0)
        let firstPulseTime = now &+ self.nanosToHostTicks(5_000_000.0)
        self.anchorHostTime = firstPulseTime
        self.pulseIndex = 0
        self.virtualNextPulseIndex = 0
        self.lastScheduledPulseHostTime = 0
        self.lastTempoUpdateHostTime = 0

        // 0xFB = Continue, 0xFA = Start
        self.sendSingleClockByteLocked(isResume ? 0xFB : 0xFA, timestamp: startMsgTime, targetIDs: targetIDs)
        self.scheduleUpcomingClockPulsesLocked(now: now)

        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: self.clockQueue)
        timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self = self, self.isClockRunning else { return }
            self.scheduleUpcomingClockPulsesLocked(now: mach_absolute_time())
        }
        self.clockTimer = timer
        timer.resume()
    }
    
    /// Dynamically updates the MIDI Clock tempo without interrupting pulse phase.
    public func updateMIDIClockTempo(_ bpm: Double) {
        let clampedBPM = max(20.0, min(300.0, bpm))
        updateClockSyncCache(isRunning: true, bpm: clampedBPM)
        clockQueue.async { [weak self] in
            self?.updateMIDIClockTempoLocked(clampedBPM, now: mach_absolute_time())
        }
    }

    private func updateMIDIClockTempoLocked(_ clampedBPM: Double, now: UInt64) {
        let wantsBeatClock = hasBeatClockConsumersLocked()
        let wantsTapTempo = hasTapTempoConsumersLocked()

        guard abs(clampedBPM - clockBPM) >= 0.0005 else { return }
        guard isClockRunning else {
            clockBPM = clampedBPM
            return
        }

        let previousBPM = clockBPM

        if wantsBeatClock {
            let rampThresholdTicks = nanosToHostTicks(200_000_000.0)
            let isRamp = (lastTempoUpdateHostTime != 0 && now &- lastTempoUpdateHostTime < rampThresholdTicks)
            lastTempoUpdateHostTime = now

            if !isRamp {
                // Step tempo change: flush queued future hardware packets ONLY for Beat Clock destinations
                let beatTargets = activeBeatClockTargetIDsLocked()
                if !beatTargets.isEmpty {
                    flushHardwareDestinationsLocked(ids: beatTargets)
                }
                var lastPassedTime = now
                if lastScheduledPulseHostTime > 0 && pulseIndex > 0 {
                    var idx = pulseIndex - 1
                    while true {
                        let ts = pulseTimestamp(anchor: anchorHostTime, index: idx, bpm: previousBPM)
                        if ts <= now {
                            lastPassedTime = ts
                            break
                        }
                        if idx == 0 {
                            lastPassedTime = now
                            break
                        }
                        idx -= 1
                    }
                }
                anchorHostTime = lastPassedTime
                pulseIndex = (lastPassedTime < now) ? 1 : 0
                virtualNextPulseIndex = pulseIndex
                lastScheduledPulseHostTime = (pulseIndex > 0) ? lastPassedTime : 0
                clockBPM = clampedBPM
                scheduleUpcomingClockPulsesLocked(now: now)
            } else {
                // Continuous tempo ramp: avoid MIDIFlushOutput jitter and re-anchor after the last scheduled pulse
                if lastScheduledPulseHostTime > now {
                    anchorHostTime = lastScheduledPulseHostTime
                    pulseIndex = 1
                    virtualNextPulseIndex = 1
                } else {
                    anchorHostTime = now
                    pulseIndex = 0
                    virtualNextPulseIndex = 0
                }
                clockBPM = clampedBPM
            }
        } else {
            clockBPM = clampedBPM
        }

        if wantsTapTempo && abs(clampedBPM - lastTapTargetBPM) >= 0.05 {
            lastTapTargetBPM = clampedBPM
            let tapTargets = activeTapTempoTargetIDsLocked()
            if !tapTargets.isEmpty {
                flushHardwareDestinationsLocked(ids: tapTargets)
            }
            for id in tapTargets {
                activeTapBursts.removeValue(forKey: id)
            }
            if tapTargets.isEmpty {
                activeTapBursts.removeValue(forKey: Self.defaultTapFallbackKey)
            }
            if activeTapBursts.isEmpty {
                tapBurstTimer?.cancel()
                tapBurstTimer = nil
            }
            tapDebounceWorkItem?.cancel()
            tapDebounceWorkItem = nil

            let targetBPM = clampedBPM
            let workItem = DispatchWorkItem { [weak self] in
                guard let self = self, self.isClockRunning, self.hasTapTempoConsumersLocked() else { return }
                let currentTapTargets = self.activeTapTempoTargetIDsLocked()
                self.startTapTempoBurstLocked(
                    bpm: targetBPM,
                    targetIDs: currentTapTargets.isEmpty ? nil : currentTapTargets,
                    now: mach_absolute_time()
                )
            }
            tapDebounceWorkItem = workItem
            clockQueue.asyncAfter(deadline: .now() + .milliseconds(120), execute: workItem)
        }
    }

    public func currentMIDIClockStatusForTesting() -> (isRunning: Bool, bpm: Double) {
        clockQueue.sync { (isClockRunning, clockBPM) }
    }

    public func flushClockQueueForTesting() {
        clockQueue.sync {}
    }
    
    /// Stops MIDI Clock transmission and sends `0xFC` (Stop) to active Beat Clock destinations.
    public func stopMIDIClock() {
        updateClockSyncCache(isRunning: false, bpm: -1.0)
        clockQueue.async { [weak self] in
            guard let self = self else { return }
            let wasRunning = self.isClockRunning
            self.isClockRunning = false
            self.clockTimer?.cancel()
            self.clockTimer = nil
            self.tapDebounceWorkItem?.cancel()
            self.tapDebounceWorkItem = nil

            let activeBurstIDs = Set(self.activeTapBursts.keys.filter { $0 != Self.defaultTapFallbackKey })
            self.tapBurstTimer?.cancel()
            self.tapBurstTimer = nil
            self.activeTapBursts.removeAll()
            if !activeBurstIDs.isEmpty {
                self.flushHardwareDestinationsLocked(ids: activeBurstIDs)
            }

            if wasRunning && self.hasBeatClockConsumersLocked() {
                let beatTargets = self.activeBeatClockTargetIDsLocked()
                if !beatTargets.isEmpty {
                    self.flushHardwareDestinationsLocked(ids: beatTargets)
                }
                self.sendSingleClockByteLocked(0xFC, timestamp: mach_absolute_time(), targetIDs: beatTargets)
            }
        }
    }

    /// Manually triggers a Tap Tempo CC burst at the given BPM (works even when transport is stopped).
    /// Pass `destinationID` to burst a single device with its own config, or `nil` for all active Tap Tempo devices.
    public func sendManualTapTempoBurst(bpm: Double, for destinationID: String? = nil) {
        let clampedBPM = max(20.0, min(300.0, bpm))
        let targetIDs = midiClockDestinationIDs
        let endpoints = availableDestinations
        clockQueue.async { [weak self] in
            guard let self = self else { return }
            self.clockTargetIDs = targetIDs
            self.clockEndpointsCache = endpoints
            if let destinationID {
                self.startTapTempoBurstLocked(
                    bpm: clampedBPM,
                    targetIDs: [destinationID],
                    now: mach_absolute_time()
                )
            } else {
                let tapTargets = self.activeTapTempoTargetIDsLocked()
                self.startTapTempoBurstLocked(
                    bpm: clampedBPM,
                    targetIDs: tapTargets.isEmpty ? nil : tapTargets,
                    now: mach_absolute_time()
                )
            }
        }
    }

    private func switchClockModeLocked(to newMode: MIDIClockMode) {
        guard clockMode != newMode else { return }
        let oldMode = clockMode
        clockMode = newMode

        // Update any selected destinations that did not have an explicit per-device override
        let inheritedIDs = clockTargetIDs.filter { clockDeviceConfigs[$0] == nil }

        guard isClockRunning else {
            if !hasTapTempoConsumersLocked() {
                tapBurstTimer?.cancel()
                tapBurstTimer = nil
                tapDebounceWorkItem?.cancel()
                tapDebounceWorkItem = nil
                activeTapBursts.removeAll()
                lastCompletedOrActiveTapBPM = nil
            }
            if !hasBeatClockConsumersLocked() {
                clockTimer?.cancel()
                clockTimer = nil
            }
            return
        }

        if oldMode == .beatClock && newMode == .tapTempoCC {
            let stopTargets = clockTargetIDs.isEmpty ? Set<String>() : inheritedIDs
            if !stopTargets.isEmpty || clockTargetIDs.isEmpty {
                if !stopTargets.isEmpty {
                    flushHardwareDestinationsLocked(ids: stopTargets)
                }
                sendSingleClockByteLocked(0xFC, timestamp: mach_absolute_time(), targetIDs: stopTargets)
            }
            if !hasBeatClockConsumersLocked() {
                clockTimer?.cancel()
                clockTimer = nil
            }
            startTapTempoBurstLocked(
                bpm: clockBPM,
                targetIDs: stopTargets.isEmpty ? nil : stopTargets,
                now: mach_absolute_time()
            )
        } else if oldMode == .tapTempoCC && newMode == .beatClock {
            for id in inheritedIDs {
                activeTapBursts.removeValue(forKey: id)
            }
            activeTapBursts.removeValue(forKey: Self.defaultTapFallbackKey)
            if activeTapBursts.isEmpty {
                tapBurstTimer?.cancel()
                tapBurstTimer = nil
            }
            tapDebounceWorkItem?.cancel()
            tapDebounceWorkItem = nil
            lastCompletedOrActiveTapBPM = nil
            if clockTimer == nil {
                startBeatClockTimerLocked(
                    bpm: clockBPM,
                    isResume: true,
                    targetIDs: activeBeatClockTargetIDsLocked()
                )
            } else if !inheritedIDs.isEmpty {
                sendSingleClockByteLocked(0xFB, timestamp: mach_absolute_time(), targetIDs: inheritedIDs)
            }
        }
    }

    private func updateMIDIClockDestinationsLocked(to newTargetIDs: Set<String>) {
        let removed = clockTargetIDs.subtracting(newTargetIDs)
        clockTargetIDs = newTargetIDs
        guard isClockRunning else { return }

        if !removed.isEmpty {
            let removedBeat = removed.filter { effectiveClockConfigLocked(for: $0).mode == .beatClock }
            if !removedBeat.isEmpty {
                flushHardwareDestinationsLocked(ids: removedBeat)
                sendSingleClockByteLocked(0xFC, timestamp: mach_absolute_time(), targetIDs: removedBeat)
            }
            for id in removed {
                activeTapBursts.removeValue(forKey: id)
            }
            if activeTapBursts.isEmpty {
                tapBurstTimer?.cancel()
                tapBurstTimer = nil
            }
            if !hasBeatClockConsumersLocked() {
                clockTimer?.cancel()
                clockTimer = nil
            }
        }
    }

    private func updateClockDeviceConfigsLocked(to newConfigs: [String: MIDIClockDeviceConfig]) {
        let oldConfigs = clockDeviceConfigs
        clockDeviceConfigs = newConfigs
        guard isClockRunning else { return }

        var flippedToTap: Set<String> = []
        var flippedToClock: Set<String> = []

        for id in clockTargetIDs {
            let oldMode = (oldConfigs[id]?.mode) ?? clockMode
            let newMode = (newConfigs[id]?.mode) ?? clockMode
            if oldMode != newMode {
                if newMode == .tapTempoCC {
                    flippedToTap.insert(id)
                } else {
                    flippedToClock.insert(id)
                }
            }
        }

        if !flippedToTap.isEmpty {
            flushHardwareDestinationsLocked(ids: flippedToTap)
            sendSingleClockByteLocked(0xFC, timestamp: mach_absolute_time(), targetIDs: flippedToTap)
            if !hasBeatClockConsumersLocked() {
                clockTimer?.cancel()
                clockTimer = nil
            }
            startTapTempoBurstLocked(bpm: clockBPM, targetIDs: flippedToTap, now: mach_absolute_time())
        }

        if !flippedToClock.isEmpty {
            for id in flippedToClock {
                activeTapBursts.removeValue(forKey: id)
            }
            flushHardwareDestinationsLocked(ids: flippedToClock)
            if activeTapBursts.isEmpty {
                tapBurstTimer?.cancel()
                tapBurstTimer = nil
            }
            if clockTimer == nil {
                startBeatClockTimerLocked(
                    bpm: clockBPM,
                    isResume: true,
                    targetIDs: activeBeatClockTargetIDsLocked()
                )
            } else {
                sendSingleClockByteLocked(0xFB, timestamp: mach_absolute_time(), targetIDs: flippedToClock)
            }
        }
    }
    
    /// Keeps MIDI Clock running/stopped and tempo-synced during playback ticks (debounced for zero-overhead no-ops).
    public func syncMIDIClockPlayback(isPlayingAndUnmuted: Bool, bpm: Double, isResume: Bool = true) {
        let shouldRun = isPlayingAndUnmuted && isMIDIClockEnabled
        let clampedBPM = max(20.0, min(300.0, bpm))

        syncStateLock.lock()
        let alreadySynced = syncCacheValid
            && (lastSyncedRunning == shouldRun)
            && (!shouldRun || abs(clampedBPM - lastSyncedBPM) < 0.0005)
        if alreadySynced {
            syncStateLock.unlock()
            return
        }
        syncCacheValid = true
        lastSyncedRunning = shouldRun
        lastSyncedBPM = shouldRun ? clampedBPM : -1.0
        syncStateLock.unlock()

        guard shouldRun else {
            stopMIDIClock()
            return
        }

        let targetIDs = midiClockDestinationIDs
        let endpoints = availableDestinations
        clockQueue.async { [weak self] in
            guard let self = self else { return }
            if self.isClockRunning {
                self.clockTargetIDs = targetIDs
                self.clockEndpointsCache = endpoints
                self.updateMIDIClockTempoLocked(clampedBPM, now: mach_absolute_time())
            } else {
                self.startMIDIClockLocked(
                    bpm: clampedBPM,
                    isResume: isResume,
                    targetIDs: targetIDs,
                    endpoints: endpoints
                )
            }
        }
    }

    private func invalidateClockSyncCache() {
        syncStateLock.lock()
        syncCacheValid = false
        syncStateLock.unlock()
    }

    private func updateClockSyncCache(isRunning: Bool, bpm: Double) {
        syncStateLock.lock()
        syncCacheValid = true
        lastSyncedRunning = isRunning
        lastSyncedBPM = isRunning ? bpm : -1.0
        syncStateLock.unlock()
    }

    func exactHostTicksPerPulse(bpm: Double) -> Double {
        let pulseNanos = (60.0 / (max(20.0, bpm) * 24.0)) * 1_000_000_000.0
        guard timebaseInfo.numer > 0 else { return max(1.0, pulseNanos) }
        return max(1.0, pulseNanos * Double(timebaseInfo.denom) / Double(timebaseInfo.numer))
    }

    func pulseTimestamp(anchor: UInt64, index: UInt64, bpm: Double) -> UInt64 {
        let offset = (Double(index) * exactHostTicksPerPulse(bpm: bpm)).rounded()
        return anchor &+ UInt64(max(0.0, offset))
    }

    func exactHostTicksPerBeat(bpm: Double) -> Double {
        let beatNanos = (60.0 / max(20.0, bpm)) * 1_000_000_000.0
        guard timebaseInfo.numer > 0 else { return max(1.0, beatNanos) }
        return max(1.0, beatNanos * Double(timebaseInfo.denom) / Double(timebaseInfo.numer))
    }

    func tapTimestamp(anchor: UInt64, index: Int, bpm: Double) -> UInt64 {
        let offset = (Double(max(0, index)) * exactHostTicksPerBeat(bpm: bpm)).rounded()
        return anchor &+ UInt64(max(0.0, offset))
    }

    private static let defaultTapFallbackKey = "__default__"

    private func effectiveClockConfigLocked(for destinationID: String) -> MIDIClockDeviceConfig {
        if let existing = clockDeviceConfigs[destinationID] {
            return existing.clamped()
        }
        return MIDIClockDeviceConfig(
            mode: clockMode,
            channel: clockTapChannel,
            ccNumber: clockTapCCNumber,
            burstCount: clockTapBurstCount
        )
    }

    private func activeBeatClockTargetIDsLocked() -> Set<String> {
        Set(clockTargetIDs.filter { effectiveClockConfigLocked(for: $0).mode == .beatClock })
    }

    private func activeTapTempoTargetIDsLocked() -> Set<String> {
        Set(clockTargetIDs.filter { effectiveClockConfigLocked(for: $0).mode == .tapTempoCC })
    }

    private func hasBeatClockConsumersLocked() -> Bool {
        !activeBeatClockTargetIDsLocked().isEmpty || (clockTargetIDs.isEmpty && clockMode == .beatClock)
    }

    private func hasTapTempoConsumersLocked() -> Bool {
        !activeTapTempoTargetIDsLocked().isEmpty || (clockTargetIDs.isEmpty && clockMode == .tapTempoCC)
    }

    private func startTapTempoBurstLocked(bpm: Double, targetIDs: Set<String>?, now: UInt64) {
        tapDebounceWorkItem?.cancel()
        tapDebounceWorkItem = nil

        let anchor = now &+ nanosToHostTicks(5_000_000.0)
        lastCompletedOrActiveTapBPM = bpm
        lastTapTargetBPM = bpm

        if let targetIDs, !targetIDs.isEmpty {
            flushHardwareDestinationsLocked(ids: targetIDs)
            for id in targetIDs {
                let cfg = effectiveClockConfigLocked(for: id)
                activeTapBursts[id] = ActiveTapBurstState(
                    destinationID: id,
                    config: cfg,
                    anchorHostTime: anchor,
                    bpm: bpm
                )
            }
        } else {
            // Fallback when no destination IDs are selected (e.g. unit test hook)
            let cfg = MIDIClockDeviceConfig(
                mode: .tapTempoCC,
                channel: clockTapChannel,
                ccNumber: clockTapCCNumber,
                burstCount: clockTapBurstCount
            )
            activeTapBursts[Self.defaultTapFallbackKey] = ActiveTapBurstState(
                destinationID: Self.defaultTapFallbackKey,
                config: cfg,
                anchorHostTime: anchor,
                bpm: bpm
            )
        }

        scheduleUpcomingTapPulsesLocked(now: now)

        guard !activeTapBursts.isEmpty else {
            tapBurstTimer?.cancel()
            tapBurstTimer = nil
            return
        }

        if tapBurstTimer == nil {
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: self.clockQueue)
            timer.schedule(deadline: .now() + .milliseconds(15), repeating: .milliseconds(15), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in
                self?.scheduleUpcomingTapPulsesLocked(now: mach_absolute_time())
            }
            tapBurstTimer = timer
            timer.resume()
        }
    }

    private func scheduleUpcomingTapPulsesLocked(now: UInt64) {
        let hwHorizon = now &+ nanosToHostTicks(25_000_000.0)
        let virtualHorizon = now &+ nanosToHostTicks(15_000_000.0)
        var finishedKeys: [String] = []

        for key in activeTapBursts.keys.sorted() {
            guard var state = activeTapBursts[key] else { continue }
            let statusByte: UInt8 = 0xB0 | UInt8((state.config.channel - 1) & 0x0F)
            let ccByte: UInt8 = UInt8(state.config.ccNumber & 0x7F)
            let tapBytes: [UInt8] = [statusByte, ccByte, 127]
            let targetCount = max(2, min(8, state.config.burstCount))

            var batch: [(bytes: [UInt8], timestamp: MIDITimeStamp)] = []
            while state.nextHardwareIndex < targetCount {
                let ts = tapTimestamp(anchor: state.anchorHostTime, index: state.nextHardwareIndex, bpm: state.bpm)
                if ts > hwHorizon { break }
                batch.append((tapBytes, ts))
                state.nextHardwareIndex += 1
            }

            if !batch.isEmpty {
                onClockPacketsScheduledForTesting?(batch)
                if key != Self.defaultTapFallbackKey {
                    sendClockPulseBatchToHardwareLocked(batch, targetIDs: [state.destinationID])
                }
            }

            let wantsVirtual = (state.destinationID == Self.virtualOnlyID) && masterVirtualSource != 0
            if wantsVirtual {
                while state.nextVirtualIndex < targetCount {
                    let vTs = tapTimestamp(anchor: state.anchorHostTime, index: state.nextVirtualIndex, bpm: state.bpm)
                    if vTs > virtualHorizon { break }
                    var vPacketList = MIDIPacketList()
                    let pkt = MIDIPacketListInit(&vPacketList)
                    _ = MIDIPacketListAdd(&vPacketList, MemoryLayout<MIDIPacketList>.size, pkt, vTs, tapBytes.count, tapBytes)
                    MIDIReceived(masterVirtualSource, &vPacketList)
                    state.nextVirtualIndex += 1
                }
            }

            let hardwareDone = state.nextHardwareIndex >= targetCount
            let virtualDone = !wantsVirtual || state.nextVirtualIndex >= targetCount
            if hardwareDone && virtualDone {
                finishedKeys.append(key)
            } else {
                activeTapBursts[key] = state
            }
        }

        for key in finishedKeys {
            activeTapBursts.removeValue(forKey: key)
        }

        if activeTapBursts.isEmpty {
            tapBurstTimer?.cancel()
            tapBurstTimer = nil
        }
    }
    
    private func nanosToHostTicks(_ nanos: Double) -> UInt64 {
        guard timebaseInfo.numer > 0 else { return UInt64(max(1.0, nanos)) }
        let ticks = nanos * Double(timebaseInfo.denom) / Double(timebaseInfo.numer)
        return UInt64(max(1.0, ticks.rounded()))
    }

    private func flushHardwareDestinationsLocked(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        for dest in clockEndpointsCache where !dest.isVirtual && ids.contains(dest.id) && dest.endpointRef != 0 {
            MIDIFlushOutput(dest.endpointRef)
        }
    }
    
    private func scheduleUpcomingClockPulsesLocked(now: UInt64) {
        guard isClockRunning else { return }

        let maxLagTicks = nanosToHostTicks(120_000_000.0)
        let currentNextTs = pulseTimestamp(anchor: anchorHostTime, index: pulseIndex, bpm: clockBPM)
        if now > currentNextTs &+ maxLagTicks {
            // Recover cleanly after system sleep or debugger pause without burst-firing stale pulses
            anchorHostTime = now
            pulseIndex = 0
            virtualNextPulseIndex = 0
            lastScheduledPulseHostTime = 0
        }

        let isRamping = (lastTempoUpdateHostTime != 0 && now &- lastTempoUpdateHostTime < nanosToHostTicks(220_000_000.0))
        let hwLookaheadTicks = nanosToHostTicks(isRamping ? 30_000_000.0 : 95_000_000.0)
        let hwHorizon = now &+ hwLookaheadTicks

        var batch: [(bytes: [UInt8], timestamp: MIDITimeStamp)] = []
        batch.reserveCapacity(16)

        while true {
            let ts = pulseTimestamp(anchor: anchorHostTime, index: pulseIndex, bpm: clockBPM)
            if ts > hwHorizon { break }
            batch.append(([0xF8], ts))
            lastScheduledPulseHostTime = ts
            pulseIndex &+= 1
        }

        let beatTargets = activeBeatClockTargetIDsLocked()

        if !batch.isEmpty {
            onClockPacketsScheduledForTesting?(batch)
            if !beatTargets.isEmpty {
                sendClockPulseBatchToHardwareLocked(batch, targetIDs: beatTargets)
            }
        }

        // Virtual source listeners often ignore future MIDITimeStamp; keep virtual ticks in a tight 20 ms window
        if beatTargets.contains(Self.virtualOnlyID), masterVirtualSource != 0 {
            let virtualHorizon = now &+ nanosToHostTicks(20_000_000.0)
            while virtualNextPulseIndex < pulseIndex {
                let vTs = pulseTimestamp(anchor: anchorHostTime, index: virtualNextPulseIndex, bpm: clockBPM)
                if vTs > virtualHorizon { break }
                var vPacketList = MIDIPacketList()
                let pkt = MIDIPacketListInit(&vPacketList)
                _ = MIDIPacketListAdd(&vPacketList, MemoryLayout<MIDIPacketList>.size, pkt, vTs, 1, [0xF8])
                MIDIReceived(masterVirtualSource, &vPacketList)
                virtualNextPulseIndex &+= 1
            }
        }
    }

    private func sendSingleClockByteLocked(_ byte: UInt8, timestamp: MIDITimeStamp, targetIDs: Set<String>) {
        onClockPacketsScheduledForTesting?([([byte], timestamp)])
        guard !targetIDs.isEmpty else { return }

        var packetList = MIDIPacketList()
        let packet = MIDIPacketListInit(&packetList)
        _ = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, packet, timestamp, 1, [byte])

        if targetIDs.contains(Self.virtualOnlyID), masterVirtualSource != 0 {
            MIDIReceived(masterVirtualSource, &packetList)
        }

        let port = clockOutputPort != 0 ? clockOutputPort : outputPort
        guard port != 0 else { return }
        for dest in clockEndpointsCache where !dest.isVirtual && targetIDs.contains(dest.id) && dest.endpointRef != 0 {
            MIDISend(port, dest.endpointRef, &packetList)
        }
    }

    private func sendClockPulseBatchToHardwareLocked(_ batch: [(bytes: [UInt8], timestamp: MIDITimeStamp)], targetIDs: Set<String>) {
        guard !batch.isEmpty, !targetIDs.isEmpty else { return }
        let port = clockOutputPort != 0 ? clockOutputPort : outputPort
        guard port != 0 else { return }

        let activeHardware = clockEndpointsCache.filter {
            !$0.isVirtual && targetIDs.contains($0.id) && $0.endpointRef != 0
        }
        guard !activeHardware.isEmpty else { return }

        let bufferSize = 2048
        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: bufferSize,
            alignment: MemoryLayout<MIDIPacketList>.alignment
        )
        defer { rawBuffer.deallocate() }
        let packetListPtr = rawBuffer.assumingMemoryBound(to: MIDIPacketList.self)
        var currentPacket = MIDIPacketListInit(packetListPtr)
        var packetsInList = 0

        for item in batch {
            if packetsInList >= 64 {
                for dest in activeHardware {
                    MIDISend(port, dest.endpointRef, packetListPtr)
                }
                currentPacket = MIDIPacketListInit(packetListPtr)
                packetsInList = 0
            }
            currentPacket = MIDIPacketListAdd(
                packetListPtr,
                bufferSize,
                currentPacket,
                item.timestamp,
                item.bytes.count,
                item.bytes
            )
            packetsInList += 1
        }

        if packetsInList > 0 {
            for dest in activeHardware {
                MIDISend(port, dest.endpointRef, packetListPtr)
            }
        }
    }
}
