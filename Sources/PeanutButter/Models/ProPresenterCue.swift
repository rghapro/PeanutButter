import Foundation

// MARK: - ProPresenter 7+ API Data Models

public enum ProPresenterClearLayer: String, CaseIterable, Identifiable, Codable, Sendable {
    case slide
    case media
    case audio
    case props
    case messages
    case announcements
    case videoInput = "video_input"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .slide: return "Slide"
        case .media: return "Media"
        case .audio: return "Audio"
        case .props: return "Props"
        case .messages: return "Messages"
        case .announcements: return "Announcements"
        case .videoInput: return "Video Input"
        }
    }
}

public enum ProPresenterSongStartMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case focusOnly
    case triggerFirstSlide

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .focusOnly: return "Focus Presentation Only"
        case .triggerFirstSlide: return "Trigger Slide 1 on Song Start"
        }
    }
}

public struct ProPresenterSongTarget: Hashable, Sendable, Codable {
    public var libraryName: String?
    public var playlistUUID: String?
    public var playlistName: String?
    public var playlistItemUUID: String?
    public var playlistItemIndex: Int?
    public var presentationUUID: String?
    public var presentationName: String?
    public var arrangementName: String?
    public var triggerMode: ProPresenterSongStartMode
    public var songStartLookId: String?
    public var songStartLookName: String?
    public var songStartMacroId: String?
    public var songStartMacroName: String?

    public init(
        libraryName: String? = nil,
        playlistUUID: String? = nil,
        playlistName: String? = nil,
        playlistItemUUID: String? = nil,
        playlistItemIndex: Int? = nil,
        presentationUUID: String? = nil,
        presentationName: String? = nil,
        arrangementName: String? = nil,
        triggerMode: ProPresenterSongStartMode = .focusOnly,
        songStartLookId: String? = nil,
        songStartLookName: String? = nil,
        songStartMacroId: String? = nil,
        songStartMacroName: String? = nil
    ) {
        self.libraryName = libraryName
        self.playlistUUID = playlistUUID
        self.playlistName = playlistName
        self.playlistItemUUID = playlistItemUUID
        self.playlistItemIndex = playlistItemIndex
        self.presentationUUID = presentationUUID
        self.presentationName = presentationName
        self.arrangementName = arrangementName
        self.triggerMode = triggerMode
        self.songStartLookId = songStartLookId
        self.songStartLookName = songStartLookName
        self.songStartMacroId = songStartMacroId
        self.songStartMacroName = songStartMacroName
    }

    enum CodingKeys: String, CodingKey {
        case libraryName, playlistUUID, playlistName, playlistItemUUID, playlistItemIndex
        case presentationUUID, presentationName, arrangementName, triggerMode
        case songStartLookId, songStartLookName, songStartMacroId, songStartMacroName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.libraryName = try container.decodeIfPresent(String.self, forKey: .libraryName)
        self.playlistUUID = try container.decodeIfPresent(String.self, forKey: .playlistUUID)
        self.playlistName = try container.decodeIfPresent(String.self, forKey: .playlistName)
        self.playlistItemUUID = try container.decodeIfPresent(String.self, forKey: .playlistItemUUID)
        self.playlistItemIndex = try container.decodeIfPresent(Int.self, forKey: .playlistItemIndex)
        self.presentationUUID = try container.decodeIfPresent(String.self, forKey: .presentationUUID)
        self.presentationName = try container.decodeIfPresent(String.self, forKey: .presentationName)
        self.arrangementName = try container.decodeIfPresent(String.self, forKey: .arrangementName)
        self.triggerMode = try container.decodeIfPresent(ProPresenterSongStartMode.self, forKey: .triggerMode) ?? .focusOnly
        self.songStartLookId = try container.decodeIfPresent(String.self, forKey: .songStartLookId)
        self.songStartLookName = try container.decodeIfPresent(String.self, forKey: .songStartLookName)
        self.songStartMacroId = try container.decodeIfPresent(String.self, forKey: .songStartMacroId)
        self.songStartMacroName = try container.decodeIfPresent(String.self, forKey: .songStartMacroName)
    }

