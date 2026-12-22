import Testing
import CoreGraphics
@testable import PeanutButter

@Suite("Console Layout Metrics")
struct ConsoleLayoutMetricsTests {

    @Test func fourteenInchBaselineStaysAtExactOneX() {
        let sizes: [CGSize] = [
            CGSize(width: 1440, height: 880),
            CGSize(width: 1512, height: 880),
            CGSize(width: 1512, height: 920),
            CGSize(width: 1512, height: 945),
            CGSize(width: 1512, height: 982)
        ]
        for size in sizes {
            let m = ConsoleLayoutMetrics(windowSize: size, mode: .auto)
            let s = ConsoleLayoutMetrics(windowSize: size, mode: .standard)
            #expect(m.uiScale == 1.0)
            #expect(m.titleBarHeight == s.titleBarHeight)
            #expect(m.transportHeight == s.transportHeight)
            #expect(m.cardWidth == s.cardWidth)
            #expect(m.cardHeight == s.cardHeight)
            #expect(m.cardTitleFontSize == s.cardTitleFontSize)
            #expect(m.cardTitleHeight == s.cardTitleHeight)
            #expect(m.transitionBadgeSize == s.transitionBadgeSize)
            #expect(m.minVisibleSetlistSlots == s.minVisibleSetlistSlots)
            #expect(m.waveformHeight == 255)
            #expect(m.waveformHeight == s.waveformHeight)
            #expect(m.stripWidth == s.stripWidth)
            #expect(m.faderCapWidth == s.faderCapWidth)
            #expect(m.faderCapHeight == s.faderCapHeight)
            #expect(m.railButtonWidth == s.railButtonWidth)
            #expect(m.railButtonHeight == s.railButtonHeight)
        }
        #expect(ConsoleLayoutMetrics(windowSize: CGSize(width: 1440, height: 880), mode: .auto).minVisibleSetlistSlots == 6)
        #expect(ConsoleLayoutMetrics(windowSize: CGSize(width: 1512, height: 920), mode: .auto).minVisibleSetlistSlots == 7)
    }

    @Test func sixteenInchDisplaysScaleProportionallyAndFillCarousel() {
        let m1728 = ConsoleLayoutMetrics(windowSize: CGSize(width: 1728, height: 1040), mode: .auto)
        #expect(m1728.uiScale > 1.10 && m1728.uiScale <= 1.36)
        #expect(m1728.waveformHeight > 255)
        #expect(m1728.stripWidth > 84)
        #expect(m1728.cardWidth > 226)

        let m2056 = ConsoleLayoutMetrics(windowSize: CGSize(width: 2056, height: 1250), mode: .auto)
        #expect(m2056.uiScale > 1.30 && m2056.uiScale <= 1.36)
        #expect(m2056.minVisibleSetlistSlots >= 7)

        let topThreeHeight = m2056.titleBarHeight + m2056.transportHeight + m2056.cardHeight + m2056.cardTitleHeight + m2056.waveformHeight
        let ratio = topThreeHeight / 1250.0
        #expect(ratio >= 0.50 && ratio <= 0.65)
    }

    @Test func explicitModesOverrideWindowSizeAndCollapsedDrawerClearsMasterLabel() {
        let size = CGSize(width: 2056, height: 1250)
        #expect(ConsoleLayoutMetrics(windowSize: size, mode: .compact).uiScale == 0.92)
        #expect(ConsoleLayoutMetrics(windowSize: size, mode: .standard).uiScale == 1.0)
        #expect(ConsoleLayoutMetrics(windowSize: size, mode: .large).uiScale == 1.25)

        for mode in ConsoleUIScaleMode.allCases {
            let m = ConsoleLayoutMetrics(windowSize: size, mode: mode)
            #expect(m.collapsedEditDrawerBottomPadding > m.stripFooterHeight)
        }
    }
}
