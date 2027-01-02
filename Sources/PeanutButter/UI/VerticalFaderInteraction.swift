import Foundation
import CoreGraphics
import AppKit

/// State machine enforcing cap-only interaction (relative drag, double-click reset, Command-click reset)
/// on vertical mixer faders so clicking the empty groove never jumps volume or dirties the session.
public struct VerticalFaderDragState: Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case ignored
        case resetTriggered
        case dragging(grabOffsetY: CGFloat, didMove: Bool)
    }

    public enum UpdateOutcome: Equatable, Sendable {
        case none
        case resetToDefault
        case setLiveVolume(Float)
    }

    public enum EndOutcome: Equatable, Sendable {
        case none
        case commitVolume(Float)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var lastCapTapTime: TimeInterval = 0
    public private(set) var lastCapTapLocation: CGPoint = .zero

    public init() {}

    public static func capCenterY(normalizedVolume: Float, capHeight: CGFloat, travel: CGFloat) -> CGFloat {
        let clamped = max(0.0, min(1.0, normalizedVolume))
        return (1.0 - CGFloat(clamped)) * travel + (capHeight / 2)
    }

    public static func isPointOnCap(
        _ point: CGPoint,
        slotWidth: CGFloat,
        capCenterY: CGFloat,
        capWidth: CGFloat,
        capHeight: CGFloat,
        hitSlop: CGFloat = 3.0
    ) -> Bool {
        abs(point.y - capCenterY) <= (capHeight / 2 + hitSlop)
            && abs(point.x - slotWidth / 2) <= (capWidth / 2 + hitSlop)
    }

    public static func normalizedVolume(
        forLocationY y: CGFloat,
        grabOffsetY: CGFloat,
        capHeight: CGFloat,
        slotHeight: CGFloat,
        travel: CGFloat
    ) -> Float {
        let adjustedY = y - grabOffsetY
        let clampedY = max(capHeight / 2, min(slotHeight - capHeight / 2, adjustedY))
        return max(0.0, min(1.0, 1.0 - Float((clampedY - capHeight / 2) / max(1.0, travel))))
    }

    public mutating func handleChanged(
        startLocation: CGPoint,
        currentLocation: CGPoint,
        currentVolume: Float,
        slotWidth: CGFloat,
        slotHeight: CGFloat,
        capWidth: CGFloat,
        capHeight: CGFloat,
        travel: CGFloat,
        isCommandDown: Bool,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        doubleClickInterval: TimeInterval = NSEvent.doubleClickInterval
    ) -> UpdateOutcome {
        switch phase {
        case .ignored, .resetTriggered:
            return .none
        case .idle:
            let capY = Self.capCenterY(normalizedVolume: currentVolume, capHeight: capHeight, travel: travel)
            guard Self.isPointOnCap(
                startLocation,
                slotWidth: slotWidth,
                capCenterY: capY,
                capWidth: capWidth,
                capHeight: capHeight
            ) else {
                phase = .ignored
                lastCapTapTime = 0
                return .none
            }

            if isCommandDown {
                phase = .resetTriggered
                lastCapTapTime = 0
                return .resetToDefault
            }

            if lastCapTapTime > 0
                && (now - lastCapTapTime) <= doubleClickInterval
                && hypot(startLocation.x - lastCapTapLocation.x, startLocation.y - lastCapTapLocation.y) <= 10.0 {
                phase = .resetTriggered
                lastCapTapTime = 0
                return .resetToDefault
            }

            let grabOffsetY = startLocation.y - capY
            if abs(currentLocation.y - startLocation.y) > 1.5 {
                phase = .dragging(grabOffsetY: grabOffsetY, didMove: true)
                return .setLiveVolume(
                    Self.normalizedVolume(
                        forLocationY: currentLocation.y,
                        grabOffsetY: grabOffsetY,
                        capHeight: capHeight,
                        slotHeight: slotHeight,
                        travel: travel
                    )
                )
            } else {
                phase = .dragging(grabOffsetY: grabOffsetY, didMove: false)
                return .none
            }

        case .dragging(let grabOffsetY, let didMove):
            let moved = didMove || abs(currentLocation.y - startLocation.y) > 1.5
            guard moved else { return .none }
            phase = .dragging(grabOffsetY: grabOffsetY, didMove: true)
            return .setLiveVolume(
                Self.normalizedVolume(
                    forLocationY: currentLocation.y,
                    grabOffsetY: grabOffsetY,
                    capHeight: capHeight,
                    slotHeight: slotHeight,
                    travel: travel
                )
            )
        }
    }

    public mutating func handleEnded(
        startLocation: CGPoint,
        endLocation: CGPoint,
        capHeight: CGFloat,
        slotHeight: CGFloat,
        travel: CGFloat,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> EndOutcome {
        defer { phase = .idle }
        switch phase {
        case .dragging(let grabOffsetY, let didMove):
            guard didMove else {
                lastCapTapTime = now
                lastCapTapLocation = startLocation
                return .none
            }
            lastCapTapTime = 0
            return .commitVolume(
                Self.normalizedVolume(
                    forLocationY: endLocation.y,
                    grabOffsetY: grabOffsetY,
                    capHeight: capHeight,
                    slotHeight: slotHeight,
                    travel: travel
                )
            )
        case .idle, .ignored, .resetTriggered:
            return .none
        }
    }
}
