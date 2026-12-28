import Cocoa
import Carbon.HIToolbox

class HotkeyManager {
    static let shared = HotkeyManager()

    private var hotkeyRef: EventHotKeyRef?
    private var hotkeyID: EventHotKeyID?
    private var clipboardHotkeyRef: EventHotKeyRef?

    private var tripleTapDetector = TripleTapDetector()
    private var localEventMonitor: Any?
    private var globalEventMonitor: Any?

    private init() {
        installCarbonHandler()
        installTripleTapMonitor()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsChanged),
            name: .settingsChanged,
            object: nil
        )
    }

    @objc private func settingsChanged() {
        reregister()
    }

    // MARK: - Carbon hotkeys

    private func installCarbonHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, _) -> OSStatus in
                var hotkeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotkeyID
                )

                DispatchQueue.main.async {
                    if let delegate = NSApp.delegate as? AppDelegate {
                        if hotkeyID.id == 2 {
                            delegate.toggleClipboard()
                        } else {
                            delegate.toggleWindow()
                        }
                    }
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            nil
        )
    }

    func register() {
        unregister()
        registerMain()
        registerClipboard()
    }

    private func registerMain() {
        guard let keys = SettingsStore.shared.shortcutKeys, !keys.isTripleTap else { return }

        let id = EventHotKeyID(signature: OSType(0x4950_4144), id: 1) // "IPAD"
        var ref: EventHotKeyRef?

        let modifiers = carbonModifiers(from: NSEvent.ModifierFlags(rawValue: keys.modifiers))

        let status = RegisterEventHotKey(
            UInt32(keys.keyCode),
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        if status == noErr {
            hotkeyRef = ref
            hotkeyID = id
        }
    }

    private func registerClipboard() {
        guard SettingsStore.shared.clipboardEnabled,
              let keys = SettingsStore.shared.clipboardShortcutKeys, !keys.isTripleTap else { return }

        let id = EventHotKeyID(signature: OSType(0x4950_4144), id: 2)
        var ref: EventHotKeyRef?

        let modifiers = carbonModifiers(from: NSEvent.ModifierFlags(rawValue: keys.modifiers))

        let status = RegisterEventHotKey(
            UInt32(keys.keyCode),
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        if status == noErr {
            clipboardHotkeyRef = ref
        }
    }

    func unregister() {
        tripleTapDetector.interrupt()
        if let ref = hotkeyRef {
            UnregisterEventHotKey(ref)
            hotkeyRef = nil
            hotkeyID = nil
        }
        if let ref = clipboardHotkeyRef {
            UnregisterEventHotKey(ref)
            clipboardHotkeyRef = nil
        }
    }

    func reregister() {
        unregister()
        register()
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        return modifiers
    }

    // MARK: - Triple-tap monitor

    private func installTripleTapMonitor() {
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleTapEvent(event)
        }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask.union(.keyDown)) { [weak self] event in
            self?.handleTapEvent(event)
            return event
        }
    }

    private func handleTapEvent(_ event: NSEvent) {
        guard event.type == .flagsChanged, ShortcutRecorderNSView.activeRecorder?.window?.isKeyWindow != true else {
            tripleTapDetector.interrupt()
            return
        }
        // Check elapsed time only. Never subscribe to other apps' keystrokes.
        let lastKeyDown = ProcessInfo.processInfo.systemUptime -
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        if let modifier = tripleTapDetector.flagsChanged(key: event.keyCode, flags: event.modifierFlags,
                                                       time: event.timestamp, lastKeyDown: lastKeyDown) {
            let baseModifier = modifier.replacingOccurrences(of: "left-", with: "").replacingOccurrences(of: "right-", with: "")
            let settings = SettingsStore.shared

            // Check main shortcut
            if let keys = settings.shortcutKeys,
               keys.isTripleTap,
               let tap = keys.tapModifier,
               modifier == tap || baseModifier == tap {
                DispatchQueue.main.async {
                    if let delegate = NSApp.delegate as? AppDelegate {
                        delegate.toggleWindow()
                    }
                }
                return
            }

            // Check clipboard shortcut
            if settings.clipboardEnabled,
               let keys = settings.clipboardShortcutKeys,
               keys.isTripleTap,
               let tap = keys.tapModifier,
               modifier == tap || baseModifier == tap {
                DispatchQueue.main.async {
                    if let delegate = NSApp.delegate as? AppDelegate {
                        delegate.toggleClipboard()
                    }
                }
                return
            }
        }
    }

    deinit {
        if let monitor = globalEventMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
