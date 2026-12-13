import Foundation
import PDFKit
import JellyChartKit

/// Result of extracting a ChordPro draft from a text-based PDF chart.
public struct PDFChordProExtractionResult: Sendable {
    public let chordPro: String
    public let pageCount: Int
    public let extractedLineCount: Int
    public let detectedSectionCount: Int
}

/// Helpers for speeding up ChordPro creation, PDF-to-ChordPro extraction, and section-to-track mapping.
public enum ChartWorkflowAssistant {

    private static let modifierTokens: Set<String> = [
        "down", "big", "quiet", "soft", "softly", "acoustic", "full",
        "building", "build", "half", "double", "loud", "acapella",
        "band", "in", "out", "drums", "all", "reprise", "repeat",
        "2x", "x2", "3x", "x3", "4x", "x4", "breakdown", "light", "heavy",
        "subtle", "sparse", "high", "low", "solo", "vamp"
    ]

    private static let worshipAliasMap: [String: [String]] = [
        "turnaround": ["interlude", "instrumental", "intro"],
        "interlude": ["turnaround", "instrumental", "intro"],
        "instrumental": ["interlude", "turnaround", "solo", "intro"],
        "outro": ["ending", "tag"],
        "ending": ["outro", "tag"],
        "tag": ["outro", "ending", "vamp"],
        "vamp": ["tag", "interlude", "outro"],
        "refrain": ["chorus"],
        "channel": ["pre-chorus", "pre chorus"],
        "breakdown": ["bridge", "interlude"]
    ]

    // MARK: - Smart Auto-Mapping

    /// Suggests `SectionBinding` entries for any currently unbound arrangement sections
    /// using performance-modifier stripping, sub-section (`A`/`B`) splitting, and worship section aliases.
    /// Returned bindings are name-scoped (`arrangementSectionId: nil`) so they apply across all arrangements.
    public static func smartAutoBindings(
        arrangementSections: [ArrangementSectionRef],
        chart: SongChart
    ) -> [SectionBinding] {
        guard !chart.sections.isEmpty else { return [] }
        let resolved = SectionMapper.resolve(arrangementSections: arrangementSections, chart: chart)
        let existingIds = Set(chart.sectionBindings.compactMap(\.arrangementSectionId))
        var seenSuggestedNames = Set(
            chart.sectionBindings
                .filter { $0.arrangementSectionId == nil }
                .map { normalizeSimple($0.arrangementSectionName) }
        )

        var suggestions: [SectionBinding] = []
        for item in resolved {
            let arrSec = item.arrangementSection
            guard !existingIds.contains(arrSec.id) else { continue }

            let abbr = SectionAbbreviation.abbreviate(arrSec.name)
            if abbr == "Co" || abbr == "Cl" { continue }

            let normName = normalizeSimple(arrSec.name)
            guard !normName.isEmpty, !seenSuggestedNames.contains(normName) else { continue }

            // If already matched via non-explicit rule without slicing, still suggest A/B sub-section half-slicing
            if item.chartSection != nil {
                if !item.isSliced,
                   item.matchReason != .explicitId,
                   item.matchReason != .explicitName,
                   let (baseCandidate, half) = splitSubSectionSuffix(arrSec.name),
                   let target = matchByNameOrBase(baseCandidate, in: chart.sections) {
                    let nonEmptyCount = target.lines.filter { $0.kind != .empty }.count
                    if nonEmptyCount >= 2 {
                        let mid = nonEmptyCount / 2
                        let startIdx = (half == .first) ? 0 : min(nonEmptyCount - 1, mid)
                        let endIdx = (half == .first) ? max(0, mid - 1) : (nonEmptyCount - 1)
                        seenSuggestedNames.insert(normName)
                        suggestions.append(SectionBinding(
                            arrangementSectionId: nil,
                            arrangementSectionName: arrSec.name,
                            chartSectionId: target.id,
                            startLineIndex: startIdx,
                            endLineIndex: endIdx
                        ))
                    }
                }
                continue
            }

            if let match = findSmartMatch(for: arrSec.name, in: chart.sections) {
                seenSuggestedNames.insert(normName)
                suggestions.append(SectionBinding(
                    arrangementSectionId: nil,
                    arrangementSectionName: arrSec.name,
                    chartSectionId: match.section.id,
                    startLineIndex: match.startLineIndex,
                    endLineIndex: match.endLineIndex
                ))
            }
        }
        return suggestions
    }

