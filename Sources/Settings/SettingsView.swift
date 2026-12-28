import Combine
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    let section: SettingsSection

    var body: some View {
        Group {
            switch section {
            case .general: GeneralSettingsView(store: .shared)
            case .appearance: AppearanceSettingsView(store: .shared)
            case .editor: EditorSettingsView(store: .shared)
            case .clipboard: ClipboardSettingsView(store: .shared)
            case .about: AboutSettingsView()
            }
        }
        .formStyle(.grouped)
        .id(section)
    }
}

/// Keep each explanation attached to its control, including in longer translations.
private struct SettingsSwitch: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.switch)
    }
}

private struct GeneralSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var tabStore = TabStore.shared
    @State private var now = Date()
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                SettingsSwitch(
                    String(localized: "settings.general.open_at_login", defaultValue: "Open at login"),
                    isOn: Binding(get: { store.launchAtLogin }, set: store.setLaunchAtLogin)
                )
                SettingsSwitch(
                    String(localized: "settings.general.start_hidden_at_login", defaultValue: "Start hidden at login"),
                    detail: String(localized: "settings.general.start_hidden_at_login_description", defaultValue: "Keeps the window hidden when Itsypad launches after login or restart."),
                    isOn: $store.startHiddenAtLogin
                )
                SettingsSwitch(
                    String(localized: "settings.general.new_tab_on_launch", defaultValue: "New tab on launch"),
                    detail: String(localized: "settings.general.new_tab_on_launch_description", defaultValue: "Creates an empty tab on launch if none exists."),
                    isOn: $store.newTabOnLaunch
                )
            }

            Section {
                SettingsSwitch(String(localized: "settings.general.show_in_dock", defaultValue: "Show in Dock"), isOn: $store.showInDock)
                    .disabled(!store.showInMenuBar)
                SettingsSwitch(String(localized: "settings.general.show_in_menu_bar", defaultValue: "Show in menu bar"), isOn: $store.showInMenuBar)
                    .disabled(!store.showInDock)
            }

            Section {
                ShortcutRecorderView(
                    label: String(localized: "settings.general.show_itsypad", defaultValue: "Show Itsypad"),
                    shortcut: $store.shortcut,
                    shortcutKeys: $store.shortcutKeys
                )
            }

            Section {
                SettingsSwitch(
                    String(localized: "settings.general.icloud_sync", defaultValue: "iCloud sync"),
                    detail: String(localized: "settings.general.icloud_sync_description", defaultValue: "Syncs scratch tabs and clipboard history (text only) across devices. File-backed tabs are not synced."),
                    isOn: Binding(get: { store.icloudSync }, set: store.setICloudSync)
                )
                if store.icloudSync {
                    Text(lastSyncLabel)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .onReceive(timer) { now = $0 }
                }
            }
        }
    }

    private var lastSyncLabel: String {
        guard let date = tabStore.lastICloudSync else {
            return String(localized: "settings.general.sync_not_yet", defaultValue: "Not yet synced")
        }
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 5 {
            return String(localized: "settings.general.sync_just_now", defaultValue: "Last synced: just now")
        } else if seconds < 60 {
            return String(localized: "settings.general.sync_seconds_ago", defaultValue: "Last synced: \(seconds)s ago")
        } else {
            let minutes = seconds / 60
            return String(localized: "settings.general.sync_minutes_ago", defaultValue: "Last synced: \(minutes) min ago")
        }
    }
}

private struct EditorSettingsView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Form {
            Section {
                Toggle(String(localized: "settings.editor.word_wrap", defaultValue: "Word wrap"), isOn: $store.wordWrap)
                Toggle(String(localized: "settings.editor.show_line_numbers", defaultValue: "Show line numbers"), isOn: $store.showLineNumbers)
                Toggle(String(localized: "settings.editor.highlight_current_line", defaultValue: "Highlight current line"), isOn: $store.highlightCurrentLine)
                Toggle(String(localized: "settings.editor.clickable_links", defaultValue: "Clickable links"), isOn: $store.clickableLinks)
                SettingsSwitch(
                    String(localized: "settings.editor.spell_checking", defaultValue: "Spell checking"),
                    detail: String(localized: "settings.editor.spell_checking_description", defaultValue: "Enabled for plain text and markdown only."),
                    isOn: $store.spellChecking
                )
                Picker(String(localized: "settings.focus.width", defaultValue: "Focus width"), selection: $store.focusWidth) {
                    Text(String(localized: "settings.markdown.full", defaultValue: "Full width")).tag(0)
                    ForEach([520, 680, 840], id: \.self) { width in Text(verbatim: "\(width) pt").tag(width) }
                }
            }

