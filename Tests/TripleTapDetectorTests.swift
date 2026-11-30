import XCTest
@testable import ItsypadCore

final class TripleTapDetectorTests: XCTestCase {

    private var detector = TripleTapDetector()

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