    public var hasCustomArrangement: Bool {
        guard let raw = arrangementName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let lower = raw.lowercased()
        return lower != "master" && lower != "default"
    }
}

public enum ProPresenterCueAction: Codable, Hashable, Sendable {
    case triggerSlide(
        presentationUUID: String?,
        slideIndex: Int,
        groupName: String?,
        groupSlideIndex: Int?,
        slidePreviewText: String?
    )
    case triggerGroup(presentationUUID: String?, groupName: String)
    case nextSlide
    case previousSlide
    case triggerMacro(macroId: String, macroName: String)
    case triggerLook(lookId: String, lookName: String)
    case clearLayer(ProPresenterClearLayer)

    public var isChaseableLook: Bool {
        if case .triggerLook = self { return true }
        return false
    }

    public var isChaseableSlideOrGroup: Bool {
        switch self {
        case .triggerSlide, .triggerGroup: return true
        default: return false
        }
    }
}

public struct ProPresenterCue: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var time: TimeInterval
    public var sectionId: UUID?
    public var action: ProPresenterCueAction
    public var disableLoop: Bool
    public var cueDescription: String

    public init(
        id: UUID = UUID(),
        time: TimeInterval,
        sectionId: UUID? = nil,
        action: ProPresenterCueAction,
        disableLoop: Bool = false,
        cueDescription: String = ""
    ) {
        self.id = id
        self.time = time
        self.sectionId = sectionId
        self.action = action
        self.disableLoop = disableLoop
        self.cueDescription = cueDescription
    }

    enum CodingKeys: String, CodingKey {
        case id, time, sectionId, action, disableLoop, cueDescription
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.time = try container.decodeIfPresent(TimeInterval.self, forKey: .time) ?? 0.0
        self.sectionId = try container.decodeIfPresent(UUID.self, forKey: .sectionId)
        self.action = try container.decode(ProPresenterCueAction.self, forKey: .action)
        self.disableLoop = try container.decodeIfPresent(Bool.self, forKey: .disableLoop) ?? false
        self.cueDescription = try container.decodeIfPresent(String.self, forKey: .cueDescription) ?? ""
    }

    public var displaySummary: String {
        let trimmedDesc = cueDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDesc.isEmpty { return trimmedDesc }
        switch action {
        case let .triggerSlide(_, slideIndex, groupName, groupSlideIndex, slidePreviewText):
            let displayNum = slideIndex + 1
            let snippet = Self.truncatedSnippet(slidePreviewText ?? "", maxLen: 28)
            if let g = groupName, !g.isEmpty {
                let gNum = (groupSlideIndex ?? 0) + 1
                return snippet.isEmpty ? "\(g) #\(gNum) (S\(displayNum))" : "\(g) #\(gNum): \(snippet)"
            }
            return snippet.isEmpty ? "Slide \(displayNum)" : "S\(displayNum): \(snippet)"
        case let .triggerGroup(_, groupName):
            return "Group: \(groupName)"
        case .nextSlide:
            return "Next Slide"
        case .previousSlide:
            return "Previous Slide"
        case let .triggerMacro(_, macroName):
            return "Macro: \(macroName)"
        case let .triggerLook(_, lookName):
            return "Look: \(lookName)"
        case let .clearLayer(layer):
            return "Clear: \(layer.displayName)"
        }
    }

    public var pillBadgeText: String {
        let trimmedDesc = cueDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDesc.isEmpty { return Self.truncatedSnippet(trimmedDesc, maxLen: 20) }
        switch action {
        case let .triggerSlide(_, slideIndex, _, _, slidePreviewText):
            let snippet = Self.truncatedSnippet(slidePreviewText ?? "", maxLen: 16)
            return snippet.isEmpty ? "S\(slideIndex + 1)" : "S\(slideIndex + 1): \(snippet)"
        case let .triggerGroup(_, groupName):
            return "Grp: \(Self.truncatedSnippet(groupName, maxLen: 14))"
        case .nextSlide:
            return "Next"
        case .previousSlide:
            return "Prev"
        case let .triggerMacro(_, macroName):
            return "Macro: \(Self.truncatedSnippet(macroName, maxLen: 12))"
        case let .triggerLook(_, lookName):
            return "Look: \(Self.truncatedSnippet(lookName, maxLen: 12))"
        case let .clearLayer(layer):
            return "Clear: \(layer.displayName)"
        }
    }

    private static func truncatedSnippet(_ raw: String, maxLen: Int) -> String {
        let singleLine = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard singleLine.count > maxLen else { return singleLine }
        let idx = singleLine.index(singleLine.startIndex, offsetBy: max(1, maxLen - 3))
        return String(singleLine[..<idx]) + "..."
    }
}

