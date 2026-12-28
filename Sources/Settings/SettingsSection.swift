import AppKit

enum SettingsSection: CaseIterable {
    case general, appearance, editor, clipboard, about

    static let groups: [[Self]] = [
        [.general, .appearance],
        [.editor, .clipboard],
        [.about]
    ]

    var title: String {
        switch self {
        case .general: return String(localized: "settings.tab.general", defaultValue: "General")
        case .appearance: return String(localized: "settings.tab.appearance", defaultValue: "Appearance")
        case .editor: return String(localized: "settings.tab.editor", defaultValue: "Editor")
        case .clipboard: return String(localized: "settings.tab.clipboard", defaultValue: "Clipboard")
        case .about: return String(localized: "settings.general.about", defaultValue: "About")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "paintbrush.fill"
        case .editor: return "square.and.pencil"
        case .clipboard: return "clipboard.fill"
        case .about: return "info.circle.fill"
        }
    }

    var tileColor: NSColor {
        switch self {
        case .general, .about: return .systemGray
        case .appearance: return .systemPurple
        case .editor: return .systemBlue
        case .clipboard: return .systemOrange
        }
    }

    var tileIcon: NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
}

struct SettingsNavigationHistory {

    private(set) var current: SettingsSection
    private var backTrail: [SettingsSection] = []
    private var forwardTrail: [SettingsSection] = []

    init(current: SettingsSection) {
        self.current = current
    }

    var canGoBack: Bool { !backTrail.isEmpty }
    var canGoForward: Bool { !forwardTrail.isEmpty }

    mutating func visit(_ section: SettingsSection) {
        guard section != current else { return }
        backTrail.append(current)
        forwardTrail = []
        current = section
    }

    mutating func goBack() {
        guard let previous = backTrail.popLast() else { return }
        forwardTrail.append(current)
        current = previous
    }

    mutating func goForward() {
        guard let next = forwardTrail.popLast() else { return }
        backTrail.append(current)
        current = next
    }
}
