import Foundation
import CoreMIDI
import Combine
import SwiftUI
import os

private final class RealtimeMIDIInputFilter: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var isLearning = false
    // 96 x 64-bit words = 6,144 bits: words 0..<32 cover Notes (16ch x 128), words 32..<64 cover CCs (16ch x 128), words 64..<96 cover Program Changes (16ch x 128).
    private let bits: UnsafeMutablePointer<UInt64>

    init() {
        bits = UnsafeMutablePointer<UInt64>.allocate(capacity: 96)
        bits.initialize(repeating: 0, count: 96)
    }

    deinit {
        bits.deinitialize(count: 96)
        bits.deallocate()
    }

    func setLearning(_ active: Bool) {
        os_unfair_lock_lock(&lock)
        isLearning = active
        os_unfair_lock_unlock(&lock)
    }

    func rebuild<S: Sequence>(mappings: S) where S.Element == MIDIMappingItem {
        var nextWords = [UInt64](repeating: 0, count: 96)
        for item in mappings {
            guard item.channel >= 1 && item.channel <= 16 && item.noteOrCC >= 0 && item.noteOrCC <= 127 else {
                continue
            }
            let flatIdx = ((item.channel - 1) << 7) | item.noteOrCC
            let baseWord = item.isProgramChange ? 64 : (item.isNote ? 0 : 32)
            let wordIdx = baseWord + (flatIdx >> 6)
            nextWords[wordIdx] |= (UInt64(1) << UInt64(flatIdx & 63))
        }
        os_unfair_lock_lock(&lock)
        for i in 0..<96 {
            bits[i] = nextWords[i]
        }
        os_unfair_lock_unlock(&lock)
    }

    func shouldForward(channel: Int, number: Int, isNote: Bool, isProgramChange: Bool = false) -> Bool {
        guard channel >= 1 && channel <= 16 && number >= 0 && number <= 127 else {
            return false
        }
        let flatIdx = ((channel - 1) << 7) | number
        let baseWord = isProgramChange ? 64 : (isNote ? 0 : 32)
        let wordIdx = baseWord + (flatIdx >> 6)
        let bitMask = UInt64(1) << UInt64(flatIdx & 63)

        os_unfair_lock_lock(&lock)
        let matched = isLearning || ((bits[wordIdx] & bitMask) != 0)
        os_unfair_lock_unlock(&lock)
        return matched
    }
}

/// Represents a single mapped MIDI trigger
public struct MIDIMappingItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var targetId: String
    public var channel: Int // 1..16
    public var noteOrCC: Int // 0..127
    public var isNote: Bool // true for Note On, false for CC/PC
    public var isProgramChange: Bool // true for Program Change (0xC0)

    enum CodingKeys: String, CodingKey {
        case id, targetId, channel, noteOrCC, isNote, isProgramChange
    }

    public init(id: UUID = UUID(), targetId: String, channel: Int, noteOrCC: Int, isNote: Bool, isProgramChange: Bool = false) {
        self.id = id
        self.targetId = targetId
        self.channel = channel
        self.noteOrCC = noteOrCC
        self.isNote = isProgramChange ? false : isNote
        self.isProgramChange = isProgramChange
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.targetId = try container.decode(String.self, forKey: .targetId)
        self.channel = try container.decode(Int.self, forKey: .channel)
        self.noteOrCC = try container.decode(Int.self, forKey: .noteOrCC)
        let decodedPC = try container.decodeIfPresent(Bool.self, forKey: .isProgramChange) ?? false
        let decodedNote = try container.decode(Bool.self, forKey: .isNote)
        self.isProgramChange = decodedPC
        self.isNote = decodedPC ? false : decodedNote
    }

    public var displayString: String {
        if isProgramChange {
            return "\(channel)/PC\(noteOrCC)"
        } else if isNote {
            return "\(channel)/\(Self.noteDisplayName(for: noteOrCC))"
        } else {
            return "\(channel)/CC\(noteOrCC)"
        }
    }
    
    public static func noteDisplayName(for note: Int) -> String {
        let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let clamped = max(0, min(127, note))
        let name = noteNames[clamped % 12]
        let octave = (clamped / 12) - 2
        return "\(name)\(octave)"
    }
}

/// Central manager for MIDI mapping learning, storage, CoreMIDI input listening, and action dispatching
@MainActor
public final class MIDIMappingManager: ObservableObject {
    public static let shared = MIDIMappingManager()
    
    private let userDefaultsKey = "PeanutButter_MIDIMappings_v1"
    