// MARK: - Defensive ProPresenter OpenAPI 3.0.2 Browse DTOs

public struct ProPColor: Hashable, Sendable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    enum CodingKeys: String, CodingKey {
        case red, green, blue, alpha
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let hex = try? single.decode(String.self) {
            let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            var value: UInt64 = 0
            Scanner(string: cleaned).scanHexInt64(&value)
            switch cleaned.count {
            case 6:
                self.red = Double((value >> 16) & 0xFF) / 255.0
                self.green = Double((value >> 8) & 0xFF) / 255.0
                self.blue = Double(value & 0xFF) / 255.0
                self.alpha = 1.0
            case 8:
                self.red = Double((value >> 24) & 0xFF) / 255.0
                self.green = Double((value >> 16) & 0xFF) / 255.0
                self.blue = Double((value >> 8) & 0xFF) / 255.0
                self.alpha = Double(value & 0xFF) / 255.0
            default:
                self.red = 0.22; self.green = 0.78; self.blue = 0.92; self.alpha = 1.0
            }
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.red = try container.decodeIfPresent(Double.self, forKey: .red) ?? 0.22
        self.green = try container.decodeIfPresent(Double.self, forKey: .green) ?? 0.78
        self.blue = try container.decodeIfPresent(Double.self, forKey: .blue) ?? 0.92
        self.alpha = try container.decodeIfPresent(Double.self, forKey: .alpha) ?? 1.0
    }
}

public struct ProPIdentifier: Hashable, Sendable, Codable, Identifiable {
    public var uuid: String
    public var name: String
    public var index: Int

    public var id: String { uuid.isEmpty ? "\(index):\(name)" : uuid }

    public init(uuid: String, name: String, index: Int = 0) {
        self.uuid = uuid
        self.name = name
        self.index = index
    }

    enum CodingKeys: String, CodingKey {
        case id, uuid, name, index
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.decodeIfPresent(ProPIdentifier.self, forKey: .id) {
            self.uuid = nested.uuid
            self.name = nested.name
            self.index = nested.index
            return
        }
        self.uuid = try container.decodeIfPresent(String.self, forKey: .uuid) ?? ""
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.index = try container.decodeIfPresent(Int.self, forKey: .index) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(uuid, forKey: .uuid)
        try container.encode(name, forKey: .name)
        try container.encode(index, forKey: .index)
    }
}

public struct ProPVersionResponse: Hashable, Sendable, Codable {
    public var name: String
    public var platform: String
    public var osVersion: String
    public var hostDescription: String
    public var apiVersion: String

    public init(
        name: String = "",
        platform: String = "",
        osVersion: String = "",
        hostDescription: String = "",
        apiVersion: String = ""
    ) {
        self.name = name
        self.platform = platform
        self.osVersion = osVersion
        self.hostDescription = hostDescription
        self.apiVersion = apiVersion
    }

    enum CodingKeys: String, CodingKey {
        case name, platform
        case osVersion = "os_version"
        case hostDescription = "host_description"
        case apiVersion = "api_version"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.platform = try container.decodeIfPresent(String.self, forKey: .platform) ?? ""
        self.osVersion = try container.decodeIfPresent(String.self, forKey: .osVersion) ?? ""
        self.hostDescription = try container.decodeIfPresent(String.self, forKey: .hostDescription) ?? ""
        self.apiVersion = try container.decodeIfPresent(String.self, forKey: .apiVersion) ?? ""
    }
}

