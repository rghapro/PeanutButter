import Foundation
import SQLite3
import AVFoundation
import AppKit

// MARK: - Playback Import Models

public enum PlaybackImportScope: String, CaseIterable, Identifiable {
    case single = "Single Playlist"
    case upcoming = "Upcoming Playlists"
    case all = "All Playlists"
    case songsToLibrary = "Songs to Library"
    public var id: String { rawValue }
}

public struct PlaybackSetlistSummary: Identifiable, Hashable {
    public let pk: Int64
    public let setlistId: Int64
    public let title: String
    public let performanceDate: Date?
    public let serviceTypeTitle: String?
    public let notes: String?
    public let songCount: Int
    
    public var id: Int64 { pk }
    
    public var isUpcoming: Bool {
        guard let date = performanceDate else { return false }
        let startOfToday = Calendar.current.startOfDay(for: Date())
        return date >= startOfToday
    }
    
    public var formattedDate: String {
        guard let date = performanceDate else { return "No Date" }
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: date)
    }
}

public struct PlaybackTrackSlot: Identifiable, Hashable {
    public let pk: Int64
    public let title: String
    public let abbreviation: String
    public let volume: Float
    public let isMuted: Bool
    public let isClickOrGuide: Bool
    public let filename: String
    public let orderBy: Int
    public let partId: Int
    public let storedUUID: String
    public let localM4AURL: URL?
    
    public var id: Int64 { pk }
    
    public var isGeneratedClickSubdivision: Bool {
        let f = filename.lowercased()
        return f == "quarter" || f == "eighth" || f == "sixteenth" || f == "accents"
    }
    
    public var isSilencePlaceholder: Bool {
        let f = filename.lowercased()
        return f.isEmpty || f == "silence-long.m4a"
    }
    
    public var needsUserAudio: Bool {
        if isGeneratedClickSubdivision { return false }
        if localM4AURL != nil { return false }
        return true
    }

    /// True when this slot is a musical stem (not Click/Guide/subdivision) that lacks local Playback `.m4a` audio.
    public var needsMusicalAudio: Bool {
        guard needsUserAudio else { return false }
        if isClickOrGuide { return false }
        let role = StemTrack.autoDetectRole(for: title)
        return role != .click && role != .guide
    }
}

public struct PlaybackUniqueSong: Identifiable, Hashable {
    public let id: String // contentKey
    public let representativeSongPK: Int64
    public let title: String
    public let artist: String
    public let contentId: Int64
    public let contentTypeId: Int64
    public let bpm: Double
    public let musicalKey: String
    public let artworkData: Data?
    public let tracks: [PlaybackTrackSlot]
    public let isClickAndPad: Bool
    public let timeSignatureNumerator: Int
    public let timeSignatureDenominator: Int
    
    public init(
        id: String,
        representativeSongPK: Int64,
        title: String,
        artist: String,
        contentId: Int64,
        contentTypeId: Int64,
        bpm: Double,
        musicalKey: String,
        artworkData: Data?,
        tracks: [PlaybackTrackSlot],
        isClickAndPad: Bool = false,
        timeSignatureNumerator: Int = 4,
        timeSignatureDenominator: Int = 4
    ) {
        self.id = id
        self.representativeSongPK = representativeSongPK
        self.title = title
        self.artist = artist
        self.contentId = contentId
        self.contentTypeId = contentTypeId
        self.bpm = bpm
        self.musicalKey = musicalKey
        self.artworkData = artworkData
        self.tracks = tracks
        self.isClickAndPad = isClickAndPad
        self.timeSignatureNumerator = timeSignatureNumerator
        self.timeSignatureDenominator = timeSignatureDenominator
    }
    
    public var needsAudioCount: Int {
        if isClickAndPad { return 0 }
        return tracks.filter { $0.needsUserAudio }.count
    }

    /// Number of musical (non-Click/Guide) tracks that lack local Playback `.m4a` audio.
    public var missingMusicalAudioCount: Int {
        if isClickAndPad { return 0 }
        return tracks.filter { $0.needsMusicalAudio }.count
    }
    
    public var embeddedM4ACount: Int {
        tracks.filter { $0.localM4AURL != nil }.count
    }

    /// True when this song already has playable audio ready without an external folder
    /// (Click & Pad, or at least one local Playback `.m4a` stem and zero missing musical stems).
    public var hasCompletePlaybackAudio: Bool {
        if isClickAndPad { return true }
        return embeddedM4ACount > 0 && missingMusicalAudioCount == 0
    }
}

public struct PlaybackSetlistAudioReadiness: Hashable, Sendable {
    public let readySongCount: Int
    public let totalSongCount: Int

    public var allReady: Bool {
        totalSongCount > 0 && readySongCount >= totalSongCount
    }
}

public struct PlaybackLibraryAudioReadinessSummary: Sendable {
    public let bySetlistPK: [Int64: PlaybackSetlistAudioReadiness]
    public let uniqueLibrarySongCount: Int
    public let readyLibrarySongCount: Int
    public let libraryCandidates: [LibrarySongCandidate]
}

public struct LibrarySongCandidate: Identifiable, Hashable, Sendable {
    public let id: URL
    public let url: URL
    public let title: String
    public let artist: String
    public let bpm: Double
    public let originalBPM: Double
    public let timeSignatureNumerator: Int
    public let timeSignatureDenominator: Int
    public let musicalKey: String
    public let source: LibrarySource
    public let isDownloaded: Bool
    public let playbackContentKey: String?

    public init(
        id: URL? = nil,
        url: URL,
        title: String,
        artist: String,
        bpm: Double,
        originalBPM: Double? = nil,
        timeSignatureNumerator: Int = 4,
        timeSignatureDenominator: Int = 4,
        musicalKey: String = "C",
        source: LibrarySource,
        isDownloaded: Bool = true,
        playbackContentKey: String? = nil
    ) {
        self.id = id ?? url
        self.url = url
        self.title = title
        self.artist = artist
        self.bpm = bpm
        self.originalBPM = originalBPM ?? bpm
        self.timeSignatureNumerator = timeSignatureNumerator
        self.timeSignatureDenominator = timeSignatureDenominator
        self.musicalKey = musicalKey
        self.source = source
        self.isDownloaded = isDownloaded
        self.playbackContentKey = playbackContentKey
    }

    public var displaySubtitle: String {
        var parts: [String] = [source.rawValue]
        if !artist.isEmpty {
            parts.append(artist)
        }
        let refBPM = originalBPM > 0 ? originalBPM : bpm
        if refBPM > 0 {
            parts.append("\(Int(refBPM.rounded())) BPM")
        }
        if !musicalKey.isEmpty {
            parts.append("Key \(musicalKey)")
        }
        return parts.joined(separator: " • ")
    }
}

public enum LibraryMatchConfidence: Equatable, Sendable {
    case none
    case high
    case ambiguous
}

public struct LibraryMatchScore: Sendable {
    public let score: Double
    public let isExactContentKey: Bool
    public let titleMatches: Bool
    public let artistMatches: Bool
    public let bpmClose: Bool
}

public struct PlaybackSongMatch: Identifiable {
    public let song: PlaybackUniqueSong
    public var matchedFolderURL: URL?
    /// Maps PlaybackTrackSlot.pk -> matched audio file URL
    public var trackFileMatches: [Int64: URL]
    /// Cached audio files inside matchedFolderURL for manual dropdown selection
    public var availableAudioFiles: [URL]
    /// Matched Cloud or Local Song Library item (Option A base song)
    public var matchedLibrarySong: LibrarySongCandidate? = nil
    public var libraryMatchConfidence: LibraryMatchConfidence = .none
    public var libraryCandidates: [LibrarySongCandidate] = []
    
    public var id: String { song.id }

    public var hasLibraryMatch: Bool {
        matchedLibrarySong != nil
    }

    public var isAudioSatisfied: Bool {
        song.isClickAndPad || matchedLibrarySong != nil || matchedFolderURL != nil || song.hasCompletePlaybackAudio
    }
    
    public var tracksNeedingUserAudio: [PlaybackTrackSlot] {
        if song.isClickAndPad { return [] }
        return song.tracks.filter { $0.needsUserAudio }
    }
    
    public var matchedUserTrackCount: Int {
        tracksNeedingUserAudio.filter { trackFileMatches[$0.pk] != nil }.count
    }
    
    public var totalPlayableCount: Int {
        song.embeddedM4ACount + matchedUserTrackCount
    }
}

public struct PlaybackImportResult {
    public let importedSessionURLs: [URL]
    public let setlistCount: Int
    public let songCount: Int
    public let linkedAudioFilesCount: Int
    public let importedSongURLs: [URL]
    public let isLibrarySongImport: Bool

    public init(
        importedSessionURLs: [URL],
        setlistCount: Int,
        songCount: Int,
        linkedAudioFilesCount: Int,
        importedSongURLs: [URL] = [],
        isLibrarySongImport: Bool = false
    ) {
        self.importedSessionURLs = importedSessionURLs
        self.setlistCount = setlistCount
        self.songCount = songCount
        self.linkedAudioFilesCount = linkedAudioFilesCount
        self.importedSongURLs = importedSongURLs
        self.isLibrarySongImport = isLibrarySongImport
    }
}

public struct PlaybackArrangementRecoveryCandidate: Identifiable, Hashable {
    public var id: URL { librarySong.url }
    public let librarySong: LibrarySongCandidate
    public let existingArrangementNames: [String]
    public let recoverableArrangements: [SavedArrangement]
    public let playbackContentKey: String
    public let newArrangementNames: [String]
    public let enrichedArrangementNames: [String]

    public init(
        librarySong: LibrarySongCandidate,
        existingArrangementNames: [String],
        recoverableArrangements: [SavedArrangement],
        playbackContentKey: String,
        newArrangementNames: [String] = [],
        enrichedArrangementNames: [String] = []
    ) {
        self.librarySong = librarySong
        self.existingArrangementNames = existingArrangementNames
        self.recoverableArrangements = recoverableArrangements
        self.playbackContentKey = playbackContentKey
        self.newArrangementNames = newArrangementNames
        self.enrichedArrangementNames = enrichedArrangementNames
    }
}

public struct PlaybackArrangementRecoveryResult {
    public let updatedSongsCount: Int
    public let restoredArrangementsCount: Int
    public let updatedSongTitles: [String]
    public let failedSongs: [(title: String, error: String)]

    public init(
        updatedSongsCount: Int,
        restoredArrangementsCount: Int,
        updatedSongTitles: [String],
        failedSongs: [(title: String, error: String)]
    ) {
        self.updatedSongsCount = updatedSongsCount
        self.restoredArrangementsCount = restoredArrangementsCount
        self.updatedSongTitles = updatedSongTitles
        self.failedSongs = failedSongs
    }
}

public enum PlaybackImporterError: LocalizedError {
    case databaseNotFound(String)
    case databaseOpenFailed(String)
    case noSetlistsSelected
    
    public var errorDescription: String? {
        switch self {
        case .databaseNotFound(let path):
            return "Could not find Playback's database at \(path)."
        case .databaseOpenFailed(let msg):
            return "Could not open Playback's database: \(msg)"
        case .noSetlistsSelected:
            return "No setlists were selected to import."
        }
    }
}

// MARK: - Playback Importer Service

public final class PlaybackImporter {
    public static let shared = PlaybackImporter()
    
    private static let coreDataEpochOffset: TimeInterval = 978307200.0
    private static let audioExtensions: Set<String> = ["wav", "m4a", "mp3", "aif", "aiff", "flac"]
    