    /// TargetId -> MIDIMappingItem
    @Published public private(set) var mappings: [String: MIDIMappingItem] = [:] {
        didSet {
            Self.inputFilter.rebuild(mappings: mappings.values)
        }
    }

    var suppressPersistenceForTesting: Bool = false
    private nonisolated static let inputFilter = RealtimeMIDIInputFilter()
    
    /// Target currently highlighted in white awaiting MIDI learning
    @Published public var selectedTargetId: String? = nil
    
    /// Target currently pending unassign confirmation
    @Published public var pendingUnassignTarget: (targetId: String, mapping: MIDIMappingItem)? = nil
    
    /// Controls presentation of "Delete All" confirmation alert
    @Published public var isShowingDeleteAllAlert: Bool = false
    
    /// Collision prompt when incoming MIDI note/CC is already assigned to a different control
    @Published public var pendingCollision: (existingTargetId: String, newTargetId: String, mapping: MIDIMappingItem)? = nil
    
    /// Weak reference to MultitrackAudioEngine for executing mapped actions
    public weak var engine: MultitrackAudioEngine?
    
    private var midiClient: MIDIClientRef = 0
    private var protocolPort: MIDIPortRef = 0
    
    private init() {
        loadMappings()
        setupCoreMIDIInput()
    }
    
    deinit {
        if protocolPort != 0 {
            MIDIPortDispose(protocolPort)
        }
        if midiClient != 0 {
            MIDIClientDispose(midiClient)
        }
    }
    
    // MARK: - CoreMIDI Input Listening
    
    private func setupCoreMIDIInput() {
        let clientStatus = MIDIClientCreateWithBlock("PeanutButter MIDI Input Client" as CFString, &midiClient) { notificationPtr in
            let msgID = notificationPtr.pointee.messageID
            if msgID == .msgSetupChanged || msgID == .msgObjectAdded || msgID == .msgObjectRemoved {
                DispatchQueue.main.async {
                    MIDIMappingManager.shared.reconnectAllSources()
                }
            }
        }
        guard clientStatus == noErr else { return }
        
        _ = MIDIInputPortCreateWithProtocol(midiClient, "PeanutButter Protocol Port" as CFString, ._1_0, &protocolPort) { eventListPtr, _ in
            Self.processIncomingEventList(eventListPtr)
        }
        
        reconnectAllSources()
    }
    
    public func reconnectAllSources() {
        let sourceCount = MIDIGetNumberOfSources()
        for i in 0..<sourceCount {
            let src = MIDIGetSource(i)
            var cfName: Unmanaged<CFString>?
            if MIDIObjectGetStringProperty(src, kMIDIPropertyName, &cfName) == noErr,
               let name = cfName?.takeRetainedValue() as String?,
               name.hasPrefix("PeanutButter") {
                continue
            }
            if protocolPort != 0 {
                MIDIPortConnectSource(protocolPort, src, nil)
            }
        }
    }
    