public struct ProPLibrary: Hashable, Sendable, Codable, Identifiable {
    public var id: ProPIdentifier

    public var uuid: String { id.uuid }
    public var name: String { id.name }

    public init(id: ProPIdentifier) {
        self.id = id
    }

    enum CodingKeys: String, CodingKey {
        case id
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.decode(ProPIdentifier.self, forKey: .id) {
            self.id = nested
        } else {
            self.id = try ProPIdentifier(from: decoder)
        }
    }
}

public struct ProPLibraryDetail: Hashable, Sendable, Codable {
    public var updateType: String?
    public var items: [ProPIdentifier]

    public init(updateType: String? = nil, items: [ProPIdentifier] = []) {
        self.updateType = updateType
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case updateType, items
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.updateType = try container.decodeIfPresent(String.self, forKey: .updateType)
        self.items = try container.decodeIfPresent([ProPIdentifier].self, forKey: .items) ?? []
    }
}

public struct ProPPlaylistNode: Hashable, Sendable, Codable, Identifiable {
    public var id: ProPIdentifier
    public var type: String
    public var children: [ProPPlaylistNode]

    public var uuid: String { id.uuid }
    public var name: String { id.name }
    public var isGroup: Bool { type.lowercased() == "group" }
    public var isPlaylist: Bool { type.lowercased() == "playlist" || (!isGroup && children.isEmpty) }

    public init(id: ProPIdentifier, type: String = "playlist", children: [ProPPlaylistNode] = []) {
        self.id = id
        self.type = type
        self.children = children
    }

    enum CodingKeys: String, CodingKey {
        case id, type, playlists, children
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.decode(ProPIdentifier.self, forKey: .id) {
            self.id = nested
        } else {
            self.id = try ProPIdentifier(from: decoder)
        }
        self.type = try container.decodeIfPresent(String.self, forKey: .type) ?? "playlist"
        let fromPlaylists = try container.decodeIfPresent([ProPPlaylistNode].self, forKey: .playlists)
        let fromChildren = try container.decodeIfPresent([ProPPlaylistNode].self, forKey: .children)
        self.children = fromPlaylists ?? fromChildren ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(type, forKey: .type)
        try container.encode(children, forKey: .playlists)
    }

    public func flattenedPlaylists(prefix: String = "") -> [ProPPlaylistNode] {
        if isGroup {
            let nextPrefix = prefix.isEmpty ? id.name : "\(prefix) / \(id.name)"
            return children.flatMap { $0.flattenedPlaylists(prefix: nextPrefix) }
        }
        var copy = self
        if !prefix.isEmpty && !copy.id.name.hasPrefix(prefix) {
            copy.id = ProPIdentifier(uuid: copy.id.uuid, name: "\(prefix) / \(copy.id.name)", index: copy.id.index)
        }
        return [copy]
    }
}

public struct ProPPlaylistDetail: Hashable, Sendable, Codable {
    public var id: ProPIdentifier
    public var items: [ProPPlaylistItem]

    public init(id: ProPIdentifier, items: [ProPPlaylistItem] = []) {
        self.id = id
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case id, items
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(ProPIdentifier.self, forKey: .id)) ?? ProPIdentifier(uuid: "", name: "")
        self.items = try container.decodeIfPresent([ProPPlaylistItem].self, forKey: .items) ?? []
    }
}

public struct ProPPlaylistItem: Hashable, Sendable, Codable, Identifiable {
    public struct PresentationInfo: Hashable, Sendable, Codable {
        public var presentationUUID: String?
        public var arrangementName: String?

        enum CodingKeys: String, CodingKey {
            case presentationUUID = "presentation_uuid"
            case arrangementName = "arrangement_name"
        }

        public init(presentationUUID: String? = nil, arrangementName: String? = nil) {
            self.presentationUUID = presentationUUID
            self.arrangementName = arrangementName
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.presentationUUID = try container.decodeIfPresent(String.self, forKey: .presentationUUID)
            self.arrangementName = try container.decodeIfPresent(String.self, forKey: .arrangementName)
        }
    }

