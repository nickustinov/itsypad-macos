import Cocoa
import Carbon.HIToolbox
import XCTest
@testable import ItsypadCore

final class TripleTapDetectorTests: XCTestCase {

    private var detector = TripleTapDetector()

    func testOnlyStandaloneTapsCompleteOnRelease() {
        let left = UInt16(kVK_Option)
        for i in 0..<3 {
            let t = Double(i) * 0.13
            XCTAssertNil(detector.flagsChanged(key: left, flags: .option, time: t))
            XCTAssertEqual(detector.flagsChanged(key: left, flags: [], time: t + 0.04), i == 2 ? "left-option" : nil)
        }
    }

    func testHyperAndOptionTypingDoNotCompleteATap() {
        let left = UInt16(kVK_Option)
        for i in 0..<9 {
            let t = Double(i) * 0.12
            XCTAssertNil(detector.flagsChanged(key: left, flags: .option, time: t))
            if i == 2 || i == 5 {
                XCTAssertNil(detector.flagsChanged(key: UInt16(kVK_Command), flags: [.option,.command,.control,.shift], time: t + 0.01))
                XCTAssertNil(detector.flagsChanged(key: UInt16(kVK_Command), flags: .option, time: t + 0.02))
            }
            XCTAssertNil(detector.flagsChanged(key: left, flags: [], time: t + 0.05, lastKeyDown: i == 8 ? t + 0.01 : nil))
        }
    }

    func testSharedKeyboardDownOnlyEvents() {
        var matches: [String] = []
        for timestamp in [0.0, 0.15, 0.3] {
            for _ in 0..<3 {
                if let tap = detector.flagsChanged(key: UInt16(kVK_RightOption), flags: .option, time: timestamp) {
                    matches.append(tap)
                }
            }
        }
        XCTAssertEqual(matches, ["right-option"])
    }

    /// Feeds presses at the given times (seconds) and returns the ones that completed a triple tap.
    private func presses(_ times: [TimeInterval], of modifier: String = "left-option") -> [TimeInterval] {
        times.filter { detector.registerPress(of: modifier, at: $0) }
    }

    func testThreeTapsFireOnTheThird() {
        XCTAssertEqual(presses([0, 0.15, 0.3]), [0.3])
    }

    func testTwoTapsDoNotFire() {
        XCTAssertEqual(presses([0, 0.15]), [])
    }

    func testTapsSpreadOverMoreThanTheWindowDoNotFire() {
        XCTAssertEqual(presses([0, 0.3, 0.6]), [])
    }

    func testFastTapsFire() {
        XCTAssertEqual(presses([0, 0.08, 0.16]), [0.16])
    }

    // Universal Control delivers one tap as three presses with the same timestamp and no release.
    func testOneTapDeliveredThreeTimesDoesNotFire() {
        XCTAssertEqual(presses([0, 0, 0]), [])
    }

    func testRepeatedSingleTapsDeliveredThreeTimesDoNotFire() {
        XCTAssertEqual(presses([0, 0, 0, 2.956, 2.956, 2.956, 3.913, 3.913, 3.913]), [])
    }

    func testDuplicatesAFewMillisecondsApartCountOnce() {
        XCTAssertEqual(presses([0, 0.005, 0.01]), [])
    }

    func testThreeTapsDeliveredThreeTimesEachFireOnce() {
        XCTAssertEqual(presses([0, 0, 0, 0.15, 0.15, 0.15, 0.3, 0.3, 0.3]), [0.3])
    }

    func testDuplicatesAfterFiringDoNotCountTowardsTheNextTripleTap() {
        XCTAssertEqual(presses([0, 0.15, 0.3, 0.3, 0.3, 0.42, 0.54]), [0.3])
    }

    func testFourthTapDoesNotFireAgain() {
        XCTAssertEqual(presses([0, 0.1, 0.2, 0.3]), [0.2])
    }

    func testModifiersAreCountedSeparately() {
        XCTAssertFalse(detector.registerPress(of: "left-option", at: 0))
        XCTAssertFalse(detector.registerPress(of: "right-option", at: 0.1))
        XCTAssertFalse(detector.registerPress(of: "left-option", at: 0.2))
        XCTAssertFalse(detector.registerPress(of: "right-option", at: 0.3))
        XCTAssertTrue(detector.registerPress(of: "left-option", at: 0.4))
    }
}
