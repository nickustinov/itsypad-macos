import Cocoa

/// Decides whether the main editor window should stay hidden on launch (when macOS
/// starts Itsypad automatically at login or restores it after a restart) rather than
/// popping up immediately.
enum LaunchBehavior {
    /// Returns `true` when the app was started automatically by macOS at login
    /// (via Login Items / `SMAppService`) or restored after a restart ("Reopen windows
    /// when logging back in"), rather than opened directly by the user.
    static func isAutomaticLaunch(
        appleEventID: AEEventID?,
        propDataEnumCode: DescType?,
        isDefaultLaunch: Bool?,
        hasPendingFiles: Bool
    ) -> Bool {
        if appleEventID == AEEventID(kAEOpenApplication),
           let propDataEnumCode,
           propDataEnumCode == DescType(keyAELaunchedAsLogInItem)
            || propDataEnumCode == DescType(keyAELaunchedAsServiceItem) {
            return true
        }
        // macOS "Reopen windows when logging back in" sets launchIsDefaultUserInfoKey = false
        // without opening documents. Launching via Finder, Dock, or Spotlight sets it to true.
        if isDefaultLaunch == false, !hasPendingFiles, appleEventID != AEEventID(kAEOpenDocuments) {
            return true
        }
        return false
    }

    static func shouldShowWindowOnLaunch(
        startHiddenAtLogin: Bool,
        isAutomaticLaunch: Bool,
        hasPendingFiles: Bool
    ) -> Bool {
        if hasPendingFiles {
            return true
        }
        if startHiddenAtLogin && isAutomaticLaunch {
            return false
        }
        return true
    }

    /// Reads the current launch context from AppKit and Apple Events inside
    /// `applicationDidFinishLaunching(_:)`.
    @MainActor
    static func isAutomaticLaunch(
        notification: Notification,
        hasPendingFiles: Bool
    ) -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let isDefaultLaunch = (notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? NSNumber)?.boolValue
        return isAutomaticLaunch(
            appleEventID: event?.eventID,
            propDataEnumCode: event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue,
            isDefaultLaunch: isDefaultLaunch,
            hasPendingFiles: hasPendingFiles
        )
    }
}