    public var id: ProPIdentifier
    public var type: String
    public var presentationInfo: PresentationInfo?
    public var targetUUID: String?

    public var resolvedPresentationUUID: String? {
        if let infoUUID = presentationInfo?.presentationUUID, !infoUUID.isEmpty {
            return infoUUID
        }
        if let tgt = targetUUID, !tgt.isEmpty {
            return tgt
        }
        return nil
    }

    public var arrangementName: String? {
        guard let arr = presentationInfo?.arrangementName, !arr.isEmpty else { return nil }
        return arr
    }

    public var isSelectablePresentation: Bool {
        guard type.lowercased() == "presentation" else { return false }
        return resolvedPresentationUUID != nil
    }

    public init(
        id: ProPIdentifier,
        type: String,
        presentationInfo: PresentationInfo? = nil,
        targetUUID: String? = nil
    ) {
        self.id = id
        self.type = type
        self.presentationInfo = presentationInfo
        self.targetUUID = targetUUID
    }

    enum CodingKeys: String, CodingKey {
        case id, type
        case presentationInfo = "presentation_info"
        case targetUUID = "target_uuid"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(ProPIdentifier.self, forKey: .id)) ?? ProPIdentifier(uuid: "", name: "")
        self.type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        self.presentationInfo = try container.decodeIfPresent(PresentationInfo.self, forKey: .presentationInfo)
        self.targetUUID = try container.decodeIfPresent(String.self, forKey: .targetUUID)
    }
}

public struct ProPSlide: Hashable, Sendable, Codable, Identifiable {
    public var enabled: Bool
    public var text: String
    public var label: String
    public var notes: String
    public var color: ProPColor?
    public var slideIndex: Int
    public var groupSlideIndex: Int

    public var id: Int { slideIndex }

    public init(
        enabled: Bool = true,
        text: String = "",
        label: String = "",
        notes: String = "",
        color: ProPColor? = nil,
        slideIndex: Int = 0,
        groupSlideIndex: Int = 0
    ) {
        self.enabled = enabled
        self.text = text
        self.label = label
        self.notes = notes
        self.color = color
        self.slideIndex = slideIndex
        self.groupSlideIndex = groupSlideIndex
    }

    enum CodingKeys: String, CodingKey {
        case enabled, text, label, notes, color, slideIndex, groupSlideIndex
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        self.color = try container.decodeIfPresent(ProPColor.self, forKey: .color)
        self.slideIndex = try container.decodeIfPresent(Int.self, forKey: .slideIndex) ?? 0
        self.groupSlideIndex = try container.decodeIfPresent(Int.self, forKey: .groupSlideIndex) ?? 0
    }
}

public struct ProPGroup: Hashable, Sendable, Codable, Identifiable {
    public var uuid: String?
    public var name: String
    public var color: ProPColor?
    public var slides: [ProPSlide]

    public var id: String { "\(uuid ?? name)#\(slides.first?.slideIndex ?? -1)" }

    public init(uuid: String? = nil, name: String, color: ProPColor? = nil, slides: [ProPSlide] = []) {
        self.uuid = uuid
        self.name = name
        self.color = color
        self.slides = slides
    }

    enum CodingKeys: String, CodingKey {
        case uuid, id, name, color, slides
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let strUUID = try? container.decodeIfPresent(String.self, forKey: .uuid), !strUUID.isEmpty {
            self.uuid = strUUID
        } else if let nestedUUID = try? container.decodeIfPresent(ProPIdentifier.self, forKey: .uuid), !nestedUUID.uuid.isEmpty {
            self.uuid = nestedUUID.uuid
        } else if let nestedId = try? container.decodeIfPresent(ProPIdentifier.self, forKey: .id), !nestedId.uuid.isEmpty {
            self.uuid = nestedId.uuid
        } else {
            self.uuid = nil
        }
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.color = try container.decodeIfPresent(ProPColor.self, forKey: .color)
        self.slides = try container.decodeIfPresent([ProPSlide].self, forKey: .slides) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(uuid, forKey: .uuid)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encode(slides, forKey: .slides)
    }
}

