import Foundation
import JellyChartKit

public struct MusicXMLRehearsalMark: Equatable, Hashable, Sendable {
    public let measure: Int
    public let label: String

    public init(measure: Int, label: String) {
        self.measure = measure
        self.label = label
    }
}

public struct MusicXMLImportResult: Equatable, Sendable {
    public let xmlData: Data
    public let filename: String
    public let partNames: [String]
    public let totalMeasures: Int
    public let detectedBaseKey: String?
    public let rehearsalMarks: [MusicXMLRehearsalMark]

    public init(
        xmlData: Data,
        filename: String,
        partNames: [String],
        totalMeasures: Int,
        detectedBaseKey: String?,
        rehearsalMarks: [MusicXMLRehearsalMark]
    ) {
        self.xmlData = xmlData
        self.filename = filename
        self.partNames = partNames
        self.totalMeasures = totalMeasures
        self.detectedBaseKey = detectedBaseKey
        self.rehearsalMarks = rehearsalMarks
    }
}

/// Read-only MusicXML / `.mxl` importer and metadata scanner.
public enum MusicXMLImporter {

    public enum ImportError: LocalizedError {
        case emptyFile
        case mxlExtractionFailed(String)
        case missingScoreInsideMxl
        case invalidXML

        public var errorDescription: String? {
            switch self {
            case .emptyFile:
                return "The selected MusicXML file is empty."
            case .mxlExtractionFailed(let detail):
                return "Failed to extract compressed .mxl archive: \(detail)"
            case .missingScoreInsideMxl:
                return "No MusicXML score file was found inside the .mxl archive."
            case .invalidXML:
                return "The file is not valid MusicXML."
            }
        }
    }

    /// Imports `.musicxml`, `.xml`, or compressed `.mxl` (extracting the root score via `META-INF/container.xml`).
    public static func importFile(at url: URL) throws -> MusicXMLImportResult {
        let ext = url.pathExtension.lowercased()
        let xmlData: Data
        let displayFilename: String

        if ext == "mxl" {
            let extracted = try extractMxlRootScore(at: url)
            xmlData = extracted.data
            let base = url.deletingPathExtension().lastPathComponent
            displayFilename = "\(base).musicxml"
        } else {
            xmlData = try Data(contentsOf: url)
            displayFilename = url.lastPathComponent
        }

        guard !xmlData.isEmpty else {
            throw ImportError.emptyFile
        }
        return try inspect(xmlData: xmlData, filename: displayFilename)
    }

    /// Scans raw uncompressed MusicXML `Data` for part names, printed measure numbers, key signature, and rehearsal marks.
    public static func inspect(xmlData: Data, filename: String) throws -> MusicXMLImportResult {
        let delegate = MusicXMLScanDelegate()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() || delegate.sawScoreRoot else {
            throw ImportError.invalidXML
        }
        return MusicXMLImportResult(
            xmlData: xmlData,
            filename: filename,
            partNames: delegate.partNames,
            totalMeasures: max(delegate.maxPrintedMeasure, delegate.explicitMeasureCount),
            detectedBaseKey: delegate.detectedBaseKey,
            rehearsalMarks: delegate.rehearsalMarks
        )
    }

    /// Builds `MusicXmlSectionAnchor` entries from MusicXML `<rehearsal>` marks matched to PeanutButter `SongSection`s.
    public static func suggestedSectionAnchors(
        rehearsalMarks: [MusicXMLRehearsalMark],
        totalMeasures: Int,
        arrangementSections: [SongSection]
    ) -> [MusicXmlSectionAnchor] {
        guard !rehearsalMarks.isEmpty, !arrangementSections.isEmpty else { return [] }
        let sortedMarks = rehearsalMarks.sorted { $0.measure < $1.measure }
        var anchorsBySectionId: [UUID: MusicXmlSectionAnchor] = [:]

        for (idx, mark) in sortedMarks.enumerated() {
            let start = max(1, mark.measure)
            let nextStart = (idx + 1 < sortedMarks.count) ? sortedMarks[idx + 1].measure : nil
            let end = max(start, nextStart.map { max(start, $0 - 1) } ?? max(start, totalMeasures))

            let normalizedLabel = normalizeSectionLabel(mark.label)
            for sec in arrangementSections where anchorsBySectionId[sec.id] == nil {
                let secName = normalizeSectionLabel(sec.name)
                let secAbbrev = normalizeSectionLabel(sec.displayAbbreviation)
                if secName == normalizedLabel ||
                    secAbbrev == normalizedLabel ||
                    secName.contains(normalizedLabel) ||
                    normalizedLabel.contains(secName) {
                    anchorsBySectionId[sec.id] = MusicXmlSectionAnchor(
                        arrangementSectionId: sec.id,
                        arrangementSectionName: sec.name,
                        startMeasure: start,
                        endMeasure: end
                    )
                }
            }
        }

        return arrangementSections.compactMap { anchorsBySectionId[$0.id] }
    }

