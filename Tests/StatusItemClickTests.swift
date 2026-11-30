import XCTest
@testable import ItsypadCore

final class StatusItemClickTests: XCTestCase {

    func testLeftClickShowsTheWindowWhenItIsNotInFront() {
        XCTAssertFalse(StatusItemClick.opensMenu(type: .leftMouseUp, modifiers: [], windowInFront: false))
    }

    func testLeftClickOpensTheMenuWhenTheWindowIsInFront() {
        XCTAssertTrue(StatusItemClick.opensMenu(type: .leftMouseUp, modifiers: [], windowInFront: true))
    }

    func testRightClickAlwaysOpensTheMenu() {
        XCTAssertTrue(StatusItemClick.opensMenu(type: .rightMouseUp, modifiers: [], windowInFront: false))
        XCTAssertTrue(StatusItemClick.opensMenu(type: .rightMouseUp, modifiers: [], windowInFront: true))
    }

    func testControlClickCountsAsRightClick() {
        XCTAssertTrue(StatusItemClick.opensMenu(type: .leftMouseUp, modifiers: .control, windowInFront: false))
    }

    func testOtherModifiersAreLeftClicks() {
        XCTAssertFalse(StatusItemClick.opensMenu(type: .leftMouseUp, modifiers: .option, windowInFront: false))
    }

    func testNoEventIsALeftClick() {
        XCTAssertFalse(StatusItemClick.opensMenu(type: nil, modifiers: [], windowInFront: false))
    }
}