    public static var defaultContainerURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.multitracks.custommixplayer/Data")
    }
    
    public static var defaultDatabaseURL: URL {
        defaultContainerURL
            .appendingPathComponent("Library/Application Support/com.multitracks.playback/AppData.storedata")
    }
    
    public static var defaultSongsDirectoryURL: URL {
        defaultContainerURL.appendingPathComponent("Documents/Songs")
    }
    
    private init() {}
    
    /// Checks whether Playback's default database is readable right now.
    public func resolveDefaultDatabase(customContainerOrDB: URL? = nil) -> (dbURL: URL, songsURL: URL)? {
        let fm = FileManager.default
        if let custom = customContainerOrDB {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: custom.path, isDirectory: &isDir) {
                if !isDir.boolValue && custom.lastPathComponent.hasSuffix(".storedata") {
                    // User picked AppData.storedata directly; infer Songs folder
                    let songs = custom
                        .deletingLastPathComponent()
                        .deletingLastPathComponent()
                        .deletingLastPathComponent()
                        .appendingPathComponent("Documents/Songs")
                    return (custom, songs)
                } else if isDir.boolValue {
                    // User picked Data/ or container root
                    let directDB = custom.appendingPathComponent("Library/Application Support/com.multitracks.playback/AppData.storedata")
                    if fm.isReadableFile(atPath: directDB.path) {
                        return (directDB, custom.appendingPathComponent("Documents/Songs"))
                    }
                    let nestedDB = custom.appendingPathComponent("Data/Library/Application Support/com.multitracks.playback/AppData.storedata")
                    if fm.isReadableFile(atPath: nestedDB.path) {
                        return (nestedDB, custom.appendingPathComponent("Data/Documents/Songs"))
                    }
                }
            }
        }
        
        let defDB = Self.defaultDatabaseURL
        if fm.isReadableFile(atPath: defDB.path) {
            return (defDB, Self.defaultSongsDirectoryURL)
        }
        return nil
    }
    
    // MARK: - Safe Read-Only SQLite Snapshot
    
    private func withReadOnlySnapshot<T>(dbURL: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dbURL.path) else {
            throw PlaybackImporterError.databaseNotFound(dbURL.path)
        }
        
        let tempDir = fm.temporaryDirectory.appendingPathComponent("playback_import_db_\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        
        let destDB = tempDir.appendingPathComponent("AppData.storedata")
        try fm.copyItem(at: dbURL, to: destDB)
        
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: dbURL.path + suffix)
            if fm.fileExists(atPath: sidecar.path) {
                try? fm.copyItem(at: sidecar, to: URL(fileURLWithPath: destDB.path + suffix))
            }
        }
        
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(destDB.path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let handle = db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error (\(rc))"
            if let db { sqlite3_close(db) }
            throw PlaybackImporterError.databaseOpenFailed(msg)
        }
        defer { sqlite3_close(handle) }
        
        return try body(handle)
    }
    
    // MARK: - SQLite Helpers
    
    private func columnString(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: ptr)
    }
    
    private func columnData(_ stmt: OpaquePointer?, _ idx: Int32) -> Data? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let ptr = sqlite3_column_blob(stmt, idx) else { return nil }
        let len = Int(sqlite3_column_bytes(stmt, idx))
        guard len > 0 else { return nil }
        return Data(bytes: ptr, count: len)
    }
    
    private func columnDate(_ stmt: OpaquePointer?, _ idx: Int32) -> Date? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        let val = sqlite3_column_double(stmt, idx)
        // Filter out sentinel far-future demo dates (> year 2100) or zero
        guard val != 0 && val < 4_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: val + Self.coreDataEpochOffset)
    }
    
    private func loadKeyMap(db: OpaquePointer) -> [Int64: String] {
        var map: [Int64: String] = [:]
        var stmt: OpaquePointer?
        let sql = "SELECT ZID, ZTITLE FROM ZMETADATAKEY WHERE ZID IS NOT NULL AND ZTITLE IS NOT NULL"
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                if let title = columnString(stmt, 1) {
                    map[id] = title
                }
            }
        }
        sqlite3_finalize(stmt)
        return map
    }
    
    private func loadSectionMetadataMap(db: OpaquePointer) -> [Int64: (title: String, abbr: String)] {
        var map: [Int64: (title: String, abbr: String)] = [:]
        var stmt: OpaquePointer?
        let sql = """
        SELECT ZPARTID, ZTITLE, ZABBREVIATION
        FROM ZMETADATASECTION
        WHERE ZLOCALE = 'en' OR ZLOCALE IS NULL
        """
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let partId = sqlite3_column_int64(stmt, 0)
                let title = columnString(stmt, 1) ?? "Section"
                let abbr = columnString(stmt, 2) ?? SongSection.abbreviation(for: title)
                map[partId] = (title, abbr)
            }
        }
        sqlite3_finalize(stmt)
        return map
    }

    private func loadTimeSignatureMetadataMap(db: OpaquePointer) -> [Int64: (num: Int, den: Int)] {
        var map: [Int64: (num: Int, den: Int)] = [:]
        var stmt: OpaquePointer?
        let sql = """
        SELECT ZSTOREDID, COALESCE(ZBEATSPERBAR, 4), COALESCE(ZBEATUNIT, 4)
        FROM ZMETADATATIMESIGNATURE
        WHERE ZSTOREDID IS NOT NULL
        """
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let storedId = sqlite3_column_int64(stmt, 0)
                let num = max(1, Int(sqlite3_column_int64(stmt, 1)))
                let den = max(1, Int(sqlite3_column_int64(stmt, 2)))
                map[storedId] = (num, den)
            }
        }
        sqlite3_finalize(stmt)
        return map
    }

    private func loadPadTitleMap(db: OpaquePointer) -> [Int64: String] {
        var map: [Int64: String] = [:]
        var stmt: OpaquePointer?
        let sql = "SELECT Z_PK, ZTITLE FROM ZPAD WHERE ZTITLE IS NOT NULL"
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let pk = sqlite3_column_int64(stmt, 0)
                if let title = columnString(stmt, 1) {
                    map[pk] = title
                }
            }
        }
        sqlite3_finalize(stmt)
        return map
    }

    /// MultiTracks Playback marks native Click & Pad items with ZCONTENTTYPEID = 12 and ZSTOREDBEHAVIORTYPE = 5.
    public static func isClickAndPadSong(contentTypeId: Int64, storedBehaviorType: Int64) -> Bool {
        contentTypeId == 12 || storedBehaviorType == 5
    }

    private func resolveClickAndPadTimeSignature(
        timeSignaturesData: Data?,
        storedTimeSigId: Int64,
        rawTitle: String,
        timeSigMap: [Int64: (num: Int, den: Int)]
    ) -> (num: Int, den: Int) {
        if let first = parseTimeSignaturesJSON(timeSignaturesData).first {
            return (first.numerator, first.denominator)
        }
        if storedTimeSigId > 0, let mapped = timeSigMap[storedTimeSigId] {
            return mapped
        }
        for token in rawTitle.split(whereSeparator: { $0.isWhitespace }) {
            let parts = token.split(separator: "/")
            if parts.count == 2,
               let num = Int(parts[0]), (1...32).contains(num),
               let den = Int(parts[1]), (1...32).contains(den) {
                return (num, den)
            }
        }
        return (4, 4)
    }

    private func resolveClickAndPadTitle(
        customName: String?,
        snapshotsData: Data?,
        rawTitle: String,
        bpm: Double,
        tsNum: Int,
        tsDen: Int
    ) -> String {
        if let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        if let data = snapshotsData,
           let snapshots = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for snap in snapshots {
                if let custom = (snap["customTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !custom.isEmpty {
                    return custom
                }
            }
        }
        let trimmedRaw = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRaw.isEmpty && trimmedRaw != "Untitled Song" {
            return trimmedRaw
        }
        let decimals = Song.tempoDecimalPrecision(for: bpm)
        return "\(Song.formatBPM(bpm, decimals: decimals)) BPM \(tsNum)/\(tsDen)"
    }

    private func fetchClickAndPadLoopAndMeasures(
        db: OpaquePointer,
        arrangementPK: Int64?,
        clickSongMeasureCount: Int64,
        secPerBar: Double
    ) -> (infiniteLoop: Bool, measures: Int) {
        struct ClickSectionRow {
            let typeId: Int64
            let origStart: Double
            let origEnd: Double
            let trimStart: Double
            let trimEnd: Double
            let presetInfiniteLoop: Int64
            let loopInfinite: Int64
        }

        var rows: [ClickSectionRow] = []
        if let apk = arrangementPK {
            var stmt: OpaquePointer?
            let sql = """
            SELECT COALESCE(NULLIF(ZEDITEDSECTIONTYPEID, 0), ZSTOREDSECTIONTYPE, 0),
                   COALESCE(ZSTARTTIMEORIGINAL, 0.0),
                   COALESCE(ZENDTIMEORIGINAL, 0.0),
                   COALESCE(ZSTOREDSTARTTIMETRIMOFFSET, 0.0),
                   COALESCE(ZSTOREDENDTIMETRIMOFFSET, 0.0),
                   COALESCE(ZPRESETINFINITELOOP, 0),
                   COALESCE(ZLOOPINFINITE, 0)
            FROM ZSONGSECTION
            WHERE ZARRANGEMENT = ?
            ORDER BY COALESCE(Z_FOK_ARRANGEMENT, Z_PK)
            """
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt, 1, apk)
                while sqlite3_step(stmt) == SQLITE_ROW {
                    rows.append(ClickSectionRow(
                        typeId: sqlite3_column_int64(stmt, 0),
                        origStart: sqlite3_column_double(stmt, 1),
                        origEnd: sqlite3_column_double(stmt, 2),
                        trimStart: max(0.0, sqlite3_column_double(stmt, 3)),
                        trimEnd: max(0.0, sqlite3_column_double(stmt, 4)),
                        presetInfiniteLoop: sqlite3_column_int64(stmt, 5),
                        loopInfinite: sqlite3_column_int64(stmt, 6)
                    ))
                }
            }
            sqlite3_finalize(stmt)
        }

        if !rows.isEmpty {
            if rows.contains(where: { $0.presetInfiniteLoop != 0 || $0.loopInfinite != 0 }) {
                return (true, 4)
            }
            let clickRow = rows.first(where: { $0.typeId == 61 })
                ?? (rows.count >= 2 ? rows[1] : rows[0])
            let effectiveDur = max(0.1, (clickRow.origEnd - clickRow.origStart) - clickRow.trimStart - clickRow.trimEnd)
            let barsFromSection = max(1, Int((effectiveDur / max(0.1, secPerBar)).rounded()))
            let resolvedMeasures = (clickRow.typeId == 61)
                ? barsFromSection
                : (clickSongMeasureCount > 0 ? Int(clickSongMeasureCount) : barsFromSection)
            return (false, max(1, resolvedMeasures))
        }

        if clickSongMeasureCount > 0 {
            return (false, Int(clickSongMeasureCount))
        }
        return (true, 4)
    }

    private struct ParsedClickSubdivisions {
        var quarterVol: Float
        var eighthVol: Float
        var sixteenthVol: Float
        var accentVol: Float
        var quarterOn: Bool
        var eighthOn: Bool
        var sixteenthOn: Bool
        var accentOn: Bool

        init(bpm: Double, timeSignatureDenominator: Int) {
            let defaults = Song.defaultClickSubdivisionSettings(
                bpm: bpm,
                timeSignatureDenominator: timeSignatureDenominator
            )
            self.quarterVol = defaults.quarterVolume
            self.eighthVol = defaults.eighthVolume
            self.sixteenthVol = defaults.sixteenthVolume
            self.accentVol = defaults.accentVolume
            self.quarterOn = defaults.quarterEnabled
            self.eighthOn = defaults.eighthEnabled
            self.sixteenthOn = defaults.sixteenthEnabled
            self.accentOn = defaults.accentEnabled
        }
    }

    private func parseClickSubdivisions(
        from slots: [PlaybackTrackSlot],
        bpm: Double,
        timeSignatureDenominator: Int
    ) -> ParsedClickSubdivisions {
        var result = ParsedClickSubdivisions(
            bpm: bpm,
            timeSignatureDenominator: timeSignatureDenominator
        )
        for slot in slots {
            let fnLower = slot.filename.lowercased()
            let vol = min(1.0, max(0.0, slot.volume))
            let enabled = !slot.isMuted && slot.volume > 0.001
            if fnLower == "quarter" {
                result.quarterVol = vol
                result.quarterOn = enabled
            } else if fnLower == "eighth" {
                result.eighthVol = vol
                result.eighthOn = enabled
            } else if fnLower == "sixteenth" {
                result.sixteenthVol = vol
                result.sixteenthOn = enabled
            } else if fnLower == "accents" {
                result.accentVol = vol
                result.accentOn = enabled
            }
        }
        return result
    }
    
    // MARK: - Step 1: Load Setlist Summaries
    
    public func fetchSetlists(dbURL: URL) throws -> [PlaybackSetlistSummary] {
        try withReadOnlySnapshot(dbURL: dbURL) { db in
            var results: [PlaybackSetlistSummary] = []
            var stmt: OpaquePointer?
            let sql = """
            SELECT sl.Z_PK, COALESCE(sl.ZSETLISTID, 0), COALESCE(sl.ZTITLE, 'Untitled Setlist'),
                   sl.ZPERFORMANCEDATE, sl.ZSERVICETYPETITLE, sl.ZNOTES, COUNT(s.Z_PK) AS song_cnt
            FROM ZSETLIST sl
            LEFT JOIN ZSONG s ON s.ZSETLIST = sl.Z_PK
            GROUP BY sl.Z_PK
            HAVING song_cnt > 0
            ORDER BY COALESCE(sl.ZPERFORMANCEDATE, 0) DESC, sl.Z_PK DESC
            """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw PlaybackImporterError.databaseOpenFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            
            while sqlite3_step(stmt) == SQLITE_ROW {
                let pk = sqlite3_column_int64(stmt, 0)
                let setlistId = sqlite3_column_int64(stmt, 1)
                let title = columnString(stmt, 2) ?? "Untitled Setlist"
                let perfDate = columnDate(stmt, 3)
                let serviceType = columnString(stmt, 4)
                let notes = columnString(stmt, 5)
                let songCount = Int(sqlite3_column_int64(stmt, 6))
                results.append(PlaybackSetlistSummary(
                    pk: pk,
                    setlistId: setlistId,
                    title: title,
                    performanceDate: perfDate,
                    serviceTypeTitle: serviceType,
                    notes: notes,
                    songCount: songCount
                ))
            }
            return results
        }
    }

    /// Quickly computes per-setlist and overall library audio readiness for Step 1 badges,
    /// deduplicating repeated songs across playlists so each unique song is inspected once.
    public func fetchAudioReadinessSummary(
        dbURL: URL,
        songsDirURL: URL,
        cloudSongsDir: URL?,
        localSongsDir: URL
    ) -> PlaybackLibraryAudioReadinessSummary {
        let candidates = loadLibrarySongCandidates(
            cloudSongsDir: cloudSongsDir,
            localSongsDir: localSongsDir
        )

        do {
            return try withReadOnlySnapshot(dbURL: dbURL) { db in
                let keyMap = loadKeyMap(db: db)
                let sql = """
                SELECT ZSETLIST, Z_PK, COALESCE(ZTITLE, 'Untitled Song'), COALESCE(ZARTISTNAME, ''),
                       COALESCE(ZCONTENTID, 0), COALESCE(ZCONTENTTYPEID, 0),
                       COALESCE(ZBPM, 120.0), COALESCE(ZKEYID, 0),
                       COALESCE(ZWORKINGCOPYARRANGEMENTID, 0), COALESCE(ZSTOREDBEHAVIORTYPE, 0)
                FROM ZSONG
                ORDER BY COALESCE(Z_PK, 0) DESC
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    return PlaybackLibraryAudioReadinessSummary(
                        bySetlistPK: [:],
                        uniqueLibrarySongCount: 0,
                        readyLibrarySongCount: 0,
                        libraryCandidates: candidates
                    )
                }
                defer { sqlite3_finalize(stmt) }

                var setlistTotals: [Int64: Int] = [:]
                var setlistReady: [Int64: Int] = [:]
                var uniqueSongByKey: [String: PlaybackUniqueSong] = [:]
                var setlistKeys: [(setlistPK: Int64, contentKey: String, isClickAndPad: Bool)] = []

                while sqlite3_step(stmt) == SQLITE_ROW {
                    let setlistPK = sqlite3_column_int64(stmt, 0)
                    let songPK = sqlite3_column_int64(stmt, 1)
                    let title = columnString(stmt, 2) ?? "Untitled Song"
                    let artist = columnString(stmt, 3) ?? ""
                    let contentId = sqlite3_column_int64(stmt, 4)
                    let contentTypeId = sqlite3_column_int64(stmt, 5)
                    let bpm = sqlite3_column_double(stmt, 6)
                    let keyId = sqlite3_column_int64(stmt, 7)
                    let workingArrId = sqlite3_column_int64(stmt, 8)
                    let behaviorType = sqlite3_column_int64(stmt, 9)

                    if setlistPK > 0 {
                        setlistTotals[setlistPK, default: 0] += 1
                    }

                    if Self.isClickAndPadSong(contentTypeId: contentTypeId, storedBehaviorType: behaviorType) {
                        if setlistPK > 0 {
                            setlistReady[setlistPK, default: 0] += 1
                            setlistKeys.append((setlistPK, "", true))
                        }
                        continue
                    }

                    let contentKey = Self.makeContentKey(
                        contentTypeId: contentTypeId,
                        contentId: contentId,
                        title: title,
                        artist: artist
                    )
                    if setlistPK > 0 {
                        setlistKeys.append((setlistPK, contentKey, false))
                    }

                    if uniqueSongByKey[contentKey] == nil {
                        let arrPK = resolveWorkingArrangementPK(db: db, songPK: songPK, workingArrId: workingArrId)
                        let tracks = arrPK.map {
                            fetchTrackSlots(
                                db: db,
                                arrangementPK: $0,
                                songsDirURL: songsDirURL,
                                contentTypeId: contentTypeId,
                                contentId: contentId
                            )
                        } ?? []
                        uniqueSongByKey[contentKey] = PlaybackUniqueSong(
                            id: contentKey,
                            representativeSongPK: songPK,
                            title: title,
                            artist: artist,
                            contentId: contentId,
                            contentTypeId: contentTypeId,
                            bpm: bpm > 0 ? bpm : 120.0,
                            musicalKey: keyMap[keyId] ?? "C",
                            artworkData: nil,
                            tracks: tracks,
                            isClickAndPad: false
                        )
                    }
                }

                let uniqueSongs = Array(uniqueSongByKey.values)
                let matches = matchLibrarySongs(
                    for: uniqueSongs,
                    candidates: candidates,
                    fallbackFolderRoot: nil
                )
                var isReadyByKey: [String: Bool] = [:]
                var readyLibraryCount = 0
                for match in matches {
                    let ready = match.song.hasCompletePlaybackAudio || match.matchedLibrarySong != nil
                    isReadyByKey[match.song.id] = ready
                    if ready { readyLibraryCount += 1 }
                }

                for entry in setlistKeys where !entry.isClickAndPad {
                    if isReadyByKey[entry.contentKey] == true {
                        setlistReady[entry.setlistPK, default: 0] += 1
                    }
                }

                var bySetlistPK: [Int64: PlaybackSetlistAudioReadiness] = [:]
                for (slPK, total) in setlistTotals {
                    bySetlistPK[slPK] = PlaybackSetlistAudioReadiness(
                        readySongCount: setlistReady[slPK, default: 0],
                        totalSongCount: total
                    )
                }

                return PlaybackLibraryAudioReadinessSummary(
                    bySetlistPK: bySetlistPK,
                    uniqueLibrarySongCount: uniqueSongs.count,
                    readyLibrarySongCount: readyLibraryCount,
                    libraryCandidates: candidates
                )
            }
        } catch {
            return PlaybackLibraryAudioReadinessSummary(
                bySetlistPK: [:],
                uniqueLibrarySongCount: 0,
                readyLibrarySongCount: 0,
                libraryCandidates: candidates
            )
        }
    }
    
    // MARK: - Step 2/3: Inspect Unique Songs in Selected Setlists
    
    public func fetchAllUniqueSongs(dbURL: URL, songsDirURL: URL, includeClickAndPad: Bool = false) throws -> [PlaybackUniqueSong] {
        return try withReadOnlySnapshot(dbURL: dbURL) { db in
            let keyMap = loadKeyMap(db: db)
            let timeSigMap = loadTimeSignatureMetadataMap(db: db)
            
            let sql = """
            SELECT Z_PK, COALESCE(ZTITLE, 'Untitled Song'), COALESCE(ZARTISTNAME, ''),
                   COALESCE(ZCONTENTID, 0), COALESCE(ZCONTENTTYPEID, 0),
                   COALESCE(ZBPM, 120.0), COALESCE(ZKEYID, 0),
                   COALESCE(ZWORKINGCOPYARRANGEMENTID, 0), ZARTWORKDATA,
                   ZCUSTOMNAME, COALESCE(ZSTOREDBEHAVIORTYPE, 0), ZTIMESIGNATURESDATA,
                   COALESCE(ZSTOREDTIMESIGNATUREIDORIGINAL, 0), ZSTOREDARRANGEMENTSNAPSHOTS
            FROM ZSONG
            ORDER BY COALESCE(Z_PK, 0) DESC
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw PlaybackImporterError.databaseOpenFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            
            var seenKeys = Set<String>()
            var uniqueSongs: [PlaybackUniqueSong] = []
            
            while sqlite3_step(stmt) == SQLITE_ROW {
                let songPK = sqlite3_column_int64(stmt, 0)
                let title = columnString(stmt, 1) ?? "Untitled Song"
                let artist = columnString(stmt, 2) ?? ""
                let contentId = sqlite3_column_int64(stmt, 3)
                let contentTypeId = sqlite3_column_int64(stmt, 4)
                let bpm = sqlite3_column_double(stmt, 5)
                let keyId = sqlite3_column_int64(stmt, 6)
                let workingArrId = sqlite3_column_int64(stmt, 7)
                let artwork = columnData(stmt, 8)
                let customName = columnString(stmt, 9)
                let behaviorType = sqlite3_column_int64(stmt, 10)
                let timeSignaturesData = columnData(stmt, 11)
                let storedTimeSigId = sqlite3_column_int64(stmt, 12)
                let snapshotsData = columnData(stmt, 13)
                
                if Self.isClickAndPadSong(contentTypeId: contentTypeId, storedBehaviorType: behaviorType) {
                    guard includeClickAndPad else { continue }
                    let safeBpm = max(20.0, min(300.0, bpm > 0 ? bpm : 120.0))
                    let ts = resolveClickAndPadTimeSignature(
                        timeSignaturesData: timeSignaturesData,
                        storedTimeSigId: storedTimeSigId,
                        rawTitle: title,
                        timeSigMap: timeSigMap
                    )
                    let displayTitle = resolveClickAndPadTitle(
                        customName: customName,
                        snapshotsData: snapshotsData,
                        rawTitle: title,
                        bpm: safeBpm,
                        tsNum: ts.num,
                        tsDen: ts.den
                    )
                    let arrPK = resolveWorkingArrangementPK(db: db, songPK: songPK, workingArrId: workingArrId)
                    let arrSettings = arrPK.flatMap { fetchArrangementSettings(db: db, arrangementPK: $0) }
                    let ambientPadEnabled = arrSettings?.includePad ?? false
                    let effectiveKey = ambientPadEnabled ? (keyMap[keyId] ?? "C") : ""
                    let contentKey = "clickpad|\(displayTitle.lowercased())|\(Int((safeBpm * 100.0).rounded()))|\(ts.num)/\(ts.den)|\(effectiveKey)"
                    guard !seenKeys.contains(contentKey) else { continue }
                    seenKeys.insert(contentKey)
                    
                    uniqueSongs.append(PlaybackUniqueSong(
                        id: contentKey,
                        representativeSongPK: songPK,
                        title: displayTitle,
                        artist: "",
                        contentId: contentId,
                        contentTypeId: contentTypeId,
                        bpm: safeBpm,
                        musicalKey: effectiveKey,
                        artworkData: nil,
                        tracks: [],
                        isClickAndPad: true,
                        timeSignatureNumerator: ts.num,
                        timeSignatureDenominator: ts.den
                    ))
                    continue
                }
                
                let contentKey = Self.makeContentKey(contentTypeId: contentTypeId, contentId: contentId, title: title, artist: artist)
                guard !seenKeys.contains(contentKey) else { continue }
                seenKeys.insert(contentKey)
                
                let arrPK = resolveWorkingArrangementPK(db: db, songPK: songPK, workingArrId: workingArrId)
                let tracks = arrPK.map {
                    fetchTrackSlots(db: db, arrangementPK: $0, songsDirURL: songsDirURL, contentTypeId: contentTypeId, contentId: contentId)
                } ?? []
                let firstTS = parseTimeSignaturesJSON(timeSignaturesData).first
                
                uniqueSongs.append(PlaybackUniqueSong(
                    id: contentKey,
                    representativeSongPK: songPK,
                    title: title,
                    artist: artist,
                    contentId: contentId,
                    contentTypeId: contentTypeId,
                    bpm: bpm > 0 ? bpm : 120.0,
                    musicalKey: keyMap[keyId] ?? "C",
                    artworkData: artwork,
                    tracks: tracks,
                    isClickAndPad: false,
                    timeSignatureNumerator: firstTS?.numerator ?? 4,
                    timeSignatureDenominator: firstTS?.denominator ?? 4
                ))
            }
            
            return uniqueSongs.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
    }

    public func fetchUniqueSongs(dbURL: URL, songsDirURL: URL, forSetlistPKs pks: [Int64]) throws -> [PlaybackUniqueSong] {
        guard !pks.isEmpty else { return [] }
        return try withReadOnlySnapshot(dbURL: dbURL) { db in
            let keyMap = loadKeyMap(db: db)
            let timeSigMap = loadTimeSignatureMetadataMap(db: db)
            let placeholders = pks.map { _ in "?" }.joined(separator: ",")
            
            let sql = """
            SELECT Z_PK, COALESCE(ZTITLE, 'Untitled Song'), COALESCE(ZARTISTNAME, ''),
                   COALESCE(ZCONTENTID, 0), COALESCE(ZCONTENTTYPEID, 0),
                   COALESCE(ZBPM, 120.0), COALESCE(ZKEYID, 0),
                   COALESCE(ZWORKINGCOPYARRANGEMENTID, 0), ZARTWORKDATA,
                   ZCUSTOMNAME, COALESCE(ZSTOREDBEHAVIORTYPE, 0), ZTIMESIGNATURESDATA,
                   COALESCE(ZSTOREDTIMESIGNATUREIDORIGINAL, 0), ZSTOREDARRANGEMENTSNAPSHOTS
            FROM ZSONG
            WHERE ZSETLIST IN (\(placeholders))
            ORDER BY ZSETLIST, COALESCE(Z_FOK_SETLIST, ZORDER, Z_PK)
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw PlaybackImporterError.databaseOpenFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            for (i, pk) in pks.enumerated() {
                sqlite3_bind_int64(stmt, Int32(i + 1), pk)
            }
            
            var seenKeys = Set<String>()
            var uniqueSongs: [PlaybackUniqueSong] = []
            
            while sqlite3_step(stmt) == SQLITE_ROW {
                let songPK = sqlite3_column_int64(stmt, 0)
                let title = columnString(stmt, 1) ?? "Untitled Song"
                let artist = columnString(stmt, 2) ?? ""
                let contentId = sqlite3_column_int64(stmt, 3)
                let contentTypeId = sqlite3_column_int64(stmt, 4)
                let bpm = sqlite3_column_double(stmt, 5)
                let keyId = sqlite3_column_int64(stmt, 6)
                let workingArrId = sqlite3_column_int64(stmt, 7)
                let artwork = columnData(stmt, 8)
                let customName = columnString(stmt, 9)
                let behaviorType = sqlite3_column_int64(stmt, 10)
                let timeSignaturesData = columnData(stmt, 11)
                let storedTimeSigId = sqlite3_column_int64(stmt, 12)
                let snapshotsData = columnData(stmt, 13)
                
                if Self.isClickAndPadSong(contentTypeId: contentTypeId, storedBehaviorType: behaviorType) {
                    let safeBpm = max(20.0, min(300.0, bpm > 0 ? bpm : 120.0))
                    let ts = resolveClickAndPadTimeSignature(
                        timeSignaturesData: timeSignaturesData,
                        storedTimeSigId: storedTimeSigId,
                        rawTitle: title,
                        timeSigMap: timeSigMap
                    )
                    let displayTitle = resolveClickAndPadTitle(
                        customName: customName,
                        snapshotsData: snapshotsData,
                        rawTitle: title,
                        bpm: safeBpm,
                        tsNum: ts.num,
                        tsDen: ts.den
                    )
                    let arrPK = resolveWorkingArrangementPK(db: db, songPK: songPK, workingArrId: workingArrId)
                    let arrSettings = arrPK.flatMap { fetchArrangementSettings(db: db, arrangementPK: $0) }
                    let ambientPadEnabled = arrSettings?.includePad ?? false
                    let effectiveKey = ambientPadEnabled ? (keyMap[keyId] ?? "C") : ""
                    let contentKey = "clickpad|\(displayTitle.lowercased())|\(Int((safeBpm * 100.0).rounded()))|\(ts.num)/\(ts.den)|\(effectiveKey)"
                    guard !seenKeys.contains(contentKey) else { continue }
                    seenKeys.insert(contentKey)
                    
                    uniqueSongs.append(PlaybackUniqueSong(
                        id: contentKey,
                        representativeSongPK: songPK,
                        title: displayTitle,
                        artist: "",
                        contentId: contentId,
                        contentTypeId: contentTypeId,
                        bpm: safeBpm,
                        musicalKey: effectiveKey,
                        artworkData: nil,
                        tracks: [],
                        isClickAndPad: true,
                        timeSignatureNumerator: ts.num,
                        timeSignatureDenominator: ts.den
                    ))
                    continue
                }
                
                let contentKey = Self.makeContentKey(contentTypeId: contentTypeId, contentId: contentId, title: title, artist: artist)
                guard !seenKeys.contains(contentKey) else { continue }
                seenKeys.insert(contentKey)
                
                let arrPK = resolveWorkingArrangementPK(db: db, songPK: songPK, workingArrId: workingArrId)
                let tracks = arrPK.map {
                    fetchTrackSlots(db: db, arrangementPK: $0, songsDirURL: songsDirURL, contentTypeId: contentTypeId, contentId: contentId)
                } ?? []
                let firstTS = parseTimeSignaturesJSON(timeSignaturesData).first
                
                uniqueSongs.append(PlaybackUniqueSong(
                    id: contentKey,
                    representativeSongPK: songPK,
                    title: title,
                    artist: artist,
                    contentId: contentId,
                    contentTypeId: contentTypeId,
                    bpm: bpm > 0 ? bpm : 120.0,
                    musicalKey: keyMap[keyId] ?? "C",
                    artworkData: artwork,
                    tracks: tracks,
                    isClickAndPad: false,
                    timeSignatureNumerator: firstTS?.numerator ?? 4,
                    timeSignatureDenominator: firstTS?.denominator ?? 4
                ))
            }
            return uniqueSongs
        }
    }
    
    private static func makeContentKey(contentTypeId: Int64, contentId: Int64, title: String, artist: String) -> String {
        if contentId > 0 {
            return "\(contentTypeId)-\(contentId)"
        }
        return "\(title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))|\(artist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines))"
    }
    
    private func resolveWorkingArrangementPK(db: OpaquePointer, songPK: Int64, workingArrId: Int64) -> Int64? {
        var stmt: OpaquePointer?
        let sql = """
        SELECT Z_PK FROM ZSONGARRANGEMENT
        WHERE ZSONG = ?
        ORDER BY CASE WHEN ZID = ? THEN 0 ELSE 1 END, Z_PK DESC
        LIMIT 1
        """
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(stmt, 1, songPK)
        sqlite3_bind_int64(stmt, 2, workingArrId)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return sqlite3_column_int64(stmt, 0)
        }
        return nil
    }
    
    private func findSongCacheFolder(songsDirURL: URL, contentTypeId: Int64, contentId: Int64) -> URL? {
        guard contentId > 0 else { return nil }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: songsDirURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        let prefix = "\(contentTypeId)-\(contentId)-"
        let exact = "\(contentTypeId)-\(contentId)"
        return contents.first { url in
            let name = url.lastPathComponent
            return name == exact || name.hasPrefix(prefix)
        }
    }
    
    private func fetchTrackSlots(
        db: OpaquePointer,
        arrangementPK: Int64,
        songsDirURL: URL,
        contentTypeId: Int64,
        contentId: Int64
    ) -> [PlaybackTrackSlot] {
        let songFolder = findSongCacheFolder(songsDirURL: songsDirURL, contentTypeId: contentTypeId, contentId: contentId)
        var slots: [PlaybackTrackSlot] = []
        var stmt: OpaquePointer?
        let sql = """
        SELECT Z_PK, COALESCE(ZTITLE, ''), COALESCE(ZSTOREDABBREVIATION, ''),
               COALESCE(ZVOLUME, 0.8), COALESCE(ZISMUTED, 0), COALESCE(ZISCLICKORGUIDE, 0),
               COALESCE(ZFILENAME, ''), COALESCE(ZORDERBY, 0), COALESCE(ZSTOREDUUID, ''),
               COALESCE(ZPARTID, 0)
        FROM ZSONGTRACK
        WHERE ZARRANGEMENT = ?
        ORDER BY ZORDERBY, Z_PK
        """
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(stmt, 1, arrangementPK)
        
        while sqlite3_step(stmt) == SQLITE_ROW {
            let pk = sqlite3_column_int64(stmt, 0)
            let title = columnString(stmt, 1) ?? ""
            let abbr = columnString(stmt, 2) ?? ""
            let volume = Float(sqlite3_column_double(stmt, 3))
            let isMuted = sqlite3_column_int64(stmt, 4) != 0
            let isClickOrGuide = sqlite3_column_int64(stmt, 5) != 0
            let filename = columnString(stmt, 6) ?? ""
            let orderBy = Int(sqlite3_column_int64(stmt, 7))
            let storedUUID = columnString(stmt, 8) ?? ""
            let partId = Int(sqlite3_column_int64(stmt, 9))
            
            // Skip unnamed internal Left/Right master bus stubs and "Original Song" reference track
            if title.isEmpty && filename.isEmpty { continue }
            if title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "original song" { continue }
            
            var localM4A: URL? = nil
            if filename.lowercased().hasSuffix(".m4a"),
               filename.lowercased() != "silence-long.m4a",
               let folder = songFolder {
                let candidate = folder.appendingPathComponent(filename)
                if FileManager.default.isReadableFile(atPath: candidate.path) {
                    localM4A = candidate
                }
            }
            
            slots.append(PlaybackTrackSlot(
                pk: pk,
                title: title.isEmpty ? filename : title,
                abbreviation: abbr,
                volume: volume,
                isMuted: isMuted,
                isClickOrGuide: isClickOrGuide,
                filename: filename,
                orderBy: orderBy,
                partId: partId,
                storedUUID: storedUUID,
                localM4AURL: localM4A
            ))
        }
        return slots
    }
    
    // MARK: - Cloud & Local Song Library Matching (Option A)

    private static let editionTokens: Set<String> = [
        "live", "studio", "acoustic", "radio", "reimagined", "sessions", "session",
        "spanish", "espanol", "remix", "instrumental", "unplugged", "deluxe", "encore"
    ]

    public func loadLibrarySongCandidates(cloudSongsDir: URL?, localSongsDir: URL) -> [LibrarySongCandidate] {
        var results: [LibrarySongCandidate] = []
        if let cloudDir = cloudSongsDir {
            results.append(contentsOf: scanLibrarySongCandidates(in: cloudDir, source: .cloud))
        }
        results.append(contentsOf: scanLibrarySongCandidates(in: localSongsDir, source: .local))
        return results.sorted { a, b in
            if a.source != b.source {
                return a.source == .cloud
            }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    private func scanLibrarySongCandidates(in directory: URL, source: LibrarySource) -> [LibrarySongCandidate] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path),
              let items = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var candidates: [LibrarySongCandidate] = []
        for url in items {
            let ext = url.pathExtension.lowercased()
            guard ext == "pbsong" || ext == "multitrack" else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            let downloaded = LibraryBrowserManager.checkIsDownloaded(at: url)

            var jsonData: Data? = nil
            if isDir.boolValue {
                let jsonURL = url.appendingPathComponent("song.json")
                if source == .cloud && !LibraryBrowserManager.checkIsDownloaded(at: jsonURL) {
                    LibraryBrowserManager.triggerCloudDownload(at: jsonURL)
                }
                jsonData = try? Data(contentsOf: jsonURL)
            } else if downloaded {
                let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_lib_scan_\(UUID().uuidString)")
                defer { try? fm.removeItem(at: tempDir) }
                try? PlaybackFileManager.shared.unzipSelectedEntries(
                    archiveURL: url,
                    entryPatterns: ["song.json"],
                    toFolderURL: tempDir,
                    requiredRelativeFile: "song.json"
                )
                jsonData = try? Data(contentsOf: tempDir.appendingPathComponent("song.json"))
            }

            if let data = jsonData,
               let meta = try? JSONDecoder().decode(SongPackageMetadata.self, from: data) {
                let title = meta.title.isEmpty ? url.deletingPathExtension().lastPathComponent : meta.title
                candidates.append(LibrarySongCandidate(
                    url: url,
                    title: title,
                    artist: meta.artist,
                    bpm: meta.bpm,
                    originalBPM: meta.originalBPM,
                    timeSignatureNumerator: meta.timeSignatureNumerator,
                    timeSignatureDenominator: meta.timeSignatureDenominator,
                    musicalKey: meta.musicalKey,
                    source: source,
                    isDownloaded: downloaded,
                    playbackContentKey: meta.playbackContentKey
                ))
            }
        }
        return candidates
    }

    private func normalizedSongText(_ raw: String) -> String {
        let folded = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let allowed = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(allowed)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private func splitTitleAndEditions(_ raw: String) -> (base: String, editions: Set<String>) {
        var working = raw
        var editions = Set<String>()

        if let parenRegex = try? NSRegularExpression(pattern: #"\(([^)]*)\)|\[([^\]]*)\]"#) {
            let ns = working as NSString
            let matches = parenRegex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let inner = ns.substring(with: m.range)
                let tokens = normalizedSongText(inner).split(separator: " ").map(String.init)
                let foundEditions = tokens.filter { Self.editionTokens.contains($0) }
                if !foundEditions.isEmpty {
                    editions.formUnion(foundEditions)
                    working = (working as NSString).replacingCharacters(in: m.range, with: " ")
                }
            }
        }

        let normTokens = normalizedSongText(working).split(separator: " ").map(String.init)
        var baseTokens: [String] = []
        for token in normTokens {
            if Self.editionTokens.contains(token) && !baseTokens.isEmpty {
                editions.insert(token)
            } else {
                baseTokens.append(token)
            }
        }
        return (baseTokens.joined(separator: " "), editions)
    }

    private func normalizedArtistTokens(_ raw: String) -> [String] {
        let cleaned = normalizedSongText(raw)
        let ignore: Set<String> = ["feat", "ft", "featuring", "and", "with", "the"]
        return cleaned.split(separator: " ").map(String.init).filter { !ignore.contains($0) }
    }

    private func artistsMatch(_ a: String, _ b: String) -> Bool {
        let na = normalizedSongText(a)
        let nb = normalizedSongText(b)
        guard !na.isEmpty && !nb.isEmpty else { return false }
        if na == nb || na.contains(nb) || nb.contains(na) { return true }
        let ta = Set(normalizedArtistTokens(a))
        let tb = Set(normalizedArtistTokens(b))
        guard !ta.isEmpty && !tb.isEmpty else { return false }
        let overlap = ta.intersection(tb).count
        let minCount = min(ta.count, tb.count)
        return overlap > 0 && Double(overlap) / Double(minCount) >= 0.6
    }

    public func scoreLibraryCandidate(_ candidate: LibrarySongCandidate, for song: PlaybackUniqueSong) -> LibraryMatchScore {
        if let candKey = candidate.playbackContentKey, !candKey.isEmpty, candKey == song.id {
            return LibraryMatchScore(
                score: 1000.0 + (candidate.source == .cloud ? 4.0 : 0.0),
                isExactContentKey: true,
                titleMatches: true,
                artistMatches: true,
                bpmClose: true
            )
        }

        let songFull = normalizedSongText(song.title)
        let candFull = normalizedSongText(candidate.title)
        guard !songFull.isEmpty && !candFull.isEmpty else {
            return LibraryMatchScore(score: 0, isExactContentKey: false, titleMatches: false, artistMatches: false, bpmClose: false)
        }

        let songSplit = splitTitleAndEditions(song.title)
        let candSplit = splitTitleAndEditions(candidate.title)

        var score: Double = 0
        var titleMatches = false

        if songFull == candFull {
            score += 100.0
            titleMatches = true
        } else if !songSplit.base.isEmpty && songSplit.base == candSplit.base {
            score += 80.0
            titleMatches = true
            if !songSplit.editions.isEmpty || !candSplit.editions.isEmpty {
                if songSplit.editions == candSplit.editions {
                    score += 15.0
                } else if !songSplit.editions.isEmpty && !candSplit.editions.isEmpty {
                    score -= 15.0
                }
            }
        } else {
            let sTokens = Set(songSplit.base.split(separator: " ").map(String.init))
            let cTokens = Set(candSplit.base.split(separator: " ").map(String.init))
            let unionCount = sTokens.union(cTokens).count
            let overlap = sTokens.intersection(cTokens).count
            if unionCount > 0 && Double(overlap) / Double(unionCount) >= 0.85 {
                score += 65.0
                titleMatches = true
            } else {
                return LibraryMatchScore(score: 0, isExactContentKey: false, titleMatches: false, artistMatches: false, bpmClose: false)
            }
        }

        let hasBothArtists = !normalizedSongText(song.artist).isEmpty && !normalizedSongText(candidate.artist).isEmpty
        let artistMatches = hasBothArtists && artistsMatch(song.artist, candidate.artist)
        if hasBothArtists {
            score += artistMatches ? 50.0 : -35.0
        }

        let candBPM = candidate.originalBPM > 0 ? candidate.originalBPM : candidate.bpm
        let bpmDiff = abs(candBPM - song.bpm)
        let halfDoubleDiff = min(abs(candBPM * 2.0 - song.bpm), abs(candBPM * 0.5 - song.bpm))
        let effectiveBPMDiff = min(bpmDiff, halfDoubleDiff)
        let bpmClose = effectiveBPMDiff <= 5.0
        if effectiveBPMDiff <= 2.0 {
            score += 25.0
        } else if effectiveBPMDiff <= 5.0 {
            score += 10.0
        } else if effectiveBPMDiff > 8.0 {
            score -= 20.0
        }

        if candidate.timeSignatureNumerator == song.timeSignatureNumerator &&
            candidate.timeSignatureDenominator == song.timeSignatureDenominator {
            score += 10.0
        } else {
            score -= 15.0
        }

        if !song.musicalKey.isEmpty && !candidate.musicalKey.isEmpty &&
            song.musicalKey.caseInsensitiveCompare(candidate.musicalKey) == .orderedSame {
            score += 5.0
        }

        if candidate.source == .cloud {
            score += 4.0
        }

        return LibraryMatchScore(
            score: max(0, score),
            isExactContentKey: false,
            titleMatches: titleMatches,
            artistMatches: artistMatches,
            bpmClose: bpmClose
        )
    }

    private func isSameSongDifferentSource(_ a: LibrarySongCandidate, _ b: LibrarySongCandidate) -> Bool {
        guard a.source != b.source else { return false }
        let ta = normalizedSongText(a.title)
        let tb = normalizedSongText(b.title)
        guard ta == tb else { return false }
        let aa = normalizedSongText(a.artist)
        let ab = normalizedSongText(b.artist)
        guard aa == ab || aa.isEmpty || ab.isEmpty else { return false }
        let bpmA = a.originalBPM > 0 ? a.originalBPM : a.bpm
        let bpmB = b.originalBPM > 0 ? b.originalBPM : b.bpm
        return abs(bpmA - bpmB) <= 1.0
    }

    public func matchLibrarySongs(
        for songs: [PlaybackUniqueSong],
        candidates: [LibrarySongCandidate],
        fallbackFolderRoot: URL?
    ) -> [PlaybackSongMatch] {
        let needsDiskScan = fallbackFolderRoot != nil && songs.contains { !$0.isClickAndPad }
        let candidateFolders = (needsDiskScan ? fallbackFolderRoot.map { collectAudioFolders(under: $0) } : nil) ?? []

        return songs.map { song in
            if song.isClickAndPad {
                return buildMatchState(for: song, folderURL: nil)
            }

            let scored = candidates
                .map { (candidate: $0, eval: scoreLibraryCandidate($0, for: song)) }
                .filter { $0.eval.score > 0 }
                .sorted { lhs, rhs in
                    if lhs.eval.score != rhs.eval.score {
                        return lhs.eval.score > rhs.eval.score
                    }
                    if lhs.candidate.source != rhs.candidate.source {
                        return lhs.candidate.source == .cloud
                    }
                    return lhs.candidate.title.localizedCaseInsensitiveCompare(rhs.candidate.title) == .orderedAscending
                }

            let topRankedCandidates = Array(scored.prefix(6).map { $0.candidate })
            if let top = scored.first {
                let runnerUpDiff: Double? = scored.dropFirst().first(where: { !isSameSongDifferentSource(top.candidate, $0.candidate) })
                    .map { top.eval.score - $0.eval.score }

                let artistSatisfied = top.eval.artistMatches ||
                    normalizedSongText(song.artist).isEmpty ||
                    normalizedSongText(top.candidate.artist).isEmpty
                let noCloseCompetitor = runnerUpDiff.map { $0 >= 25.0 } ?? true

                let isHighConfidence = top.eval.isExactContentKey || (
                    top.eval.score >= 120.0 &&
                    top.eval.titleMatches &&
                    artistSatisfied &&
                    top.eval.bpmClose &&
                    noCloseCompetitor
                )

                if isHighConfidence {
                    return PlaybackSongMatch(
                        song: song,
                        matchedFolderURL: nil,
                        trackFileMatches: [:],
                        availableAudioFiles: [],
                        matchedLibrarySong: top.candidate,
                        libraryMatchConfidence: .high,
                        libraryCandidates: topRankedCandidates
                    )
                }

                if top.eval.score >= 60.0 {
                    let bestFolder = fallbackFolderRoot != nil ? findBestMatchingFolder(for: song, in: candidateFolders) : nil
                    var fallbackState = buildMatchState(for: song, folderURL: bestFolder)
                    fallbackState.libraryMatchConfidence = .ambiguous
                    fallbackState.libraryCandidates = topRankedCandidates
                    return fallbackState
                }
            }

            let bestFolder = fallbackFolderRoot != nil ? findBestMatchingFolder(for: song, in: candidateFolders) : nil
            var state = buildMatchState(for: song, folderURL: bestFolder)
            state.libraryCandidates = topRankedCandidates
            return state
        }
    }

    public func buildSongFromLibraryMatch(
        libraryCandidate: LibrarySongCandidate,
        targetKey: String,
        targetBPM: Double,
        contentKey: String,
        transitionType: SongTransitionType? = nil,
        continuePad: Bool? = nil,
        endFadeOutEnabled: Bool? = nil
    ) throws -> (song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer]) {
        let loaded = try PlaybackFileManager.shared.loadSongPackage(from: libraryCandidate.url)
        var song = loaded.song
        if !targetKey.isEmpty {
            song.transposeSemitones = computeSemitoneDelta(from: song.musicalKey, to: targetKey)
        }
        if targetBPM > 0 && abs(targetBPM - song.bpm) > 0.25 {
            song.bpm = targetBPM
        }
        if let transitionType {
            song.transitionType = transitionType
        }
        if let continuePad {
            song.continuePad = Self.transitionSupportsContinuePad(song.transitionType) ? continuePad : false
        } else if !Self.transitionSupportsContinuePad(song.transitionType) {
            song.continuePad = false
        }
        if let endFadeOutEnabled {
            song.endFadeOutEnabled = endFadeOutEnabled
        }
        if song.playbackContentKey == nil || song.playbackContentKey?.isEmpty == true {
            song.playbackContentKey = contentKey
        }
        if song.sourceSongId == nil {
            song.sourceSongId = song.id
        }
        let tracks = loaded.tracks.map { $0.0 }
        let buffers = Dictionary(uniqueKeysWithValues: loaded.tracks.map { ($0.0.id, $0.1) })
        return (song: song, tracks: tracks, buffers: buffers)
    }

    // MARK: - Smart Folder & Track Auto-Matching
    
    public func scanAudioLibrary(rootURL: URL, for songs: [PlaybackUniqueSong]) -> [PlaybackSongMatch] {
        let needsDiskScan = songs.contains { !$0.isClickAndPad }
        let candidateFolders = needsDiskScan ? collectAudioFolders(under: rootURL) : []
        return songs.map { song in
            if song.isClickAndPad {
                return buildMatchState(for: song, folderURL: nil)
            }
            let bestFolder = findBestMatchingFolder(for: song, in: candidateFolders)
            return buildMatchState(for: song, folderURL: bestFolder)
        }
    }
    
    public func buildMatchState(for song: PlaybackUniqueSong, folderURL: URL?) -> PlaybackSongMatch {
        guard !song.isClickAndPad, let folderURL = folderURL else {
            return PlaybackSongMatch(song: song, matchedFolderURL: nil, trackFileMatches: [:], availableAudioFiles: [])
        }
        let audioFiles = audioFilesInFolder(folderURL)
        let matches = autoMatchTracks(audioFiles: audioFiles, tracks: song.tracks)
        return PlaybackSongMatch(
            song: song,
            matchedFolderURL: folderURL,
            trackFileMatches: matches,
            availableAudioFiles: audioFiles
        )
    }
    
    private func collectAudioFolders(under rootURL: URL) -> [URL] {
        let fm = FileManager.default
        var folders: [URL] = []
        var visited = Set<URL>()
        
        func scan(_ dir: URL, depth: Int) {
            guard depth <= 3, !visited.contains(dir) else { return }
            visited.insert(dir)
            
            // Never treat the parent rootURL itself as a song folder if it contains subdirectories
            // (e.g. STEMS/<Song Title>/multitracks/*.wav).
            if dir != rootURL {
                if resolvedStemSubfolder(in: dir) != nil || !directAudioFiles(in: dir).isEmpty {
                    folders.append(dir)
                    return
                }
            }
            
            guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                if dir == rootURL && !directAudioFiles(in: dir).isEmpty {
                    folders.append(dir)
                }
                return
            }
            var hasSubdir = false
            for child in children {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue {
                    hasSubdir = true
                    scan(child, depth: depth + 1)
                }
            }
            if dir == rootURL && !hasSubdir && !directAudioFiles(in: dir).isEmpty {
                folders.append(dir)
            }
        }
        
        scan(rootURL, depth: 0)
        return folders
    }
    
    private func directAudioFiles(in folderURL: URL) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        return items.filter { url in
            Self.audioExtensions.contains(url.pathExtension.lowercased())
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    
    private func resolvedStemSubfolder(in folderURL: URL) -> URL? {
        let fm = FileManager.default
        let preferredNames = ["multitracks", "multitrack", "stems", "tracks", "audio", "wav", "m4a"]
        guard let children = try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        
        var bestSubfolder: URL? = nil
        var bestScore = -1
        
        for child in children {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
            
            let lowerName = child.lastPathComponent.lowercased()
            let isPreferred = preferredNames.contains(where: { lowerName.contains($0) })
            let direct = directAudioFiles(in: child)
            if !direct.isEmpty && (isPreferred || children.count == 1) {
                let score = (isPreferred ? 1000 : 0) + direct.count
                if score > bestScore {
                    bestScore = score
                    bestSubfolder = child
                }
            }
        }
        return bestSubfolder
    }
    
    private func audioFilesInFolder(_ folderURL: URL) -> [URL] {
        // Always prefer a dedicated "MultiTracks" / "Stems" subfolder if present
        // (so stray files in the parent song folder don't shadow the stems folder).
        if let sub = resolvedStemSubfolder(in: folderURL) {
            let subFiles = directAudioFiles(in: sub)
            if !subFiles.isEmpty {
                return subFiles
            }
        }
        return directAudioFiles(in: folderURL)
    }
    
    private func highResArtworkData(in folderURL: URL?) -> Data? {
        guard let folderURL = folderURL else { return nil }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        let imageExts: Set<String> = ["jpg", "jpeg", "png"]
        let images = items.filter { imageExts.contains($0.pathExtension.lowercased()) }
        let preferred = images.first {
            let n = $0.deletingPathExtension().lastPathComponent.lowercased()
            return n.contains("album") || n.contains("artwork") || n.contains("cover")
        } ?? images.first
        if let imgURL = preferred, let data = try? Data(contentsOf: imgURL), !data.isEmpty {
            return data
        }
        return nil
    }
    
    private func findBestMatchingFolder(for song: PlaybackUniqueSong, in folders: [URL]) -> URL? {
        let targetTokens = normalizedTokens(song.title)
        guard !targetTokens.isEmpty else { return nil }
        let artistTokens = normalizedTokens(song.artist)
        
        var bestURL: URL? = nil
        var bestScore: Double = 0.0
        
        for folder in folders {
            let folderTokens = normalizedTokens(folder.lastPathComponent)
            guard !folderTokens.isEmpty else { continue }
            
            let overlap = targetTokens.intersection(folderTokens).count
            guard overlap > 0 else { continue }
            
            var score = Double(overlap) / Double(targetTokens.count)
            // Bonus for matching artist or exact normalized substring
            let normTitle = normalizedString(song.title)
            let normFolder = normalizedString(folder.lastPathComponent)
            if normFolder == normTitle {
                score += 1.0
            } else if normFolder.contains(normTitle) || normTitle.contains(normFolder) {
                score += 0.4
            }
            if !artistTokens.isEmpty && !artistTokens.intersection(folderTokens).isEmpty {
                score += 0.25
            }
            
            if score >= 0.75 && score > bestScore {
                bestScore = score
                bestURL = folder
            }
        }
        return bestURL
    }
    
    func autoMatchTracks(audioFiles: [URL], tracks: [PlaybackTrackSlot]) -> [Int64: URL] {
        var result: [Int64: URL] = [:]
        var usedFiles = Set<URL>()
        
        // Pass 1: exact normalized name match
        for track in tracks where track.needsUserAudio {
            let trackNorm = normalizedStemName(track.title)
            guard !trackNorm.isEmpty else { continue }
            if let exact = audioFiles.first(where: { !usedFiles.contains($0) && normalizedStemName($0.deletingPathExtension().lastPathComponent) == trackNorm }) {
                result[track.pk] = exact
                usedFiles.insert(exact)
            }
        }
        
        // Pass 1b: space-stripped exact match (e.g. "VoxChop" <-> "Vox Chop", "SynthBass" <-> "Synth Bass")
        // Also checks Playback's stored filename as a fallback candidate.
        for track in tracks where track.needsUserAudio && result[track.pk] == nil {
            let titleSquashed = squashedStemName(track.title)
            let storedFileBase = track.isSilencePlaceholder
                ? ""
                : URL(fileURLWithPath: track.filename).deletingPathExtension().lastPathComponent
            let fileSquashed = squashedStemName(storedFileBase)
            guard !titleSquashed.isEmpty || !fileSquashed.isEmpty else { continue }
            
            if let matched = audioFiles.first(where: { file in
                guard !usedFiles.contains(file) else { return false }
                let candidateSquashed = squashedStemName(file.deletingPathExtension().lastPathComponent)
                guard !candidateSquashed.isEmpty else { return false }
                return (!titleSquashed.isEmpty && candidateSquashed == titleSquashed) ||
                       (!fileSquashed.isEmpty && candidateSquashed == fileSquashed)
            }) {
                result[track.pk] = matched
                usedFiles.insert(matched)
            }
        }
        
        // Pass 2: camelCase/number-split token & alias similarity match (with numeric-part guard)
        for track in tracks where track.needsUserAudio && result[track.pk] == nil {
            let trackTokens = stemAliasTokens(track.title)
            guard !trackTokens.isEmpty else { continue }
            let trackNums = extractNumericTokens(track.title)
            
            var bestFile: URL? = nil
            var bestScore: Double = 0.0
            for file in audioFiles where !usedFiles.contains(file) {
                let fileBase = file.deletingPathExtension().lastPathComponent
                let fileNums = extractNumericTokens(fileBase)
                if !trackNums.isEmpty && !fileNums.isEmpty && trackNums.isDisjoint(with: fileNums) {
                    continue
                }
                let fileTokens = stemAliasTokens(fileBase)
                guard !fileTokens.isEmpty else { continue }
                let overlap = trackTokens.intersection(fileTokens).count
                guard overlap > 0 else { continue }
                let union = trackTokens.union(fileTokens).count
                let score = Double(overlap) / Double(max(1, union))
                if score > bestScore && score >= 0.45 {
                    bestScore = score
                    bestFile = file
                }
            }
            if let matched = bestFile {
                result[track.pk] = matched
                usedFiles.insert(matched)
            }
        }
        
        // Pass 3: tight fuzzy fallback on squashed names (catches minor spelling differences like Tambourine/Tamborine)
        for track in tracks where track.needsUserAudio && result[track.pk] == nil {
            let trackSquashed = squashedStemName(track.title)
            guard trackSquashed.count >= 4 else { continue }
            let trackNums = extractNumericTokens(track.title)
            
            var bestFile: URL? = nil
            var bestSimilarity: Double = 0.0
            for file in audioFiles where !usedFiles.contains(file) {
                let fileBase = file.deletingPathExtension().lastPathComponent
                let fileNums = extractNumericTokens(fileBase)
                if !trackNums.isEmpty && !fileNums.isEmpty && trackNums.isDisjoint(with: fileNums) {
                    continue
                }
                let fileSquashed = squashedStemName(fileBase)
                let maxLen = max(trackSquashed.count, fileSquashed.count)
                guard maxLen >= 4 else { continue }
                let dist = levenshteinDistance(trackSquashed, fileSquashed)
                let similarity = 1.0 - (Double(dist) / Double(maxLen))
                if similarity >= 0.85 && similarity > bestSimilarity {
                    bestSimilarity = similarity
                    bestFile = file
                }
            }
            if let matched = bestFile {
                result[track.pk] = matched
                usedFiles.insert(matched)
            }
        }
        return result
    }
    
    private func normalizedString(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private func normalizedTokens(_ s: String) -> Set<String> {
        let stopWords: Set<String> = ["the", "a", "an", "and", "of", "live", "multi", "multitrack", "multitracks", "stems", "bpm"]
        let words = normalizedString(s).split(separator: " ").map(String.init)
        return Set(words.filter { $0.count > 1 && !stopWords.contains($0) })
    }
    
    private func splitWordBoundaries(_ s: String) -> String {
        var out = s
        out = out.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
        out = out.replacingOccurrences(of: "([A-Z]+)([A-Z][a-z])", with: "$1 $2", options: .regularExpression)
        out = out.replacingOccurrences(of: "([A-Za-z])([0-9])", with: "$1 $2", options: .regularExpression)
        out = out.replacingOccurrences(of: "([0-9])([A-Za-z])", with: "$1 $2", options: .regularExpression)
        return out
    }
    
    private func normalizedStemName(_ s: String) -> String {
        // Strip leading track numbers like "01 ", "01_", "1 - "
        let stripped = s.replacingOccurrences(of: "^\\d+\\s*[-_.]*\\s*", with: "", options: .regularExpression)
        return normalizedString(stripped)
    }
    
    private func squashedStemName(_ s: String) -> String {
        let stripped = s.replacingOccurrences(of: "^\\d+\\s*[-_.]*\\s*", with: "", options: .regularExpression)
        return stripped.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }
    
    private func extractNumericTokens(_ s: String) -> Set<String> {
        let words = normalizedStemName(splitWordBoundaries(s)).split(separator: " ").map(String.init)
        var nums = Set<String>()
        for word in words {
            if let val = Int(word), word.allSatisfy({ $0.isNumber }) {
                nums.insert(String(val))
            }
        }
        return nums
    }
    
    private func stemAliasTokens(_ s: String) -> Set<String> {
        let rawWords = normalizedStemName(splitWordBoundaries(s)).split(separator: " ").map(String.init)
        let singularMap: [String: String] = [
            "synths": "synth",
            "guitars": "guitar",
            "vocals": "vocal",
            "drums": "drum",
            "strings": "string",
            "claps": "clap",
            "shakers": "shaker",
            "pads": "pad",
            "chops": "chop",
            "loops": "loop",
            "keys": "key",
            "choirs": "choir",
            "bgvs": "bgv",
            "horns": "horn"
        ]
        var tokens = Set<String>()
        for w in rawWords {
            tokens.insert(w)
            if let singular = singularMap[w] {
                tokens.insert(singular)
            }
        }
        let replacements: [String: [String]] = [
            "eg": ["electric", "guitar"],
            "ag": ["acoustic", "guitar"],
            "bgv": ["background", "vocal", "vocals", "bgvs", "backing", "vox"],
            "bgvs": ["background", "vocal", "vocals", "bgv", "backing", "vox"],
            "background": ["bgv", "bgvs", "backing"],
            "vocal": ["bgv", "bgvs", "vox", "vocals"],
            "vocals": ["bgv", "bgvs", "vox", "vocal"],
            "vox": ["vocal", "vocals", "lead", "bgv", "bgvs"],
            "sax": ["saxophone"],
            "saxophone": ["sax"],
            "perc": ["percussion"],
            "percussion": ["perc"],
            "md": ["guide", "cue"],
            "kb": ["key", "keys", "keyboard"],
            "kbd": ["key", "keys", "keyboard"],
            "pno": ["piano"],
            "org": ["organ"],
            "gtr": ["guitar"],
            "drm": ["drum", "drums"],
            "fx": ["sfx", "effect", "effects"],
            "sfx": ["fx", "effect", "effects"],
            "pad": ["pads", "keys"],
            "sub": ["bass", "subbass"],
            "arp": ["arpeggio", "arpeggiator"],
            "ld": ["lead"],
            "rh": ["rhythm"],
            "ch": ["choir"],
            "syn": ["synth", "keys"],
            "synth": ["keys", "synth", "syn"],
            "b": ["bass"]
        ]
        for (abbr, expanded) in replacements {
            if tokens.contains(abbr) {
                tokens.formUnion(expanded)
            }
        }
        return tokens
    }
    
    private func levenshteinDistance(_ a: String, _ b: String) -> Int {
        let aChars = Array(a)
        let bChars = Array(b)
        if aChars.isEmpty { return bChars.count }
        if bChars.isEmpty { return aChars.count }
        var prev = Array(0...bChars.count)
        var curr = Array(repeating: 0, count: bChars.count + 1)
        for i in 1...aChars.count {
            curr[0] = i
            for j in 1...bChars.count {
                let cost = (aChars[i - 1] == bChars[j - 1]) ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            prev = curr
        }
        return prev[bChars.count]
    }
    
    // MARK: - Step 4: Execute Full Import into .pbsession Packages
    
    public func performImport(
        dbURL: URL,
        songsDirURL: URL,
        selectedSetlists: [PlaybackSetlistSummary],
        matchByContentKey: [String: PlaybackSongMatch],
        overrideSetlistTitle: String? = nil,
        destinationDirectory: URL? = nil,
        alsoSaveSongsToLibrary: Bool = false,
        destinationSongsDirectory: URL? = nil,
        progressHandler: ((Double, String) -> Void)? = nil
    ) throws -> PlaybackImportResult {
        guard !selectedSetlists.isEmpty else {
            throw PlaybackImporterError.noSetlistsSelected
        }
        
        let fm = FileManager.default
        let setlistsDir = destinationDirectory ?? LibraryBrowserManager.localSetlistsDirectoryURL
        try fm.createDirectory(at: setlistsDir, withIntermediateDirectories: true)
        let songsDir = destinationSongsDirectory ?? LibraryBrowserManager.localSongsDirectoryURL
        if alsoSaveSongsToLibrary {
            try fm.createDirectory(at: songsDir, withIntermediateDirectories: true)
        }
        
        return try withReadOnlySnapshot(dbURL: dbURL) { db in
            let keyMap = loadKeyMap(db: db)
            let sectionMetaMap = loadSectionMetadataMap(db: db)
            let timeSigMap = loadTimeSignatureMetadataMap(db: db)
            let padTitleMap = loadPadTitleMap(db: db)
            
            var importedURLs: [URL] = []
            var importedSongURLs: [URL] = []
            var savedLibrarySongKeys = Set<String>()
            var totalSongsImported = 0
            var totalAudioFilesLinked = 0
            
            for (idx, setlistSummary) in selectedSetlists.enumerated() {
                progressHandler?(Double(idx) / Double(selectedSetlists.count), "Importing \(setlistSummary.title)...")
                
                let importedSongsData = try buildSongsForSetlist(
                    db: db,
                    setlistPK: setlistSummary.pk,
                    songsDirURL: songsDirURL,
                    keyMap: keyMap,
                    sectionMetaMap: sectionMetaMap,
                    timeSigMap: timeSigMap,
                    padTitleMap: padTitleMap,
                    matchByContentKey: matchByContentKey
                )
                
                let songs = importedSongsData.map { $0.song }
                let linkedCount = importedSongsData.reduce(0) { sum, item in
                    sum + item.tracks.filter { $0.fileURL != nil }.count
                }
                totalSongsImported += songs.count
                totalAudioFilesLinked += linkedCount
                
                let effectiveTitle = (selectedSetlists.count == 1 ? overrideSetlistTitle : nil) ?? setlistSummary.title
                let setlist = Setlist(
                    name: effectiveTitle,
                    date: setlistSummary.performanceDate ?? Date(),
                    serviceType: setlistSummary.serviceTypeTitle,
                    scheduledDate: setlistSummary.performanceDate,
                    songs: songs
                )
                
                let fileName = uniqueSessionFilename(baseName: effectiveTitle, in: setlistsDir)
                let destURL = setlistsDir.appendingPathComponent(fileName)
                
                try PlaybackFileManager.shared.exportSession(
                    setlist: setlist,
                    currentSongIndex: 0,
                    allSongsData: importedSongsData,
                    to: destURL,
                    asDirectoryPackage: true
                )
                if LibraryBrowserManager.isURLInCloudLibrary(setlistsDir),
                   let cloudRoot = LibraryBrowserManager.cloudRootDirectoryURL {
                    JellyCloudMirror.shared.mirrorSetlistAsync(setlist, cloudRoot: cloudRoot)
                }
                importedURLs.append(destURL)
                
                if alsoSaveSongsToLibrary {
                    for item in importedSongsData {
                        let isClickAndPad = item.tracks.isEmpty &&
                            item.song.artist.isEmpty &&
                            (item.song.autoInfiniteLoop || item.song.title.lowercased().hasPrefix("click"))
                        if isClickAndPad { continue }
                        if let ck = item.song.playbackContentKey,
                           matchByContentKey[ck]?.matchedLibrarySong != nil {
                            continue
                        }
                        
                        let dedupeKey = "\(item.song.title.lowercased())|\(item.song.artist.lowercased())|\(Int(item.song.bpm.rounded()))"
                        guard !savedLibrarySongKeys.contains(dedupeKey) else { continue }
                        savedLibrarySongKeys.insert(dedupeKey)
                        
                        let songFileName = uniquePackageFilename(
                            baseName: item.song.title,
                            ext: "pbsong",
                            fallbackName: "Imported Song",
                            in: songsDir
                        )
                        let songDestURL = songsDir.appendingPathComponent(songFileName)
                        let libExport = Self.sanitizedForLibraryExport(song: item.song, tracks: item.tracks)
                        try PlaybackFileManager.shared.exportSongPackage(
                            song: libExport.song,
                            tracks: libExport.tracks,
                            buffers: item.buffers,
                            to: songDestURL,
                            asDirectoryPackage: true
                        )
                        importedSongURLs.append(songDestURL)
                    }
                }
            }
            
            progressHandler?(1.0, "Finalizing library...")
            return PlaybackImportResult(
                importedSessionURLs: importedURLs,
                setlistCount: importedURLs.count,
                songCount: totalSongsImported,
                linkedAudioFilesCount: totalAudioFilesLinked,
                importedSongURLs: importedSongURLs
            )
        }
    }
    
    public static func transitionSupportsContinuePad(_ transition: SongTransitionType) -> Bool {
        switch transition {
        case .cueNextSong, .stayInSong, .cueFirstSong: return true
        case .autoLink, .overlap, .crossfade: return false
        }
    }

    public static func mapPlaybackTransition(_ storedTransition: Int, fallback: SongTransitionType = .cueNextSong) -> SongTransitionType {
        switch storedTransition {
        case 0: return .cueNextSong
        case 1: return .autoLink
        case 2: return .overlap
        case 3: return .crossfade
        case 4: return .stayInSong
        case 5: return .cueFirstSong
        default: return fallback
        }
    }

    public func performSongLibraryImport(
        dbURL: URL,
        songsDirURL: URL,
        uniqueSongs: [PlaybackUniqueSong],
        matchByContentKey: [String: PlaybackSongMatch],
        destinationSongsDir: URL = LibraryBrowserManager.localSongsDirectoryURL,
        progressHandler: ((Double, String) -> Void)? = nil
    ) throws -> PlaybackImportResult {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationSongsDir, withIntermediateDirectories: true)
        
        return try withReadOnlySnapshot(dbURL: dbURL) { db in
            let keyMap = loadKeyMap(db: db)
            let sectionMetaMap = loadSectionMetadataMap(db: db)
            let timeSigMap = loadTimeSignatureMetadataMap(db: db)
            let padTitleMap = loadPadTitleMap(db: db)
            let allArrangementsByKey = fetchAllSavedArrangementsByContentKey(db: db, sectionMetaMap: sectionMetaMap)
            
            var importedSongURLs: [URL] = []
            var totalAudioFilesLinked = 0
            
            let sql = """
            SELECT Z_PK, COALESCE(ZTITLE, 'Untitled Song'), COALESCE(ZARTISTNAME, ''),
                   COALESCE(ZCONTENTID, 0), COALESCE(ZCONTENTTYPEID, 0),
                   COALESCE(ZBPM, 120.0), COALESCE(ZBPMORIGINAL, 120.0),
                   COALESCE(ZKEYID, 0), COALESCE(ZKEYIDORIGINAL, 0), COALESCE(ZSTOREDOFFICIALKEYID, 0),
                   COALESCE(ZWORKINGCOPYARRANGEMENTID, 0), ZARTWORKDATA, ZTIMESIGNATURESDATA,
                   ZSTOREDARRANGEMENTSNAPSHOTS,
                   COALESCE(ZMIDIPROPRESENTERPLAYLIST, 0), COALESCE(ZMIDIPROPRESENTERPLAYLISTITEM, 0),
                   ZCUSTOMNAME, COALESCE(ZSTOREDBEHAVIORTYPE, 0),
                   COALESCE(ZCLICKSONGMEASURECOUNT, -1), COALESCE(ZSTOREDTIMESIGNATUREIDORIGINAL, 0)
            FROM ZSONG
            WHERE Z_PK = ?
            LIMIT 1
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw PlaybackImporterError.databaseOpenFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            
            let totalCount = max(1, uniqueSongs.count)
            for (idx, uniqueSong) in uniqueSongs.enumerated() {
                progressHandler?(Double(idx) / Double(totalCount), "Exporting \(uniqueSong.title)...")
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_int64(stmt, 1, uniqueSong.representativeSongPK)
                
                guard sqlite3_step(stmt) == SQLITE_ROW else { continue }
                var item = buildSongFromRow(
                    db: db,
                    stmt: stmt,
                    songsDirURL: songsDirURL,
                    keyMap: keyMap,
                    sectionMetaMap: sectionMetaMap,
                    timeSigMap: timeSigMap,
                    padTitleMap: padTitleMap,
                    matchByContentKey: matchByContentKey
                )

                if let ck = item.song.playbackContentKey,
                   let extraArrs = allArrangementsByKey[ck]?.arrangements,
                   !extraArrs.isEmpty {
                    var existingNames = Set(item.song.savedArrangements.map {
                        $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    })
                    for arr in extraArrs where !arr.sections.isEmpty {
                        let key = arr.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if !existingNames.contains(key) {
                            item.song.savedArrangements.append(arr)
                            existingNames.insert(key)
                        }
                    }
                }
                
                let fileName = uniquePackageFilename(baseName: item.song.title, ext: "pbsong", fallbackName: "Imported Song", in: destinationSongsDir)
                let destURL = destinationSongsDir.appendingPathComponent(fileName)
                let libExport = Self.sanitizedForLibraryExport(song: item.song, tracks: item.tracks)
                
                try PlaybackFileManager.shared.exportSongPackage(
                    song: libExport.song,
                    tracks: libExport.tracks,
                    buffers: item.buffers,
                    to: destURL,
                    asDirectoryPackage: true
                )
                importedSongURLs.append(destURL)
                totalAudioFilesLinked += item.tracks.filter { $0.fileURL != nil }.count
            }
            
            progressHandler?(1.0, "Finalizing song library...")
            return PlaybackImportResult(
                importedSessionURLs: [],
                setlistCount: 0,
                songCount: importedSongURLs.count,
                linkedAudioFilesCount: totalAudioFilesLinked,
                importedSongURLs: importedSongURLs,
                isLibrarySongImport: true
            )
        }
    }

    private func uniqueSessionFilename(baseName: String, in directory: URL) -> String {
        uniquePackageFilename(baseName: baseName, ext: "pbsession", fallbackName: "Imported Setlist", in: directory)
    }

    private func uniquePackageFilename(baseName: String, ext: String, fallbackName: String, in directory: URL) -> String {
        let sanitized = LibraryBrowserManager.sanitizedPackageFilename(baseName.isEmpty ? fallbackName : baseName, ext: ext)
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.appendingPathComponent(sanitized).path) {
            return sanitized
        }
        let stem = URL(fileURLWithPath: sanitized).deletingPathExtension().lastPathComponent
        var counter = 2
        while true {
            let candidate = "\(stem) (\(counter)).\(ext)"
            if !fm.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
                return candidate
            }
            counter += 1
        }
    }
    
    private func buildSongsForSetlist(
        db: OpaquePointer,
        setlistPK: Int64,
        songsDirURL: URL,
        keyMap: [Int64: String],
        sectionMetaMap: [Int64: (title: String, abbr: String)],
        timeSigMap: [Int64: (num: Int, den: Int)],
        padTitleMap: [Int64: String],
        matchByContentKey: [String: PlaybackSongMatch]
    ) throws -> [(song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer])] {
        var stmt: OpaquePointer?
        let sql = """
        SELECT Z_PK, COALESCE(ZTITLE, 'Untitled Song'), COALESCE(ZARTISTNAME, ''),
               COALESCE(ZCONTENTID, 0), COALESCE(ZCONTENTTYPEID, 0),
               COALESCE(ZBPM, 120.0), COALESCE(ZBPMORIGINAL, 120.0),
               COALESCE(ZKEYID, 0), COALESCE(ZKEYIDORIGINAL, 0), COALESCE(ZSTOREDOFFICIALKEYID, 0),
               COALESCE(ZWORKINGCOPYARRANGEMENTID, 0), ZARTWORKDATA, ZTIMESIGNATURESDATA,
               ZSTOREDARRANGEMENTSNAPSHOTS,
               COALESCE(ZMIDIPROPRESENTERPLAYLIST, 0), COALESCE(ZMIDIPROPRESENTERPLAYLISTITEM, 0),
               ZCUSTOMNAME, COALESCE(ZSTOREDBEHAVIORTYPE, 0),
               COALESCE(ZCLICKSONGMEASURECOUNT, -1), COALESCE(ZSTOREDTIMESIGNATUREIDORIGINAL, 0)
        FROM ZSONG
        WHERE ZSETLIST = ?
        ORDER BY COALESCE(Z_FOK_SETLIST, ZORDER, Z_PK)
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw PlaybackImporterError.databaseOpenFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, setlistPK)
        
        var result: [(song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer])] = []
        
        while sqlite3_step(stmt) == SQLITE_ROW {
            let item = buildSongFromRow(
                db: db,
                stmt: stmt,
                songsDirURL: songsDirURL,
                keyMap: keyMap,
                sectionMetaMap: sectionMetaMap,
                timeSigMap: timeSigMap,
                padTitleMap: padTitleMap,
                matchByContentKey: matchByContentKey
            )
            result.append(item)
        }
        return result
    }

    private func buildSongFromRow(
        db: OpaquePointer,
        stmt: OpaquePointer?,
        songsDirURL: URL,
        keyMap: [Int64: String],
        sectionMetaMap: [Int64: (title: String, abbr: String)],
        timeSigMap: [Int64: (num: Int, den: Int)],
        padTitleMap: [Int64: String],
        matchByContentKey: [String: PlaybackSongMatch]
    ) -> (song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer]) {
            let songPK = sqlite3_column_int64(stmt, 0)
            let title = columnString(stmt, 1) ?? "Untitled Song"
            let artist = columnString(stmt, 2) ?? ""
            let contentId = sqlite3_column_int64(stmt, 3)
            let contentTypeId = sqlite3_column_int64(stmt, 4)
            let bpmRaw = sqlite3_column_double(stmt, 5)
            let origBpmRaw = sqlite3_column_double(stmt, 6)
            let keyId = sqlite3_column_int64(stmt, 7)
            let origKeyId = sqlite3_column_int64(stmt, 8)
            let officialKeyId = sqlite3_column_int64(stmt, 9)
            let workingArrId = sqlite3_column_int64(stmt, 10)
            let artworkData = columnData(stmt, 11)
            let timeSignaturesData = columnData(stmt, 12)
            let arrangementSnapshotsData = columnData(stmt, 13)
            let ppPlaylistRaw = Int(sqlite3_column_int64(stmt, 14))
            let ppItemRaw = Int(sqlite3_column_int64(stmt, 15))
            let customName = columnString(stmt, 16)
            let behaviorType = sqlite3_column_int64(stmt, 17)
            let clickSongMeasureCount = sqlite3_column_int64(stmt, 18)
            let storedTimeSigId = sqlite3_column_int64(stmt, 19)
            
            let bpm = bpmRaw > 0 ? bpmRaw : 120.0
            let originalBPM = origBpmRaw > 0 ? origBpmRaw : bpm
            
            let arrPK = resolveWorkingArrangementPK(db: db, songPK: songPK, workingArrId: workingArrId)
            let arrSettings = arrPK.flatMap { fetchArrangementSettings(db: db, arrangementPK: $0) }
            let trackSlots = arrPK.map {
                fetchTrackSlots(db: db, arrangementPK: $0, songsDirURL: songsDirURL, contentTypeId: contentTypeId, contentId: contentId)
            } ?? []
            
            if Self.isClickAndPadSong(contentTypeId: contentTypeId, storedBehaviorType: behaviorType) {
                return buildClickAndPadSong(
                    db: db,
                    songPK: songPK,
                    rawTitle: title,
                    customName: customName,
                    bpm: bpm,
                    keyId: keyId,
                    arrPK: arrPK,
                    arrSettings: arrSettings,
                    trackSlots: trackSlots,
                    clickSongMeasureCount: clickSongMeasureCount,
                    storedTimeSigId: storedTimeSigId,
                    timeSignaturesData: timeSignaturesData,
                    arrangementSnapshotsData: arrangementSnapshotsData,
                    ppPlaylistRaw: ppPlaylistRaw,
                    ppItemRaw: ppItemRaw,
                    keyMap: keyMap,
                    timeSigMap: timeSigMap,
                    padTitleMap: padTitleMap
                )
            }
            
            let contentKey = Self.makeContentKey(contentTypeId: contentTypeId, contentId: contentId, title: title, artist: artist)
            let songMatch = matchByContentKey[contentKey]
            let requestedTargetKey = keyMap[keyId] ?? keyMap[origKeyId] ?? keyMap[officialKeyId] ?? "C"

            if let libCandidate = songMatch?.matchedLibrarySong {
                do {
                    return try buildSongFromLibraryMatch(
                        libraryCandidate: libCandidate,
                        targetKey: requestedTargetKey,
                        targetBPM: bpm,
                        contentKey: contentKey,
                        transitionType: Self.mapPlaybackTransition(arrSettings?.storedTransition ?? 0, fallback: .cueNextSong),
                        continuePad: arrSettings?.transitionContinuePad,
                        endFadeOutEnabled: arrSettings?.endFade
                    )
                } catch {
                    PeanutButterLog.storage.error("Failed loading matched library song \(libCandidate.url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
            
            let timeSignatures = parseTimeSignaturesJSON(timeSignaturesData)
            let initialTS: PlaybackTimeSigEntry = {
                if let first = timeSignatures.first {
                    return first
                }
                if let mapped = timeSigMap[storedTimeSigId] {
                    return PlaybackTimeSigEntry(time: 0.0, numerator: mapped.num, denominator: mapped.den)
                }
                return PlaybackTimeSigEntry(time: 0.0, numerator: 4, denominator: 4)
            }()
            let sections = arrPK.map {
                fetchSections(
                    db: db,
                    arrangementPK: $0,
                    sectionMetaMap: sectionMetaMap,
                    bpm: bpm,
                    timeSigNum: initialTS.numerator,
                    timeSigDen: initialTS.denominator
                )
            } ?? []
            
            let (defaultSections, rawSavedArrangements, activeArrangementId, arrTrackNamesById) = buildArrangements(
                db: db,
                songPK: songPK,
                workingArrPK: arrPK,
                workingArrId: workingArrId,
                workingSections: sections,
                snapshotsData: arrangementSnapshotsData,
                sectionMetaMap: sectionMetaMap,
                bpm: bpm,
                timeSigNum: initialTS.numerator,
                timeSigDen: initialTS.denominator,
                songsDirURL: songsDirURL,
                contentTypeId: contentTypeId,
                contentId: contentId,
                padTitleMap: padTitleMap
            )
            
            let originalKey = Self.resolveOriginalAudioKey(
                trackSlots: trackSlots,
                trackFileMatches: songMatch?.trackFileMatches,
                matchedFolderURL: songMatch?.matchedFolderURL,
                origKeyId: origKeyId,
                officialKeyId: officialKeyId,
                keyId: keyId,
                keyMap: keyMap
            )
            let targetKey = keyMap[keyId] ?? originalKey
            let transposeSemitones = computeSemitoneDelta(from: originalKey, to: targetKey)
            
            var stemTracks: [StemTrack] = []
            var trackUUIDByPlaybackUUID: [String: UUID] = [:]
            var trackIDByOrderBy: [Int: UUID] = [:]
            
            for slot in trackSlots {
                if slot.isGeneratedClickSubdivision { continue }
                
                // Resolve audio URL: matched folder file -> Playback local .m4a -> nil
                let resolvedURL: URL? = songMatch?.trackFileMatches[slot.pk] ?? slot.localM4AURL
                let role: TrackRole = slot.isClickOrGuide
                    ? (slot.title.lowercased().contains("guide") ? .guide : .click)
                    : StemTrack.autoDetectRole(for: slot.title)
                
                // Skip unlinked Click/Guide placeholder slots so we don't create duplicate empty channels
                // alongside the app's generated Click/Guide tracks.
                if (role == .click || role == .guide) && resolvedURL == nil {
                    continue
                }
                
                // Playback stores 0..1 fader positions with 0.80 = 0 dB unity; when on Default arrangement, normalize to PeanutButter defaults
                let isDefaultArrangement = (activeArrangementId == nil)
                let normalizedFader: Float = isDefaultArrangement ? 0.80 : min(1.0, max(0.0, slot.volume))
                let normalizedMuted: Bool = isDefaultArrangement ? false : slot.isMuted
                let trackDisplayName = (role == .click) ? "Click" : slot.title
                if role == .click && stemTracks.contains(where: { $0.role == .click }) {
                    continue
                }
                let stemTrack = StemTrack(
                    name: trackDisplayName,
                    role: role,
                    fileURL: resolvedURL,
                    sourceFileURL: resolvedURL,
                    volume: normalizedFader,
                    isMuted: normalizedMuted
                )
                if !slot.storedUUID.isEmpty {
                    trackUUIDByPlaybackUUID[slot.storedUUID] = stemTrack.id
                }
                if slot.partId > 0 {
                    trackIDByOrderBy[slot.partId] = stemTrack.id
                }
                stemTracks.append(stemTrack)
            }
            
            let defaultMidiCues = fetchMIDICues(db: db, songPK: songPK, sections: defaultSections)
            let midiCues = (activeArrangementId == nil) ? defaultMidiCues : fetchMIDICues(db: db, songPK: songPK, sections: sections)
            let automationPoints = arrPK.map {
                fetchAutomationCues(
                    db: db,
                    arrangementPK: $0,
                    sections: sections,
                    trackMap: trackUUIDByPlaybackUUID,
                    trackOrderMap: trackIDByOrderBy
                )
            } ?? []
            let targetTrackTuples = stemTracks.map { (id: $0.id, name: $0.name, role: $0.role) }
            let savedArrangements = rawSavedArrangements.map { arr in
                Self.remapArrangementTrackIDs(
                    arr,
                    sourceTrackNamesById: arrTrackNamesById,
                    targetTracks: targetTrackTuples
                )
            }
            
            let subdivisions: ParsedClickSubdivisions = {
                if activeArrangementId == nil {
                    return ParsedClickSubdivisions(
                        bpm: bpm,
                        timeSignatureDenominator: initialTS.denominator
                    )
                }
                return parseClickSubdivisions(
                    from: trackSlots,
                    bpm: bpm,
                    timeSignatureDenominator: initialTS.denominator
                )
            }()
            let tempoPoints = fetchTempoPoints(db: db, songPK: songPK)
            let songClicks = fetchSongClickTimestamps(db: db, songPK: songPK)
            let totalEndTime = max(sections.last?.endTime ?? 0.0, defaultSections.last?.endTime ?? 0.0)
            let beatGrid = buildBeatGrid(
                totalDuration: totalEndTime,
                baseBPM: bpm,
                tempoPoints: tempoPoints,
                timeSignatures: timeSignatures,
                clickAccents: songClicks.accents,
                clickQuarters: songClicks.quarters
            )
            
            let resolvedArtwork: Data? = {
                if let folderArt = highResArtworkData(in: songMatch?.matchedFolderURL) {
                    return folderArt
                }
                if let cacheDir = findSongCacheFolder(songsDirURL: songsDirURL, contentTypeId: contentTypeId, contentId: contentId) {
                    let album2x = cacheDir.appendingPathComponent("Album2x.jpg")
                    if let d = try? Data(contentsOf: album2x), !d.isEmpty {
                        return d
                    }
                }
                return artworkData
            }()
            
            let hasUploadedClick = stemTracks.contains {
                ($0.role == .click || StemCategory.category(for: $0.name, role: $0.role) == .click) && $0.fileURL != nil
            }
            let hasUploadedGuide = stemTracks.contains {
                ($0.role == .guide || StemCategory.category(for: $0.name, role: $0.role) == .guide) && $0.fileURL != nil
            }
            let hasPlaybackClickOrGuide = trackSlots.contains { slot in
                if slot.isClickOrGuide || slot.isGeneratedClickSubdivision { return true }
                let cat = StemCategory.category(for: slot.title, role: StemTrack.autoDetectRole(for: slot.title))
                return cat == .click || cat == .guide
            }
            let excludesClickAndGuide = !hasPlaybackClickOrGuide && !hasUploadedClick && !hasUploadedGuide
            
            let defaultClickPref = UserDefaults.standard.string(forKey: "Playback_DefaultClickSource")
                .flatMap(ClickSource.init(rawValue:)) ?? .uploaded
            let defaultGuidePref = UserDefaults.standard.string(forKey: "Playback_DefaultGuideSource")
                .flatMap(GuideSource.init(rawValue:)) ?? .uploaded
            let resolvedClickSource: ClickSource = (defaultClickPref == .uploaded && hasUploadedClick) ? .uploaded : .generated
            let resolvedGuideSource: GuideSource = (defaultGuidePref == .uploaded && hasUploadedGuide) ? .uploaded : .generated
            let globalStartPad = UserDefaults.standard.bool(forKey: "Playback_GlobalStartPadWithSongEnabled")
            let defaultPadPreset = PadLibraryManager.shared.activePackId
            
            let tsChanges: [TimeSignatureChange] = timeSignatures.dropFirst().map {
                TimeSignatureChange(audioTime: $0.time, numerator: $0.numerator, denominator: $0.denominator)
            }
            
            let resolvedTransition = Self.mapPlaybackTransition(arrSettings?.storedTransition ?? 0, fallback: .cueNextSong)
            let resolvedContinuePad = Self.transitionSupportsContinuePad(resolvedTransition) ? (arrSettings?.transitionContinuePad ?? false) : false

            let song = Song(
                title: title,
                artist: artist,
                bpm: bpm,
                originalBPM: originalBPM,
                timeSignatureNumerator: initialTS.numerator,
                timeSignatureDenominator: initialTS.denominator,
                musicalKey: originalKey,
                transposeSemitones: transposeSemitones,
                sections: sections,
                defaultSections: defaultSections,
                savedArrangements: savedArrangements,
                activeArrangementId: activeArrangementId,
                defaultMidiCues: defaultMidiCues,
                stemURLs: stemTracks.compactMap { $0.fileURL },
                timeSignatureChanges: tsChanges,
                beatGrid: beatGrid,
                midiCues: midiCues,
                automationPoints: automationPoints,
                proPresenterPlaylist: (ppPlaylistRaw > 0 && ppPlaylistRaw <= 127) ? ppPlaylistRaw : nil,
                proPresenterPlaylistItem: (ppItemRaw > 0 && ppItemRaw <= 127) ? ppItemRaw : nil,
                transitionType: resolvedTransition,
                continuePad: resolvedContinuePad,
                endFadeOutEnabled: arrSettings?.endFade ?? false,
                startPadWithSong: globalStartPad || (arrSettings?.includePad ?? false),
                padPresetId: defaultPadPreset,
                padIntroOutroOnly: arrSettings?.padIntroOutroOnly ?? false,
                artworkData: resolvedArtwork,
                clickSource: resolvedClickSource,
                guideSource: resolvedGuideSource,
                clickAccentEnabled: subdivisions.accentOn,
                clickQuarterEnabled: subdivisions.quarterOn,
                clickEighthEnabled: subdivisions.eighthOn,
                clickSixteenthEnabled: subdivisions.sixteenthOn,
                clickAccentVolume: subdivisions.accentVol,
                clickQuarterVolume: subdivisions.quarterVol,
                clickEighthVolume: subdivisions.eighthVol,
                clickSixteenthVolume: subdivisions.sixteenthVol,
                excludesClickAndGuide: excludesClickAndGuide,
                playbackContentKey: contentKey
            )
            
            return (song: song, tracks: stemTracks, buffers: [:])
    }

    private func buildClickAndPadSong(
        db: OpaquePointer,
        songPK: Int64,
        rawTitle: String,
        customName: String?,
        bpm: Double,
        keyId: Int64,
        arrPK: Int64?,
        arrSettings: ArrangementSettings?,
        trackSlots: [PlaybackTrackSlot],
        clickSongMeasureCount: Int64,
        storedTimeSigId: Int64,
        timeSignaturesData: Data?,
        arrangementSnapshotsData: Data?,
        ppPlaylistRaw: Int,
        ppItemRaw: Int,
        keyMap: [Int64: String],
        timeSigMap: [Int64: (num: Int, den: Int)],
        padTitleMap: [Int64: String]
    ) -> (song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer]) {
        let safeBpm = max(20.0, min(300.0, bpm))
        let ts = resolveClickAndPadTimeSignature(
            timeSignaturesData: timeSignaturesData,
            storedTimeSigId: storedTimeSigId,
            rawTitle: rawTitle,
            timeSigMap: timeSigMap
        )
        let secPerBeat = (60.0 / safeBpm) * (4.0 / Double(max(1, ts.den)))
        let secPerBar = secPerBeat * Double(max(1, ts.num))
        let finalTitle = resolveClickAndPadTitle(
            customName: customName,
            snapshotsData: arrangementSnapshotsData,
            rawTitle: rawTitle,
            bpm: safeBpm,
            tsNum: ts.num,
            tsDen: ts.den
        )
        let (infiniteLoop, measures) = fetchClickAndPadLoopAndMeasures(
            db: db,
            arrangementPK: arrPK,
            clickSongMeasureCount: clickSongMeasureCount,
            secPerBar: secPerBar
        )
        let sections = Song.makeClickAndPadSections(
            bpm: safeBpm,
            timeSignatureNumerator: ts.num,
            timeSignatureDenominator: ts.den,
            infiniteLoop: infiniteLoop,
            measures: measures
        )
        let totalDur = sections.last?.endTime ?? 0.0

        let subdivisions = parseClickSubdivisions(
            from: trackSlots,
            bpm: safeBpm,
            timeSignatureDenominator: ts.den
        )
        var clickTrackVol: Float = 0.80
        var clickTrackMuted = false
        var guideTrackVol: Float = 0.80
        var guideTrackMuted = false
        for slot in trackSlots {
            if slot.isGeneratedClickSubdivision { continue }
            let lowerTitle = slot.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if slot.partId == 44 || lowerTitle == "click" {
                clickTrackVol = min(1.0, max(0.0, slot.volume))
                clickTrackMuted = slot.isMuted
            } else if slot.partId == 51 || lowerTitle.contains("guide") {
                guideTrackVol = min(1.0, max(0.0, slot.volume))
                guideTrackMuted = slot.isMuted
            }
        }

        let clickTrack = StemTrack(
            name: "Click",
            role: .click,
            volume: clickTrackVol,
            isMuted: clickTrackMuted,
            routing: .clickOut
        )
        clickTrack.duration = totalDur

        let guideTrack = StemTrack(
            name: "Guide",
            role: .guide,
            volume: guideTrackVol,
            isMuted: guideTrackMuted,
            routing: .guideOut
        )
        guideTrack.duration = totalDur

        let ambientPadEnabled = arrSettings?.includePad ?? false
        let musicalKey = ambientPadEnabled ? (keyMap[keyId] ?? "C") : ""
        let resolvedPadPreset: String = {
            if let padPK = arrSettings?.storedPadPK, padPK > 0, let padTitle = padTitleMap[padPK],
               let matchingPack = PadLibraryManager.shared.availablePacks.first(where: {
                   $0.name.caseInsensitiveCompare(padTitle) == .orderedSame
               }) {
                return matchingPack.id
            }
            return PadLibraryManager.shared.activePackId
        }()
        let resolvedTransition = Self.mapPlaybackTransition(
            arrSettings?.storedTransition ?? 0,
            fallback: (arrSettings == nil && infiniteLoop) ? .stayInSong : .cueNextSong
        )
        let resolvedContinuePad = Self.transitionSupportsContinuePad(resolvedTransition) ? (arrSettings?.transitionContinuePad ?? ambientPadEnabled) : false

        let rawMidiCues = fetchMIDICues(db: db, songPK: songPK, sections: sections)
        let midiCues: [MIDICue] = rawMidiCues.map { cue in
            var c = cue
            c.time = min(max(0.0, cue.time), max(0.0, totalDur - 0.01))
            c.sectionId = sections.first(where: { c.time >= $0.startTime - 0.015 && c.time < $0.endTime - 0.015 })?.id
                ?? sections.last?.id
            return c
        }

        let song = Song(
            title: finalTitle,
            artist: "",
            bpm: safeBpm,
            originalBPM: safeBpm,
            timeSignatureNumerator: ts.num,
            timeSignatureDenominator: ts.den,
            musicalKey: musicalKey,
            transposeSemitones: 0,
            sections: sections,
            defaultSections: sections,
            savedArrangements: [],
            activeArrangementId: nil,
            stemURLs: [],
            midiCues: midiCues,
            proPresenterPlaylist: (ppPlaylistRaw > 0 && ppPlaylistRaw <= 127) ? ppPlaylistRaw : nil,
            proPresenterPlaylistItem: (ppItemRaw > 0 && ppItemRaw <= 127) ? ppItemRaw : nil,
            transitionType: resolvedTransition,
            continuePad: resolvedContinuePad,
            endFadeOutEnabled: arrSettings?.endFade ?? false,
            startPadWithSong: ambientPadEnabled,
            padPresetId: resolvedPadPreset,
            padIntroOutroOnly: false,
            artworkData: nil,
            clickSource: .generated,
            guideSource: .generated,
            guideVoice: GuideVoice.defaultVoice,
            clickSound: ClickSoundType.defaultSound,
            usesDefaultClickSound: true,
            usesDefaultGuideVoice: true,
            clickAccentEnabled: subdivisions.accentOn,
            clickQuarterEnabled: subdivisions.quarterOn,
            clickEighthEnabled: subdivisions.eighthOn,
            clickSixteenthEnabled: subdivisions.sixteenthOn,
            clickAccentVolume: subdivisions.accentVol,
            clickQuarterVolume: subdivisions.quarterVol,
            clickEighthVolume: subdivisions.eighthVol,
            clickSixteenthVolume: subdivisions.sixteenthVol,
            guideCountInEnabled: true,
            autoInfiniteLoop: infiniteLoop
        )

        return (song: song, tracks: [clickTrack, guideTrack], buffers: [:])
    }
    
    private struct ArrangementSettings {
        let endFade: Bool
        let includePad: Bool
        let padIntroOutroOnly: Bool
        let transitionContinuePad: Bool
        let storedTransition: Int
        let storedPadPK: Int64
    }
    
    private struct PlaybackArrangementRichData {
        let sections: [SongSection]
        let midiCues: [MIDICue]
        let trackMixStates: [ArrangementTrackMixState]
        let automationPoints: [AutomationPoint]
        let trackNamesById: [UUID: String]
        let clickGuideState: ArrangementClickGuideState?
        let padTransitionState: ArrangementPadTransitionState?
    }

    private func fetchRichArrangementData(
        db: OpaquePointer,
        arrangementPK: Int64,
        sections: [SongSection],
        bpm: Double,
        timeSigDen: Int,
        songsDirURL: URL?,
        contentTypeId: Int64,
        contentId: Int64,
        padTitleMap: [Int64: String]
    ) -> PlaybackArrangementRichData {
        let resolvedSongsDir = songsDirURL ?? Self.defaultSongsDirectoryURL
        let slots = fetchTrackSlots(
            db: db,
            arrangementPK: arrangementPK,
            songsDirURL: resolvedSongsDir,
            contentTypeId: contentTypeId,
            contentId: contentId
        )

        var mixStates: [ArrangementTrackMixState] = []
        var localTrackMap: [String: UUID] = [:]
        var localOrderMap: [Int: UUID] = [:]
        var trackNamesById: [UUID: String] = [:]
        var seenClick = false

        for slot in slots {
            if slot.isGeneratedClickSubdivision { continue }
            let role: TrackRole = slot.isClickOrGuide
                ? (slot.title.lowercased().contains("guide") ? .guide : .click)
                : StemTrack.autoDetectRole(for: slot.title)
            let displayName = (role == .click) ? "Click" : slot.title
            if role == .click {
                if seenClick { continue }
                seenClick = true
            }

            let tempId = UUID()
            let vol = min(1.0, max(0.0, slot.volume))
            mixStates.append(ArrangementTrackMixState(
                trackId: tempId,
                trackName: displayName,
                volume: vol,
                pan: 0.0,
                isMuted: slot.isMuted,
                isSoloSafe: false
            ))
            trackNamesById[tempId] = displayName
            if !slot.storedUUID.isEmpty {
                localTrackMap[slot.storedUUID] = tempId
            }
            if slot.partId > 0 {
                localOrderMap[slot.partId] = tempId
            }
        }

        let automationPoints = fetchAutomationCues(
            db: db,
            arrangementPK: arrangementPK,
            sections: sections,
            trackMap: localTrackMap,
            trackOrderMap: localOrderMap
        )

        let subdivisions = parseClickSubdivisions(
            from: slots,
            bpm: bpm,
            timeSignatureDenominator: timeSigDen
        )
        let hasClickSlots = slots.contains { $0.isGeneratedClickSubdivision }
        let clickGuideState: ArrangementClickGuideState? = hasClickSlots ? ArrangementClickGuideState(
            clickAccentEnabled: subdivisions.accentOn,
            clickQuarterEnabled: subdivisions.quarterOn,
            clickEighthEnabled: subdivisions.eighthOn,
            clickSixteenthEnabled: subdivisions.sixteenthOn,
            clickAccentVolume: subdivisions.accentVol,
            clickQuarterVolume: subdivisions.quarterVol,
            clickEighthVolume: subdivisions.eighthVol,
            clickSixteenthVolume: subdivisions.sixteenthVol
        ) : nil

        let arrSettings = fetchArrangementSettings(db: db, arrangementPK: arrangementPK)
        let padTransitionState: ArrangementPadTransitionState? = arrSettings.map { settings in
            let transition = Self.mapPlaybackTransition(settings.storedTransition, fallback: .cueNextSong)
            let continuePad = Self.transitionSupportsContinuePad(transition) ? settings.transitionContinuePad : false
            let presetId: String? = {
                if settings.storedPadPK > 0, let padTitle = padTitleMap[settings.storedPadPK],
                   let pack = PadLibraryManager.shared.availablePacks.first(where: { $0.name.caseInsensitiveCompare(padTitle) == .orderedSame }) {
                    return pack.id
                }
                return nil
            }()
            return ArrangementPadTransitionState(
                startPadWithSong: settings.includePad,
                padPresetId: presetId,
                padIntroOutroOnly: settings.padIntroOutroOnly,
                continuePad: continuePad,
                transitionType: transition,
                endFadeOutEnabled: settings.endFade
            )
        }

        let midiCues = fetchArrangementMIDICues(db: db, arrangementPK: arrangementPK, sections: sections)

        return PlaybackArrangementRichData(
            sections: sections,
            midiCues: midiCues,
            trackMixStates: mixStates,
            automationPoints: automationPoints,
            trackNamesById: trackNamesById,
            clickGuideState: clickGuideState,
            padTransitionState: padTransitionState
        )
    }

    private func fetchArrangementMIDICues(
        db: OpaquePointer,
        arrangementPK: Int64,
        sections: [SongSection]
    ) -> [MIDICue] {
        var bankId: Int64 = 0
        var bankStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COALESCE(ZMIDIBANKID, 0) FROM ZSONGARRANGEMENT WHERE Z_PK = ?", -1, &bankStmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(bankStmt, 1, arrangementPK)
            if sqlite3_step(bankStmt) == SQLITE_ROW {
                bankId = sqlite3_column_int64(bankStmt, 0)
            }
        }
        sqlite3_finalize(bankStmt)
        guard bankId > 0 else { return [] }

        var cues: [MIDICue] = []
        var stmt: OpaquePointer?
        let joinedSQL = """
        SELECT COALESCE(e.ZSTOREDTYPE, 0), COALESCE(e.ZNOTE, 0), COALESCE(e.ZVELOCITY, 127),
               COALESCE(e.ZDISABLELOOP, 0), COALESCE(e.ZBUSID, 1),
               COALESCE(e.ZSEQUENCETIMECODE, e.ZSAMPLETIMECODE, 0.0),
               COALESCE(e.ZEVENTDESCRIPTION, '')
        FROM ZMIDIEVENT e
        LEFT JOIN ZMIDIBANK b ON e.ZBANK = b.Z_PK
        WHERE e.ZBANKID = ? OR b.ZID = ?
        ORDER BY COALESCE(e.ZSEQUENCETIMECODE, e.ZSAMPLETIMECODE, 0.0)
        """
        let fallbackSQL = """
        SELECT COALESCE(ZSTOREDTYPE, 0), COALESCE(ZNOTE, 0), COALESCE(ZVELOCITY, 127),
               COALESCE(ZDISABLELOOP, 0), COALESCE(ZBUSID, 1),
               COALESCE(ZSEQUENCETIMECODE, ZSAMPLETIMECODE, 0.0),
               COALESCE(ZEVENTDESCRIPTION, '')
        FROM ZMIDIEVENT
        WHERE ZBANKID = ?
        ORDER BY COALESCE(ZSEQUENCETIMECODE, ZSAMPLETIMECODE, 0.0)
        """
        let preparedJoined = sqlite3_prepare_v2(db, joinedSQL, -1, &stmt, nil) == SQLITE_OK
        if preparedJoined {
            sqlite3_bind_int64(stmt, 1, bankId)
            sqlite3_bind_int64(stmt, 2, bankId)
        } else {
            sqlite3_finalize(stmt)
            stmt = nil
            guard sqlite3_prepare_v2(db, fallbackSQL, -1, &stmt, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_int64(stmt, 1, bankId)
        }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            let storedType = Int(sqlite3_column_int64(stmt, 0))
            let note = Int(sqlite3_column_int64(stmt, 1))
            let velocity = Int(sqlite3_column_int64(stmt, 2))
            let disableLoop = sqlite3_column_int64(stmt, 3) != 0
            let busId = Int(sqlite3_column_int64(stmt, 4))
            let time = max(0.0, sqlite3_column_double(stmt, 5))
            let desc = columnString(stmt, 6) ?? ""

            let msgType: MIDIMessageType
            switch storedType {
            case 3: msgType = .controlChange
            case 4: msgType = .programChange
            default: msgType = .note
            }
            let busIndex = max(0, min(MIDIBus.allCases.count - 1, busId - 1))
            let bus = MIDIBus.allCases[busIndex]
            let sectionId = sections.first(where: { time >= $0.startTime - 0.015 && time < $0.endTime - 0.015 })?.id
                ?? sections.last(where: { time >= $0.startTime - 0.015 })?.id

            cues.append(MIDICue(
                time: time,
                sectionId: sectionId,
                bus: bus,
                messageType: msgType,
                primaryValue: note,
                secondaryValue: velocity,
                disableLoop: disableLoop,
                cueDescription: desc
            ))
        }
        return cues
    }

    public static func remapArrangementTrackIDs(
        _ arrangement: SavedArrangement,
        sourceTrackNamesById: [UUID: String],
        targetTracks: [(id: UUID, name: String, role: TrackRole)]
    ) -> SavedArrangement {
        var copy = arrangement
        guard !targetTracks.isEmpty else { return copy }

        var targetByName: [String: UUID] = [:]
        var clickTargetId: UUID? = nil
        var guideTargetId: UUID? = nil
        for trk in targetTracks {
            let norm = trk.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !norm.isEmpty && targetByName[norm] == nil {
                targetByName[norm] = trk.id
            }
            if trk.role == .click && clickTargetId == nil {
                clickTargetId = trk.id
            } else if trk.role == .guide && guideTargetId == nil {
                guideTargetId = trk.id
            }
        }

        func resolveTargetId(forSourceId srcId: UUID, fallbackName: String?) -> UUID? {
            if targetTracks.contains(where: { $0.id == srcId }) {
                return srcId
            }
            let rawName = fallbackName ?? sourceTrackNamesById[srcId] ?? ""
            let norm = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let exact = targetByName[norm] {
                return exact
            }
            if norm == "click" || norm.contains("click") {
                return clickTargetId
            }
            if norm == "guide" || norm.contains("guide") {
                return guideTargetId
            }
            return nil
        }

        var idMap: [UUID: UUID] = [:]
        if let mixStates = copy.trackMixStates {
            var seenTrackIds: Set<UUID> = []
            var deduped: [ArrangementTrackMixState] = []
            deduped.reserveCapacity(mixStates.count)
            for var state in mixStates {
                let oldId = state.trackId
                if let mapped = resolveTargetId(forSourceId: oldId, fallbackName: state.trackName) {
                    idMap[oldId] = mapped
                    state.trackId = mapped
                }
                if seenTrackIds.insert(state.trackId).inserted {
                    deduped.append(state)
                }
            }
            copy.trackMixStates = deduped
        }

        for i in copy.automationPoints.indices {
            if !copy.automationPoints[i].trackFaders.isEmpty {
                var newFaders: [UUID: Float] = [:]
                for (oldId, val) in copy.automationPoints[i].trackFaders {
                    let mapped = idMap[oldId] ?? resolveTargetId(forSourceId: oldId, fallbackName: nil) ?? oldId
                    newFaders[mapped] = val
                }
                copy.automationPoints[i].trackFaders = newFaders
            }
            if !copy.automationPoints[i].trackMutes.isEmpty {
                var newMutes: [UUID: Bool] = [:]
                for (oldId, val) in copy.automationPoints[i].trackMutes {
                    let mapped = idMap[oldId] ?? resolveTargetId(forSourceId: oldId, fallbackName: nil) ?? oldId
                    newMutes[mapped] = val
                }
                copy.automationPoints[i].trackMutes = newMutes
            }
        }

        return copy
    }

    private static func hasNonDefaultMix(_ mixStates: [ArrangementTrackMixState]?) -> Bool {
        guard let mixStates, !mixStates.isEmpty else { return false }
        if mixStates.contains(where: { $0.isMuted }) { return true }
        let allNearUnity = mixStates.allSatisfy { abs($0.volume - 0.80) <= 0.02 }
        let allNearFull = mixStates.allSatisfy { abs($0.volume - 1.0) <= 0.02 }
        return !(allNearUnity || allNearFull)
    }

    private static func sanitizedForLibraryExport(song: Song, tracks: [StemTrack]) -> (song: Song, tracks: [StemTrack]) {
        var libSong = song
        libSong.resetToCleanLibraryDefault(preserveDefaultCues: true)
        let libTracks: [StemTrack] = tracks.map { trk in
            let copy = StemTrack(
                id: trk.id,
                name: trk.name,
                role: trk.role,
                fileURL: trk.fileURL,
                sourceFileURL: trk.sourceFileURL,
                volume: 0.80,
                pan: 0.0,
                isMuted: false,
                isSoloed: false,
                isSoloSafe: false,
                routing: trk.routing,
                assignedBusName: trk.assignedBusName,
                includeInWaveform: trk.includeInWaveform
            )
            copy.duration = trk.duration
            copy.waveformPeaks = trk.waveformPeaks
            return copy
        }
        return (libSong, libTracks)
    }

    private static func arrangementRichness(_ arr: SavedArrangement) -> Int {
        var score = arr.sections.count
        if let mix = arr.trackMixStates, !mix.isEmpty { score += 100 }
        if !arr.automationPoints.isEmpty { score += 50 }
        if !arr.midiCues.isEmpty { score += 40 }
        if arr.padTransitionState != nil { score += 10 }
        if arr.clickGuideState != nil { score += 10 }
        return score
    }

    private static func hasMissingMIDICues(from source: [MIDICue], in existing: [MIDICue]) -> Bool {
        guard !source.isEmpty else { return false }
        return source.contains { src in
            !existing.contains { ex in
                abs(ex.time - src.time) < 0.05 &&
                ex.bus == src.bus &&
                ex.primaryValue == src.primaryValue &&
                ex.secondaryValue == src.secondaryValue
            }
        }
    }

    private static func hasUpdatedSectionLabels(from source: [SongSection], in existing: [SongSection]) -> Bool {
        guard source.count == existing.count, !source.isEmpty else { return false }
        for (src, ex) in zip(source, existing) {
            if abs(src.baseAudioStartTime - ex.baseAudioStartTime) < 0.1 &&
               src.name.caseInsensitiveCompare(ex.name) != .orderedSame {
                return true
            }
        }
        return false
    }

    private func buildArrangements(
        db: OpaquePointer,
        songPK: Int64,
        workingArrPK: Int64?,
        workingArrId: Int64,
        workingSections: [SongSection],
        snapshotsData: Data?,
        sectionMetaMap: [Int64: (title: String, abbr: String)],
        bpm: Double,
        timeSigNum: Int = 4,
        timeSigDen: Int = 4,
        songsDirURL: URL? = nil,
        contentTypeId: Int64 = 0,
        contentId: Int64 = 0,
        padTitleMap: [Int64: String] = [:]
    ) -> (defaultSections: [SongSection], savedArrangements: [SavedArrangement], activeArrangementId: UUID?, trackNamesById: [UUID: String]) {
        struct ArrangementRowRecord {
            let pk: Int64
            let zid: Int64
            let title: String
            let rich: PlaybackArrangementRichData
        }

        // 1. Load ALL ZSONGARRANGEMENT rows (ZID == 0 is Default; non-zero rows hold saved/working arrangements)
        var stmt: OpaquePointer?
        let sql = """
        SELECT Z_PK, COALESCE(ZID, 0), COALESCE(ZTITLE, 'Default')
        FROM ZSONGARRANGEMENT
        WHERE ZSONG = ?
        ORDER BY CASE WHEN ZID = 0 THEN 0 ELSE 1 END, Z_PK
        """
        var defaultSecsFromTable: [SongSection]? = nil
        var workingTitleFromTable: String = "Default"
        var nonDefaultRows: [ArrangementRowRecord] = []
        var rowsByZID: [Int64: ArrangementRowRecord] = [:]
        var combinedTrackNamesById: [UUID: String] = [:]

        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, songPK)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let pk = sqlite3_column_int64(stmt, 0)
                let zid = sqlite3_column_int64(stmt, 1)
                let rawTitle = (columnString(stmt, 2) ?? "Default").trimmingCharacters(in: .whitespacesAndNewlines)
                let secs = (pk == workingArrPK && !workingSections.isEmpty)
                    ? workingSections
                    : fetchSections(db: db, arrangementPK: pk, sectionMetaMap: sectionMetaMap, bpm: bpm, timeSigNum: timeSigNum, timeSigDen: timeSigDen)

                if zid == 0 && defaultSecsFromTable == nil {
                    defaultSecsFromTable = secs
                }
                if pk == workingArrPK {
                    workingTitleFromTable = rawTitle
                }

                if zid != 0 {
                    let rich = fetchRichArrangementData(
                        db: db,
                        arrangementPK: pk,
                        sections: secs,
                        bpm: bpm,
                        timeSigDen: timeSigDen,
                        songsDirURL: songsDirURL,
                        contentTypeId: contentTypeId,
                        contentId: contentId,
                        padTitleMap: padTitleMap
                    )
                    for (tid, tname) in rich.trackNamesById {
                        combinedTrackNamesById[tid] = tname
                    }
                    let rec = ArrangementRowRecord(pk: pk, zid: zid, title: rawTitle, rich: rich)
                    nonDefaultRows.append(rec)
                    if rowsByZID[zid] == nil || pk == workingArrPK {
                        rowsByZID[zid] = rec
                    }
                }
            }
        }
        sqlite3_finalize(stmt)

        // 2. Parse ZSTOREDARRANGEMENTSNAPSHOTS JSON and enrich any snapshot that has a ZSONGARRANGEMENT row
        var snapshotDefaultSecs: [SongSection]? = nil
        var saved: [SavedArrangement] = []
        var activeId: UUID? = nil
        var workingIsExplicitDefault = false
        var matchedRowPKs: Set<Int64> = []
        var matchedTitles: Set<String> = []

        if let data = snapshotsData,
           let snapshots = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
           !snapshots.isEmpty {
            var durationByAudioStart: [Int: TimeInterval] = [:]
            var defaultStartDurationPairs: [(start: TimeInterval, duration: TimeInterval, name: String)] = []
            if let defSecs = defaultSecsFromTable {
                for sec in defSecs {
                    let key = Int((sec.baseAudioStartTime * 100.0).rounded())
                    durationByAudioStart[key] = sec.baseDuration
                    defaultStartDurationPairs.append((sec.baseAudioStartTime, sec.baseDuration, sec.name))
                }
            }
            if let defSnap = snapshots.first(where: { ($0["isDefault"] as? Bool) == true }),
               let defRawSecs = defSnap["sections"] as? [[String: Any]] {
                let defEnd = (defSnap["endTime"] as? Double) ?? 0.0
                for idx in 0..<defRawSecs.count {
                    let s = (defRawSecs[idx]["startTime"] as? Double) ?? 0.0
                    let nextS = (idx + 1 < defRawSecs.count) ? ((defRawSecs[idx + 1]["startTime"] as? Double) ?? defEnd) : defEnd
                    let dur = max(0.1, nextS - s)
                    let key = Int((s * 100.0).rounded())
                    if durationByAudioStart[key] == nil {
                        durationByAudioStart[key] = dur
                        let pid = (defRawSecs[idx]["partID"] as? NSNumber)?.int64Value ?? 0
                        let title = sectionMetaMap[pid]?.title ?? ""
                        defaultStartDurationPairs.append((s, dur, title))
                    }
                }
            }

            let secPerBar = (60.0 / max(20.0, bpm)) * (4.0 / Double(max(1, timeSigDen))) * Double(max(1, timeSigNum))
            for snap in snapshots {
                let snapId = (snap["id"] as? NSNumber)?.int64Value ?? 0
                let isDef = (snap["isDefault"] as? Bool) ?? false
                let snapTitle = (snap["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Default"
                let customTitle = (snap["customTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                let matchingRow = (snapId != 0) ? rowsByZID[snapId] : nil
                let parsedSections: [SongSection]
                if let row = matchingRow, !row.rich.sections.isEmpty {
                    parsedSections = row.rich.sections
                } else if snapId != 0 && snapId == workingArrId && !workingSections.isEmpty {
                    parsedSections = workingSections
                } else if isDef, let defFromTable = defaultSecsFromTable, !defFromTable.isEmpty {
                    parsedSections = defFromTable
                } else if let rawSecs = snap["sections"] as? [[String: Any]] {
                    let snapEnd = (snap["endTime"] as? Double) ?? 0.0
                    let snapTempo = (snap["tempo"] as? Double)
                    let rawItems: [(partId: Int64, name: String, start: TimeInterval, trimStart: TimeInterval, trimEnd: TimeInterval)] = rawSecs.map { raw in
                        let editedPartId = (raw["editedPartID"] as? NSNumber)?.int64Value
                            ?? (raw["editedSectionTypeID"] as? NSNumber)?.int64Value
                            ?? (raw["editedPartId"] as? NSNumber)?.int64Value
                            ?? 0
                        let rawPartId = (raw["partID"] as? NSNumber)?.int64Value ?? 0
                        let partId = editedPartId > 0 ? editedPartId : rawPartId
                        let meta = sectionMetaMap[partId]
                        let name = meta?.title ?? "Section"
                        return (
                            partId: partId,
                            name: name,
                            start: (raw["startTime"] as? Double) ?? 0.0,
                            trimStart: max(0.0, (raw["startTimeTrimOffset"] as? Double) ?? 0.0),
                            trimEnd: max(0.0, (raw["endTimeTrimOffset"] as? Double) ?? 0.0)
                        )
                    }
                    let scale = Self.snapshotTempoScaleToOriginal(
                        rawStartsAndNames: rawItems.map { ($0.start, $0.name) },
                        defaultStartDurationPairs: defaultStartDurationPairs,
                        snapshotBPM: snapTempo,
                        originalBPM: bpm
                    )
                    let scaledEnd = snapEnd * scale
                    var cursorTime: TimeInterval = 0.0
                    var currentMeasure = 1
                    var built: [SongSection] = []
                    for idx in 0..<rawItems.count {
                        let item = rawItems[idx]
                        let rawOrigStart = item.start * scale
                        let trimStart = item.trimStart * scale
                        let trimEnd = item.trimEnd * scale
                        let fallbackNext = (idx + 1 < rawItems.count) ? (rawItems[idx + 1].start * scale) : scaledEnd
                        let matched = Self.lookupSnapshotDefaultMatch(
                            forAudioStart: rawOrigStart,
                            durationByAudioStart: durationByAudioStart,
                            defaultPairs: defaultStartDurationPairs
                        )
                        let origStart = matched?.snappedStart ?? rawOrigStart
                        let origDur = matched?.duration ?? max(0.1, fallbackNext - origStart)
                        let effectiveDur = max(0.1, origDur - trimStart - trimEnd)
                        let bars = max(1, Int((effectiveDur / secPerBar).rounded()))
                        let meta = sectionMetaMap[item.partId]
                        built.append(SongSection(
                            name: item.name,
                            abbreviation: meta?.abbr,
                            startTime: cursorTime,
                            audioStartTime: origStart + trimStart,
                            duration: effectiveDur,
                            startMeasure: currentMeasure,
                            measureCount: bars,
                            originalAudioStartTime: origStart,
                            originalDuration: origDur,
                            leadingTrimDuration: trimStart,
                            trailingTrimDuration: trimEnd
                        ))
                        cursorTime += effectiveDur
                        currentMeasure += bars
                    }
                    parsedSections = built
                } else {
                    parsedSections = []
                }

                if isDef && snapTitle == "Default" && (customTitle == nil || customTitle?.isEmpty == true) {
                    if snapshotDefaultSecs == nil && !parsedSections.isEmpty {
                        snapshotDefaultSecs = parsedSections
                    }
                    if snapId == workingArrId {
                        workingIsExplicitDefault = true
                    }
                } else {
                    let hasCustomTitle = (snapTitle != "Default" && !snapTitle.isEmpty) || (customTitle?.isEmpty == false)
                    if !hasCustomTitle {
                        let refDef = defaultSecsFromTable ?? snapshotDefaultSecs
                        let sectionsDiffer = refDef.map { defSecs in
                            parsedSections.count != defSecs.count ||
                            zip(parsedSections, defSecs).contains {
                                $0.name != $1.name || abs($0.duration - $1.duration) >= 0.05 || $0.isTrimmed != $1.isTrimmed
                            }
                        } ?? false
                        let hasMixOrAuto = Self.hasNonDefaultMix(matchingRow?.rich.trackMixStates)
                            || !(matchingRow?.rich.automationPoints.isEmpty ?? true)
                        if !sectionsDiffer && !hasMixOrAuto {
                            if let row = matchingRow {
                                matchedRowPKs.insert(row.pk)
                            }
                            if snapId == workingArrId {
                                workingIsExplicitDefault = true
                            }
                            continue
                        }
                    }
                    let displayName = (snapTitle != "Default" && !snapTitle.isEmpty)
                        ? snapTitle
                        : ((customTitle?.isEmpty == false) ? customTitle! : "Playback Arrangement")
                    let snapMidi = matchingRow?.rich.midiCues ?? []
                    let arr = SavedArrangement(
                        name: displayName,
                        sections: parsedSections,
                        midiCues: snapMidi,
                        automationPoints: matchingRow?.rich.automationPoints ?? [],
                        trackMixStates: matchingRow?.rich.trackMixStates,
                        clickGuideState: matchingRow?.rich.clickGuideState,
                        padTransitionState: matchingRow?.rich.padTransitionState,
                        hasCustomMIDICues: !snapMidi.isEmpty ? true : nil
                    )
                    saved.append(arr)
                    if let row = matchingRow {
                        matchedRowPKs.insert(row.pk)
                    }
                    matchedTitles.insert(displayName.lowercased())
                    if snapId != 0 && snapId == workingArrId {
                        activeId = arr.id
                    }
                }
            }
        }

        let resolvedDefault = defaultSecsFromTable ?? snapshotDefaultSecs ?? workingSections

        // 3. Add any non-default ZSONGARRANGEMENT rows not already represented in snapshots
        for row in nonDefaultRows where !matchedRowPKs.contains(row.pk) {
            let rowName = (row.title != "Default" && !row.title.isEmpty) ? row.title : "Playback Arrangement"
            let normName = rowName.lowercased()
            let differsFromDefault = row.rich.sections.count != resolvedDefault.count ||
                zip(row.rich.sections, resolvedDefault).contains {
                    $0.name != $1.name || abs($0.duration - $1.duration) >= 0.05 || $0.isTrimmed != $1.isTrimmed
                }
            let hasNonDefaultMix = Self.hasNonDefaultMix(row.rich.trackMixStates)
            let hasRichMixOrAuto = hasNonDefaultMix || !row.rich.automationPoints.isEmpty
            if matchedTitles.contains(normName) {
                if let idx = saved.firstIndex(where: { $0.name.lowercased() == normName }) {
                    if (saved[idx].trackMixStates ?? []).isEmpty && !row.rich.trackMixStates.isEmpty {
                        saved[idx].trackMixStates = row.rich.trackMixStates
                    }
                    if saved[idx].midiCues.isEmpty && !row.rich.midiCues.isEmpty {
                        saved[idx].midiCues = row.rich.midiCues
                        saved[idx].hasCustomMIDICues = true
                    }
                    if saved[idx].automationPoints.isEmpty && !row.rich.automationPoints.isEmpty {
                        saved[idx].automationPoints = row.rich.automationPoints
                    }
                    if saved[idx].clickGuideState == nil {
                        saved[idx].clickGuideState = row.rich.clickGuideState
                    }
                    if saved[idx].padTransitionState == nil {
                        saved[idx].padTransitionState = row.rich.padTransitionState
                    }
                    if row.pk == workingArrPK || row.zid == workingArrId {
                        activeId = saved[idx].id
                    }
                }
                continue
            }
            guard !row.rich.sections.isEmpty && (row.title != "Default" || differsFromDefault || hasRichMixOrAuto) else {
                continue
            }
            let arr = SavedArrangement(
                name: rowName,
                sections: row.rich.sections,
                midiCues: row.rich.midiCues,
                automationPoints: row.rich.automationPoints,
                trackMixStates: row.rich.trackMixStates.isEmpty ? nil : row.rich.trackMixStates,
                clickGuideState: row.rich.clickGuideState,
                padTransitionState: row.rich.padTransitionState,
                hasCustomMIDICues: !row.rich.midiCues.isEmpty ? true : nil
            )
            saved.append(arr)
            matchedTitles.insert(normName)
            if row.pk == workingArrPK || row.zid == workingArrId {
                activeId = arr.id
            }
        }

        // Fallback if working arrangement wasn't in snapshots/rows and wasn't explicitly Default
        if activeId == nil && !workingIsExplicitDefault && workingArrId != 0 {
            let differs = workingSections.count != resolvedDefault.count ||
                zip(workingSections, resolvedDefault).contains {
                    $0.name != $1.name || abs($0.duration - $1.duration) >= 0.05 || $0.isTrimmed != $1.isTrimmed
                }
            if differs {
                let fallbackName = (workingTitleFromTable != "Default" && !workingTitleFromTable.isEmpty)
                    ? workingTitleFromTable
                    : "Playback Arrangement"
                let rich = workingArrPK.map {
                    fetchRichArrangementData(
                        db: db,
                        arrangementPK: $0,
                        sections: workingSections,
                        bpm: bpm,
                        timeSigDen: timeSigDen,
                        songsDirURL: songsDirURL,
                        contentTypeId: contentTypeId,
                        contentId: contentId,
                        padTitleMap: padTitleMap
                    )
                }
                if let rich {
                    for (tid, tname) in rich.trackNamesById {
                        combinedTrackNamesById[tid] = tname
                    }
                }
                let fallbackMidi = rich?.midiCues ?? []
                let arr = SavedArrangement(
                    name: fallbackName,
                    sections: workingSections,
                    midiCues: fallbackMidi,
                    automationPoints: rich?.automationPoints ?? [],
                    trackMixStates: (rich?.trackMixStates.isEmpty == false) ? rich?.trackMixStates : nil,
                    clickGuideState: rich?.clickGuideState,
                    padTransitionState: rich?.padTransitionState,
                    hasCustomMIDICues: !fallbackMidi.isEmpty ? true : nil
                )
                saved.insert(arr, at: 0)
                activeId = arr.id
            }
        }

        return (resolvedDefault, saved, activeId, combinedTrackNamesById)
    }

    /// Computes the multiplier needed to convert Playback snapshot timestamps (which may be saved at a shifted BPM)
    /// back into original-tempo audio seconds matching `Default`.
    static func snapshotTempoScaleToOriginal(
        rawStartsAndNames: [(start: TimeInterval, name: String)],
        defaultStartDurationPairs: [(start: TimeInterval, duration: TimeInterval, name: String)],
        snapshotBPM: Double?,
        originalBPM: Double
    ) -> Double {
        if let snapBPM = snapshotBPM, snapBPM > 20.0, originalBPM > 20.0, abs(snapBPM - originalBPM) > 0.05 {
            return snapBPM / originalBPM
        }
        guard !defaultStartDurationPairs.isEmpty, rawStartsAndNames.count >= 2 else {
            return 1.0
        }

        func countAligned(scale: Double) -> Int {
            var hits = 0
            for item in rawStartsAndNames where item.start > 0.25 {
                let candidate = item.start * scale
                if defaultStartDurationPairs.contains(where: { abs($0.start - candidate) <= 0.25 }) {
                    hits += 1
                }
            }
            return hits
        }

        let unscaledHits = countAligned(scale: 1.0)
        let nonZeroCount = rawStartsAndNames.filter { $0.start > 0.25 }.count
        if nonZeroCount == 0 || unscaledHits >= max(2, nonZeroCount - 1) {
            return 1.0
        }

        // Infer ratio from the first non-zero section whose name matches a Default section
        for item in rawStartsAndNames where item.start > 0.25 {
            let norm = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            for def in defaultStartDurationPairs where def.start > 0.25 && def.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == norm {
                let candidateScale = def.start / item.start
                guard candidateScale >= 0.5 && candidateScale <= 2.0 && abs(candidateScale - 1.0) > 0.005 else { continue }
                let scaledHits = countAligned(scale: candidateScale)
                if scaledHits >= max(3, unscaledHits + 2) {
                    return candidateScale
                }
            }
        }
        return 1.0
    }

    /// Looks up the matching `Default` start/duration for a snapshot's `audioStartTime` within `0.25s`.
    static func lookupSnapshotDefaultMatch(
        forAudioStart target: TimeInterval,
        durationByAudioStart: [Int: TimeInterval],
        defaultPairs: [(start: TimeInterval, duration: TimeInterval, name: String)]
    ) -> (snappedStart: TimeInterval, duration: TimeInterval)? {
        let exactKey = Int((target * 100.0).rounded())
        if let dur = durationByAudioStart[exactKey] {
            let snapped = defaultPairs.first(where: { abs($0.start - target) < 0.02 })?.start ?? target
            return (snapped, dur)
        }
        var best: (snappedStart: TimeInterval, duration: TimeInterval)? = nil
        var bestDist = 0.25
        for pair in defaultPairs {
            let dist = abs(pair.start - target)
            if dist < bestDist {
                bestDist = dist
                best = (pair.start, pair.duration)
            }
        }
        return best
    }

    // MARK: - Recover Saved Arrangements Across All ZSONG Rows

    private func fetchAllSavedArrangementsByContentKey(
        db: OpaquePointer,
        sectionMetaMap: [Int64: (title: String, abbr: String)],
        songsDirURL: URL? = nil,
        padTitleMap: [Int64: String] = [:]
    ) -> [String: (song: PlaybackUniqueSong, arrangements: [SavedArrangement], trackNamesById: [UUID: String])] {
        let hasTimeSignaturesCol: Bool = {
            var infoStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA table_info(ZSONG)", -1, &infoStmt, nil) == SQLITE_OK else { return false }
            defer { sqlite3_finalize(infoStmt) }
            while sqlite3_step(infoStmt) == SQLITE_ROW {
                if let colName = columnString(infoStmt, 1),
                   colName.caseInsensitiveCompare("ZTIMESIGNATURESDATA") == .orderedSame {
                    return true
                }
            }
            return false
        }()
        let tsExpr = hasTimeSignaturesCol ? "ZTIMESIGNATURESDATA" : "NULL"
        let sql = """
        SELECT Z_PK, COALESCE(ZTITLE, ''), COALESCE(ZARTISTNAME, ''),
               COALESCE(ZCONTENTID, 0), COALESCE(ZCONTENTTYPEID, 0),
               COALESCE(ZBPM, 120.0), COALESCE(ZWORKINGCOPYARRANGEMENTID, 0),
               ZSTOREDARRANGEMENTSNAPSHOTS, COALESCE(ZSTOREDBEHAVIORTYPE, 0),
               \(tsExpr)
        FROM ZSONG
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(stmt) }

        var grouped: [String: (song: PlaybackUniqueSong, arrangementsByName: [String: SavedArrangement], order: [String], trackNamesById: [UUID: String])] = [:]

        while sqlite3_step(stmt) == SQLITE_ROW {
            let songPK = sqlite3_column_int64(stmt, 0)
            let title = columnString(stmt, 1) ?? ""
            let artist = columnString(stmt, 2) ?? ""
            let contentId = sqlite3_column_int64(stmt, 3)
            let contentTypeId = sqlite3_column_int64(stmt, 4)
            let bpmRaw = sqlite3_column_double(stmt, 5)
            let workingArrId = sqlite3_column_int64(stmt, 6)
            let snapshotsData = columnData(stmt, 7)
            let behaviorType = sqlite3_column_int64(stmt, 8)
            let timeSignaturesData = columnData(stmt, 9)

            if Self.isClickAndPadSong(contentTypeId: contentTypeId, storedBehaviorType: behaviorType) {
                continue
            }

            let bpm = bpmRaw > 0 ? bpmRaw : 120.0
            let initialTS = parseTimeSignaturesJSON(timeSignaturesData).first ?? PlaybackTimeSigEntry(time: 0.0, numerator: 4, denominator: 4)
            let contentKey = Self.makeContentKey(contentTypeId: contentTypeId, contentId: contentId, title: title, artist: artist)
            let arrPK = resolveWorkingArrangementPK(db: db, songPK: songPK, workingArrId: workingArrId)
            let sections = arrPK.map {
                fetchSections(
                    db: db,
                    arrangementPK: $0,
                    sectionMetaMap: sectionMetaMap,
                    bpm: bpm,
                    timeSigNum: initialTS.numerator,
                    timeSigDen: initialTS.denominator
                )
            } ?? []
            let (_, savedArrangements, _, arrTrackNames) = buildArrangements(
                db: db,
                songPK: songPK,
                workingArrPK: arrPK,
                workingArrId: workingArrId,
                workingSections: sections,
                snapshotsData: snapshotsData,
                sectionMetaMap: sectionMetaMap,
                bpm: bpm,
                timeSigNum: initialTS.numerator,
                timeSigDen: initialTS.denominator,
                songsDirURL: songsDirURL,
                contentTypeId: contentTypeId,
                contentId: contentId,
                padTitleMap: padTitleMap
            )

            var entry = grouped[contentKey] ?? (
                song: PlaybackUniqueSong(
                    id: contentKey,
                    representativeSongPK: songPK,
                    title: title,
                    artist: artist,
                    contentId: contentId,
                    contentTypeId: contentTypeId,
                    bpm: bpm,
                    musicalKey: "",
                    artworkData: nil,
                    tracks: []
                ),
                arrangementsByName: [:],
                order: [],
                trackNamesById: [:]
            )

            for (tid, tname) in arrTrackNames {
                entry.trackNamesById[tid] = tname
            }

            for arr in savedArrangements where !arr.sections.isEmpty {
                let normName = arr.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !normName.isEmpty else { continue }
                if let existing = entry.arrangementsByName[normName] {
                    if Self.arrangementRichness(arr) > Self.arrangementRichness(existing) {
                        entry.arrangementsByName[normName] = arr
                    }
                } else {
                    entry.arrangementsByName[normName] = arr
                    entry.order.append(normName)
                }
            }

            grouped[contentKey] = entry
        }

        var result: [String: (song: PlaybackUniqueSong, arrangements: [SavedArrangement], trackNamesById: [UUID: String])] = [:]
        for (key, value) in grouped {
            let ordered = value.order.compactMap { value.arrangementsByName[$0] }
            result[key] = (song: value.song, arrangements: ordered, trackNamesById: value.trackNamesById)
        }
        return result
    }

    public func scanRecoverableArrangements(
        dbURL: URL,
        localSongsDir: URL?,
        cloudSongsDir: URL?
    ) throws -> [PlaybackArrangementRecoveryCandidate] {
        var libraryCandidates: [LibrarySongCandidate] = []
        if let cloudDir = cloudSongsDir {
            libraryCandidates.append(contentsOf: scanLibrarySongCandidates(in: cloudDir, source: .cloud))
        }
        if let localDir = localSongsDir {
            libraryCandidates.append(contentsOf: scanLibrarySongCandidates(in: localDir, source: .local))
        }
        guard !libraryCandidates.isEmpty else { return [] }

        let groupsByKey: [String: (song: PlaybackUniqueSong, arrangements: [SavedArrangement], trackNamesById: [UUID: String])] = try withReadOnlySnapshot(dbURL: dbURL) { db in
            let sectionMetaMap = loadSectionMetadataMap(db: db)
            let padTitleMap = loadPadTitleMap(db: db)
            return fetchAllSavedArrangementsByContentKey(db: db, sectionMetaMap: sectionMetaMap, padTitleMap: padTitleMap)
        }

        let nonEmptyGroups = groupsByKey.values.filter { !$0.arrangements.isEmpty }
        guard !nonEmptyGroups.isEmpty else { return [] }

        let fm = FileManager.default
        var results: [PlaybackArrangementRecoveryCandidate] = []

        for candidate in libraryCandidates {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: candidate.url.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let jsonURL = candidate.url.appendingPathComponent("song.json")
            guard fm.isReadableFile(atPath: jsonURL.path),
                  let data = try? Data(contentsOf: jsonURL),
                  let meta = try? JSONDecoder().decode(SongPackageMetadata.self, from: data) else {
                continue
            }

            var bestGroup: (song: PlaybackUniqueSong, arrangements: [SavedArrangement], trackNamesById: [UUID: String])? = nil
            var bestScore: Double = 0
            for group in nonEmptyGroups {
                let matchScore = scoreLibraryCandidate(candidate, for: group.song)
                let qualifies = matchScore.isExactContentKey || (matchScore.titleMatches && matchScore.score >= 60.0)
                if qualifies && matchScore.score > bestScore {
                    bestScore = matchScore.score
                    bestGroup = group
                }
            }

            guard let matchedGroup = bestGroup else { continue }

            let targetTracks = meta.tracks.map { (id: $0.id, name: $0.name, role: $0.role) }
            let existingByName = Dictionary(
                meta.savedArrangements.map { ($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), $0) },
                uniquingKeysWith: { first, _ in first }
            )

            var recoverable: [SavedArrangement] = []
            var newNames: [String] = []
            var enrichedNames: [String] = []

            for rawArr in matchedGroup.arrangements where !rawArr.sections.isEmpty {
                let norm = rawArr.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !norm.isEmpty else { continue }
                let remapped = Self.remapArrangementTrackIDs(
                    rawArr,
                    sourceTrackNamesById: matchedGroup.trackNamesById,
                    targetTracks: targetTracks
                )

                if let existing = existingByName[norm] {
                    let needsMix = (existing.trackMixStates ?? []).isEmpty && !(remapped.trackMixStates ?? []).isEmpty
                    let needsAuto = existing.automationPoints.isEmpty && !remapped.automationPoints.isEmpty
                    let needsMidi = Self.hasMissingMIDICues(from: remapped.midiCues, in: existing.midiCues)
                    let needsLabels = !(remapped.trackMixStates ?? []).isEmpty &&
                        Self.hasUpdatedSectionLabels(from: remapped.sections, in: existing.sections)
                    if needsMix || needsAuto || needsMidi || needsLabels {
                        recoverable.append(remapped)
                        enrichedNames.append(remapped.name)
                    }
                } else {
                    recoverable.append(remapped)
                    newNames.append(remapped.name)
                }
            }
            guard !recoverable.isEmpty else { continue }

            results.append(PlaybackArrangementRecoveryCandidate(
                librarySong: candidate,
                existingArrangementNames: meta.savedArrangements.map { $0.name },
                recoverableArrangements: recoverable,
                playbackContentKey: matchedGroup.song.id,
                newArrangementNames: newNames,
                enrichedArrangementNames: enrichedNames
            ))
        }

        return results.sorted {
            $0.librarySong.title.localizedCaseInsensitiveCompare($1.librarySong.title) == .orderedAscending
        }
    }

    public func applyRecoveredArrangements(
        _ candidates: [PlaybackArrangementRecoveryCandidate],
        progressHandler: ((Double, String) -> Void)? = nil
    ) -> PlaybackArrangementRecoveryResult {
        var updatedCount = 0
        var restoredArrangementsCount = 0
        var updatedTitles: [String] = []
        var failedSongs: [(title: String, error: String)] = []

        let fm = FileManager.default
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]

        let total = max(1, candidates.count)
        for (idx, cand) in candidates.enumerated() {
            progressHandler?(Double(idx) / Double(total), "Restoring \(cand.librarySong.title)...")
            let jsonURL = cand.librarySong.url.appendingPathComponent("song.json")
            guard fm.fileExists(atPath: jsonURL.path) else {
                failedSongs.append((cand.librarySong.title, "song.json not found"))
                continue
            }

            do {
                let data = try Data(contentsOf: jsonURL)
                var meta = try decoder.decode(SongPackageMetadata.self, from: data)
                let targetTracks = meta.tracks.map { (id: $0.id, name: $0.name, role: $0.role) }

                var addedOrUpdatedForSong = 0
                for rawArr in cand.recoverableArrangements where !rawArr.sections.isEmpty {
                    let norm = rawArr.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard !norm.isEmpty else { continue }
                    let arr = Self.remapArrangementTrackIDs(
                        rawArr,
                        sourceTrackNamesById: [:],
                        targetTracks: targetTracks
                    )

                    if let existingIdx = meta.savedArrangements.firstIndex(where: {
                        $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == norm
                    }) {
                        var updatedExisting = false
                        if (meta.savedArrangements[existingIdx].trackMixStates ?? []).isEmpty,
                           let newMix = arr.trackMixStates, !newMix.isEmpty {
                            meta.savedArrangements[existingIdx].trackMixStates = newMix
                            updatedExisting = true
                        }
                        if meta.savedArrangements[existingIdx].automationPoints.isEmpty,
                           !arr.automationPoints.isEmpty {
                            meta.savedArrangements[existingIdx].automationPoints = arr.automationPoints
                            updatedExisting = true
                        }
                        if meta.savedArrangements[existingIdx].clickGuideState == nil,
                           let newCG = arr.clickGuideState {
                            meta.savedArrangements[existingIdx].clickGuideState = newCG
                            updatedExisting = true
                        }
                        if meta.savedArrangements[existingIdx].padTransitionState == nil,
                           let newPT = arr.padTransitionState {
                            meta.savedArrangements[existingIdx].padTransitionState = newPT
                            updatedExisting = true
                        }
                        if Self.hasMissingMIDICues(from: arr.midiCues, in: meta.savedArrangements[existingIdx].midiCues) {
                            let targetSections = meta.savedArrangements[existingIdx].sections
                            for cue in arr.midiCues {
                                let alreadyPresent = meta.savedArrangements[existingIdx].midiCues.contains { ex in
                                    abs(ex.time - cue.time) < 0.05 &&
                                    ex.bus == cue.bus &&
                                    ex.primaryValue == cue.primaryValue &&
                                    ex.secondaryValue == cue.secondaryValue
                                }
                                guard !alreadyPresent else { continue }
                                let secId = targetSections.first(where: {
                                    cue.time >= $0.startTime - 0.015 && cue.time < $0.endTime - 0.015
                                })?.id ?? targetSections.last(where: { cue.time >= $0.startTime - 0.015 })?.id
                                meta.savedArrangements[existingIdx].midiCues.append(MIDICue(
                                    id: UUID(),
                                    time: cue.time,
                                    sectionId: secId,
                                    bus: cue.bus,
                                    messageType: cue.messageType,
                                    primaryValue: cue.primaryValue,
                                    secondaryValue: cue.secondaryValue,
                                    disableLoop: cue.disableLoop,
                                    cueDescription: cue.cueDescription
                                ))
                                updatedExisting = true
                            }
                            meta.savedArrangements[existingIdx].midiCues.sort { $0.time < $1.time }
                            meta.savedArrangements[existingIdx].hasCustomMIDICues = true
                        }
                        if !(arr.trackMixStates ?? []).isEmpty &&
                           arr.sections.count == meta.savedArrangements[existingIdx].sections.count {
                            for sIdx in meta.savedArrangements[existingIdx].sections.indices {
                                let srcSec = arr.sections[sIdx]
                                let exSec = meta.savedArrangements[existingIdx].sections[sIdx]
                                if abs(srcSec.baseAudioStartTime - exSec.baseAudioStartTime) < 0.1 &&
                                   srcSec.name.caseInsensitiveCompare(exSec.name) != .orderedSame {
                                    meta.savedArrangements[existingIdx].sections[sIdx].name = srcSec.name
                                    meta.savedArrangements[existingIdx].sections[sIdx].abbreviation = srcSec.abbreviation
                                    updatedExisting = true
                                }
                            }
                        }
                        if updatedExisting {
                            addedOrUpdatedForSong += 1
                        }
                    } else {
                        meta.savedArrangements.append(arr)
                        addedOrUpdatedForSong += 1
                    }
                }

                if meta.playbackContentKey == nil || meta.playbackContentKey?.isEmpty == true {
                    meta.playbackContentKey = cand.playbackContentKey
                }

                if addedOrUpdatedForSong > 0 {
                    let encoded = try encoder.encode(meta)
                    try encoded.write(to: jsonURL, options: .atomic)
                    updatedCount += 1
                    restoredArrangementsCount += addedOrUpdatedForSong
                    updatedTitles.append(cand.librarySong.title)
                }
            } catch {
                failedSongs.append((cand.librarySong.title, error.localizedDescription))
            }
        }

        progressHandler?(1.0, "Finished restoring arrangements.")
        return PlaybackArrangementRecoveryResult(
            updatedSongsCount: updatedCount,
            restoredArrangementsCount: restoredArrangementsCount,
            updatedSongTitles: updatedTitles,
            failedSongs: failedSongs
        )
    }
    
    private func fetchArrangementSettings(db: OpaquePointer, arrangementPK: Int64) -> ArrangementSettings? {
        var stmt: OpaquePointer?
        let sql = """
        SELECT COALESCE(ZENDFADE, 0), COALESCE(ZINCLUDEPAD, 0),
               COALESCE(ZPADINTROOUTROONLY, 0), COALESCE(ZTRANSITIONCONTINUEPAD, 0),
               COALESCE(ZSTOREDTRANSITION, 0), COALESCE(ZSTOREDPAD, 0)
        FROM ZSONGARRANGEMENT
        WHERE Z_PK = ?
        """
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(stmt, 1, arrangementPK)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return ArrangementSettings(
            endFade: sqlite3_column_int64(stmt, 0) != 0,
            includePad: sqlite3_column_int64(stmt, 1) != 0,
            padIntroOutroOnly: sqlite3_column_int64(stmt, 2) != 0,
            transitionContinuePad: sqlite3_column_int64(stmt, 3) != 0,
            storedTransition: Int(sqlite3_column_int64(stmt, 4)),
            storedPadPK: sqlite3_column_int64(stmt, 5)
        )
    }
    
    private func fetchSections(
        db: OpaquePointer,
        arrangementPK: Int64,
        sectionMetaMap: [Int64: (title: String, abbr: String)],
        bpm: Double,
        timeSigNum: Int = 4,
        timeSigDen: Int = 4
    ) -> [SongSection] {
        var sections: [SongSection] = []
        var stmt: OpaquePointer?
        let sql = """
        SELECT COALESCE(NULLIF(ZEDITEDSECTIONTYPEID, 0), ZSTOREDSECTIONTYPE, 0),
               COALESCE(ZSTARTTIMEORIGINAL, 0.0),
               COALESCE(ZENDTIMEORIGINAL, 0.0),
               COALESCE(ZSTOREDSTARTTIMETRIMOFFSET, 0.0),
               COALESCE(ZSTOREDENDTIMETRIMOFFSET, 0.0),
               COALESCE(ZSTOREDPLAYGUIDECUE, 1),
               COALESCE(ZSTOREDPLAYCOUNTIN, 1)
        FROM ZSONGSECTION
        WHERE ZARRANGEMENT = ?
        ORDER BY COALESCE(Z_FOK_ARRANGEMENT, Z_PK)
        """
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(stmt, 1, arrangementPK)
        
        var cursorTime: TimeInterval = 0.0
        var currentMeasure = 1
        let secPerBar = (60.0 / max(20.0, bpm)) * (4.0 / Double(max(1, timeSigDen))) * Double(max(1, timeSigNum))
        
        while sqlite3_step(stmt) == SQLITE_ROW {
            let typeId = sqlite3_column_int64(stmt, 0)
            let origStart = sqlite3_column_double(stmt, 1)
            let origEnd = sqlite3_column_double(stmt, 2)
            let trimStart = max(0.0, sqlite3_column_double(stmt, 3))
            let trimEnd = max(0.0, sqlite3_column_double(stmt, 4))
            let playGuide = sqlite3_column_int64(stmt, 5) != 0
            let playCountIn = sqlite3_column_int64(stmt, 6) != 0
            
            let origDur = max(0.1, origEnd - origStart)
            let effectiveDur = max(0.1, origDur - trimStart - trimEnd)
            let audioStart = origStart + trimStart
            let bars = max(1, Int((effectiveDur / secPerBar).rounded()))
            
            let meta = sectionMetaMap[typeId]
            let name = meta?.title ?? "Section"
            let abbr = meta?.abbr
            
            let section = SongSection(
                name: name,
                abbreviation: abbr,
                startTime: cursorTime,
                audioStartTime: audioStart,
                duration: effectiveDur,
                startMeasure: currentMeasure,
                measureCount: bars,
                originalAudioStartTime: origStart,
                originalDuration: origDur,
                leadingTrimDuration: trimStart,
                trailingTrimDuration: trimEnd,
                playSectionGuideCue: playGuide,
                playSectionCountIn: playCountIn
            )
            sections.append(section)
            cursorTime += effectiveDur
            currentMeasure += bars
        }
        return sections
    }
    
    private func fetchMIDICues(db: OpaquePointer, songPK: Int64, sections: [SongSection]) -> [MIDICue] {
        var cues: [MIDICue] = []
        var stmt: OpaquePointer?
        let sql = """
        SELECT COALESCE(ZSTOREDTYPE, 0), COALESCE(ZNOTE, 0), COALESCE(ZVELOCITY, 127),
               COALESCE(ZDISABLELOOP, 0), COALESCE(ZBUSID, 1),
               COALESCE(ZSEQUENCETIMECODE, ZSAMPLETIMECODE, 0.0),
               COALESCE(ZEVENTDESCRIPTION, '')
        FROM ZMIDIEVENT
        WHERE ZSONG = ?
        ORDER BY COALESCE(ZSEQUENCETIMECODE, ZSAMPLETIMECODE, 0.0)
        """
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(stmt, 1, songPK)
        
        while sqlite3_step(stmt) == SQLITE_ROW {
            let storedType = Int(sqlite3_column_int64(stmt, 0))
            let note = Int(sqlite3_column_int64(stmt, 1))
            let velocity = Int(sqlite3_column_int64(stmt, 2))
            let disableLoop = sqlite3_column_int64(stmt, 3) != 0
            let busId = Int(sqlite3_column_int64(stmt, 4))
            let time = max(0.0, sqlite3_column_double(stmt, 5))
            let desc = columnString(stmt, 6) ?? ""
            
            let msgType: MIDIMessageType
            switch storedType {
            case 3: msgType = .controlChange
            case 4: msgType = .programChange
            default: msgType = .note
            }
            
            let busIndex = max(0, min(MIDIBus.allCases.count - 1, busId - 1))
            let bus = MIDIBus.allCases[busIndex]
            let sectionId = sections.first(where: { time >= $0.startTime - 0.015 && time < $0.endTime - 0.015 })?.id
                ?? sections.last(where: { time >= $0.startTime - 0.015 })?.id
            
            cues.append(MIDICue(
                time: time,
                sectionId: sectionId,
                bus: bus,
                messageType: msgType,
                primaryValue: note,
                secondaryValue: velocity,
                disableLoop: disableLoop,
                cueDescription: desc
            ))
        }
        return cues
    }
    
    private func fetchAutomationCues(
        db: OpaquePointer,
        arrangementPK: Int64,
        sections: [SongSection],
        trackMap: [String: UUID],
        trackOrderMap: [Int: UUID]
    ) -> [AutomationPoint] {
        var points: [AutomationPoint] = []
        var stmt: OpaquePointer?
        let sql = """
        SELECT c.Z_PK, COALESCE(c.ZNAME, 'Automation'), COALESCE(c.ZDETAILS, ''),
               COALESCE(c.ZTRANSITIONBEATS, 0),
               COALESCE(c.ZSTOREDSEQUENCETIMECODE, c.ZSTOREDSAMPLETIMECODE, 0.0)
        FROM ZAUTOMATIONCUE c
        JOIN ZSONGSECTION s ON c.ZSONGSECTION = s.Z_PK
        WHERE s.ZARRANGEMENT = ?
        ORDER BY COALESCE(c.ZSTOREDSEQUENCETIMECODE, c.ZSTOREDSAMPLETIMECODE, 0.0)
        """
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(stmt, 1, arrangementPK)
        
        while sqlite3_step(stmt) == SQLITE_ROW {
            let cuePK = sqlite3_column_int64(stmt, 0)
            let name = columnString(stmt, 1) ?? "Automation"
            let details = columnString(stmt, 2) ?? ""
            let beats = Int(sqlite3_column_int64(stmt, 3))
            let time = max(0.0, sqlite3_column_double(stmt, 4))
            let sectionId = sections.first(where: { time >= $0.startTime - 0.015 && time < $0.endTime - 0.015 })?.id
                ?? sections.last(where: { time >= $0.startTime - 0.015 })?.id
            
            var trackFaders: [UUID: Float] = [:]
            var trackMutes: [UUID: Bool] = [:]
            var busFaders: [String: Float] = [:]
            var busMutes: [String: Bool] = [:]
            var midiMuted: Bool? = nil
            var itemStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT ZAUTOMATIONID, ZSTOREDVALUE FROM ZAUTOMATIONITEM WHERE ZCUE = ?", -1, &itemStmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(itemStmt, 1, cuePK)
                while sqlite3_step(itemStmt) == SQLITE_ROW {
                    if let autoId = columnString(itemStmt, 0) {
                        let val = Float(sqlite3_column_double(itemStmt, 1))
                        if autoId.hasPrefix("TrackMute_SongTrack_"),
                           let orderNum = Int(autoId.replacingOccurrences(of: "TrackMute_SongTrack_", with: "")),
                           let trackID = trackOrderMap[orderNum] {
                            trackMutes[trackID] = val >= 0.5
                        } else if autoId.hasPrefix("TrackVolume_SongTrack_"),
                                  let orderNum = Int(autoId.replacingOccurrences(of: "TrackVolume_SongTrack_", with: "")),
                                  let trackID = trackOrderMap[orderNum] {
                            trackFaders[trackID] = min(1.0, max(0.0, val))
                        } else if autoId.hasPrefix("TrackMute_Bus_"),
                                  let busNum = Int(autoId.replacingOccurrences(of: "TrackMute_Bus_", with: "")),
                                  let busName = Self.playbackBusName(for: busNum) {
                            busMutes[busName] = val >= 0.5
                        } else if autoId.hasPrefix("TrackVolume_Bus_"),
                                  let busNum = Int(autoId.replacingOccurrences(of: "TrackVolume_Bus_", with: "")),
                                  let busName = Self.playbackBusName(for: busNum) {
                            busFaders[busName] = min(1.0, max(0.0, val))
                        } else if autoId == "MixerMuteMIDIButton" {
                            midiMuted = val >= 0.5
                        } else if let trackID = trackMap[autoId] {
                            trackFaders[trackID] = min(1.0, max(0.0, val))
                        }
                    }
                }
            }
            sqlite3_finalize(itemStmt)
            
            points.append(AutomationPoint(
                time: time,
                name: name,
                transitionBeats: beats,
                descriptionText: details,
                sectionId: sectionId,
                trackFaders: trackFaders,
                trackMutes: trackMutes,
                busFaders: busFaders,
                busMutes: busMutes,
                midiMuted: midiMuted
            ))
        }
        return points
    }
    
    private static func playbackBusName(for busId: Int) -> String? {
        switch busId {
        case 1: return "Click"
        case 2: return "Drums"
        case 3: return "Loops"
        case 4: return "Bass"
        case 5: return "Piano"
        case 6: return "Keys"
        case 7: return "Electric Guitars"
        case 8: return "Acoustic Guitars"
        case 9: return "Vocals"
        case 10: return "Aux"
        case 11: return "Pad"
        case 13: return "Strings"
        case 14: return "Horns"
        case 15: return "FX"
        case 16: return "Guide"
        case 18: return "Percussion"
        default: return nil
        }
    }
    
    static func resolveOriginalAudioKey(
        trackSlots: [PlaybackTrackSlot],
        trackFileMatches: [Int64: URL]?,
        matchedFolderURL: URL?,
        origKeyId: Int64,
        officialKeyId: Int64,
        keyId: Int64,
        keyMap: [Int64: String]
    ) -> String {
        let eligibleSlots = trackSlots.filter { !$0.isGeneratedClickSubdivision }
        let musicalSlots = eligibleSlots.filter { !$0.isClickOrGuide }
        let inspectionSlots = musicalSlots.isEmpty ? eligibleSlots : musicalSlots

        let matchedURLs = inspectionSlots.compactMap { trackFileMatches?[$0.pk] }
        let usesMatchedLocalAudio = !matchedURLs.isEmpty
        let actuallyUsesPlaybackM4A = inspectionSlots.contains { slot in
            trackFileMatches?[slot.pk] == nil && slot.localM4AURL != nil
        }

        if usesMatchedLocalAudio || (matchedFolderURL != nil && !actuallyUsesPlaybackM4A) {
            if let folder = matchedFolderURL,
               let folderKey = SongFolderImporter.parseMetadata(from: folder).musicalKey,
               !folderKey.isEmpty {
                return folderKey
            }
            if let firstMatchedDir = matchedURLs.first?.deletingLastPathComponent(),
               let dirKey = SongFolderImporter.parseMetadata(from: firstMatchedDir).musicalKey,
               !dirKey.isEmpty {
                return dirKey
            }
            if officialKeyId > 0, let key = keyMap[officialKeyId] { return key }
            if origKeyId > 0, let key = keyMap[origKeyId] { return key }
            return keyMap[keyId] ?? "C"
        }

        if actuallyUsesPlaybackM4A {
            if origKeyId > 0, let key = keyMap[origKeyId] { return key }
            if officialKeyId > 0, let key = keyMap[officialKeyId] { return key }
            return keyMap[keyId] ?? "C"
        }

        if officialKeyId > 0, let key = keyMap[officialKeyId] { return key }
        if origKeyId > 0, let key = keyMap[origKeyId] { return key }
        return keyMap[keyId] ?? "C"
    }

    func computeSemitoneDelta(from originalKey: String, to targetKey: String) -> Int {
        guard originalKey != targetKey else { return 0 }
        let list = MusicalKeyHelper.chromaticKeys
        let sharpList = MusicalKeyHelper.chromaticSharpKeys
        func indexOf(_ key: String) -> Int? {
            let root = key.lowercased().hasSuffix("m") ? String(key.dropLast()) : key
            return list.firstIndex(where: { $0.caseInsensitiveCompare(root) == .orderedSame })
                ?? sharpList.firstIndex(where: { $0.caseInsensitiveCompare(root) == .orderedSame })
        }
        guard let i1 = indexOf(originalKey), let i2 = indexOf(targetKey) else { return 0 }
        var diff = i2 - i1
        if diff > 6 { diff -= 12 }
        if diff < -6 { diff += 12 }
        return diff
    }
    
    // MARK: - Tempo & Time Signature Parsing
    
    private struct PlaybackTimeSigEntry {
        let time: TimeInterval
        let numerator: Int
        let denominator: Int
    }
    
    private struct PlaybackTempoEntry {
        let time: TimeInterval
        let bpm: Double
    }
    
    private func parseTimeCodeSeconds(_ timeCode: String) -> TimeInterval? {
        let parts = timeCode.split(separator: ":")
        guard parts.count == 3,
              let mins = Double(parts[0]),
              let secs = Double(parts[1]),
              let millis = Double(parts[2]) else { return nil }
        return mins * 60.0 + secs + (millis / 1000.0)
    }
    
    private func parseTimeSignaturesJSON(_ data: Data?) -> [PlaybackTimeSigEntry] {
        guard let data = data,
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        var entries: [PlaybackTimeSigEntry] = []
        for item in array {
            guard let num = item["beatsPerBar"] as? Int,
                  let den = item["beatUnit"] as? Int else { continue }
            let tc = (item["timeCode"] as? String) ?? "00:00:000"
            let t = parseTimeCodeSeconds(tc) ?? 0.0
            entries.append(PlaybackTimeSigEntry(time: t, numerator: max(1, num), denominator: max(1, den)))
        }
        return entries.sorted { $0.time < $1.time }
    }
    
    private func fetchTempoPoints(db: OpaquePointer, songPK: Int64) -> [PlaybackTempoEntry] {
        var points: [PlaybackTempoEntry] = []
        var stmt: OpaquePointer?
        let sql = """
        SELECT COALESCE(ZSTOREDTIMECODE, 0.0), COALESCE(ZSTOREDBPM, 120.0)
        FROM ZSONGTEMPO
        WHERE ZSONG = ?
        ORDER BY COALESCE(ZSTOREDTIMECODE, 0.0), COALESCE(Z_FOK_SONG, Z_PK)
        """
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int64(stmt, 1, songPK)
        
        while sqlite3_step(stmt) == SQLITE_ROW {
            let t = max(0.0, sqlite3_column_double(stmt, 0))
            let b = sqlite3_column_double(stmt, 1)
            if b > 0 {
                // If two points share the exact same timestamp, the later Z_FOK_SONG value takes effect from that time forward
                if let last = points.last, abs(last.time - t) < 0.0005 {
                    points[points.count - 1] = PlaybackTempoEntry(time: t, bpm: b)
                } else {
                    points.append(PlaybackTempoEntry(time: t, bpm: b))
                }
            }
        }
        return points
    }
    
    private func fetchSongClickTimestamps(db: OpaquePointer, songPK: Int64) -> (accents: [TimeInterval], quarters: [TimeInterval]) {
        let query = "SELECT ZSTOREDACCENTS, ZSTOREDQUARTERS FROM ZSONGCLICKS WHERE ZSONG = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return ([], []) }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, songPK)
        
        func decodeBlob(_ col: Int32) -> [TimeInterval] {
            guard let ptr = sqlite3_column_blob(stmt, col) else { return [] }
            let len = Int(sqlite3_column_bytes(stmt, col))
            guard len > 0 else { return [] }
            let data = Data(bytes: ptr, count: len)
            guard let numbers = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSArray.self, NSNumber.self], from: data) as? [NSNumber] else {
                return []
            }
            return numbers.map { max(0.0, $0.doubleValue) }
        }
        
        if sqlite3_step(stmt) == SQLITE_ROW {
            return (decodeBlob(0), decodeBlob(1))
        }
        return ([], [])
    }
    
    private func buildBeatGrid(
        totalDuration: TimeInterval,
        baseBPM: Double,
        tempoPoints: [PlaybackTempoEntry],
        timeSignatures: [PlaybackTimeSigEntry],
        clickAccents: [TimeInterval] = [],
        clickQuarters: [TimeInterval] = []
    ) -> [BeatGridMarker] {
        let hasTempoChanges = tempoPoints.count > 1
        let hasMeterChanges = timeSignatures.count > 1
        guard (hasTempoChanges || hasMeterChanges), totalDuration > 0.1 else {
            return []
        }
        
        if !clickQuarters.isEmpty {
            var markers: [BeatGridMarker] = []
            var bar = 0
            var beat = 1
            var accentIdx = 0
            var tempoIdx = 0
            var tsIdx = 0
            var currentNum = timeSignatures.first?.numerator ?? 4
            var currentDen = timeSignatures.first?.denominator ?? 4
            var currentBPM = tempoPoints.first?.bpm ?? baseBPM
            var prevTime: TimeInterval = -1.0
            
            for qt in clickQuarters {
                guard qt < totalDuration - 0.01 else { break }
                if prevTime >= 0 && qt - prevTime < 0.05 { continue }
                prevTime = qt
                
                while tempoIdx + 1 < tempoPoints.count && qt + 0.02 >= tempoPoints[tempoIdx + 1].time {
                    tempoIdx += 1
                    currentBPM = tempoPoints[tempoIdx].bpm
                }
                while tsIdx + 1 < timeSignatures.count && qt + 0.02 >= timeSignatures[tsIdx + 1].time {
                    tsIdx += 1
                    currentNum = timeSignatures[tsIdx].numerator
                    currentDen = timeSignatures[tsIdx].denominator
                }
                
                while accentIdx < clickAccents.count && clickAccents[accentIdx] < qt - 0.03 {
                    accentIdx += 1
                }
                
                let isDownbeat = accentIdx < clickAccents.count && abs(clickAccents[accentIdx] - qt) <= 0.03
                if isDownbeat {
                    bar += 1
                    beat = 1
                    accentIdx += 1
                } else if bar == 0 {
                    bar = 1
                    beat = 1
                } else {
                    beat += 1
                }
                
                markers.append(BeatGridMarker(
                    time: qt,
                    bar: bar,
                    beat: beat,
                    instantaneousBPM: currentBPM,
                    timeSignatureNumerator: currentNum,
                    timeSignatureDenominator: currentDen
                ))
            }
            
            if !markers.isEmpty {
                if timeSignatures.count <= 1 {
                    return Song.expandCompoundDottedQuarterBeatGrid(
                        markers,
                        timeSignatureNumerator: timeSignatures.first?.numerator ?? 4,
                        timeSignatureDenominator: timeSignatures.first?.denominator ?? 4,
                        fallbackBPM: tempoPoints.first?.bpm ?? baseBPM
                    )
                }
                var expanded: [BeatGridMarker] = []
                expanded.reserveCapacity(markers.count)
                for i in 0..<markers.count {
                    let m = markers[i]
                    let mNum = m.timeSignatureNumerator ?? 4
                    let mDen = m.timeSignatureDenominator ?? 4
                    if Song.isCompoundEighthMeter(numerator: mNum, denominator: mDen) {
                        let localBPM = m.instantaneousBPM > 20.0 ? m.instantaneousBPM : max(20.0, baseBPM)
                        let expectedEighthDur = (60.0 / localBPM) * 0.5
                        let defaultBigBeatDur = 3.0 * expectedEighthDur
                        let nextGap = (i + 1 < markers.count && markers[i + 1].time > m.time + 0.05)
                            ? (markers[i + 1].time - m.time)
                            : defaultBigBeatDur
                        if expectedEighthDur > 0.001 && (nextGap / expectedEighthDur) >= 2.2 {
                            let baseBeatIndex = max(0, m.beat - 1) * 3
                            for sub in 0..<3 {
                                let beatNum = ((baseBeatIndex + sub) % mNum) + 1
                                let subTime = m.time + (Double(sub) / 3.0) * nextGap
                                expanded.append(BeatGridMarker(
                                    time: subTime,
                                    bar: m.bar,
                                    beat: beatNum,
                                    instantaneousBPM: m.instantaneousBPM,
                                    timeSignatureNumerator: mNum,
                                    timeSignatureDenominator: mDen
                                ))
                            }
                            continue
                        }
                    }
                    expanded.append(m)
                }
                return expanded
            }
        }
        
        var markers: [BeatGridMarker] = []
        var t: TimeInterval = 0.0
        var bar = 1
        var beat = 1
        var tsIdx = 0
        var tempoIdx = 0
        
        var currentNum = timeSignatures.first?.numerator ?? 4
        var currentDen = timeSignatures.first?.denominator ?? 4
        var currentBPM = tempoPoints.first?.bpm ?? baseBPM
        
        while t < totalDuration - 0.01 && markers.count < 8000 {
            // Advance time signature if we've reached the next meter change
            while tsIdx + 1 < timeSignatures.count && t + 0.01 >= timeSignatures[tsIdx + 1].time {
                tsIdx += 1
                currentNum = timeSignatures[tsIdx].numerator
                currentDen = timeSignatures[tsIdx].denominator
                if beat != 1 {
                    bar += 1
                    beat = 1
                }
            }
            
            // Advance tempo if we've reached the next tempo point
            while tempoIdx + 1 < tempoPoints.count && t + 0.005 >= tempoPoints[tempoIdx + 1].time {
                tempoIdx += 1
                currentBPM = tempoPoints[tempoIdx].bpm
            }
            
            markers.append(BeatGridMarker(
                time: t,
                bar: bar,
                beat: beat,
                instantaneousBPM: currentBPM,
                timeSignatureNumerator: currentNum,
                timeSignatureDenominator: currentDen
            ))
            
            let beatDur = (60.0 / max(20.0, currentBPM)) * (4.0 / Double(max(1, currentDen)))
            t += beatDur
            beat += 1
            if beat > currentNum {
                beat = 1
                bar += 1
            }
        }
        
        return markers
    }
}