    /// Pre-populates `MusicXmlSectionAnchor` entries using each PeanutButter `SongSection`'s `startMeasure` and `measureCount`.
    public static func anchorsFromSongMeasures(
        arrangementSections: [SongSection],
        totalMeasures: Int
    ) -> [MusicXmlSectionAnchor] {
        var result: [MusicXmlSectionAnchor] = []
        var runningMeasure = 1
        for sec in arrangementSections {
            let start = max(1, sec.startMeasure > 0 ? sec.startMeasure : runningMeasure)
            let count = max(1, sec.measureCount)
            var end = start + count - 1
            if totalMeasures > 0 {
                end = min(max(start, totalMeasures), end)
            }
            result.append(
                MusicXmlSectionAnchor(
                    arrangementSectionId: sec.id,
                    arrangementSectionName: sec.name,
                    startMeasure: start,
                    endMeasure: max(start, end)
                )
            )
            runningMeasure = end + 1
        }
        return result
    }

    // MARK: - Private Helpers

    private static func normalizeSectionLabel(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    private static func extractMxlRootScore(at url: URL) throws -> (data: Data, relativePath: String) {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("pb_mxl_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        do {
            try PlaybackFileManager.validateZipArchive(
                at: url,
                maxUncompressedBytes: 64 * 1024 * 1024,
                maxEntries: 512,
                verifyContiguousLayoutAndStreams: false
            )
        } catch {
            throw ImportError.mxlExtractionFailed(error.localizedDescription)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", "-o", url.path, "-d", tempDir.path]
        let errPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        try process.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8) ?? "exit \(process.terminationStatus)"
            throw ImportError.mxlExtractionFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        do {
            try PlaybackFileManager.rejectSymlinksAndOutsideFiles(in: tempDir)
        } catch {
            throw ImportError.mxlExtractionFailed(error.localizedDescription)
        }

        let containerURL = tempDir.appendingPathComponent("META-INF/container.xml")
        if fm.fileExists(atPath: containerURL.path),
           let containerData = try? Data(contentsOf: containerURL),
           let rootPath = parseMxlContainerRootfile(data: containerData),
           let candidate = PlaybackFileManager.containedFileURL(baseDirectory: tempDir, relativePath: rootPath),
           fm.fileExists(atPath: candidate.path),
           let data = try? Data(contentsOf: candidate) {
            return (data, rootPath)
        }

        // Fallback: first .musicxml or .xml outside META-INF
        if let enumerator = fm.enumerator(at: tempDir, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let fileURL as URL in enumerator {
                let rel = fileURL.path.replacingOccurrences(of: tempDir.path + "/", with: "")
                if rel.uppercased().hasPrefix("META-INF/") { continue }
                let ext = fileURL.pathExtension.lowercased()
                if ext == "musicxml" || ext == "xml" {
                    if let data = try? Data(contentsOf: fileURL) {
                        return (data, rel)
                    }
                }
            }
        }

        throw ImportError.missingScoreInsideMxl
    }

    private static func parseMxlContainerRootfile(data: Data) -> String? {
        let delegate = MxlContainerDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.firstRootfilePath
    }
}

// MARK: - XMLParser Delegates

private final class MxlContainerDelegate: NSObject, XMLParserDelegate {
    var firstRootfilePath: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if firstRootfilePath == nil,
           elementName.lowercased() == "rootfile",
           let fullPath = attributeDict["full-path"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fullPath.isEmpty {
            firstRootfilePath = fullPath
        }
    }
}

private final class MusicXMLScanDelegate: NSObject, XMLParserDelegate {
    var sawScoreRoot = false
    var partNames: [String] = []
    var maxPrintedMeasure = 0
    var explicitMeasureCount = 0
    var detectedBaseKey: String?
    var rehearsalMarks: [MusicXMLRehearsalMark] = []

    private var inScorePart = false
    private var inPartName = false
    private var currentPartName = ""

