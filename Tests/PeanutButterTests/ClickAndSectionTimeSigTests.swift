import Foundation
import Testing
@testable import PeanutButter

@Suite("Click & Section Time Signature Detection")
struct ClickAndSectionTimeSigTests {

    @Test
    func guideSectionDetectorRespectsVariableBarBeatGrid() {
        // 4 bars of 4/4 (0..8s), Bar 5 is 6/4 (8..11s), Bars 6-8 are 4/4 (11..17s)
        let barLengths = [4, 4, 4, 4, 6, 4, 4, 4]
        var grid: [BeatGridMarker] = []
        var t = 0.0
        for (barIdx, len) in barLengths.enumerated() {
            for b in 1...len {
                grid.append(BeatGridMarker(
                    time: t,
                    bar: barIdx + 1,
                    beat: b,
                    instantaneousBPM: 120.0,
                    timeSignatureNumerator: len,
                    timeSignatureDenominator: 4
                ))
                t += 0.5
            }
        }

        let callouts = [
            GuideSectionDetector.DetectedSectionCallout(canonicalName: "Chorus", spokenTime: 3.0, downbeatTime: 4.0, downbeatMeasure: 3),
            GuideSectionDetector.DetectedSectionCallout(canonicalName: "Bridge", spokenTime: 10.0, downbeatTime: 11.0, downbeatMeasure: 6)
        ]

        let sections = GuideSectionDetector.buildContiguousSections(
            from: callouts,
            secPerMeasure: 2.0,
            totalSongDuration: 17.0,
            beatGrid: grid,
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4
        )

        #expect(sections.count == 3) // Count In, Chorus, Bridge
        #expect(sections[1].name == "Chorus")
        #expect(sections[1].measureCount == 3) // Bars 3, 4, 5 (including 6/4 bar 5!)
        #expect(abs(sections[1].duration - 7.0) < 0.01) // 2s + 2s + 3s = 7s
        #expect(sections[2].name == "Bridge")
        #expect(abs(sections[2].startTime - 11.0) < 0.01)
        #expect(sections[2].startMeasure == 6)
    }

    @Test
    func effectiveBeatGridWithManual6_4BarDrivesGuideSections() throws {
        // Song at 120 BPM in 4/4 with manual 6/4 at Bar 5 (8.0s) returning to 4/4 at Bar 6 (11.0s)
        let song = Song(
            title: "Odd Bar Song",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            timeSignatureChanges: [
                TimeSignatureChange(audioTime: 8.0, numerator: 6, denominator: 4),
                TimeSignatureChange(audioTime: 11.0, numerator: 4, denominator: 4)
            ]
        )

        let grid = song.effectiveBeatGrid(totalDuration: 17.0)
        let downbeats = grid.filter { $0.isDownbeat }
        let bar5 = try #require(downbeats.first(where: { $0.bar == 5 }))
        let bar6 = try #require(downbeats.first(where: { $0.bar == 6 }))
        #expect(abs(bar5.time - 8.0) < 0.01)
        #expect(abs(bar6.time - 11.0) < 0.01)

        // Snap a Guide callout whose cueMidTime is at 10.2s (inside the 6/4 bar) to Bar 6 (11.0s)
        let bridgeDownbeat = try #require(downbeats.first(where: { $0.time >= 10.2 + 0.08 }))
        #expect(bridgeDownbeat.bar == 6)
        #expect(abs(bridgeDownbeat.time - 11.0) < 0.01)

        let callouts = [
            GuideSectionDetector.DetectedSectionCallout(canonicalName: "Chorus", spokenTime: 3.0, downbeatTime: 4.0, downbeatMeasure: 3),
            GuideSectionDetector.DetectedSectionCallout(canonicalName: "Bridge", spokenTime: 10.0, downbeatTime: bridgeDownbeat.time, downbeatMeasure: bridgeDownbeat.bar)
        ]
        let sections = GuideSectionDetector.buildContiguousSections(
            from: callouts,
            secPerMeasure: 2.0,
            totalSongDuration: 17.0,
            beatGrid: grid,
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4
        )
        #expect(sections.count == 3)
        #expect(sections[1].measureCount == 3)
        #expect(abs(sections[1].duration - 7.0) < 0.01)
        #expect(abs(sections[2].startTime - 11.0) < 0.01)
    }
}
