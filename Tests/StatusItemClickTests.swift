import XCTest
@testable import ItsypadCore

final class StatusItemClickTests: XCTestCase {

    func testLeftClickShowsTheWindowWhenItIsNotInFront() {
        XCTAssertFalse(StatusItemClick.opensMenu(type: .leftMouseDown, modifiers: [], windowInFront: false))
    }

    func testLeftClickOpensTheMenuWhenTheWindowIsInFront() {
        XCTAssertTrue(StatusItemClick.opensMenu(type: .leftMouseDown, modifiers: [], windowInFront: true))
    }

    func testSecondClickOpensMenuEvenIfTheStatusButtonTookFocus() {
        let hidden = StatusItemClick.windowInFront(
            visibleHere: false, isKey: false, appIsActive: true, hasOtherKeyWindow: false
        )
        XCTAssertFalse(StatusItemClick.opensMenu(type: .leftMouseDown, modifiers: [], windowInFront: hidden))

        let shown = StatusItemClick.windowInFront(
            visibleHere: true, isKey: false, appIsActive: true, hasOtherKeyWindow: false
        )
        XCTAssertTrue(StatusItemClick.opensMenu(type: .leftMouseDown, modifiers: [], windowInFront: shown))
    }

    func testVisibleEditorBehindAnotherAppOrSettingsStillComesForward() {
        XCTAssertFalse(StatusItemClick.windowInFront(
            visibleHere: true, isKey: false, appIsActive: false, hasOtherKeyWindow: false
        ))
        XCTAssertFalse(StatusItemClick.windowInFront(
            visibleHere: true, isKey: false, appIsActive: true, hasOtherKeyWindow: true
        ))
    }

    func testEditorMustBeVisibleOnThisSpace() {
        XCTAssertFalse(StatusItemClick.windowInFront(
            visibleHere: false, isKey: true, appIsActive: true, hasOtherKeyWindow: false
        ))
        XCTAssertTrue(StatusItemClick.windowInFront(
            visibleHere: true, isKey: true, appIsActive: true, hasOtherKeyWindow: false
        ))
    }

    func testRightClickAlwaysOpensTheMenu() {
        XCTAssertTrue(StatusItemClick.opensMenu(type: .rightMouseDown, modifiers: [], windowInFront: false))
        XCTAssertTrue(StatusItemClick.opensMenu(type: .rightMouseDown, modifiers: [], windowInFront: true))
        XCTAssertTrue(StatusItemClick.opensMenu(type: .rightMouseUp, modifiers: [], windowInFront: false))
        XCTAssertTrue(StatusItemClick.opensMenu(type: .rightMouseUp, modifiers: [], windowInFront: true))
    }

    func testControlClickCountsAsRightClick() {
        XCTAssertTrue(StatusItemClick.opensMenu(type: .leftMouseDown, modifiers: .control, windowInFront: false))
    }

    func testOtherModifiersAreLeftClicks() {
        XCTAssertFalse(StatusItemClick.opensMenu(type: .leftMouseDown, modifiers: .option, windowInFront: false))
    }

    func testNoEventIsALeftClick() {
        XCTAssertFalse(StatusItemClick.opensMenu(type: nil, modifiers: [], windowInFront: false))
    }
}
