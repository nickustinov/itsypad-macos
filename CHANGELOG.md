# Changelog

## 2.0.0

Features:
- Press ⌘P or click the magnifying glass to search tab names, files in the current folder and text in open tabs. Use ⇧⌘F for text only. Type `#` to choose a Markdown heading or `:42` to jump to line 42. Folder search adapts [PR #128](https://github.com/nickustinov/itsypad-macos/pull/128) by @TwisterMc
- Press ⇧⌘R for Focus mode. Hide the toolbar, sidebar and tab strip, with a separate writing width for text and Markdown
- Pin text and images on this Mac, filter pinned clips, exclude apps and limit the size of new clips. Pins survive Clear history, expiry and deletions from another device
- Edit matches and add prefixes or suffixes to selected lines with a preview and one undo. Format JSON or append selected text to another scratch note
- Drop image files into saved Markdown notes to insert relative links
- Markdown tabs have Source, Document and Split views. Edit formatted text in place, tick tasks, jump to a heading and copy code blocks. ⇧⌘P switches to Split and back
- The Document toolbar stays in the top right while you scroll. Style text, add links, change headings and lists, and insert tables or code blocks
- Right-click text to format it or jump to its Markdown source. In tables, add or delete rows and columns from the toolbar or the right-click menu. Tab moves across cells and Return moves down
- Choose the default view for Markdown files, reading width and line break behaviour in Settings → Editor
- Start hidden at login keeps the editor out of the way when macOS opens Itsypad at login or after a restart. It's on by default in Settings → General. Opening Itsypad yourself or opening a file still shows the editor (#124)

Improvements:
- In Markdown Document view, press Tab to nest a list item under the previous one and Shift-Tab to move it back. This works on a new line after Return and on selected items, including their children. In text and code, Tab uses your editor indentation setting
- Paste several lines into a list to create separate items. Pasting a checklist into a new task keeps its checkboxes and nesting
- Use Shift-Up and Shift-Down to select across Markdown paragraphs, headings and lists. Format them together, turn them into a list or change their heading level. Undo restores the selection
- In Markdown Document view, drag or use ⇧↑ and ⇧↓ to select several list items. Use the List menu to switch between bullets, numbers and tasks or remove the markers. One Undo restores the original list
- The first line of a Markdown document sits closer to the toolbar
- The file sidebar has its own background and a wider starting size. It remembers your preferred width and keeps folders expanded and the same file selected when the folder contents change
- Settings now has a grouped sidebar, back and forward buttons and a separate About page. The title stays above the selected page as you resize the window
- The tab menu in the window includes navigation, editing tools and Settings when the Dock icon is hidden

Fixes:
- Save As keeps track of the note you chose if your tabs change while the save dialog is open. Later iCloud changes to the scratch note leave the local file and its unsaved edits alone
- Receiving a new note from iCloud keeps the keyboard in your current tab. Renaming a note on another device preserves the selection
- Itsypad picks up the next valid edit if another app briefly removes a file or saves unreadable text
- Upgrading from older versions keeps the original notes and clipboard history if the import fails
- Switching between Markdown views keeps your place after scrolling
- Clearing cells in a Markdown table without outer pipes keeps neighbouring values in their columns. You can edit missing cells in short rows and use the arrow keys to reach them
- Inline images, reference links and hard line breaks stay in place when you edit a paragraph. Delete removes an inline image in one step
- Combining bold, italic and inline code keeps formatting markers out of the rendered text
- Selecting text in a Markdown code block works even when you drag into the margin. To remove the whole block, click the bin beside Copy, choose Delete code block from the context menu or press Delete with the code empty or fully selected
- In code blocks, Tab and Shift-Tab indent and outdent lines. Pasting a matching Markdown fence keeps the following text outside the block
- Backspace and forward Delete rejoin adjacent paragraphs or sibling list items. You can type over a selection spanning several table cells and keep typing after deleting a table
- Numbered list markers keep a consistent colour when you select several rows. Clicking between checklist rows immediately puts the caret in the nearest row
- The Markdown toolbar and outline button stay in place when you scroll past the top or bottom of a note
- In Markdown Document view, you can delete or type over a selection that spans paragraphs and lists. Undo restores the text and the selection
- Editing indented code keeps the code box, Copy button and original indentation. Wrapped paragraphs, multi-paragraph quotes and longer list items stay formatted as you type
- Clicking between tasks, beside a checkbox or on a table border keeps the list or table formatted
- Undo keeps edits to different rows separate and works after switching tabs or Markdown views
- Undo restores the caret or selection in Markdown Document view so you can keep typing after undoing a deletion
- In Markdown Document view, Backspace removes an empty list item and Return on an empty item ends the list. Arrow keys move between paragraphs, list items, code blocks and table cells. Empty checkboxes keep their own line
- The tab menu shows a checkmark when Force plain text is on and refreshes the format when you toggle it
- The Markdown view switcher follows the active pane, even when you open and close a tab quickly. Turning off Force plain text brings it back immediately for Markdown notes
- Files that cannot be read as UTF-8 show an error and leave the current tab intact (#131)
- Typing with a modifier or using a key combination interrupts a triple-tap shortcut (#132)
- Saving a file and immediately undoing an edit no longer triggers a false external change warning
- Markdown notes in the same folder can render independently without writing a hidden HTML file beside them
- Clicking the menu bar icon with the editor in front opens the menu without flashing the window
- Opening Settings no longer changes the login item, and Itsypad respects the menu bar visibility setting on launch

## 1.20.0

Features:
- In-app updates via Sparkle for direct downloads – automatic update checks (toggleable in Settings → General → About) and one-click installs from "Check for updates..."

Improvements:
- Dark mode, tinted, and clear app icon variants

## 1.19.0

Features:
- Right-click (or Control-click) the menu bar icon to open the menu. Left click still shows the window (#125, thanks @ashugg)

Fixes:
- Clipboard history no longer keeps copies that apps mark as concealed or transient, such as passwords copied from a password manager. Entries already in the history stay until you delete them (#107, thanks @uheinem)
- The clipboard's Images filter now shows when it's on (#118, thanks @Doocter)
- A single tap of ⌥ on a keyboard shared from another Mac with Universal Control no longer counts as a triple tap and opens Itsypad – macOS delivers the tap three times at once, and each was counted. Recording a triple-tap shortcut in Settings had the same problem

Improvements:
- Filled menu bar icon

## 1.18.0

Features:
- Indent and outdent lines with ⌘] and ⌘[, also available in the Edit menu (#119, thanks @ashutoshpw)

Fixes:
- Markdown notes with code blocks no longer lose the preview or get re-highlighted as source code as the block grows (#120, thanks @ashutoshpw)
- Mouse-wheel scrolling now scrolls the tab bar when tabs overflow (#121, thanks @ashutoshpw)

## 1.17.0

Fixes:
- iCloud sync now receives remote changes without relaunching the app (push notification registration and fetch on activation)
- iCloud sync conflict resolution no longer re-uploads stale content, which could revert newer edits made on other devices
- Closing a tab via "Save" no longer destroys the tab when the save panel is cancelled or the write fails
- An unreadable session or clipboard file is backed up instead of being overwritten with an empty one
- Clipboard monitoring no longer leaks pollers on settings changes (previously kept recording history even when turned off)
- Clipboard entries evicted by the history limit are now also deleted from iCloud
- Re-copied image entries no longer lose their image when the original entry is deleted
- Fixed text corruption and cursor misplacement in checkbox, indent and line operations on lines with emoji
- Undo no longer corrupts text after a file is reloaded from disk or updated by iCloud sync
- Fixed a memory leak in syntax highlighting (one full-document copy per keystroke)
- Language auto-detection no longer freezes the app after pasting very large documents
- File save failures now show an alert instead of failing silently
- Links now open with Cmd+click, so link text can be selected and edited normally
- Fixed a race in external file change watching
- Markdown previews in split panes no longer show stale content

## 1.16.0

Features:
- Search across all open tabs with ⇧⌘F or the toolbar search icon
- Tab statistics in the right-click menu – word, character, sentence, paragraph and line counts, reading time and file size

Fixes:
- Files opened from the file browser now open in Itsypad for all supported formats instead of an external app
- Always on top now persists between restarts (#105)
- Enlarged the click area of the new-tab + button (#100)

## 1.15.0

Features:
- Filter clipboard history to images only (#89)
- Switch tabs with Cmd+Shift+] and Cmd+Shift+[ (Ctrl+Tab / Ctrl+Shift+Tab still work) (#97)

Fixes:
- Markdown tables now trigger markdown auto-detect, enabling the preview button (#96)
- Don't prompt to save an empty unsaved scratch tab on close (#94)
- Auto-close brackets no longer inserts a closing bracket when typing before existing text (#90)
- Respect user-defined macOS Text Replacements in the editor (#90, #98)

## 1.14.0

Fixes:
- Fixed line numbers misaligned with text at larger line spacing values
- Fixed line numbers jumping when typing or pressing enter
- Fixed current line highlight only covering first visual line of wrapped lines
- Fixed cursor not restored when switching from clipboard back to an editor tab

## 1.13.0

Features:
- File browser sidebar – toggle with Cmd+B, open a folder and browse files in a tree view
- New lines now inherit correct line spacing immediately

Fixes:
- Fixed scroll jumping when typing at end of long files
- Fixed line numbers disappearing after editing
- Fixed current line highlight covering two lines on the last line

## 1.12.0

Features:
- Auto-detect markdown from content in scratch tabs (bold, headings, checklists, links, highlights, blockquotes)

Fixes:
- Fixed current line highlight showing on wrong line after edits
- Fixed Cmd-A select all hiding text when current line highlight is enabled

## 1.11.0

Features:
- Spell checking setting for plain text and markdown tabs
- Option to create a new empty tab on launch if none exists (#61)

Fixes:
- Fixed line number gutter desync when scrolling plain-text lines that begin with digits
- Fixed markdown preview button not appearing in toolbar when opening a .md file via drag-and-drop (#78)

## 1.10.0

Features:
- Drag-and-drop file opening now works even when no tabs are open (#70)
- Plain text toggle in the tab context menu (#69)
- `==highlight==` markdown syntax support (#65)

Fixes:
- Fixed French translations and localized the "Untitled" tab name (#67)

## 1.9.7

Fixes:
- Fixed clipboard shortcut still activating after disabling clipboard manager (#60)
- Fixed close button on tabs not responding to clicks (#62)

## 1.9.6

Features:
- Middle-click on a tab to close it (#55)

Fixes:
- Fixed files not opening when launched via `open -a Itsypad file.txt` with the app not running (#52)
- Fixed oversized dock icon on macOS Sequoia and Sonoma (#58)

## 1.9.5

Features:
- Menu bar icon now shows the window directly when Itsypad is hidden, and shows the menu only when the window is already active (#47)

## 1.9.4

Fixes:
- Fixed the app occasionally jumping to the foreground with no user interaction – the window restore logic now only activates when the frontmost app terminates, not background processes (#51)
- Fixed clearing the global shortcut not persisting across app restarts – the default triple-tap shortcut would silently reappear on relaunch (#50)

## 1.9.3

Features:
- The app now moves to the currently active desktop when activated via the hotkey, instead of switching back to the desktop where it was last visible

## 1.9.2

Features:
- Added a welcome tab with a markdown checklist on first launch to help new users discover features

## 1.9.1

Fixes:
- Fixed markdown preview showing a blank panel when toggled on a file tab – the sandbox blocked writing the temp HTML file next to the user's document; now writes to the app container instead

## 1.9.0

Features:
- Localization – the app is now fully localized in 12 languages: English, Spanish, French, German, Russian, Japanese, Simplified Chinese, Traditional Chinese, Korean, Portuguese (Brazil), Italian, and Polish

## 1.8.3

Fixes:
- Fixed tabs and clipboard history lost when switching from the direct-download version (≤1.6.0) to the App Store version – legacy iCloud KVS data is now imported on first launch

## 1.8.2

Fixes:
- Fixed pinned tabs not persisting between app restarts – pin state is now saved to the session file and restored on launch
- Fixed local tabs being overwritten or deleted by stale CloudKit data during first sync after upgrade from 1.6.0 to 1.8.x – local state is now treated as authoritative until the first sync cycle completes
- Fixed tabs and clipboard history lost when upgrading from 1.6.x to 1.8.x – session data is now migrated from the non-sandboxed path to the sandboxed container on first launch

## 1.8.1

Features:
- Added pin/unpin tab option to the tab context menu – pinned tabs stay fixed at the right end of the tab bar, with Clipboard always rightmost

Fixes:
- Pinned the Clipboard tab so it always stays visible at the right end of the tab bar (#38)

## 1.8.0

Features:
- Added Help menu with links to the Itsypad website, release notes, and issue tracker
- Added Labs settings tab with Even Realities G2 glasses sync

## 1.7.1

Features:
- Frontmatter support – YAML frontmatter blocks (`---` delimited) at the top of markdown files are now stripped from the rendered preview instead of being rendered as broken HTML (#32)

## 1.7.0

Features:
- Migrated iCloud sync from NSUbiquitousKeyValueStore to CloudKit with CKSyncEngine – per-record incremental sync replaces full-data rewrites, no practical size limit, native deletion handling (no more tombstones)
- Clipboard sync limit removed – all 1,000 entries now sync (was capped at 200 due to KVS 1MB limit)
- Added App Store distribution support with dual entitlements and scheme configuration

## 1.6.1

Fixes:
- Fixed plain text with common English words (`this`, `is`) being false-positive highlighted as Kotlin or C#

## 1.6.0

Features:
- Auto-delete clipboard history – configurable interval (1 hour to 30 days) in Settings → Clipboard → History; prunes expired entries on launch, periodically, and on setting change; syncs deletions to iCloud
- Added Solarized syntax theme (light and dark variants)
- Cross-device clipboard delete/clear – deleting or clearing clipboard entries now syncs across devices via tombstones (`deletedClipboardIDs`), matching the existing tab tombstone pattern

Fixes:
- Fixed clicking the same clipboard entry repeatedly creating duplicate entries at the top of the list
- Fixed clipboard duplicates caused by Universal Clipboard round-trip – merge now skips cloud entries whose text already exists locally

## 1.5.1

Fixes:
- Fixed tab content disappearing after closing a split pane on macOS 14 and 15 (#24)
- Fixed plain text (emails, short notes) being false-positive highlighted as Swift

## 1.5.0

Features:
- Markdown preview – toggle a side-by-side rendered preview for `.md` tabs via View → Toggle preview (⇧⌘P) or the toolbar button; live-updates as you type, uses the active syntax theme for code block highlighting, renders local images, opens links in the default browser
- iCloud sync now includes clipboard history – text-only entries sync across devices via the same iCloud KV store used for scratch tabs
- Unified sync manager (`ICloudSyncManager`) replaces the previous per-store sync orchestration

## 1.4.5

Fixes:
- Fixed ghost line appearing at the bottom of the editor when deleting text with backspace (word-wrap redraw regression)
- Fixed email addresses triggering false syntax highlighting (e.g. `@domain` highlighted as Swift)

## 1.4.4

Features:
- Configurable line spacing and letter spacing in Settings → Editor (#19)

Fixes:
- Fixed plain text (emails, notes) being false-positive syntax highlighted due to common English words overlapping programming keywords

## 1.4.3

Fixes:
- Theme now updates when switching macOS appearance while set to "system" (#20)
- Clickable URLs no longer include trailing punctuation from markdown links (#18)
- Language auto-detection on paste now works reliably — removed brittle custom heuristics in favour of highlight.js auto-detect restricted to supported languages
- Detected language now propagates to the syntax highlighter (was silently dropped before)
- Fixed thread safety issue between language detection and syntax highlighting

## 1.4.2

Fixes:
- Clipboard view mode (grid/panels) now updates immediately when changed in settings
- Removed GitHub syntax theme (rendering glitches)

## 1.4.1

Fixes:
- Clipboard search field now always receives focus when the clipboard is shown via hotkey (#16)
- Window no longer pops to front when quitting another app while dock icon is visible (#17)

## 1.4.0

Features:
- Syntax theme picker — choose from curated highlight.js themes in Settings → Appearance: Atom One, Catppuccin, Gruvbox, IntelliJ / Darcula, Itsypad (default), Stack Overflow, Tokyo Night, Visual Studio
- Each theme has dark and light variants that switch automatically with system appearance

Fixes:
- Theme switching — appearance changes (dark → light) now update editor content immediately instead of requiring a manual theme re-select
- Clipboard background now matches the active syntax theme
- Indenting a numbered list item with Tab resets the number to 1 (new sub-list)

## 1.3.0

Features:
- Always on top — pin the window above all other windows via View → Always on top (⇧⌘T)
- Check for updates — "Check for updates..." in the app menu and status bar menu checks GitHub releases and shows an alert when a new version is available
- Tab switching shortcuts — ⌘1–9 to jump to tabs by position in the editor (excludes clipboard tab)
- Split pane shortcuts — ⇧⌘D to split right, ⇧⌃⌘D to split down
- Clickable links — URLs in plain text and markdown tabs are highlighted and underlined; click to open in browser
- Clipboard settings tab — dedicated settings pane for all clipboard options, moved out of General
- Grid/panels toggle — switch between grid tiles and full-width panel rows in clipboard view
- Configurable preview lines — adjust how many lines of text are shown in clipboard cards (1–20)
- Configurable font size — adjust clipboard card text size (8–24pt)
- Keyboard navigation — arrow keys to move between clipboard items, Enter to copy, Space to preview, Escape to deselect
- Preview navigation — arrow keys change the previewed item while the overlay is open, Space toggles it closed
- Quick-access shortcuts — ⌘1–9 to copy the Nth visible item, ⌥1–9 to copy and paste it into the previously active app
- Default action setting — choose whether clicking or pressing Enter copies to clipboard (default) or pastes into the active app

Improvements:
- Editor performance — reduced input lag by limiting layout recalculation to visible range, tracking line highlight range instead of full-document attribute removal, and debouncing language detection

## 1.2.0

Features:
- Lists and checklists — bullet lists (`- `, `* `), numbered lists (`1. `), and checklists (`- [ ] `, `- [x] `) with auto-continuation on Enter, empty-item exit, Tab/Shift+Tab indent/outdent, Cmd+Return to toggle checkboxes, clickable checkboxes, Cmd+Shift+L to convert lines to/from checklists, Cmd+Option+Up/Down to move lines, strikethrough+dimmed styling for checked items, and wrapped-line alignment past the bullet

## 1.1.0

Improvements:
- Replaced Highlightr and tree-sitter with a lightweight custom highlight.js wrapper — fixes broken syntax coloring from compound CSS selectors in highlight.js v11, now correctly highlights all 185+ languages
- Language detection now uses highlight.js auto-detect as the primary content-based detector, replacing brittle hand-written scoring heuristics
- Added zoom preview for clipboard tiles — hover a tile and click the magnifying glass icon to view full content in a near-fullscreen overlay with rounded corners, scrollable text, and a copy button
- Added promotion section for other macOS apps
- Enabled window minimize (yellow traffic light button)
- Added standard Hide (Cmd+H), Hide others (Option+Cmd+H), and Show all menu items

Bug fixes:
- Fixed dock icon appearing when window is active even with "show in dock" disabled
- Fixed drag-and-drop files to dock icon not opening them (missing document type declarations)
- Fixed plain text being misdetected as code when mentioning keywords like `#include` or `:=`
- Fixed Python code starting with `import` not being detected as Python
- Fixed I-beam cursor appearing on clipboard tiles

## 1.0.5 (unreleased)

Improvements:
- Added zoom preview for clipboard tiles — hover a tile and click the magnifying glass icon to view full content in a near-fullscreen overlay with rounded corners, scrollable text, and a copy button

## 1.0.4

Bug fixes:
- Fixed plain text with bullet dashes being misdetected as markdown
- Removed iCloud debug logging

## 1.0.3

Bug fixes:
- Fixed inactive pane colors in split view — unfocused split panes now keep their themed tab bar color instead of turning gray; only the accent strip on the selected tab desaturates in unfocused panes

## 1.0.2

Bug fixes:
- Fixed clicking in editor area not switching active pane in split view
- Fixed clipboard tab jumping to a different pane after app restart

## 1.0.1

Bug fixes:
- Fixed dock icon click not showing window after hotkey hide
- Fixed app not launching from Finder (missing NSPrincipalClass)
- Fixed iCloud sync not updating tabs in the UI when changes arrived from another device
- Fixed iCloud sync toggle not persisting across app restarts
- Fixed editing conflict where two devices would overwrite each other's changes
- Fixed closed tabs reappearing after being deleted on another device
- Fixed line numbers not rendering when tab content was updated via iCloud sync

Improvements:
- Split pane layout now persists and restores across app restarts
- iCloud sync now fetches latest data when the app becomes active
- iCloud sync now pulls existing cloud data immediately when first enabled
- Added "Last synced" indicator in settings when iCloud sync is enabled

## 1.0.0

Initial release.
