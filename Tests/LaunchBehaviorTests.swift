import Cocoa
import XCTest
@testable import ItsypadCore

final class LaunchBehaviorTests: XCTestCase {

    // MARK: - Automatic launch detection

    func testLoginItemAppleEventIsAutomaticLaunch() {
        XCTAssertTrue(
            LaunchBehavior.isAutomaticLaunch(
                appleEventID: AEEventID(kAEOpenApplication),
                propDataEnumCode: DescType(keyAELaunchedAsLogInItem),
                isDefaultLaunch: true,
                hasPendingFiles: false
            )
        )
    }

    func testServiceItemAppleEventIsAutomaticLaunch() {
        XCTAssertTrue(
            LaunchBehavior.isAutomaticLaunch(
                appleEventID: AEEventID(kAEOpenApplication),
                propDataEnumCode: DescType(keyAELaunchedAsServiceItem),
                isDefaultLaunch: true,
                hasPendingFiles: false
            )
        )
    }

    func testSessionRestoreAfterRestartIsAutomaticLaunch() {
        XCTAssertTrue(
            LaunchBehavior.isAutomaticLaunch(
                appleEventID: AEEventID(kAEOpenApplication),
                propDataEnumCode: nil,
                isDefaultLaunch: false,
                hasPendingFiles: false
            )
        )
    }

    func testManualUserLaunchIsNotAutomaticLaunch() {
        XCTAssertFalse(
            LaunchBehavior.isAutomaticLaunch(
                appleEventID: AEEventID(kAEOpenApplication),
                propDataEnumCode: nil,
                isDefaultLaunch: true,
                hasPendingFiles: false
            )
        )
    }

    func testOpeningDocumentIsNotAutomaticLaunch() {
        XCTAssertFalse(
            LaunchBehavior.isAutomaticLaunch(
                appleEventID: AEEventID(kAEOpenDocuments),
                propDataEnumCode: nil,
                isDefaultLaunch: false,
                hasPendingFiles: false
            )
        )
        XCTAssertFalse(
            LaunchBehavior.isAutomaticLaunch(
                appleEventID: nil,
                propDataEnumCode: nil,
                isDefaultLaunch: false,
                hasPendingFiles: true
            )
        )
    }

    func testNoAppleEventAndNoDefaultFlagIsNotAutomaticLaunch() {
        XCTAssertFalse(
            LaunchBehavior.isAutomaticLaunch(
                appleEventID: nil,
                propDataEnumCode: nil,
                isDefaultLaunch: nil,
                hasPendingFiles: false
            )
        )
    }

    // MARK: - Window visibility decision

    func testHidesWindowOnAutomaticLaunchWhenSettingEnabled() {
        XCTAssertFalse(
            LaunchBehavior.shouldShowWindowOnLaunch(
                startHiddenAtLogin: true,
                isAutomaticLaunch: true,
                hasPendingFiles: false
            )
        )
    }

    func testShowsWindowOnAutomaticLaunchWhenSettingDisabled() {
        XCTAssertTrue(
            LaunchBehavior.shouldShowWindowOnLaunch(
                startHiddenAtLogin: false,
                isAutomaticLaunch: true,
                hasPendingFiles: false
            )
        )
    }

    func testShowsWindowOnManualLaunchEvenWhenSettingEnabled() {
        XCTAssertTrue(
            LaunchBehavior.shouldShowWindowOnLaunch(
                startHiddenAtLogin: true,
                isAutomaticLaunch: false,
                hasPendingFiles: false
            )
        )
    }

    func testShowsWindowWhenOpeningPendingFilesEvenOnAutomaticLaunch() {
        XCTAssertTrue(
            LaunchBehavior.shouldShowWindowOnLaunch(
                startHiddenAtLogin: true,
                isAutomaticLaunch: true,
                hasPendingFiles: true
            )
        )
    }
}