public struct ProPArrangement: Hashable, Sendable, Codable, Identifiable {
    public var id: ProPIdentifier
    public var groupUUIDs: [String]

    public var uuid: String { id.uuid }
    public var name: String { id.name }

    public init(id: ProPIdentifier, groupUUIDs: [String] = []) {
        self.id = id
        self.groupUUIDs = groupUUIDs
    }

    enum CodingKeys: String, CodingKey {
        case id, groups
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.decode(ProPIdentifier.self, forKey: .id) {
            self.id = nested
        } else {
            self.id = try ProPIdentifier(from: decoder)
        }
        if let strings = try? container.decodeIfPresent([String].self, forKey: .groups) {
            self.groupUUIDs = strings
        } else if let objs = try? container.decodeIfPresent([ProPIdentifier].self, forKey: .groups) {
            self.groupUUIDs = objs.map(\.uuid)
        } else {
            self.groupUUIDs = []
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(groupUUIDs, forKey: .groups)
    }
}

public struct ProPSlideIndexResponse: Hashable, Sendable, Codable {
    public var slideIndex: Int?
    public var presentationUUID: String?

    public init(slideIndex: Int? = nil, presentationUUID: String? = nil) {
        self.slideIndex = slideIndex
        self.presentationUUID = presentationUUID
    }

    private struct PresentationIndexBody: Codable {
        let index: Int?
        let presentation_id: ProPIdentifier?
    }

    enum CodingKeys: String, CodingKey {
        case presentationIndex = "presentation_index"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let body = try? container.decodeIfPresent(PresentationIndexBody.self, forKey: .presentationIndex) {
            self.slideIndex = body.index
            self.presentationUUID = body.presentation_id?.uuid
        } else {
            self.slideIndex = nil
            self.presentationUUID = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let idx = slideIndex {
            let body = PresentationIndexBody(
                index: idx,
                presentation_id: presentationUUID.map { ProPIdentifier(uuid: $0, name: "") }
            )
            try container.encode(body, forKey: .presentationIndex)
        }
    }
}

public struct ProPPresentation: Hashable, Sendable, Codable, Identifiable {
    public var id: ProPIdentifier
    public var groups: [ProPGroup]
    public var arrangements: [ProPArrangement]
    public var hasTimeline: Bool
    public var destination: String?
    public var isExpandedArrangement: Bool

    public var uuid: String { id.uuid }
    public var name: String { id.name }

    public init(
        id: ProPIdentifier,
        groups: [ProPGroup] = [],
        arrangements: [ProPArrangement] = [],
        hasTimeline: Bool = false,
        destination: String? = nil,
        isExpandedArrangement: Bool = false
    ) {
        self.id = id
        self.groups = Self.assignSequentialSlideIndices(to: groups)
        self.arrangements = arrangements
        self.hasTimeline = hasTimeline
        self.destination = destination
        self.isExpandedArrangement = isExpandedArrangement
    }

    private enum EnvelopeKeys: String, CodingKey {
        case presentation
    }

    enum CodingKeys: String, CodingKey {
        case id, groups, arrangements
        case hasTimeline = "has_timeline"
        case destination
        case isExpandedArrangement
    }

