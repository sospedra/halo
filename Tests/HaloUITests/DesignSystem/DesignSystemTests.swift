import HaloKit
import HaloUI
import XCTest

final class DesignSystemTests: XCTestCase {
    func test_R14_mutedPairsFollowTheMixFormula() {
        let table: [Finish: (UInt32, UInt32)] = [
            .sierra: (0x8590A0, 0x394D68), .alpine: (0x849484, 0x334E3C), .lavender: (0x9088A1, 0x473B66),
            .blush: (0x9E8A94, 0x654151), .glacier: (0x7F9899, 0x2B5456),
        ]
        for finish in Finish.allCases {
            assertClose(finish.tones.mutedLight, table[finish]?.0, "\(finish) muted light")
            assertClose(finish.tones.mutedDeep, table[finish]?.1, "\(finish) muted deep")
        }
    }

    /// The spec table rounds each channel, so a half step may land one either way.
    private func assertClose(_ tone: Tone, _ hex: UInt32?, _ message: String) {
        let expected = Tone(hex: hex ?? 0)
        for (got, want) in [(tone.red, expected.red), (tone.green, expected.green), (tone.blue, expected.blue)] {
            XCTAssertEqual(got * 255, want * 255, accuracy: 0.51, message)
        }
    }

    func test_R14_finishesKeepTheirTones() {
        XCTAssertEqual(Finish.sierra.tones.light.hex, 0xBFD7F2)
        XCTAssertEqual(Finish.glacier.tones.deep.hex, 0x2C8786)
        XCTAssertEqual(Finish.blush.tones.skyField.hex, 0x482B3E)
        XCTAssertEqual(Finish.alpine.tones.muted.light, Finish.alpine.tones.mutedLight)
    }

    func test_R14_sessionSizeGrowsWithTokensAndCaps() {
        XCTAssertEqual(SessionGeometry(tokens: 0).ringRadius, 12, accuracy: 1e-9)
        XCTAssertEqual(SessionGeometry(tokens: 1_000_000).ringRadius, 30, accuracy: 1e-9)
        XCTAssertEqual(SessionGeometry(tokens: 2_400_000).ringRadius, 12 + 18 * 2.4.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(SessionGeometry(tokens: 50_000_000).ringRadius, 64)
    }

    func test_R14_sessionPartsDeriveFromTheRingRadius() {
        let small = SessionGeometry(ringRadius: 12)
        XCTAssertEqual(small.ringWidth, 1.6)
        XCTAssertEqual(small.dotRadius, 2.8)
        XCTAssertEqual(small.glowBlur, 7)
        XCTAssertEqual(small.nameSize, 11)
        let large = SessionGeometry(ringRadius: 40)
        XCTAssertEqual(large.ringWidth, 2, accuracy: 1e-9)
        XCTAssertEqual(large.dotRadius, 5.6, accuracy: 1e-9)
        XCTAssertEqual(large.gapHalfAngle, (5.6 + 4.4) / 40 + .pi / 60, accuracy: 1e-9)
        XCTAssertEqual(large.discRadius, 40 - 1 - 4, accuracy: 1e-9)
        XCTAssertEqual(large.glowBlur, 20)
        XCTAssertEqual(large.nameSize, 13.6, accuracy: 1e-9)
        XCTAssertEqual(large.nameRadius, 40 + 1 + 13.6 + 1.5, accuracy: 1e-9)
        XCTAssertEqual(SessionGeometry(ringRadius: 30).glowBlur, 12)
    }

    func test_R14_ringFillRisesAlongTheArc() {
        XCTAssertEqual(SessionGeometry.fillOpacity(0), 0.12, accuracy: 1e-9)
        XCTAssertEqual(SessionGeometry.fillOpacity(1), 0.85, accuracy: 1e-9)
        XCTAssertLessThan(SessionGeometry.fillOpacity(0.5), 0.12 + 0.73 * 0.5)
    }

    func test_R14_lineWeightGrowsWithTraffic() {
        XCTAssertEqual(LineMetrics.width(volume: 0), 0.7, accuracy: 1e-9)
        XCTAssertEqual(LineMetrics.opacity(volume: 0), 0.12, accuracy: 1e-9)
        XCTAssertEqual(LineMetrics.width(volume: 63), 3.1, accuracy: 1e-9)
        XCTAssertEqual(LineMetrics.opacity(volume: 1_000), 0.44, accuracy: 1e-9)
        XCTAssertEqual(LineMetrics.weight(volume: 7), 0.5, accuracy: 1e-9)
    }

    func test_R14_motionCurvesStartAtZeroAndSettleAtOne() {
        for curve in [Curve.linear, .easeInOut, .spring] {
            XCTAssertEqual(curve.value(0), 0, accuracy: 1e-9)
            XCTAssertEqual(curve.value(1), 1, accuracy: 1e-9)
        }
        XCTAssertEqual(Curve.easeInOut.value(0.5), 0.5, accuracy: 1e-9)
        XCTAssertGreaterThan(Curve.spring.value(0.5), 0.9)
    }

    func test_R14_glassTurnsOpaqueWithReduceTransparency() {
        XCTAssertEqual(GlassDrawing.current(reduceTransparency: true), .opaque)
        XCTAssertNotEqual(GlassDrawing.current(reduceTransparency: false), .opaque)
    }

    func test_R14_grainTileIsFixed() {
        XCTAssertEqual(Grain.tile.width, 256)
        XCTAssertEqual(Grain.tile.height, 256)
    }
}
