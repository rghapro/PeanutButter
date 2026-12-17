import SwiftUI

public enum PopoverSlideNavigation {
    /// Smooth ease-in-out curve so popover pushes/pops feel deliberate and unified.
    public static let animation: Animation = .timingCurve(0.25, 0.1, 0.25, 1.0, duration: 0.38)

    /// Directional horizontal slide transition:
    /// - forward: incoming from trailing (right), outgoing to leading (left)
    /// - back: incoming from leading (left), outgoing to trailing (right)
    public static func transition(forward: Bool) -> AnyTransition {
        .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading),
            removal: .move(edge: forward ? .leading : .trailing)
        )
    }
}

public extension View {
    func popoverSlidePage(background: Color, forward: Bool) -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background)
            .geometryGroup()
            .compositingGroup()
            .transition(PopoverSlideNavigation.transition(forward: forward))
    }
}