    /// Applies (or clears) a binding for `targetSection`.
    /// When `applyToAllSameName` is true, writes an arrangement-independent name-scoped binding (`arrangementSectionId: nil`)
    /// so it applies across Default and every saved/future arrangement.
    /// When false, mirrors the per-occurrence binding across all song arrangements sharing the same `sourceAudioStartTime`.
    @discardableResult
    public static func applyBinding(
        to chart: inout SongChart,
        arrangementSections: [ArrangementSectionRef],
        targetSection: ArrangementSectionRef,
        chartSectionId: UUID?,
        applyToAllSameName: Bool,
        allSongSections: [SongSection] = []
    ) -> Int {
        let targetNorm = normalizeSimple(targetSection.name)

        if applyToAllSameName {
            let matchingRefs = arrangementSections.filter { normalizeSimple($0.name) == targetNorm }
            let matchingIds = Set(matchingRefs.map(\.id))
            chart.sectionBindings.removeAll { binding in
                if let aid = binding.arrangementSectionId {
                    return matchingIds.contains(aid) || normalizeSimple(binding.arrangementSectionName) == targetNorm
                }
                return normalizeSimple(binding.arrangementSectionName) == targetNorm
            }
            if let chartSectionId {
                chart.sectionBindings.append(SectionBinding(
                    arrangementSectionId: nil,
                    arrangementSectionName: targetSection.name,
                    chartSectionId: chartSectionId
                ))
            }
            chart.refreshRevisionHash()
            return max(1, matchingRefs.count)
        } else {
            var affectedIds: Set<UUID> = [targetSection.id]
            var sectionNamesById: [UUID: String] = [targetSection.id: targetSection.name]
            if let srcSec = allSongSections.first(where: { $0.id == targetSection.id }) {
                for candidate in allSongSections where candidate.id != srcSec.id {
                    if abs(candidate.sourceAudioStartTime - srcSec.sourceAudioStartTime) < 0.15,
                       normalizeSimple(candidate.name) == targetNorm {
                        affectedIds.insert(candidate.id)
                        sectionNamesById[candidate.id] = candidate.name
                    }
                }
            }

            chart.sectionBindings.removeAll { binding in
                guard let aid = binding.arrangementSectionId else { return false }
                return affectedIds.contains(aid)
            }
            if let chartSectionId {
                for aid in affectedIds {
                    chart.sectionBindings.append(SectionBinding(
                        arrangementSectionId: aid,
                        arrangementSectionName: sectionNamesById[aid] ?? targetSection.name,
                        chartSectionId: chartSectionId
                    ))
                }
            }
            chart.refreshRevisionHash()
            return affectedIds.count
        }
    }

    /// Mirrors any UUID-scoped `SectionBinding` entries onto matching sections (same `sourceAudioStartTime` + name)
    /// across `Default` and all `savedArrangements` on `song`, so switching arrangements keeps per-occurrence mappings.
    @discardableResult
    public static func propagateSectionBindingsAcrossArrangements(in song: inout Song) -> Bool {
        var allSections: [SongSection] = []
        var sectionById: [UUID: SongSection] = [:]
        func register(_ list: [SongSection]) {
            for sec in list {
                if sectionById[sec.id] == nil {
                    sectionById[sec.id] = sec
                    allSections.append(sec)
                }
            }
        }
        register(song.sections)
        register(song.defaultSections)
        for arr in song.savedArrangements {
            register(arr.sections)
        }
        guard !allSections.isEmpty else { return false }

        func mirrorBindings(in chart: inout SongChart) -> Bool {
            guard !chart.sectionBindings.isEmpty else { return false }
            var existingIds = Set(chart.sectionBindings.compactMap(\.arrangementSectionId))
            var added = false
            for binding in chart.sectionBindings {
                guard let srcId = binding.arrangementSectionId,
                      let srcSec = sectionById[srcId] else { continue }
                let srcNorm = normalizeSimple(srcSec.name)
                for targetSec in allSections where targetSec.id != srcId {
                    guard !existingIds.contains(targetSec.id),
                          abs(targetSec.sourceAudioStartTime - srcSec.sourceAudioStartTime) < 0.15,
                          normalizeSimple(targetSec.name) == srcNorm else {
                        continue
                    }
                    existingIds.insert(targetSec.id)
                    chart.sectionBindings.append(SectionBinding(
                        arrangementSectionId: targetSec.id,
                        arrangementSectionName: targetSec.name,
                        chartSectionId: binding.chartSectionId,
                        startLineIndex: binding.startLineIndex,
                        endLineIndex: binding.endLineIndex
                    ))
                    added = true
                }
            }
            if added {
                chart.refreshRevisionHash()
            }
            return added
        }

        var anyChanged = false
        if var c = song.chart, mirrorBindings(in: &c) {
            song.chart = c
            anyChanged = true
        }
        for idx in song.chartVariants.indices {
            if mirrorBindings(in: &song.chartVariants[idx].chart) {
                anyChanged = true
            }
        }
        if anyChanged {
            song.normalizeChartVariants()
        }
        return anyChanged
    }