    private var partCount = 0
    private var isTimewiseRoot = false
    private var firstPartId: String? = nil
    private var inFirstPart = false
    private var currentMeasureNumber = 0
    private var currentMeasureIsImplicit = false

    private var inAttributesKey = false
    private var inFifths = false
    private var inMode = false
    private var currentFifthsText = ""
    private var currentModeText = ""

    private var inRehearsal = false
    private var currentRehearsalText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()
        switch lower {
        case "score-partwise":
            sawScoreRoot = true
            isTimewiseRoot = false
        case "score-timewise":
            sawScoreRoot = true
            isTimewiseRoot = true
        case "score-part":
            inScorePart = true
        case "part-name":
            if inScorePart {
                inPartName = true
                currentPartName = ""
            }
        case "part":
            if isTimewiseRoot {
                let pid = attributeDict["id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                if firstPartId == nil, let pid, !pid.isEmpty {
                    firstPartId = pid
                }
                inFirstPart = (firstPartId == nil || pid == firstPartId)
            } else {
                partCount += 1
                inFirstPart = (partCount == 1)
            }
        case "measure":
            guard isTimewiseRoot || inFirstPart else { return }
            let implicit = attributeDict["implicit"]?.lowercased() == "yes"
            let rawNumber = attributeDict["number"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if implicit || rawNumber == "0" {
                currentMeasureIsImplicit = true
            } else {
                currentMeasureIsImplicit = false
                explicitMeasureCount += 1
                if let parsed = Self.parseLeadingInt(rawNumber), parsed >= 1 {
                    currentMeasureNumber = parsed
                } else {
                    currentMeasureNumber = max(currentMeasureNumber + 1, explicitMeasureCount)
                }
                if currentMeasureNumber > maxPrintedMeasure {
                    maxPrintedMeasure = currentMeasureNumber
                }
            }
        case "key":
            if inFirstPart && detectedBaseKey == nil {
                inAttributesKey = true
                currentFifthsText = ""
                currentModeText = ""
            }
        case "fifths":
            if inAttributesKey { inFifths = true }
        case "mode":
            if inAttributesKey { inMode = true }
        case "rehearsal":
            if inFirstPart {
                inRehearsal = true
                currentRehearsalText = ""
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inPartName {
            currentPartName.append(string)
        }
        if inFifths {
            currentFifthsText.append(string)
        }
        if inMode {
            currentModeText.append(string)
        }
        if inRehearsal {
            currentRehearsalText.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lower = elementName.lowercased()
        switch lower {
        case "score-part":
            inScorePart = false
        case "part-name":
            if inPartName {
                let trimmed = currentPartName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    partNames.append(trimmed)
                }
                inPartName = false
            }
        case "part":
            inFirstPart = false
        case "fifths":
            inFifths = false
        case "mode":
            inMode = false
        case "key":
            if inAttributesKey {
                inAttributesKey = false
                if let fifths = Int(currentFifthsText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    let isMinor = currentModeText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "minor"
                    detectedBaseKey = Self.keyName(fifths: fifths, isMinor: isMinor)
                }
            }
        case "rehearsal":
            if inRehearsal {
                inRehearsal = false
                let trimmed = currentRehearsalText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, !currentMeasureIsImplicit {
                    let measure = max(1, currentMeasureNumber)
                    rehearsalMarks.append(MusicXMLRehearsalMark(measure: measure, label: trimmed))
                }
            }
        default:
            break
        }
    }

    private static func parseLeadingInt(_ raw: String) -> Int? {
        let digits = raw.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        return Int(digits)
    }

    private static func keyName(fifths: Int, isMinor: Bool) -> String? {
        let majorMap: [Int: String] = [
            -7: "Cb", -6: "Gb", -5: "Db", -4: "Ab", -3: "Eb", -2: "Bb", -1: "F",
            0: "C", 1: "G", 2: "D", 3: "A", 4: "E", 5: "B", 6: "F#", 7: "C#"
        ]
        let minorMap: [Int: String] = [
            -7: "Abm", -6: "Ebm", -5: "Bbm", -4: "Fm", -3: "Cm", -2: "Gm", -1: "Dm",
            0: "Am", 1: "Em", 2: "Bm", 3: "F#m", 4: "C#m", 5: "G#m", 6: "D#m", 7: "A#m"
        ]
        return isMinor ? minorMap[fifths] : majorMap[fifths]
    }
}