            Section("Markdown") {
                Picker(String(localized: "settings.markdown.mode", defaultValue: "Open Markdown files in"), selection: $store.markdownDefault) {
                    ForEach(MarkdownMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }
                Picker(String(localized: "settings.markdown.width", defaultValue: "Reading width"), selection: $store.markdownWidth) {
                    Text(String(localized: "settings.markdown.full", defaultValue: "Full width")).tag(0)
                    ForEach([520, 680, 840], id: \.self) { width in Text(verbatim: "\(width) pt").tag(width) }
                }
                Toggle(String(localized: "settings.markdown.breaks", defaultValue: "Show single line breaks"), isOn: $store.markdownBreaks)
                Text(String(localized: "settings.markdown.finder", defaultValue: "To open all .md files in Itsypad, select one in Finder, press ⌘I, choose Itsypad under Open with and click Change All."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Section(String(localized: "settings.editor.indentation", defaultValue: "Indentation")) {
                Toggle(String(localized: "settings.editor.indent_using_spaces", defaultValue: "Indent using spaces"), isOn: $store.indentUsingSpaces)
                Picker(String(localized: "settings.editor.tab_width", defaultValue: "Tab width"), selection: $store.tabWidth) {
                    ForEach(1...8, id: \.self) { n in
                        Text("\(n)").tag(n)
                    }
                }
            }

            Section(String(localized: "settings.editor.spacing", defaultValue: "Spacing")) {
                HStack {
                    Text(String(localized: "settings.editor.line_spacing", defaultValue: "Line spacing"))
                    Spacer()
                    TextField("", value: $store.lineSpacing, format: .number.precision(.fractionLength(1)))
                        .frame(width: 60)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $store.lineSpacing, in: 1.0...2.0, step: 0.1)
                        .labelsHidden()
                        .controlSize(.small)
                }
                HStack {
                    Text(String(localized: "settings.editor.letter_spacing", defaultValue: "Letter spacing"))
                    Spacer()
                    TextField("", value: $store.letterSpacing, format: .number.precision(.fractionLength(1)))
                        .frame(width: 60)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $store.letterSpacing, in: 0.0...5.0, step: 0.5)
                        .labelsHidden()
                        .controlSize(.small)
                }
            }

            Section(String(localized: "settings.editor.lists", defaultValue: "Lists")) {
                Toggle(String(localized: "settings.editor.bullet_lists", defaultValue: "Bullet lists"), isOn: $store.bulletListsEnabled)
                Toggle(String(localized: "settings.editor.numbered_lists", defaultValue: "Numbered lists"), isOn: $store.numberedListsEnabled)
                Toggle(String(localized: "settings.editor.checklists", defaultValue: "Checklists"), isOn: $store.checklistsEnabled)
            }
        }
    }
}

private struct AppearanceSettingsView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Form {
            Section(String(localized: "settings.appearance.theme", defaultValue: "Theme")) {
                Picker(String(localized: "settings.appearance.appearance", defaultValue: "Appearance"), selection: $store.appearanceOverride) {
                    Text(String(localized: "settings.appearance.system", defaultValue: "System")).tag("system")
                    Text(String(localized: "settings.appearance.light", defaultValue: "Light")).tag("light")
                    Text(String(localized: "settings.appearance.dark", defaultValue: "Dark")).tag("dark")
                }
                Picker(String(localized: "settings.appearance.syntax_theme", defaultValue: "Syntax theme"), selection: $store.syntaxTheme) {
                    ForEach(SyntaxThemeRegistry.themes, id: \.id) { theme in
                        Text(theme.displayName).tag(theme.id)
                    }
                }
            }

            Section(String(localized: "settings.appearance.font", defaultValue: "Font")) {
                Picker(String(localized: "settings.appearance.font", defaultValue: "Font"), selection: $store.editorFontName) {
                    ForEach(SettingsStore.availableFonts, id: \.name) { font in
                        Text(font.displayName).tag(font.name)
                    }
                }

                HStack {
                    Text(String(localized: "settings.appearance.size", defaultValue: "Size"))
                    Spacer()
                    TextField("", value: $store.editorFontSize, format: .number)
                        .frame(width: 50)
                        .textFieldStyle(.roundedBorder)
                    Stepper("", value: $store.editorFontSize, in: 8...36, step: 1)
                        .labelsHidden()
                        .controlSize(.small)
                }
            }
        }
    }
}

private struct ClipboardSettingsView: View {
    @ObservedObject var store: SettingsStore

