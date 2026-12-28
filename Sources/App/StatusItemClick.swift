import AppKit

/// What a click on the menu bar icon does: opens the menu, or brings the window to the front.
enum StatusItemClick {
    // The status button can take focus while Itsypad is still in front.
    // A different key window (e.g. Settings) should still bring the editor forward.
    static func windowInFront(
        visibleHere: Bool,
        isKey: Bool,
        appIsActive: Bool,
        hasOtherKeyWindow: Bool
    ) -> Bool {
        visibleHere && (isKey || (appIsActive && !hasOtherKeyWindow))
    }

    static func opensMenu(
        type: NSEvent.EventType?,
        modifiers: NSEvent.ModifierFlags,
        windowInFront: Bool
    ) -> Bool {
        type == .rightMouseDown || type == .rightMouseUp || modifiers.contains(.control) || windowInFront
    }
}