    nonisolated private static func processIncomingEventList(_ eventListPtr: UnsafePointer<MIDIEventList>) {
        let numPackets = Int(eventListPtr.pointee.numPackets)
        guard numPackets > 0 else { return }
        
        let headerOffset = MemoryLayout<MIDIEventList>.offset(of: \.packet)
            ?? (MemoryLayout<MIDIProtocolID>.size + MemoryLayout<UInt32>.size)
        var packetPtr = UnsafeRawPointer(eventListPtr).advanced(by: headerOffset).assumingMemoryBound(to: MIDIEventPacket.self)
        
        for _ in 0..<numPackets {
            let wordCount = min(Int(packetPtr.pointee.wordCount), 64)
            withUnsafePointer(to: packetPtr.pointee.words) { wordsTuplePtr in
                wordsTuplePtr.withMemoryRebound(to: UInt32.self, capacity: max(1, wordCount)) { wordsPtr in
                    for wIdx in 0..<wordCount {
                        let word = wordsPtr[wIdx]
                        let messageType = (word >> 28) & 0x0F
                        if messageType == 0x2 { // MIDI 1.0 Voice Message in UMP
                            let statusByte = UInt8((word >> 16) & 0xFF)
                            let data1 = UInt8((word >> 8) & 0xFF)
                            let data2 = UInt8(word & 0xFF)
                            
                            let cmd = statusByte & 0xF0
                            let channel = Int(statusByte & 0x0F) + 1
                            
                            if cmd == 0x90 { // Note On
                                let note = Int(data1)
                                let velocity = Int(data2)
                                if velocity > 0 && Self.inputFilter.shouldForward(channel: channel, number: note, isNote: true) {
                                    DispatchQueue.main.async {
                                        MIDIMappingManager.shared.handleIncomingMIDI(channel: channel, number: note, isNote: true, value: velocity)
                                    }
                                }
                            } else if cmd == 0xB0 { // CC
                                let cc = Int(data1)
                                let val = Int(data2)
                                if Self.inputFilter.shouldForward(channel: channel, number: cc, isNote: false, isProgramChange: false) {
                                    DispatchQueue.main.async {
                                        MIDIMappingManager.shared.handleIncomingMIDI(channel: channel, number: cc, isNote: false, isProgramChange: false, value: val)
                                    }
                                }
                            } else if cmd == 0xC0 { // Program Change
                                let pc = Int(data1)
                                if Self.inputFilter.shouldForward(channel: channel, number: pc, isNote: false, isProgramChange: true) {
                                    DispatchQueue.main.async {
                                        MIDIMappingManager.shared.handleIncomingMIDI(channel: channel, number: pc, isNote: false, isProgramChange: true, value: 127)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            packetPtr = UnsafePointer(MIDIEventPacketNext(packetPtr))
        }
    }
    
    // MARK: - MIDI Message Handling & Learning
    
    public func handleIncomingMIDI(channel: Int, number: Int, isNote: Bool, isProgramChange: Bool = false, value: Int) {
        guard let eng = engine else { return }
        let normalizedIsNote = isProgramChange ? false : isNote
        
        if eng.isEditMIDIMappingMode {
            // In MIDI Mapping mode: learn or unassign across Note On, CC (press >= 64), or Program Change
            if !normalizedIsNote && !isProgramChange && value < 64 {
                return
            }
            guard let targetId = selectedTargetId else { return }
            
            if let existing = mappings[targetId],
               existing.channel == channel && existing.noteOrCC == number && existing.isNote == normalizedIsNote && existing.isProgramChange == isProgramChange {
                // Sent the same MIDI value as already mapped: trigger unassign confirmation
                pendingUnassignTarget = (targetId: targetId, mapping: existing)
            } else if let conflict = mappings.first(where: { $0.key != targetId && $0.value.channel == channel && $0.value.noteOrCC == number && $0.value.isNote == normalizedIsNote && $0.value.isProgramChange == isProgramChange }) {
                let item = MIDIMappingItem(targetId: targetId, channel: channel, noteOrCC: number, isNote: normalizedIsNote, isProgramChange: isProgramChange)
                pendingCollision = (existingTargetId: conflict.key, newTargetId: targetId, mapping: item)
            } else {
                // Assign new mapping
                let item = MIDIMappingItem(targetId: targetId, channel: channel, noteOrCC: number, isNote: normalizedIsNote, isProgramChange: isProgramChange)
                mappings[targetId] = item
                selectedTargetId = nil
                saveMappings()
            }
        } else {
            // Live performance mode: trigger mapped functionality
            if let match = mappings.values.first(where: { $0.channel == channel && $0.noteOrCC == number && $0.isNote == normalizedIsNote && $0.isProgramChange == isProgramChange }) {
                let isContinuousFader = (match.targetId == "master_fader" || match.targetId.hasPrefix("track_fader_"))
                if !match.isNote && !match.isProgramChange && !isContinuousFader && value < 64 {
                    return
                }
                executeAction(for: match.targetId, value: value)
            }
        }
    }
    
    // MARK: - Actions
    
    public func selectTarget(_ targetId: String) {
        if selectedTargetId == targetId {
            selectedTargetId = nil
        } else {
            selectedTargetId = targetId
        }
    }
    
    public func mapping(for targetId: String) -> MIDIMappingItem? {
        return mappings[targetId]
    }
    
    public func removeMapping(for targetId: String) {
        mappings.removeValue(forKey: targetId)
        pendingUnassignTarget = nil
        saveMappings()
    }
    
    public func removeAllMappings() {
        mappings.removeAll()
        selectedTargetId = nil
        pendingUnassignTarget = nil
        pendingCollision = nil
        saveMappings()
    }
    
    public func confirmReassignCollision() {
        guard let collision = pendingCollision else { return }
        mappings.removeValue(forKey: collision.existingTargetId)
        mappings[collision.newTargetId] = collision.mapping
        selectedTargetId = nil
        pendingCollision = nil
        saveMappings()
    }
    
    public func cancelCollision() {
        pendingCollision = nil
    }
    
    public func executeAction(for targetId: String, value: Int) {
        guard let eng = engine else { return }
        
        switch targetId {
        case "play_pause":
            eng.togglePlayPause()
        case "fade_out":
            eng.toggleFade()
        case "restart_song":
            eng.returnToZero()
        case "prev_song":
            if eng.currentSongIndex > 0 {
                eng.selectSongInSetlist(at: eng.currentSongIndex - 1)
            }
        case "next_song":
            if eng.currentSongIndex + 1 < eng.currentSetlist.songs.count {
                eng.selectSongInSetlist(at: eng.currentSongIndex + 1)
            }
        case "prev_section":
            eng.navigatePreviousSection()
        case "next_section":
            eng.navigateNextSection()
        case "select_action":
            eng.triggerSelectAction()
        case "stop_cue":
            eng.triggerSelectAction()
        case "tap_tempo":
            eng.tapTempo()
        case "toggle_pad":
            eng.togglePadPlayer()
        case "mute_midi":
            eng.isMIDIMuted.toggle()
        case "toggle_single_loop":
            eng.toggleSingleLoop()
        case "toggle_infinite_loop":
            eng.toggleInfiniteLoop()
        case "transition":
            eng.cycleTransition()
        case "buses_button":
            eng.mixerMode = (eng.mixerMode == .busses ? .tracks : .busses)
        case "pad_player_button":
            eng.mixerMode = (eng.mixerMode == .padPlayer ? .tracks : .padPlayer)
        case "master_fader":
            eng.setMasterVolumeContinuous(Float(value) / 127.0)
        default:
            if targetId.hasPrefix("song_card_") {
                let indexStr = targetId.replacingOccurrences(of: "song_card_", with: "")
                if let idx = Int(indexStr), idx >= 0, idx < eng.currentSetlist.songs.count {
                    if idx == eng.currentSongIndex {
                        if eng.playbackState != .playing {
                            eng.returnToZero()
                        }
                    } else {
                        eng.selectSongInSetlist(at: idx)
                    }
                }
            } else if targetId.hasPrefix("track_fader_") {
                let idStr = targetId.replacingOccurrences(of: "track_fader_", with: "")
                if let uuid = UUID(uuidString: idStr), let track = eng.tracks.first(where: { $0.id == uuid }) {
                    track.volume = Float(value) / 127.0
                    eng.updateMatrix()
                }
            } else if targetId.hasPrefix("track_solo_") {
                let idStr = targetId.replacingOccurrences(of: "track_solo_", with: "")
                if let uuid = UUID(uuidString: idStr), let track = eng.tracks.first(where: { $0.id == uuid }) {
                    track.isSoloed.toggle()
                    eng.updateMatrix()
                }
            } else if targetId.hasPrefix("track_mute_") {
                let idStr = targetId.replacingOccurrences(of: "track_mute_", with: "")
                if let uuid = UUID(uuidString: idStr), let track = eng.tracks.first(where: { $0.id == uuid }) {
                    track.isMuted.toggle()
                    eng.updateMatrix()
                }
            }
        }
    }
    
    // MARK: - Persistence
    
    private var mappingsFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("PeanutButter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("MIDIMappings.json")
    }
    
    public func setLearningModeActive(_ active: Bool) {
        Self.inputFilter.setLearning(active)
    }

    nonisolated static func shouldForwardForTesting(channel: Int, number: Int, isNote: Bool, isProgramChange: Bool = false) -> Bool {
        inputFilter.shouldForward(channel: channel, number: number, isNote: isNote, isProgramChange: isProgramChange)
    }

    func setMappingsInMemoryForTesting(_ newMappings: [String: MIDIMappingItem]) {
        suppressPersistenceForTesting = true
        defer { suppressPersistenceForTesting = false }
        mappings = newMappings
    }

    private func saveMappings() {
        guard !suppressPersistenceForTesting else { return }
        if let data = try? JSONEncoder().encode(Array(mappings.values)) {
            UserDefaults.standard.set(data, forKey: userDefaultsKey)
            UserDefaults.standard.synchronize()
            try? data.write(to: mappingsFileURL, options: .atomic)
        }
    }
    
    private func loadMappings() {
        if let fileData = try? Data(contentsOf: mappingsFileURL),
           let list = try? JSONDecoder().decode([MIDIMappingItem].self, from: fileData) {
            var map: [String: MIDIMappingItem] = [:]
            for item in list {
                map[item.targetId] = item
            }
            self.mappings = map
            return
        }
        
        guard let data = UserDefaults.standard.data(forKey: userDefaultsKey),
              let list = try? JSONDecoder().decode([MIDIMappingItem].self, from: data) else { return }
        var map: [String: MIDIMappingItem] = [:]
        for item in list {
            map[item.targetId] = item
        }
        self.mappings = map
        try? data.write(to: mappingsFileURL, options: .atomic)
    }
}
