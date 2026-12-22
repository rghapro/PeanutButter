import SwiftUI
import CoreGraphics

/// User-selectable interface scaling mode for the PeanutButter console.
public enum ConsoleUIScaleMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case compact = "Compact"
    case standard = "Standard"
    case large = "Large"

    public static let defaultsKey = "PB_ConsoleUIScaleMode"

    public var id: String { rawValue }
}

/// Responsive point dimensions for the main console, calibrated so a 14" MacBook window
/// (`1512×920`) stays at an exact `1.0` scale while larger 16" displays and external monitors
/// scale proportionally without losing sharpness or clipping labels.
public struct ConsoleLayoutMetrics: Equatable, Sendable {
    public static let referenceWidth: CGFloat = 1512.0
    public static let referenceHeight: CGFloat = 920.0

    public let windowSize: CGSize
    public let mode: ConsoleUIScaleMode
    public let uiScale: CGFloat

    public init(windowSize: CGSize, mode: ConsoleUIScaleMode = .auto) {
        self.windowSize = windowSize
        self.mode = mode
        switch mode {
        case .compact:
            self.uiScale = 0.92
        case .standard:
            self.uiScale = 1.0
        case .large:
            self.uiScale = 1.25
        case .auto:
            guard windowSize.width > 100, windowSize.height > 100 else {
                self.uiScale = 1.0
                return
            }
            let raw = min(windowSize.width / Self.referenceWidth, windowSize.height / Self.referenceHeight)
            let clamped = max(0.92, min(1.36, raw))
            self.uiScale = (clamped >= 0.94 && clamped <= 1.04) ? 1.0 : clamped
        }
    }

    public func scaled(_ base: CGFloat) -> CGFloat {
        (base * uiScale).rounded()
    }

    public func scaledFont(_ base: CGFloat) -> CGFloat {
        (base * uiScale * 2.0).rounded() / 2.0
    }

    // Tier 1: Title Bar & Top Transport
    public var titleBarHeight: CGFloat { scaled(26) }
    public var transportHeight: CGFloat { scaled(67) }

    // Tier 2: Setlist Song Carousel
    public var cardWidth: CGFloat { scaled(226) }
    public var cardHeight: CGFloat { scaled(120) }
    public var cardGap: CGFloat { scaled(12) }
    public var cardStride: CGFloat { cardWidth + cardGap }
    public var cardTitleFontSize: CGFloat { scaledFont(16) }
    public var cardTitleHeight: CGFloat { scaled(24) }
    public var transitionBadgeSize: CGFloat { scaled(28) }
    public var minVisibleSetlistSlots: Int {
        guard windowSize.width > 100 else { return 6 }
        return max(6, Int(ceil((windowSize.width - 32.0) / max(1.0, cardStride))))
    }

    // Tier 3: Waveform Timeline
    public var waveformHeight: CGFloat {
        if mode == .auto && uiScale > 1.0 && windowSize.height > 100 {
            return max(scaled(255), min(420, (windowSize.height * 0.29).rounded()))
        }
        return scaled(255)
    }

    // Tier 4: Channel Strips, Right Action Rail & Master Strip
    public var stripWidth: CGFloat { scaled(84) }
    public var stripInnerWidth: CGFloat { scaled(82) }
    public var stripLabelWidth: CGFloat { scaled(76) }
    public var stripFooterHeight: CGFloat { scaled(36) }
    public var faderCapWidth: CGFloat { scaled(42) }
    public var faderCapHeight: CGFloat { scaled(34) }
    public var soloButtonSize: CGFloat { scaled(24) }
    public var panBarWidth: CGFloat { scaled(50) }
    public var panBarHeight: CGFloat { scaled(12) }
    public var railButtonWidth: CGFloat { scaled(54) }
    public var railButtonHeight: CGFloat { scaled(42) }
    public var collapsedEditDrawerBottomPadding: CGFloat { scaled(46) }
}

private struct ConsoleLayoutMetricsKey: EnvironmentKey {
    static let defaultValue = ConsoleLayoutMetrics(
        windowSize: CGSize(width: ConsoleLayoutMetrics.referenceWidth, height: ConsoleLayoutMetrics.referenceHeight),
        mode: .auto
    )
}

public extension EnvironmentValues {
    var consoleLayoutMetrics: ConsoleLayoutMetrics {
        get { self[ConsoleLayoutMetricsKey.self] }
        set { self[ConsoleLayoutMetricsKey.self] = newValue }
    }
}
