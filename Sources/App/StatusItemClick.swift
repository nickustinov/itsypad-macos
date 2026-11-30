import AppKit

/// What a click on the menu bar icon does: opens the menu, or brings the window to the front.
enum StatusItemClick {
    static func opensMenu(
        type: NSEvent.EventType?,
        modifiers: NSEvent.ModifierFlags,
        windowInFront: Bool
    ) -> Bool {
        type == .rightMouseUp || modifiers.contains(.control) || windowInFront
    }
}