    private func excludeApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let identifiers = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        store.clipboardExcludedApps = Set(store.clipboardExcludedApps + identifiers).sorted()
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $store.clipboardEnabled) {
                    Label {
                        Text(String(localized: "settings.clipboard.enable", defaultValue: "Enable clipboard manager"))
                    } icon: {
                        Image(systemName: SettingsSection.clipboard.symbol)
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Color(nsColor: SettingsSection.clipboard.tileColor).gradient, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
                .toggleStyle(.switch)
            }

            Group {
                Section {
                    ShortcutRecorderView(
                        label: String(localized: "settings.clipboard.show_clipboard", defaultValue: "Show clipboard"),
                        shortcut: $store.clipboardShortcut,
                        shortcutKeys: $store.clipboardShortcutKeys
                    )
                }

                Section(String(localized: "settings.clipboard.behaviour", defaultValue: "Behaviour")) {
                    Picker(String(localized: "settings.clipboard.default_action", defaultValue: "Default action"), selection: $store.clipboardClickAction) {
                        Text(String(localized: "settings.clipboard.copy_to_clipboard", defaultValue: "Copy to clipboard")).tag("copy")
                        Text(String(localized: "settings.clipboard.paste_into_app", defaultValue: "Paste into active app")).tag("paste")
                    }
                }

                Section(String(localized: "settings.clipboard.history", defaultValue: "History")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker(String(localized: "settings.clipboard.auto_delete", defaultValue: "Auto-delete entries older than"), selection: $store.clipboardAutoDelete) {
                            Text(String(localized: "settings.clipboard.never", defaultValue: "Never")).tag("never")
                            Text(String(localized: "settings.clipboard.1_hour", defaultValue: "1 hour")).tag("1h")
                            Text(String(localized: "settings.clipboard.12_hours", defaultValue: "12 hours")).tag("12h")
                            Text(String(localized: "settings.clipboard.1_day", defaultValue: "1 day")).tag("1d")
                            Text(String(localized: "settings.clipboard.7_days", defaultValue: "7 days")).tag("7d")
                            Text(String(localized: "settings.clipboard.14_days", defaultValue: "14 days")).tag("14d")
                            Text(String(localized: "settings.clipboard.30_days", defaultValue: "30 days")).tag("30d")
                        }
                        Text(String(localized: "settings.clipboard.max_entries", defaultValue: "Clipboard history stores up to 1,000 entries maximum."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(String(localized: "settings.clipboard.pins", defaultValue: "Pins stay on this Mac until you remove them."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker(String(localized: "settings.clipboard.max_size", defaultValue: "Maximum size per clip"), selection: $store.clipboardMaxMB) {
                        Text(String(localized: "settings.clipboard.unlimited", defaultValue: "Unlimited")).tag(0)
                        ForEach([1, 5, 10, 25, 50], id: \.self) { size in Text(verbatim: "\(size) MB").tag(size) }
                    }
                    ForEach(store.clipboardExcludedApps, id: \.self) { identifier in
                        HStack {
                            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
                            Text(verbatim: url?.deletingPathExtension().lastPathComponent ?? identifier)
                                .lineLimit(1).help(identifier)
                            Spacer()
                            Button { store.clipboardExcludedApps.removeAll { $0 == identifier } } label: {
                                Image(systemName: "minus.circle")
                            }.buttonStyle(.borderless)
                                .accessibilityLabel(String(localized: "clipboard.card.delete", defaultValue: "Delete"))
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Button(String(localized: "settings.clipboard.exclude", defaultValue: "Exclude apps…"), action: excludeApps)
                        Text(String(localized: "settings.clipboard.detect", defaultValue: "If the source is unknown, Itsypad checks the frontmost app."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section(String(localized: "settings.clipboard.display", defaultValue: "Display")) {
                    Picker(String(localized: "settings.clipboard.view_mode", defaultValue: "View mode"), selection: $store.clipboardViewMode) {
                        Text(String(localized: "settings.clipboard.grid", defaultValue: "Grid")).tag("grid")
                        Text(String(localized: "settings.clipboard.panels", defaultValue: "Panels")).tag("panels")
                    }
                    HStack {
                        Text(String(localized: "settings.clipboard.preview_lines", defaultValue: "Preview lines"))
                        Spacer()
                        TextField("", value: $store.clipboardPreviewLines, format: .number)
                            .frame(width: 50)
                            .textFieldStyle(.roundedBorder)
                        Stepper("", value: $store.clipboardPreviewLines, in: 1...20)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                    HStack {
                        Text(String(localized: "settings.clipboard.font_size", defaultValue: "Font size"))
                        Spacer()
                        TextField("", value: $store.clipboardFontSize, format: .number)
                            .frame(width: 50)
                            .textFieldStyle(.roundedBorder)
                        Stepper("", value: $store.clipboardFontSize, in: 8...24, step: 1)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(!store.clipboardEnabled)
        }
        .onChange(of: store.clipboardAutoDelete) {
            ClipboardStore.shared.pruneExpiredEntries()
        }
    }
}

private struct AboutSettingsView: View {
    #if !APPSTORE && canImport(Sparkle)
    @ObservedObject private var updates = UpdateChecker.shared
    #endif

    var body: some View {
        Form {
            Section {
                VStack(spacing: 4) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .padding(.bottom, 8)
                        .accessibilityHidden(true)
                    Text(verbatim: "Itsypad").font(.title2.bold())
                    let version = String(localized: "settings.general.version", defaultValue: "Version")
                    Text(verbatim: "\(version) \(appVersion)")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }

            #if !APPSTORE && canImport(Sparkle)
            Section {
                Toggle(
                    String(localized: "settings.general.auto_check_updates", defaultValue: "Automatically check for updates"),
                    isOn: $updates.automaticallyChecksForUpdates
                )
                Button(String(localized: "menu.app.check_for_updates", defaultValue: "Check for updates...")) {
                    updates.checkForUpdates()
                }
                .disabled(!updates.canCheckForUpdates)
            }
            #endif

            Section {
                LabeledContent(String(localized: "settings.general.source_code", defaultValue: "Source code")) {
                    Link(String(localized: "settings.general.github", defaultValue: "GitHub"), destination: URL(string: githubURL)!)
                }
            }
        }
    }
}
