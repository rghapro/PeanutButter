import SwiftUI
import JellyChartKit

/// Studio Dark palette matching Jelly's stage renderer.
enum JellyPreviewPalette {
    static let stageBackground = Color(red: 0.078, green: 0.082, blue: 0.094) // #141518
    static let cardBody = Color(red: 0.118, green: 0.125, blue: 0.145)        // #1E2025
    static let cardHeader = Color(red: 0.145, green: 0.153, blue: 0.176)      // #25272D
    static let cardBorder = Color.white.opacity(0.09)
    static let chordGold = Color(red: 0.988, green: 0.780, blue: 0.278)       // #FCC747
    static let defaultAccent = Color(red: 0.251, green: 0.600, blue: 1.000)
    static let sliceAmber = Color(red: 0.98, green: 0.68, blue: 0.20)
}

extension Color {
    /// Parses `#RRGGBB` or `RRGGBB` hex strings for section accent colors.
    static func fromHex(_ hex: String?) -> Color? {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let cleaned = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

/// Flow layout that wraps word units onto subsequent lines without splitting words mid-syllable.
struct FlowWrapLayout: Layout {
    var horizontalSpacing: CGFloat = 0
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var curX: CGFloat = 0
        var curY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if curX > 0 && curX + size.width > maxWidth {
                maxUsedWidth = max(maxUsedWidth, curX - horizontalSpacing)
                curX = 0
                curY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            curX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        if !subviews.isEmpty {
            maxUsedWidth = max(maxUsedWidth, curX - horizontalSpacing)
        }
        return CGSize(width: maxUsedWidth, height: curY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var curX = bounds.minX
        var curY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if curX > bounds.minX && (curX - bounds.minX) + size.width > maxWidth {
                curX = bounds.minX
                curY += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: curX, y: curY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            curX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Aligns a chord token above its lyric syllable, auto-centering short syllables under wide chords
/// and inserting a subtle hyphen when a chord stretches a mid-word syllable.
struct ChordSyllableLayout: Layout {
    let trailingGap: CGFloat
    let hasChord: Bool
    let hasLyric: Bool
    let continuesMidWord: Bool
    var chordLyricSpacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count >= 2 else { return .zero }
        let chordSize = subviews[0].sizeThatFits(.unspecified)
        let lyricSize = subviews[1].sizeThatFits(.unspecified)
        let width = max(chordSize.width, lyricSize.width)
        let height = chordSize.height + chordLyricSpacing + lyricSize.height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 2 else { return }
        let chordView = subviews[0]
        let lyricView = subviews[1]
        let chordSize = chordView.sizeThatFits(.unspecified)
        let lyricSize = lyricView.sizeThatFits(.unspecified)

        chordView.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(chordSize)
        )

        let chordVisualWidth = max(0, chordSize.width - trailingGap)
        let lyricOffsetX: CGFloat
        if hasChord && hasLyric && chordVisualWidth > lyricSize.width {
            lyricOffsetX = (chordVisualWidth - lyricSize.width) * 0.5
        } else {
            lyricOffsetX = 0
        }

        let lyricY = bounds.minY + chordSize.height + chordLyricSpacing
        lyricView.place(
            at: CGPoint(x: bounds.minX + lyricOffsetX, y: lyricY),
            anchor: .topLeading,
            proposal: ProposedViewSize(lyricSize)
        )

        if subviews.count >= 3 {
            let hyphenView = subviews[2]
            if continuesMidWord {
                let hyphenSize = hyphenView.sizeThatFits(.unspecified)
                let rightGap = bounds.width - (lyricOffsetX + lyricSize.width)
                if rightGap >= hyphenSize.width + 4 {
                    let hyphenX = bounds.minX + lyricOffsetX + lyricSize.width + (rightGap - hyphenSize.width) * 0.5
                    let hyphenY = lyricY + (lyricSize.height - hyphenSize.height) * 0.5
                    hyphenView.place(
                        at: CGPoint(x: hyphenX, y: hyphenY),
                        anchor: .topLeading,
                        proposal: ProposedViewSize(hyphenSize)
                    )
                    return
                }
            }
            hyphenView.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: 0, height: 0)
            )
        }
    }
}

/// Renders one `ChartLine` using Jelly's proportional typography, word-unit wrapping, and Nashville superscripts.
struct JellyWrappingChordLineView: View {
    let line: ChartLine
    let fromKey: MusicalKey
    let toKey: MusicalKey
    let capo: Int
    let notation: ChordNotationMode
    var fontSize: CGFloat = 15

    private struct IndexedSegment: Identifiable {
        let id: Int
        let segment: ChordLyricSegment
        let continuesMidWord: Bool
    }

    private struct WordUnit: Identifiable {
        let id: Int
        let segments: [IndexedSegment]
    }

    var body: some View {
        switch line.kind {
        case .empty:
            Spacer().frame(height: 6)
        case .comment:
            Text(line.plainLyrics)
                .font(.system(size: fontSize * 0.85).italic())
                .foregroundColor(Color(white: 0.65))
                .fixedSize(horizontal: false, vertical: true)
        case .lyricsOnly:
            Text(line.plainLyrics)
                .font(.system(size: fontSize))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
        case .chordsOnly:
            let tokens = line.segments.compactMap { seg -> String? in
                guard let chord = seg.chord?.trimmingCharacters(in: .whitespaces), !chord.isEmpty else { return nil }
                return chord
            }
            FlowWrapLayout(horizontalSpacing: 10, verticalSpacing: 6) {
                ForEach(Array(tokens.enumerated()), id: \.offset) { _, chord in
                    styledChordText(chord)
                }
            }
        case .lyricAndChords:
            let units = buildWordUnits()
            FlowWrapLayout(horizontalSpacing: 0, verticalSpacing: 6) {
                ForEach(units) { unit in
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(unit.segments) { item in
                            segmentView(item)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func segmentView(_ item: IndexedSegment) -> some View {
        let rawChord = item.segment.chord?.trimmingCharacters(in: .whitespaces) ?? ""
        let hasChord = !rawChord.isEmpty
        let hasLyric = !item.segment.lyric.isEmpty
        let trailingGap: CGFloat = hasChord
            ? (item.continuesMidWord ? max(4, fontSize * 0.22) : max(6, fontSize * 0.35))
            : 0

        ChordSyllableLayout(
            trailingGap: trailingGap,
            hasChord: hasChord,
            hasLyric: hasLyric,
            continuesMidWord: item.continuesMidWord
        ) {
            Group {
                if hasChord {
                    styledChordText(rawChord)
                        .padding(.trailing, trailingGap)
                } else {
                    Text(" ")
                        .font(.system(size: fontSize * 0.86, weight: .bold))
                }
            }

            Text(hasLyric ? item.segment.lyric : " ")
                .font(.system(size: fontSize))
                .foregroundColor(.white)

            Text("-")
                .font(.system(size: fontSize))
                .foregroundStyle(.secondary.opacity(0.6))
                .frame(maxWidth: .infinity)
                .clipped()
        }
    }

    private func buildWordUnits() -> [WordUnit] {
        let segs = line.segments
        guard !segs.isEmpty else { return [] }

        var indexed: [IndexedSegment] = []
        indexed.reserveCapacity(segs.count)
        for i in segs.indices {
            let cur = segs[i]
            let continues: Bool
            if i + 1 < segs.count {
                let next = segs[i + 1]
                continues = Self.isMidWordBoundary(left: cur.lyric, right: next.lyric)
            } else {
                continues = false
            }
            indexed.append(IndexedSegment(id: i, segment: cur, continuesMidWord: continues))
        }

        var units: [WordUnit] = []
        var currentGroup: [IndexedSegment] = []
        for item in indexed {
            currentGroup.append(item)
            if !item.continuesMidWord {
                units.append(WordUnit(id: currentGroup[0].id, segments: currentGroup))
                currentGroup = []
            }
        }
        if !currentGroup.isEmpty {
            units.append(WordUnit(id: currentGroup[0].id, segments: currentGroup))
        }
        return units
    }

    private static func isMidWordBoundary(left: String, right: String) -> Bool {
        guard let lastChar = left.last, let firstChar = right.first else {
            return false
        }
        let separators: Set<Character> = ["-", "—", "–"]
        if lastChar.isWhitespace || firstChar.isWhitespace {
            return false
        }
        if separators.contains(lastChar) || separators.contains(firstChar) {
            return false
        }
        return true
    }

    private func styledChordText(_ rawChord: String) -> Text {
        let trimmed = rawChord.trimmingCharacters(in: .whitespaces)
        let isBarToken = ["|", "||:", ":||", "."].contains(trimmed)
        if isBarToken {
            return Text(trimmed)
                .font(.system(size: fontSize * 0.86, weight: .bold))
                .foregroundColor(Color(white: 0.60))
        }

        guard let parts = ChordFormatter.formatTokenParts(
            trimmed,
            fromKey: fromKey,
            toKey: toKey,
            capo: capo,
            notation: notation
        ) else {
            return Text(trimmed)
                .font(.system(size: fontSize * 0.86, weight: .bold))
                .foregroundColor(JellyPreviewPalette.chordGold)
        }

        if parts.isNashville && !parts.nashvilleSuperscriptQuality.isEmpty {
            var result = Text("\(parts.root)\(parts.nashvilleBaselineQuality)")
                .font(.system(size: fontSize * 0.86, weight: .bold))
                .foregroundColor(JellyPreviewPalette.chordGold)
            result = result + Text(parts.nashvilleSuperscriptQuality)
                .font(.system(size: fontSize * 0.62, weight: .bold))
                .baselineOffset(fontSize * 0.26)
                .foregroundColor(JellyPreviewPalette.chordGold)
            if let bass = parts.bass, !bass.isEmpty {
                result = result + Text("/\(bass)")
                    .font(.system(size: fontSize * 0.86, weight: .bold))
                    .foregroundColor(JellyPreviewPalette.chordGold)
            }
            return result
        }

        return Text(parts.plainText)
            .font(.system(size: fontSize * 0.86, weight: .bold))
            .foregroundColor(JellyPreviewPalette.chordGold)
    }
}
