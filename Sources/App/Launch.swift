import Cocoa

public func launchApp() {
    let app = NSApplication.shared
    #if DEBUG
    // The Xcode test host only needs the event loop. Each test owns its
    // windows and session. Leave the user's notes, shortcuts and clipboard alone.
    if ProcessInfo.processInfo.environment["ITSYPAD_TEST_HOST"] == "1" {
        app.run()
        return
    }
    #endif
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.run()
}
