import SwiftUI
import AppKit

/// A borderless, right-aligned single-line AppKit text field that keeps trailing spaces
/// immediately visible while typing (working around AppKit's right-aligned trailing-space
/// collapse) while always storing normal ASCII spaces in the bound `String`.
public struct RightAlignedTextField: NSViewRepresentable {
    public let placeholder: String
    @Binding public var text: String
    public var fontSize: CGFloat = 13.5
    public var fontWeight: NSFont.Weight = .regular
    public var textColor: NSColor = .white
    public var placeholderColor: NSColor = NSColor(white: 0.5, alpha: 1.0)

    public init(
        _ placeholder: String,
        text: Binding<String>,
        fontSize: CGFloat = 13.5,
        fontWeight: NSFont.Weight = .regular,
        textColor: NSColor = .white,
        placeholderColor: NSColor = NSColor(white: 0.5, alpha: 1.0)
    ) {
        self.placeholder = placeholder
        self._text = text
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.textColor = textColor
        self.placeholderColor = placeholderColor
    }

    /// Zero-width joiner sentinel appended only while the string ends with a space so macOS TextKit 2
    /// (`NSTextLayoutManager`) does not collapse trailing spaces at the right edge.
    private static let trailingSpaceSentinel = "\u{200D}"
    private static let trailingSpaceSentinelUTF16: UInt16 = 0x200D

    /// Removes trailing-space sentinels and converts non-breaking spaces back to standard ASCII spaces.
    public static func normalizeSpaces(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: trailingSpaceSentinel, with: "")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// Appends a zero-width joiner (`\u{200D}`) sentinel when the normalized string ends with a space
    /// so macOS TextKit 2 keeps every trailing space visually rendered on the right edge.
    public static func displayStringPreservingTrailingSpaces(_ raw: String) -> String {
        let normalized = normalizeSpaces(raw)
        return normalized.utf16.last == 0x0020 ? (normalized + trailingSpaceSentinel) : normalized
    }

    /// Maps a UTF-16 selection range from `raw` into the normalized `display` string,
    /// keeping the caret immediately after the trailing sentinel when editing at the end.
    public static func mappedSelectionRange(
        from raw: String,
        selection: NSRange,
        to display: String
    ) -> NSRange {
        let rawUTF16 = Array(raw.utf16)
        let normalizedLen = normalizeSpaces(raw).utf16.count
        let displayLen = display.utf16.count
        let hasSentinel = (display.utf16.last == trailingSpaceSentinelUTF16)

        func mapIndex(_ pos: Int) -> Int {
            let clamped = max(0, min(pos, rawUTF16.count))
            var sentinelsBefore = 0
            for i in 0..<clamped where rawUTF16[i] == trailingSpaceSentinelUTF16 {
                sentinelsBefore += 1
            }
            let logicalPos = max(0, clamped - sentinelsBefore)
            if hasSentinel && logicalPos >= normalizedLen {
                return displayLen
            }
            return min(logicalPos, displayLen)
        }

        let start = mapIndex(selection.location)
        let end = mapIndex(selection.location + selection.length)
        return NSRange(location: start, length: max(0, end - start))
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .right
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
        field.textColor = textColor
        field.placeholderAttributedString = makePlaceholderAttributedString()
        field.stringValue = Self.displayStringPreservingTrailingSpaces(text)
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        return field
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let height = max(17, ceil(nsView.fittingSize.height))
        let width = proposal.width ?? nsView.intrinsicContentSize.width
        return CGSize(width: max(0, width), height: height)
    }

    public func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.font = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
        nsView.textColor = textColor
        nsView.placeholderAttributedString = makePlaceholderAttributedString()

        if !context.coordinator.isUpdatingFromDelegate {
            let currentDisplayed = nsView.currentEditor()?.string ?? nsView.stringValue
            if Self.normalizeSpaces(currentDisplayed) != Self.normalizeSpaces(text) {
                nsView.stringValue = Self.displayStringPreservingTrailingSpaces(text)
            }
        }
    }

    private func makePlaceholderAttributedString() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        return NSAttributedString(
            string: placeholder,
            attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: fontWeight),
                .foregroundColor: placeholderColor,
                .paragraphStyle: paragraph
            ]
        )
    }

    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RightAlignedTextField
        var isUpdatingFromDelegate: Bool = false

        init(parent: RightAlignedTextField) {
            self.parent = parent
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let textField = obj.object as? NSTextField else { return }
            let editor = textField.currentEditor() as? NSTextView

            if editor?.hasMarkedText() == true {
                let raw = editor?.string ?? textField.stringValue
                let normalized = RightAlignedTextField.normalizeSpaces(raw)
                if parent.text != normalized {
                    isUpdatingFromDelegate = true
                    defer { isUpdatingFromDelegate = false }
                    parent.text = normalized
                }
                return
            }

            let raw = editor?.string ?? textField.stringValue
            let normalized = RightAlignedTextField.normalizeSpaces(raw)
            let desiredDisplay = RightAlignedTextField.displayStringPreservingTrailingSpaces(normalized)

            if desiredDisplay != raw {
                if let editor {
                    let mappedRange = RightAlignedTextField.mappedSelectionRange(
                        from: raw,
                        selection: editor.selectedRange(),
                        to: desiredDisplay
                    )
                    editor.string = desiredDisplay
                    editor.setSelectedRange(mappedRange)
                } else {
                    textField.stringValue = desiredDisplay
                }
            }

            if parent.text != normalized {
                isUpdatingFromDelegate = true
                defer { isUpdatingFromDelegate = false }
                parent.text = normalized
            }
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            let selRange = textView.selectedRange()
            let currentText = textView.string
            let currentLength = (currentText as NSString).length
            let atEndWithSentinel = (
                selRange.length == 0
                && currentText.utf16.last == RightAlignedTextField.trailingSpaceSentinelUTF16
                && selRange.location == currentLength
            )
            guard atEndWithSentinel else { return false }

            if commandSelector == #selector(NSResponder.deleteBackward(_:)) {
                var normalized = RightAlignedTextField.normalizeSpaces(currentText)
                if !normalized.isEmpty {
                    normalized.removeLast()
                }
                let newDisplay = RightAlignedTextField.displayStringPreservingTrailingSpaces(normalized)
                textView.string = newDisplay
                textView.setSelectedRange(NSRange(location: (newDisplay as NSString).length, length: 0))
                if parent.text != normalized {
                    isUpdatingFromDelegate = true
                    defer { isUpdatingFromDelegate = false }
                    parent.text = normalized
                }
                return true
            }

            if commandSelector == #selector(NSResponder.moveLeft(_:)), selRange.location >= 2 {
                textView.setSelectedRange(NSRange(location: selRange.location - 2, length: 0))
                return true
            }

            return false
        }
    }
}