    public init(from decoder: Decoder) throws {
        // /v1/presentation/active and /v1/presentation/focused wrap payload under {"presentation": { ... }}
        if let env = try? decoder.container(keyedBy: EnvelopeKeys.self),
           env.contains(.presentation) {
            if (try? env.decodeNil(forKey: .presentation)) == true {
                throw DecodingError.dataCorruptedError(forKey: .presentation, in: env, debugDescription: "Presentation is null")
            }
            let inner = try env.nestedContainer(keyedBy: CodingKeys.self, forKey: .presentation)
            self.id = (try? inner.decode(ProPIdentifier.self, forKey: .id)) ?? ProPIdentifier(uuid: "", name: "")
            let rawGroups = try inner.decodeIfPresent([ProPGroup].self, forKey: .groups) ?? []
            self.groups = Self.assignSequentialSlideIndices(to: rawGroups)
            self.arrangements = try inner.decodeIfPresent([ProPArrangement].self, forKey: .arrangements) ?? []
            self.hasTimeline = try inner.decodeIfPresent(Bool.self, forKey: .hasTimeline) ?? false
            self.destination = try inner.decodeIfPresent(String.self, forKey: .destination)
            self.isExpandedArrangement = try inner.decodeIfPresent(Bool.self, forKey: .isExpandedArrangement) ?? false
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(ProPIdentifier.self, forKey: .id)) ?? ProPIdentifier(uuid: "", name: "")
        let rawGroups = try container.decodeIfPresent([ProPGroup].self, forKey: .groups) ?? []
        self.groups = Self.assignSequentialSlideIndices(to: rawGroups)
        self.arrangements = try container.decodeIfPresent([ProPArrangement].self, forKey: .arrangements) ?? []
        self.hasTimeline = try container.decodeIfPresent(Bool.self, forKey: .hasTimeline) ?? false
        self.destination = try container.decodeIfPresent(String.self, forKey: .destination)
        self.isExpandedArrangement = try container.decodeIfPresent(Bool.self, forKey: .isExpandedArrangement) ?? false
    }

    /// Expands `groups` into the exact repeating play order of the named ProPresenter Arrangement
    /// when `arrangements` and group `uuid`s are present in the payload.
    public func expandedForArrangement(named arrangementName: String?) -> ProPPresentation {
        guard !isExpandedArrangement,
              let rawName = arrangementName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawName.isEmpty,
              !arrangements.isEmpty else {
            return self
        }
        let targetLower = rawName.lowercased()
        guard let arr = arrangements.first(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == targetLower
        }), !arr.groupUUIDs.isEmpty else {
            return self
        }

        var groupsByUUID: [String: ProPGroup] = [:]
        for g in groups {
            if let u = g.uuid?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !u.isEmpty {
                groupsByUUID[u] = g
            }
        }
        let expandedGroups: [ProPGroup] = arr.groupUUIDs.compactMap { rawUUID in
            groupsByUUID[rawUUID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
        }
        guard !expandedGroups.isEmpty else {
            return self
        }
        return ProPPresentation(
            id: id,
            groups: expandedGroups,
            arrangements: arrangements,
            hasTimeline: hasTimeline,
            destination: destination,
            isExpandedArrangement: true
        )
    }

    /// Assigns sequential 0-based flat `slideIndex` and per-group `groupSlideIndex` across ALL slides
    /// (including `enabled == false` slides) to match ProPresenter's `/v1/presentation/{uuid}/{index}/trigger`.
    public static func assignSequentialSlideIndices(to groups: [ProPGroup]) -> [ProPGroup] {
        var flatIndex = 0
        return groups.map { group in
            var copy = group
            copy.slides = group.slides.enumerated().map { gIdx, slide in
                var s = slide
                s.slideIndex = flatIndex
                s.groupSlideIndex = gIdx
                flatIndex += 1
                return s
            }
            return copy
        }
    }
}

public struct ProPMacro: Hashable, Sendable, Codable, Identifiable {
    public var id: ProPIdentifier
    public var color: ProPColor?

    public var uuid: String { id.uuid }
    public var name: String { id.name }

    public init(id: ProPIdentifier, color: ProPColor? = nil) {
        self.id = id
        self.color = color
    }

    enum CodingKeys: String, CodingKey {
        case id, color
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.decode(ProPIdentifier.self, forKey: .id) {
            self.id = nested
        } else {
            self.id = try ProPIdentifier(from: decoder)
        }
        self.color = try container.decodeIfPresent(ProPColor.self, forKey: .color)
    }
}

public struct ProPLook: Hashable, Sendable, Codable, Identifiable {
    public var id: ProPIdentifier

    public var uuid: String { id.uuid }
    public var name: String { id.name }

    public init(id: ProPIdentifier) {
        self.id = id
    }

    enum CodingKeys: String, CodingKey {
        case id
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.decode(ProPIdentifier.self, forKey: .id) {
            self.id = nested
        } else {
            self.id = try ProPIdentifier(from: decoder)
        }
    }
}
