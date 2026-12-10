import Foundation

public struct PracticeSetManifest: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var setlistId: UUID
    public var setlistName: String
    public var generatedAt: Date
    public var songs: [PracticeSongEntry]

    public init(
        schemaVersion: Int = 1,
        setlistId: UUID,
        setlistName: String,
        generatedAt: Date = Date(),
        songs: [PracticeSongEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.setlistId = setlistId
        self.setlistName = setlistName
        self.generatedAt = generatedAt
        self.songs = songs
    }
}

public struct PracticeSongEntry: Codable, Sendable, Equatable {
    public var songId: UUID
    public var title: String
    public var duration: Double
    public var bpm: Double
    public var originalKey: String
    public var effectiveKey: String
    public var timeSignatureNumerator: Int
    public var timeSignatureDenominator: Int
    public var revisionHash: String
    public var keyChanges: [PracticeKeyChange]
    public var timeSignatureChanges: [PracticeTimeSignatureChange]
    public var stems: [PracticeStemEntry]

    public init(
        songId: UUID,
        title: String,
        duration: Double,
        bpm: Double,
        originalKey: String,
        effectiveKey: String,
        timeSignatureNumerator: Int,
        timeSignatureDenominator: Int,
        revisionHash: String,
        keyChanges: [PracticeKeyChange],
        timeSignatureChanges: [PracticeTimeSignatureChange],
        stems: [PracticeStemEntry]
    ) {
        self.songId = songId
        self.title = title
        self.duration = duration
        self.bpm = bpm
        self.originalKey = originalKey
        self.effectiveKey = effectiveKey
        self.timeSignatureNumerator = timeSignatureNumerator
        self.timeSignatureDenominator = timeSignatureDenominator
        self.revisionHash = revisionHash
        self.keyChanges = keyChanges
        self.timeSignatureChanges = timeSignatureChanges
        self.stems = stems
    }
}

public struct PracticeKeyChange: Codable, Sendable, Equatable {
    public var time: Double
    public var effectiveKey: String

    public init(time: Double, effectiveKey: String) {
        self.time = time
        self.effectiveKey = effectiveKey
    }
}

public struct PracticeTimeSignatureChange: Codable, Sendable, Equatable {
    public var time: Double
    public var numerator: Int
    public var denominator: Int

    public init(time: Double, numerator: Int, denominator: Int) {
        self.time = time
        self.numerator = numerator
        self.denominator = denominator
    }
}

public struct PracticeStemEntry: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var category: String
    public var isClick: Bool
    public var isGuide: Bool
    public var defaultVolume: Double
    public var defaultPan: Double
    public var fileSizeBytes: Int64

    public init(
        id: String,
        name: String,
        category: String,
        isClick: Bool,
        isGuide: Bool,
        defaultVolume: Double,
        defaultPan: Double,
        fileSizeBytes: Int64
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.isClick = isClick
        self.isGuide = isGuide
        self.defaultVolume = defaultVolume
        self.defaultPan = defaultPan
        self.fileSizeBytes = fileSizeBytes
    }
}

public struct PracticePrepareStatus: Codable, Sendable, Equatable {
    public var status: String
    public var completedSongs: Int
    public var totalSongs: Int
    public var currentSongTitle: String?
    public var errorMessage: String?

    public init(
        status: String,
        completedSongs: Int,
        totalSongs: Int,
        currentSongTitle: String? = nil,
        errorMessage: String? = nil
    ) {
        self.status = status
        self.completedSongs = completedSongs
        self.totalSongs = totalSongs
        self.currentSongTitle = currentSongTitle
        self.errorMessage = errorMessage
    }
}

public enum PracticeManifestJSON {
    public static var encoder: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }

    public static var decoder: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }
}