    private static func findSmartMatch(
        for rawName: String,
        in chartSections: [ChartSection]
    ) -> (section: ChartSection, startLineIndex: Int?, endLineIndex: Int?)? {
        // 1. Strip performance modifiers (e.g., "Down Chorus" -> "Chorus", "Bridge (Big)" -> "Bridge")
        let stripped = stripPerformanceModifiers(rawName)
        if !stripped.isEmpty {
            if let exact = matchByNameOrBase(stripped, in: chartSections) {
                return (exact, nil, nil)
            }
        }

        // 2. Sub-section letter suffix (e.g., "Bridge 1A" / "Bridge 1B" or "Chorus A" / "Chorus B")
        if let (baseCandidate, half) = splitSubSectionSuffix(stripped.isEmpty ? rawName : stripped) {
            if let target = matchByNameOrBase(baseCandidate, in: chartSections) {
                let nonEmptyCount = target.lines.filter { $0.kind != .empty }.count
                if nonEmptyCount >= 2 {
                    let mid = nonEmptyCount / 2
                    if half == .first {
                        return (target, 0, max(0, mid - 1))
                    } else {
                        return (target, min(nonEmptyCount - 1, mid), nonEmptyCount - 1)
                    }
                }
                return (target, nil, nil)
            }
        }

        // 3. Worship alias family fallback (e.g., "Turnaround" -> "Interlude")
        let baseKey = SectionAbbreviation.normalizedBaseName(stripped.isEmpty ? rawName : stripped)
        if let aliases = worshipAliasMap[baseKey] {
            for alias in aliases {
                if let target = chartSections.first(where: {
                    SectionAbbreviation.normalizedBaseName($0.name) == alias || normalizeSimple($0.name) == alias
                }) {
                    return (target, nil, nil)
                }
            }
        }

        return nil
    }

    private static func matchByNameOrBase(_ candidate: String, in chartSections: [ChartSection]) -> ChartSection? {
        let candNorm = normalizeSimple(candidate)
        if let exact = chartSections.first(where: { normalizeSimple($0.name) == candNorm }) {
            return exact
        }
        let candBase = SectionAbbreviation.normalizedBaseName(candidate)
        if !candBase.isEmpty,
           let baseMatch = chartSections.first(where: { SectionAbbreviation.normalizedBaseName($0.name) == candBase }) {
            return baseMatch
        }
        let candAbbr = SectionAbbreviation.abbreviate(candidate).lowercased()
        if !candAbbr.isEmpty,
           let abbrMatch = chartSections.first(where: { SectionAbbreviation.abbreviate($0.name).lowercased() == candAbbr }) {
            return abbrMatch
        }
        return nil
    }

    private static func stripPerformanceModifiers(_ raw: String) -> String {
        var working = SectionAbbreviation.cleanHeaderName(raw)
        while let open = working.firstIndex(of: "("),
              let close = working[open...].firstIndex(of: ")"),
              open < close {
            working.removeSubrange(open...close)
        }
        let tokens = working
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        let filtered = tokens.filter { !modifierTokens.contains($0.lowercased()) }
        let joined = filtered.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? working.trimmingCharacters(in: .whitespacesAndNewlines) : joined
    }

    private enum SubSectionHalf {
        case first
        case second
    }

    private static func splitSubSectionSuffix(_ raw: String) -> (base: String, half: SubSectionHalf)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, let last = trimmed.last else { return nil }
        let upper = String(last).uppercased()
        guard upper == "A" || upper == "B" else { return nil }

        let prefix = String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty else { return nil }
        let beforeLast = trimmed[trimmed.index(before: trimmed.endIndex)]
        _ = beforeLast
        let prevChar = trimmed[trimmed.index(trimmed.endIndex, offsetBy: -2)]
        guard prevChar.isNumber || prevChar.isWhitespace else { return nil }
        guard SectionAbbreviation.looksLikeSectionHeader(prefix) else { return nil }

