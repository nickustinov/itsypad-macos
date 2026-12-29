# Itsypad

[![Tests on main](https://github.com/nickustinov/itsypad-macos/actions/workflows/tests.yml/badge.svg?branch=main&event=push)](https://github.com/nickustinov/itsypad-macos/actions/workflows/tests.yml?query=branch%3Amain+event%3Apush)
[![Release](https://img.shields.io/github/v/release/nickustinov/itsypad-macos)](https://github.com/nickustinov/itsypad-macos/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/nickustinov/itsypad-macos/total)](https://github.com/nickustinov/itsypad-macos/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Swift 5.9](https://img.shields.io/badge/swift-5.9-orange.svg)](https://swift.org)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-brightgreen.svg)](https://www.apple.com/macos/sonoma/)
[![Homebrew Cask](https://img.shields.io/homebrew/cask/v/itsypad)](https://formulae.brew.sh/cask/itsypad)

<img src="Artwork/itsypad.png" alt="" width="80" align="right" />

A tiny, fast scratchpad and clipboard manager for Mac. Tap the left Option key three times to jot down a note, edit a Markdown file or find something you copied.

[Download the DMG](https://github.com/nickustinov/itsypad-macos/releases/latest) · [Install with Homebrew](#install) · [What’s new in 2.0](CHANGELOG.md#200) · [itsypad.app](https://itsypad.app)

[![Download on the Mac App Store](https://developer.apple.com/app-store/marketing/guidelines/images/badge-download-on-the-mac-app-store.svg)](https://apps.apple.com/app/itsypad/id6758999332)

![Itsypad 2.0 showing a README in Split view with Markdown source and a live preview side by side](itsypad-screenshot-v2.png)

## Features

- **[Markdown](#markdown)** – edit formatted text, tables and checklists directly in Document, switch to Source or see both in Split.
- **[Search](#navigation-and-focus)** – press ⌘P to find tabs, files and text. Type `#` to jump to a heading or `:42` to go to line 42.
- **[Editor](#editor)** – keep scratch notes and files in tabs, split the window and press ⇧⌘R for Focus mode.
- **[Editing tools](#editing-several-places)** – preview changes across multiple matches, add a prefix to selected lines or format JSON.
- **[Clipboard](#clipboard-manager)** – search up to 1,000 clips, pin text and images, and exclude apps from capture.
- **Startup and shortcuts** – choose a global shortcut and where to show the app in Settings → General. Enable Open at login to start Itsypad automatically. Start hidden at login is on by default.
- **Privacy and sync** – no AI or telemetry. Optional iCloud sync shares scratch tabs and clipboard text across your devices. Pins stay on this Mac.
- **12 languages** – English, Spanish, French, German, Russian, Japanese, Simplified Chinese, Traditional Chinese, Korean, Portuguese (Brazil), Italian, Polish

## Editor
- **Multi-tab and split view** — work on multiple files/notes at once, drag to reorder, pin tabs to keep them visible (tab bar by [Bonsplit](https://github.com/almonk/bonsplit))
- **Syntax highlighting** — 185+ languages via [highlight.js](https://highlightjs.org), with automatic language detection
- **Find and replace** — built-in find bar with next/previous match and use selection for find
- **Session persistence** — all tabs, content, and cursor positions are preserved across restarts
- **Auto-save** — content is continuously saved to session, never lose your work
- **Markdown** – switch between Source, Document and Split with the toolbar or View → Markdown
- **Clickable links** — URLs in plain text and markdown tabs are highlighted and underlined; click to open in browser
- **Always on top** — pin the window above all other apps (⇧⌘T)
- **Syntax themes** — 9 curated themes (Atom One, Catppuccin, GitHub, Gruvbox, IntelliJ / Darcula, Itsypad, Stack Overflow, Tokyo Night, Visual Studio) with dark and light variants

## Navigation and focus

Press ⌘P or click the magnifying glass to see recent tabs. Start typing to search tab names, filenames and paths in the sidebar folder, and text in open tabs. Matching passages appear under their tab. In **All**, a first line identical to the tab name appears only once. Use ↑ and ↓ to choose a result, Return to open it and Escape to dismiss.

Use the menu beside the search field to change the scope without retyping your query. In **All**, you can also type a prefix.

| Example | What it finds |
|---|---|
| `holiday` | Tabs, files and matching text in open tabs |
| `>holiday` | Only matching text in open tabs |
| `#holiday` | Markdown headings in the current tab |
| `:42` | Source line 42 in the current tab |

Press ⇧⌘F to start in **Text**. In this scope, a leading `#`, `:` or `>` is part of the text you want to find. Press ⌘F to search just the current tab.

Use ⇧⌘R to hide the toolbar, sidebar and tab strip. Focus mode centres the editor and rendered Markdown at the width you choose under Settings → Editor → Focus width. Click Exit focus mode or press ⇧⌘R again to restore the window.

## Editing several places

These Edit menu commands work in the text editor, including Markdown Source and the source side of Split.

- **Edit matches** starts at the selected text or the word under the cursor. Include the next match or all matches, or tick individual lines. Type a replacement and review the highlighted changes. Apply makes a single undoable edit.
- **Add prefix or suffix** applies to the selected lines or the current line. You can exclude individual lines before applying.
- **Format JSON** indents the selection or the whole note using your tab and space settings. It preserves key order and number spelling.
- **Append to note** adds the selected text to the end of another open scratch note. Undo in the destination note to remove it.

## Markdown

Markdown files open in Document by default. Scratch notes start in Source. Use the toolbar to change the view for a tab. Itsypad remembers the selection when you restore the session.

- **Document** – click a heading, paragraph, list item or table cell to edit it in place. Text stays formatted while you type. Use the toolbar in the top right to style text, change headings, create lists and insert tables or code blocks. Press Return to continue writing, Tab to move between cells and Escape to finish editing. Click a task to toggle it or use Copy above a code block. The outline in the top left jumps between headings.
- **Source** – edit the entire Markdown file, including frontmatter. Find and replace opens the source editor.
- **Split** – edit the source with a live preview beside it. Click a paragraph in the preview to jump to the corresponding source. Press ⇧⌘P to switch to Split and back.

Right-click text in Document to open Formatting or choose Show source to jump to the corresponding block. Right-click a table cell or open the table menu in the toolbar to insert or delete rows and columns or delete the table. Tab moves across cells and Return moves down. Hold Shift to go backwards. Moving past the last row adds another one.

Settings → Editor → Markdown controls how files open and whether single line breaks are visible. Reading width defaults to Full width. Choose 520 pt, 680 pt or 840 pt for a centred column.

Drop an image file into a saved Markdown note to insert a relative link. Document places it after the block you drop onto. Source places it at the drop point. Images in the note’s folder or its subfolders stay in place. For other images, choose the note’s folder to copy them there. Itsypad keeps both files if a name is taken. Undo removes the link and leaves the image on disk. Open the containing folder in the sidebar if macOS needs permission to display the image.

## Lists and checklists

Itsypad supports markdown-compatible lists and checklists directly in the editor. All state lives in the text itself — no hidden metadata, fully portable.

### Syntax

```
- bullet item
* also a bullet
1. numbered item
- [ ] unchecked task
- [x] completed task
```

### How it works

Type a list prefix and start writing. Press **Enter** to auto-continue with the next item. Press **Enter** on an empty item to exit list mode. Use **Tab** / **Shift+Tab** to indent and outdent list items.

For checklists, press **⇧⌘L** to convert any line(s) to a checklist, or type `- [ ] ` manually. Toggle checkboxes with **⌘Return** or by clicking directly on the `[ ]` / `[x]` brackets. Checked items appear with ~~strikethrough~~ and dimmed text.

Move lines up or down with **⌥⌘↑** / **⌥⌘↓**. Wrapped list lines align to the content start, not the bullet.

### Visual styling

| Element | Appearance |
|---|---|
| Bullet dashes `-`, `*` | 🔴 Magenta/red (`bulletDashColor`) |
| Ordered numbers `1.` | 🔴 Magenta/red (`bulletDashColor`) |
| Checkbox brackets `[ ]`, `[x]` | 🟣 Purple |
| Checked item content | ~~Strikethrough~~ + dimmed |
| URLs `https://...` | 🔵 Blue underlined (`linkColor`) |

## Clipboard manager

![Itsypad clipboard history with pinned commands, search and an image filter](Artwork/clipboard.png)

- **Pins** – hover over a clip and click the pin. Use the pin button next to Search to show only pinned text and images. Each pin is a separate local copy on this Mac. Clear history, automatic expiry, the history limit and synced deletions leave it in place. Click the filled pin and confirm to remove the saved copy. The original may still be in history.
- **Capture limits** – in Settings → Clipboard, choose a size limit per new clip or exclude apps. The limit uses UTF-8 bytes for text and PNG size for images. When a copy has no source identifier, Itsypad checks the frontmost app at capture time. Switching apps quickly can affect that check.
- **Text and images** — stores up to 1,000 clipboard entries
- **Searchable** — filter history with highlighted search matches
- **Click to copy** — click any entry to copy it back to clipboard (or paste directly — configurable in settings)
- **Quick-access shortcuts** — ⌘1–9 to copy the Nth item, ⌥1–9 to paste it into the previously active app
- **Zoom preview** — hover a tile and click the magnifying glass to view full content in a near-fullscreen overlay
- **Keyboard navigation** — arrow keys to browse items, Enter to copy, Space to preview/unpreview, Escape to deselect
- **Grid or panels** — switch between a multi-column grid and full-width panel rows
- **Configurable cards** — adjust preview line count and font size in settings
- **Delete entries** — remove individual items on hover
- **Separate hotkey** — assign a dedicated global hotkey to show/hide
- **iCloud sync** — text entries sync across devices alongside scratch tabs (up to 200 most recent)

## Also on iPhone & iPad

<img src="itsypad-ios-screenshot.png" alt="Itsypad for iPhone" width="260" align="right" />

Itsypad is also on [iPhone and iPad](https://apps.apple.com/app/itsypad/id6758999332). Scratch tabs and clipboard history (text) sync across all your devices over iCloud.

**Licensing in short:** the Mac app is free and open source (MIT) via Homebrew or GitHub. The App Store version is a single one-time purchase that runs on iPhone, iPad **and** Mac, and supports development – no subscription.

[![Download on the App Store](https://developer.apple.com/app-store/marketing/guidelines/images/badge-download-on-the-app-store.svg)](https://apps.apple.com/app/itsypad/id6758999332)

<br clear="right" />

## Install

```bash
brew install --cask itsypad
```

Or download the latest DMG from [GitHub releases](https://github.com/nickustinov/itsypad-macos/releases).

## Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| ⌘T / ⌘N | New tab |
| ⌘W | Close tab |
| ⌘O | Open file |
| ⌘S | Save |
| ⇧⌘S | Save as |
| ⌃Tab | Next tab |
| ⇧⌃Tab | Previous tab |
| ⌘P | Search tabs, files and text, or jump to a heading or line |
| ⇧⌘F | Search text across open tabs |
| ⇧⌘P | Toggle Markdown Split view |
| ⇧⌘R | Toggle Focus mode |
| ⌘F | Find |
| ⌥⌘F | Find and replace |
| ⌘G | Find next |
| ⇧⌘G | Find previous |
| ⌘E | Use selection for find |
| ⌘D | Duplicate line |
| ⌘Return | Toggle checkbox |
| ⇧⌘L | Toggle checklist |
| ⌥⌘↑ | Move line up |
| ⌥⌘↓ | Move line down |
| ⌘1–9 | Switch to tab by position |
| ⇧⌘T | Always on top |
| ⇧⌘D | Split right |
| ⇧⌃⌘D | Split down |
| ⌘+ | Increase font size |
| ⌘- | Decrease font size |
| ⌘0 | Reset font size |
| Tab | Indent line/selection |
| ⇧Tab | Unindent line/selection |
| Fn↓ / Fn↑ | Page down / up (moves cursor) |

### Clipboard

| Shortcut | Action |
|----------|--------|
| ↓ | Move focus from search to first item |
| ↑↓←→ | Navigate between items |
| Return | Copy selected item (or paste — see settings) |
| Space | Toggle preview overlay |
| Escape | Deselect item / close preview |
| ⌘1–9 | Copy Nth visible item to clipboard |
| ⌥1–9 | Copy Nth item and paste into active app |

## Also by me

If you like Itsypad, check out my other macOS apps - same philosophy of native, lightweight, no-bloat design.

**[Itsyhome](https://itsyhome.app)** – control your entire smart home from the macOS menu bar. Cameras, lights, thermostats, locks, scenes, and 18+ HomeKit device types. Global keyboard shortcuts, Stream Deck support, deeplinks, and webhooks for power users. [Open source](https://github.com/nickustinov/itsyhome-macos).

**[Itsytv](https://itsytv.app)** – the missing Apple TV remote for macOS. Full D-pad and playback controls, now-playing widget, app launcher, text input, and multi-device support. [Open source](https://github.com/nickustinov/itsytv-macos).

## Distribution

Itsypad ships in two variants from the same codebase: a **direct/DMG** version (downloaded from GitHub/Homebrew) and an **App Store** version. The differences are minimal but important to understand.

### Schemes and configs

| Scheme | Configs | Entitlements | Use |
|---|---|---|---|
| `itsypad` | `Debug` / `Release` | `itsypad-direct.entitlements` | Direct/DMG distribution |
| `itsypad-appstore` | `Debug-AppStore` / `Release-AppStore` | `itsypad.entitlements` | App Store distribution |

App Store configs set the `APPSTORE` Swift compilation condition, used to hide features that aren't allowed in the App Store (e.g. the update checker).

### Entitlements

Both entitlements files are sandboxed and share the same capabilities:

| Entitlement | Direct | App Store |
|---|---|---|
| `app-sandbox` | yes | yes |
| `files.user-selected.read-write` | yes | yes |
| `files.bookmarks.app-scope` | yes | yes |
| `cs.allow-unsigned-executable-memory` | yes (highlight.js JSContext) | yes |
| `network.client` | yes (update checker) | no |
| `ubiquity-kvstore-identifier` | yes (legacy, unused) | yes (legacy, unused) |
| `icloud-container-identifiers` | `iCloud.com.nickustinov.itsypad` | same |
| `icloud-container-environment` | `Production` | same |
| `icloud-services` | `CloudKit` | same |

The only real difference is `network.client` – the direct version needs it for checking GitHub releases. The App Store version doesn't need it because App Store handles updates.

Both versions use the same CloudKit container (`iCloud.com.nickustinov.itsypad`) and sync with each other.

### Signing

- **Direct/DMG:** Signed with "Developer ID Application" certificate and a Developer ID provisioning profile. The build script (`scripts/build-release.sh`) archives unsigned, embeds the profile, then manually signs with resolved entitlements (Xcode variables like `$(TeamIdentifierPrefix)` are expanded to literal values).
- **App Store:** Signed automatically by Xcode with the App Store provisioning profile. Uploaded via Xcode Organizer or `xcodebuild -exportArchive`.

### iCloud sync

Both versions use CloudKit via `CKSyncEngine` for syncing scratch tabs and clipboard history. The `CloudSyncEngine` singleton manages the sync lifecycle. See the record schema and sync flow in the [iOS migration docs](../itsypad-ios/docs/cloudkit-sync.md).

## Architecture

```
Sources/
├── App/
│   ├── AppDelegate.swift                # Menu bar, toolbar, window, and panel setup
│   ├── BonsplitRootView.swift           # SwiftUI root view rendering editor and clipboard tabs
│   ├── CloudSyncEngine.swift            # CloudKit sync via CKSyncEngine for tabs and clipboard
│   ├── G2SyncEngine.swift              # Even Realities G2 glasses sync (Labs)
│   ├── KVSMigration.swift              # Legacy iCloud KVS data migration
│   ├── Launch.swift                     # App entry point
│   ├── MenuBuilder.swift                # Main menu bar construction
│   ├── Models.swift                     # ShortcutKeys and shared data types
│   ├── TabStore.swift                   # Tab data model with persistence
│   └── UpdateChecker.swift              # GitHub release check for new versions
├── Editor/
│   ├── EditorContentView.swift          # NSViewRepresentable wrapping text view, scroll view, and gutter
│   ├── EditorCoordinator.swift          # Tab/pane orchestrator bridging TabStore and Bonsplit
│   ├── EditorStateFactory.swift         # Editor state creation and theme application
│   ├── EditorTextView.swift             # NSTextView subclass with editing helpers and file drops
│   ├── EditorTheme.swift                # Dark/light color palettes with CSS-derived theme cache
│   ├── FileWatcher.swift                # DispatchSource-based file change monitoring
│   ├── HighlightJS.swift                # JSContext wrapper for highlight.js with CSS/HTML parsing
│   ├── LanguageDetector.swift           # File extension → language mapping for highlight.js
│   ├── LayoutSerializer.swift           # Split layout capture and restore for session persistence
│   ├── LineNumberGutterView.swift       # Line number gutter drawn alongside the text view
│   ├── ListHelper.swift                 # List/checklist parsing, continuation, and toggling
│   ├── MarkdownPreviewManager.swift     # Markdown preview lifecycle and toolbar integration
│   ├── MarkdownPreviewView.swift        # WebKit bridge, source edits and local images
│   ├── MarkdownRenderer.swift           # Document template, themes and bundled scripts
│   ├── SessionRestorer.swift            # Session restore logic for tabs and editor state
│   ├── SyntaxHighlightCoordinator.swift # Syntax highlighting coordinator using HighlightJS
│   └── SyntaxThemeRegistry.swift        # Curated syntax theme definitions with dark/light CSS mapping
├── Clipboard/
│   ├── ClipboardStore.swift             # Clipboard monitoring, history persistence, and CloudKit sync
│   ├── ClipboardContentView.swift       # NSCollectionView grid with search, keyboard nav, and layout
│   ├── ClipboardCollectionView.swift    # NSCollectionView subclass with key event delegation
│   ├── ClipboardCardItem.swift          # NSCollectionViewItem wrapper for card views
│   ├── ClipboardCardView.swift          # Individual clipboard card with preview, delete, and zoom
│   ├── ClipboardPreviewOverlay.swift    # Near-fullscreen zoom preview overlay
│   ├── ClipboardTabView.swift           # NSViewRepresentable wrapper for ClipboardContentView
│   ├── CardTextField.swift              # Non-interactive text field (suppresses I-beam cursor)
│   └── AccessibilityHelper.swift        # Accessibility check and CGEvent paste simulation
├── Settings/
│   ├── SettingsStore.swift              # UserDefaults-backed settings with change notifications
│   ├── SettingsView.swift               # SwiftUI settings window (general, editor, appearance, clipboard)
│   └── ShortcutRecorder.swift           # SwiftUI hotkey recorder control
├── Hotkey/
│   ├── HotkeyManager.swift              # Global hotkeys and triple-tap modifier detection
│   └── ModifierKeyDetection.swift       # Left/right modifier key identification from key codes
├── Resources/
│   ├── Assets.xcassets                  # App icon and custom images
│   └── Localizable.xcstrings           # String catalog for 12 languages
├── Info.plist                           # Bundle metadata and document types
├── itsypad.entitlements                 # App Store entitlements (sandbox, CloudKit, iCloud)
└── itsypad-direct.entitlements          # Direct/DMG entitlements (adds network.client for update checker)
Executable/
└── main.swift                           # Executable target entry point
Packages/
└── Bonsplit/                            # Local package: split pane and tab bar framework
Tests/
├── AutoDetectTests.swift
├── ClipboardShortcutTests.swift
├── ClipboardStoreTests.swift
├── CloudSyncEngineTests.swift
├── EditorThemeTests.swift
├── FileWatcherTests.swift
├── HighlightJSTests.swift
├── KVSMigrationTests.swift
├── LanguageDetectorTests.swift
├── LineNumberGutterViewTests.swift
├── ListHelperTests.swift
├── MarkdownPreviewManagerTests.swift
├── MarkdownRendererTests.swift
├── ModifierKeyDetectionTests.swift
├── SettingsStoreTests.swift
├── ShortcutKeysTests.swift
├── SyntaxThemeRegistryTests.swift
└── TabStoreTests.swift
scripts/
└── build-release.sh                    # Build, sign, and package DMG for direct distribution
```

## Requirements

- macOS 14 (Sonoma) or later
- Xcode 16.0 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) for Xcode project generation

## Building

```bash
xcodegen generate
open itsypad.xcodeproj
```

Then build and run with ⌘R in Xcode. Tests run with ⌘U.

## Releasing

### Both versions

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`
2. Run `xcodegen generate`

### Direct/DMG release

3. Build, sign, and package:

```bash
bash scripts/build-release.sh
```

This archives with the `itsypad` scheme (`Release` config), embeds the Developer ID provisioning profile, signs with `itsypad-direct.entitlements`, and creates a DMG.

4. Notarize and staple:

```bash
xcrun notarytool submit dist/itsypad-<VERSION>.dmg \
    --apple-id <APPLE_ID> --team-id <TEAM_ID> \
    --password <APP_SPECIFIC_PASSWORD> --wait
xcrun stapler staple dist/itsypad-<VERSION>.dmg
```

5. Create the GitHub release:

```bash
gh release create v<VERSION> dist/itsypad-<VERSION>.dmg \
    --title "v<VERSION>" --notes "Release notes here"
git fetch --tags
```

The [Homebrew cask](https://formulae.brew.sh/cask/itsypad) is updated automatically – BrewTestBot picks up the new GitHub release and opens a bump PR, usually within a day. To push the update out immediately instead: `brew bump-cask-pr itsypad --version <VERSION>`.

### App Store release

3. Archive with the `itsypad-appstore` scheme (`Release-AppStore` config) in Xcode
4. Upload to App Store Connect via Xcode Organizer
5. Submit for review in App Store Connect

## Localization

Itsypad uses a Swift String Catalog (`Sources/Resources/Localizable.xcstrings`) for localization. Translations are edited directly in the xcstrings file.

Languages: English (base), Spanish, French, German, Russian, Japanese, Simplified Chinese, Traditional Chinese, Korean, Portuguese (Brazil), Italian, Polish.

### Adding new strings

All user-facing strings use `String(localized:defaultValue:)` with a structured key:

```swift
// SwiftUI
Toggle(String(localized: "settings.general.show_in_menu_bar", defaultValue: "Show in menu bar"), isOn: $store.showInMenuBar)
Section(String(localized: "settings.editor.spacing", defaultValue: "Spacing")) { ... }

// AppKit
NSMenuItem(title: String(localized: "menu.file.new_tab", defaultValue: "New tab"), ...)
alert.messageText = String(localized: "alert.save_changes.title", defaultValue: "Do you want to save changes to \"\(name)\"?")
```

### Key naming convention

Keys use dot-separated structured names: `{area}.{context}.{name}`

| Area | Example keys |
|---|---|
| `menu.*` | `menu.file.new_tab`, `menu.edit.copy`, `menu.view.always_on_top` |
| `alert.*` | `alert.save_changes.title`, `alert.file_changed.reload` |
| `settings.*` | `settings.general.title`, `settings.editor.font_size` |
| `toolbar.*` | `toolbar.settings.label`, `toolbar.clipboard.tooltip` |
| `clipboard.*` | `clipboard.empty_state`, `clipboard.search_placeholder` |
| `tab.*` | `tab.context.copy_path`, `tab.context.pin` |
| `time.*` | `time.just_now`, `time.minutes_ago` |
| `accessibility.*` | `accessibility.alert.title` |
| `update.*` | `update.available.message` |

### Workflow after adding new strings

1. Build the project – Xcode auto-populates new keys in `Localizable.xcstrings`
2. Add translations for all languages directly in `Localizable.xcstrings`
3. Build and verify

## License

MIT — see [LICENSE](LICENSE).