        return (prefix, upper == "A" ? .first : .second)
    }

    private static func normalizeSimple(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    // MARK: - Track Section Scaffolding & Source Editing

    /// Builds a clean ChordPro template pre-populated with headers from the song's track sections.
    public static func scaffoldChordPro(for song: Song) -> String {
        var lines: [String] = []
        let title = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("{title: \(title.isEmpty ? "Untitled" : title)}")
        let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artist.isEmpty {
            lines.append("{artist: \(artist)}")
        }
        let key = song.musicalKey.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("{key: \(key.isEmpty ? "C" : key)}")
        lines.append("")

        var seenNames: Set<String> = []
        for sec in song.sections {
            let abbr = SectionAbbreviation.abbreviate(sec.name)
            if abbr == "Co" || abbr == "Cl" { continue }
            let cleaned = SectionAbbreviation.cleanHeaderName(sec.name)
            let norm = normalizeSimple(cleaned)
            guard !norm.isEmpty, seenNames.insert(norm).inserted else { continue }

            lines.append("{c: \(cleaned)}")
            if let bars = estimatedBarCount(for: sec, song: song), bars > 0 {
                lines.append("# \(bars) \(bars == 1 ? "bar" : "bars")")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// Appends `{c: <sectionName>}` at the end of `sourceText` if a matching header isn't already present.
    public static func appendMissingSection(
        named sectionName: String,
        barCount: Int? = nil,
        to sourceText: String
    ) -> String {
        let cleaned = SectionAbbreviation.cleanHeaderName(sectionName)
        guard !cleaned.isEmpty else { return sourceText }

        var result = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !result.isEmpty {
            result += "\n\n"
        }
        result += "{c: \(cleaned)}\n"
        if let barCount, barCount > 0 {
            result += "# \(barCount) \(barCount == 1 ? "bar" : "bars")\n"
        }
        return result
    }

    /// Renames an existing section header inside ChordPro/plain-text source to `{c: <newName>}`.
    public static func renameChartSectionHeader(
        from oldName: String,
        to newName: String,
        in sourceText: String
    ) -> String {
        let oldNorm = normalizeSimple(SectionAbbreviation.cleanHeaderName(oldName))
        let targetName = SectionAbbreviation.cleanHeaderName(newName)
        guard !oldNorm.isEmpty, !targetName.isEmpty else { return sourceText }

        var lines = sourceText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        for idx in lines.indices {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("{"), trimmed.hasSuffix("}"), trimmed.count >= 2 {
                let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if let colon = inner.firstIndex(of: ":") {
                    let dir = inner[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let val = inner[inner.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if ["c", "comment", "comment_italic", "ci", "comment_box", "cb", "soc", "start_of_chorus", "sov", "start_of_verse", "sob", "start_of_bridge"].contains(dir),
                       normalizeSimple(SectionAbbreviation.cleanHeaderName(val)) == oldNorm {
                        lines[idx] = "{c: \(targetName)}"
                        return lines.joined(separator: "\n")
                    }
                }
            } else if SectionAbbreviation.looksLikeSectionHeader(trimmed),
                      normalizeSimple(SectionAbbreviation.cleanHeaderName(trimmed)) == oldNorm {
                lines[idx] = "{c: \(targetName)}"
                return lines.joined(separator: "\n")
            }
        }
        return sourceText
    }

    public static func estimatedBarCount(for section: SongSection, song: Song) -> Int? {
        guard section.duration > 0, song.bpm > 20.0 else { return nil }
        let num = Double(max(1, song.timeSignatureNumerator))
        let den = Double(max(1, song.timeSignatureDenominator))
        let secPerBar = (60.0 / song.bpm) * (4.0 / den) * num
        guard secPerBar > 0.1 else { return nil }
        return max(1, Int((section.duration / secPerBar).rounded()))
    }

    // MARK: - PDF-to-ChordPro Draft Extractor

    private struct ExtractedPDFLine {
        let text: String
        let bounds: CGRect
        let charMinX: [CGFloat]
    }

    /// Extracts selectable text from a PDF chart and converts positioned chords-over-lyrics into a ChordPro draft.
    /// Returns `nil` if the PDF cannot be opened or contains no selectable text (e.g. a scanned image PDF).
    public static func extractChordProDraft(fromPDFData data: Data, song: Song) -> PDFChordProExtractionResult? {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { return nil }

        var allPageLines: [[ExtractedPDFLine]] = []
        var totalLineCount = 0

        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            let lines = extractOrderedLines(from: page)
            totalLineCount += lines.count
            if !lines.isEmpty {
                allPageLines.append(lines)
            }
        }

        guard totalLineCount > 0 else { return nil }

        var detectedKey = song.musicalKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if detectedKey.isEmpty { detectedKey = "C" }
        let detectedArtist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)

        var outputBody: [String] = []
        var detectedSections = 0

        for pageLines in allPageLines {
            let filtered = pageLines.filter { !isFooterOrHeaderNoise($0.text) }
            var i = 0
            while i < filtered.count {
                let current = filtered[i]
                let trimmed = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    i += 1
                    continue
                }

                // Extract Key metadata if present
                if let parsedKey = parseKeyMetadataLine(trimmed) {
                    detectedKey = parsedKey
                    i += 1
                    continue
                }

                // Skip duplicated song title/artist header lines on page 1
                if normalizeSimple(trimmed) == normalizeSimple(song.title) {
                    i += 1
                    continue
                }
                if !detectedArtist.isEmpty, normalizeSimple(trimmed) == normalizeSimple(detectedArtist) {
                    i += 1
                    continue
                }

                // Section header
                if !isChordOnlyPDFLine(trimmed), let headerName = parseSectionHeaderFromPDF(trimmed) {
                    if let last = outputBody.last, !last.isEmpty {
                        outputBody.append("")
                    }
                    outputBody.append("{c: \(headerName)}")
                    detectedSections += 1
                    i += 1
                    continue
                }

                // Chord-only line paired with a lyric line below it
                if isChordOnlyPDFLine(trimmed) {
                    if i + 1 < filtered.count {
                        let next = filtered[i + 1]
                        let nextTrimmed = next.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        let sameColumn = abs(next.bounds.minX - current.bounds.minX) < 120.0
                        let closeVertically = (current.bounds.midY - next.bounds.midY) > 0
                            && (current.bounds.midY - next.bounds.midY) < max(current.bounds.height, 14.0) * 2.4

                        if !nextTrimmed.isEmpty,
                           sameColumn && closeVertically,
                           !isChordOnlyPDFLine(nextTrimmed),
                           parseSectionHeaderFromPDF(nextTrimmed) == nil,
                           parseKeyMetadataLine(nextTrimmed) == nil {
                            let merged = mergeChordLine(current, overLyricLine: next)
                            outputBody.append(merged)
                            i += 2
                            continue
                        }
                    }

                    outputBody.append(formatStandaloneChordLine(trimmed))
                    i += 1
                    continue
                }

                outputBody.append(trimmed)
                i += 1
            }
        }

        let title = song.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var headerLines: [String] = ["{title: \(title.isEmpty ? "Untitled" : title)}"]
        if !detectedArtist.isEmpty {
            headerLines.append("{artist: \(detectedArtist)}")
        }
        headerLines.append("{key: \(detectedKey)}")
        headerLines.append("")

        let bodyText = outputBody
            .drop(while: { $0.isEmpty })
            .reversed()
            .drop(while: { $0.isEmpty })
            .reversed()
            .joined(separator: "\n")

        let finalText = (headerLines + [bodyText]).joined(separator: "\n")
        return PDFChordProExtractionResult(
            chordPro: finalText,
            pageCount: document.pageCount,
            extractedLineCount: totalLineCount,
            detectedSectionCount: detectedSections
        )
    }

    private static func extractOrderedLines(from page: PDFPage) -> [ExtractedPDFLine] {
        let mediaBounds = page.bounds(for: .mediaBox)
        guard let fullSelection = page.selection(for: mediaBounds) else { return [] }
        let lineSelections = fullSelection.selectionsByLine()

        var rawLines: [ExtractedPDFLine] = []
        rawLines.reserveCapacity(lineSelections.count)

        for sel in lineSelections {
            let rawText = (sel.string ?? "")
                .replacingOccurrences(of: "\r\n", with: "")
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
            guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

            let bounds = sel.bounds(for: page)
            var charMinX: [CGFloat] = []
            let rangeCount = sel.numberOfTextRanges(on: page)
            if rangeCount > 0 {
                let nsText = rawText as NSString
                charMinX.reserveCapacity(nsText.length)
                let firstRange = sel.range(at: 0, on: page)
                let baseLoc = firstRange.location
                for offset in 0..<nsText.length {
                    let cb = page.characterBounds(at: baseLoc + offset)
                    if !cb.isEmpty {
                        charMinX.append(cb.minX)
                    } else if let prev = charMinX.last {
                        charMinX.append(prev + 5.0)
                    } else {
                        charMinX.append(bounds.minX)
                    }
                }
            }

            rawLines.append(ExtractedPDFLine(text: rawText, bounds: bounds, charMinX: charMinX))
        }

        // Detect two-column layouts cleanly (e.g., SongSelect / PraiseCharts 2-column sheets)
        let midX = mediaBounds.midX
        let leftLines = rawLines.filter { $0.bounds.maxX <= midX + 18.0 }
        let rightLines = rawLines.filter { $0.bounds.minX >= midX - 18.0 && $0.bounds.maxX > midX + 18.0 }
        let crossingLines = rawLines.filter { $0.bounds.minX < midX - 18.0 && $0.bounds.maxX > midX + 18.0 }

        if leftLines.count >= 4 && rightLines.count >= 4 && crossingLines.count <= max(2, rawLines.count / 8) {
            let sortedLeft = leftLines.sorted { $0.bounds.midY > $1.bounds.midY }
            let sortedRight = rightLines.sorted { $0.bounds.midY > $1.bounds.midY }
            let headerCrossing = crossingLines
                .filter { $0.bounds.midY >= (sortedLeft.first?.bounds.midY ?? 0) - 20.0 }
                .sorted { $0.bounds.midY > $1.bounds.midY }
            return headerCrossing + sortedLeft + sortedRight
        }

        return rawLines.sorted { lhs, rhs in
            if abs(lhs.bounds.midY - rhs.bounds.midY) > 3.0 {
                return lhs.bounds.midY > rhs.bounds.midY
            }
            return lhs.bounds.minX < rhs.bounds.minX
        }
    }

    private static func isFooterOrHeaderNoise(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return true }
        let noiseMarkers = [
            "ccli song #", "ccli license", "for use solely with",
            "all rights reserved", "www.", "http://", "https://",
            "multitracks.com", "praisecharts.com", "songselect",
            "©", "copyright"
        ]
        if noiseMarkers.contains(where: { lower.contains($0) }) { return true }
        if lower.range(of: #"^page\s+\d+(\s+of\s+\d+)?$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func parseKeyMetadataLine(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"(?i)^key\s*[:\-]\s*([A-G][#b♯♭]?m?)\b"#,
            #"(?i)^original\s+key\s*[:\-]\s*([A-G][#b♯♭]?m?)\b"#
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat),
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: trimmed) {
                return String(trimmed[range])
            }
        }
        return nil
    }

    private static func parseSectionHeaderFromPDF(_ raw: String) -> String? {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parenRange = working.range(of: #"\s*\(\s*\d+\s*bars?\s*\)\s*$"#, options: [.regularExpression, .caseInsensitive]) {
            working.removeSubrange(parenRange)
        }
        let cleaned = SectionAbbreviation.cleanHeaderName(working)
        guard SectionAbbreviation.looksLikeSectionHeader(cleaned) else { return nil }
        return cleaned
    }

    private static func isChordOnlyPDFLine(_ raw: String) -> Bool {
        let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return false }

        var chordCount = 0
        for tok in tokens {
            let trimmedTok = tok.trimmingCharacters(in: CharacterSet(charactersIn: "()[]|,.;:"))
            if trimmedTok.isEmpty || ["|", "/", "-", "–", "—", ".", "N.C.", "NC", "x2", "2x", "x3", "3x", "x4", "4x"].contains(trimmedTok) {
                continue
            }
            if ChordParser.parse(trimmedTok) != nil {
                chordCount += 1
            } else {
                return false
            }
        }
        return chordCount > 0
    }

    private static func formatStandaloneChordLine(_ raw: String) -> String {
        let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        let formatted = tokens.map { tok -> String in
            let stripped = tok.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            if ChordParser.parse(stripped) != nil {
                return "[\(stripped)]"
            }
            return tok
        }
        return formatted.joined(separator: "  ")
    }

    private static func mergeChordLine(_ chordLine: ExtractedPDFLine, overLyricLine lyricLine: ExtractedPDFLine) -> String {
        let chordNS = chordLine.text as NSString
        let lyricText = lyricLine.text
        let lyricNS = lyricText as NSString

        // Find each token in chordLine with its UTF-16 range and x-position (safe for non-BMP surrogate pairs)
        var placements: [(index: Int, chord: String)] = []
        var idx = 0
        while idx < chordNS.length {
            let seqRange = chordNS.rangeOfComposedCharacterSequence(at: idx)
            let seqLen = max(1, seqRange.length)
            let seqStr = chordNS.substring(with: seqRange)
            if seqStr.allSatisfy(\.isWhitespace) {
                idx = seqRange.location + seqLen
                continue
            }
            let start = seqRange.location
            idx = seqRange.location + seqLen
            while idx < chordNS.length {
                let nextRange = chordNS.rangeOfComposedCharacterSequence(at: idx)
                let nextLen = max(1, nextRange.length)
                let nextStr = chordNS.substring(with: nextRange)
                if nextStr.allSatisfy(\.isWhitespace) { break }
                idx = nextRange.location + nextLen
            }
            let token = chordNS.substring(with: NSRange(location: start, length: idx - start))
            let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            guard ChordParser.parse(cleaned) != nil else { continue }

            let targetCharIndex: Int
            if start < chordLine.charMinX.count && !lyricLine.charMinX.isEmpty {
                let chordX = chordLine.charMinX[start]
                var bestIdx = lyricLine.charMinX.count
                var bestDist = CGFloat.greatestFiniteMagnitude
                for (li, lx) in lyricLine.charMinX.enumerated() {
                    let dist = abs(lx - chordX)
                    if dist < bestDist {
                        bestDist = dist
                        bestIdx = li
                    }
                }
                if let lastX = lyricLine.charMinX.last, chordX > lastX + 8.0 {
                    bestIdx = lyricNS.length
                }
                targetCharIndex = min(max(0, bestIdx), lyricNS.length)
            } else {
                targetCharIndex = min(start, lyricNS.length)
            }

            placements.append((targetCharIndex, "[\(cleaned)]"))
        }

        guard !placements.isEmpty else { return lyricText }

        // Insert from right to left so indices stay valid (avoiding splitting UTF-16 surrogate pairs)
        let mutable = NSMutableString(string: lyricText)
        for placement in placements.sorted(by: { $0.index > $1.index }) {
            var safeIdx = min(max(0, placement.index), mutable.length)
            if safeIdx > 0 && safeIdx < mutable.length && UTF16.isTrailSurrogate(mutable.character(at: safeIdx)) {
                safeIdx = mutable.rangeOfComposedCharacterSequence(at: safeIdx).location
            }
            mutable.insert(placement.chord, at: safeIdx)
        }
        return mutable as String
    }

    // MARK: - Plain-Text Section Header Detection for ChordPro

    private static let plainTextLeadOrTrailModifiers: Set<String> = [
        "down", "big", "quiet", "soft", "softly", "acoustic", "full",
        "building", "build", "half", "double", "loud", "acapella",
        "final", "last", "first", "second", "third", "reprise",
        "slow", "fast", "band", "drums", "all", "in", "out",
        "2x", "x2", "3x", "x3", "4x", "x4"
    ]

    private static let singleWordSectionKeywords: Set<String> = [
        "intro", "verse", "prechorus", "postchorus", "chorus", "bridge",
        "interlude", "instrumental", "turnaround", "vamp", "tag", "outro",
        "ending", "solo", "refrain", "passage", "breakdown", "channel",
        "reprise", "coda", "hook", "acapella", "rap", "inst", "int"
    ]

    private static let twoWordSectionKeywords: Set<String> = [
        "pre chorus", "post chorus", "turn around", "a cappella",
        "count in", "count off", "guitar solo", "drum solo",
        "piano solo", "keys solo", "instrumental break"
    ]

    /// Rewrites standalone plain-text section headers (e.g. `Verse 1`, `CHORUS:`, `Down Chorus`, `Bridge 1A`)
    /// into `{c: ...}` directives before feeding text to `ChordProParser.parse`, while strictly ignoring lyric lines.
    public static func normalizePlainTextSectionHeaders(
        in text: String,
        trackSectionNames: [String] = []
    ) -> String {
        let trackNameSet = Set(
            trackSectionNames
                .map { normalizeSimple(SectionAbbreviation.cleanHeaderName($0)) }
                .filter { !$0.isEmpty }
        )

        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        let transformed = lines.map { rawLine -> String in
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("{"),
                  !trimmed.hasPrefix("#"),
                  !trimmed.contains("["),
                  !isChordOnlyPDFLine(trimmed) else {
                return rawLine
            }

            if let header = detectStrictPlainTextSectionHeader(trimmed, trackNameSet: trackNameSet) {
                if SectionAbbreviation.looksLikeSectionHeader(header) {
                    return "{c: \(header)}"
                }
                let lower = header.lowercased()
                if lower.contains("chorus") {
                    return "{soc: \(header)}"
                } else if lower.contains("bridge") {
                    return "{sob: \(header)}"
                }
                return "{sov: \(header)}"
            }
            return rawLine
        }

        return transformed.joined(separator: "\n")
    }

    private static func detectStrictPlainTextSectionHeader(
        _ trimmed: String,
        trackNameSet: Set<String>
    ) -> String? {
        guard trimmed.count <= 48 else { return nil }
        let disallowedPunctuation = CharacterSet(charactersIn: "?!,;\"")
        if trimmed.rangeOfCharacter(from: disallowedPunctuation) != nil {
            return nil
        }

        // Strip trailing colon and optional trailing parentheticals like `(4 bars)` or `(2x)`
        var base = trimmed
        if base.hasSuffix(":") {
            base = String(base.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        var withoutParens = base
        while withoutParens.hasSuffix(")"),
              let open = withoutParens.lastIndex(of: "(") {
            withoutParens = String(withoutParens[..<open]).trimmingCharacters(in: .whitespaces)
        }
        if withoutParens.hasSuffix(":") {
            withoutParens = String(withoutParens.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        guard !withoutParens.isEmpty else { return nil }

        // 1. Exact match against the current song's track section names
        let normWithoutParens = normalizeSimple(withoutParens)
        if trackNameSet.contains(normWithoutParens) {
            return formatHeaderCasing(withoutParens)
        }
        let normFull = normalizeSimple(base)
        if trackNameSet.contains(normFull) {
            return formatHeaderCasing(base)
        }

        // 2. Strict keyword + optional modifier/number validation (rejects any leftover lyric words)
        var workingTokens = withoutParens
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map { $0.lowercased() }

        // Strip trailing repeat tokens (`2x`, `x2`, etc.)
        while let last = workingTokens.last, ["2x", "x2", "3x", "x3", "4x", "x4"].contains(last) {
            workingTokens.removeLast()
        }
        guard !workingTokens.isEmpty else { return nil }

        var idx = 0
        while idx < workingTokens.count, plainTextLeadOrTrailModifiers.contains(workingTokens[idx]) {
            idx += 1
        }
        guard idx < workingTokens.count else { return nil }

        var consumedKeyword = false
        if idx + 1 < workingTokens.count {
            let pair = "\(workingTokens[idx]) \(workingTokens[idx + 1])"
            if twoWordSectionKeywords.contains(pair) {
                idx += 2
                consumedKeyword = true
            }
        }
        if !consumedKeyword {
            let tok = workingTokens[idx]
            if singleWordSectionKeywords.contains(tok) {
                idx += 1
                consumedKeyword = true
            } else if tok.range(of: #"^(v|c|b|i|o|e|pc|ta|tg|vp|it|is)\d*[a-c]?$"#, options: .regularExpression) != nil {
                idx += 1
                consumedKeyword = true
            }
        }
        guard consumedKeyword else { return nil }

        // Optional section number or sub-section suffix (`1`, `2`, `1a`, `1b`, `a`, `b`)
        if idx < workingTokens.count {
            let nextTok = workingTokens[idx]
            if nextTok.range(of: #"^(\d+[a-c]?|[a-c])$"#, options: .regularExpression) != nil {
                idx += 1
            }
        }

        // Optional trailing modifiers only
        while idx < workingTokens.count, plainTextLeadOrTrailModifiers.contains(workingTokens[idx]) {
            idx += 1
        }

        // If any unconsumed words remain, this is a lyric line, not a section header
        guard idx == workingTokens.count else { return nil }

        return formatHeaderCasing(withoutParens)
    }

    private static func formatHeaderCasing(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = trimmed.filter(\.isLetter)
        if !letters.isEmpty && letters.allSatisfy(\.isUppercase) && trimmed.count > 3 {
            return trimmed.capitalized
        }
        return trimmed
    }
}
