# Contributing to Itsypad

Contributions are welcome – bug reports, fixes and features alike. Recent releases have shipped community fixes, and more are appreciated.

## Before you start

- For bug fixes, just open a PR – an issue first is nice but not required.
- For new features or larger changes, open an issue first so we can agree on the approach before you invest time.

## Getting set up

```bash
xcodegen generate
open itsypad.xcodeproj
```

Requires macOS 14+, Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Run `xcodegen generate` again after changing `project.yml` or adding/removing source files.

## Rules

1. **Tests pass and new logic is tested.** Run the full suite (`xcodebuild -scheme itsypad -configuration Debug test` or ⌘U) before opening a PR. Bug fixes include a regression test; new behaviour includes coverage.
2. **Fix root causes, not symptoms.** If a fix only patches the reported path, check the sibling paths too.
3. **Localize all user-facing strings.** Use `String(localized:defaultValue:)` with structured `{area}.{context}.{name}` keys (see the localization section in the README). Build once so Xcode populates `Localizable.xcstrings` – translations into the other languages are handled after merge, so English is enough in a PR.
4. **No dead code, no speculative abstractions.** Remove unused code; don't add flexibility nothing uses yet.
5. **Keep PRs focused.** One fix or feature per PR, with a description of the root cause and how you verified the change. Don't bump the version or edit the changelog – that happens at release time.
6. **Match the house style.** European-style titles (not American Title Case), en dashes (–) not em dashes (—), and code that reads like the surrounding code.
7. **No co-authorship lines** in commit messages.

## Save, sync and recovery checks

Run the storage and file-watcher tests with temporary notes. They use simulated cloud records and an in-memory copy of the old key-value store.

```bash
swift test --filter 'TabStoreTests|ClipboardStoreTests|FileWatcherTests|KVSMigrationTests'
```

For Save As, change the open tabs while the location picker is waiting. Check which bytes reached the destination and which tab was marked clean. After an external edit, check the text view, selection, dirty flag and file again after reopening. For migrations, test a failed write followed by a retry. The original data should remain recoverable and each item should appear only once.

## Markdown editing checks

Run `swift test --filter MarkdownWebViewTests` for quick feedback. Before shipping an editor change, also run the suite inside the Xcode app host. The AppKit event loop can group edits differently there. This command repeats the suite three times and keeps the results in Xcode.

```bash
xcodegen generate
xcodebuild test -scheme itsypad -destination 'platform=macOS' -test-iterations 3
```

The tests send mouse and keyboard events to local windows with sample notes. They check the focused row or cell, selection, checkbox state and exact Markdown after edits, Undo, Redo and view changes. Add a regression for each new failure in `Tests/MarkdownEditingUITests.swift` or `Tests/MarkdownInteractionTests.swift`. Include the actions leading up to it, especially clicks in whitespace and changes of focus.

For selections spanning several blocks, test both drag directions with the starting or ending block already in edit mode. Check the selection before typing, the surrounding Markdown after replacement and the restored selection after Undo. Include a drag that stops at the very start of the next heading.

Run `swift test --filter testNativeReviseTripNotesInOneSession` to exercise a checklist, a code block and a table with one undo stack across a window resize. When checking a new editing gesture, try it on the first drag into a rendered block and again with the caret already inside. Release in the margin, then type immediately. Repeat after changing the length of a preceding paragraph, which shifts every later source position.

To check an existing Markdown document at 390, 720 and 1050 pt, run the following command with a local file. The test edits an in-memory copy, checks the caret and layout, types one character in each heading, paragraph, list label, table header, table cell and code block, then undoes the change. It keeps the original file untouched.

```bash
ITSYPAD_TEST_MARKDOWN_PATH="$HOME/Local/TEST.md" swift test --filter MarkdownWebViewTests.testNativeEditEachRenderedBlock
```

For a longer session, repeat the file test with the same example. Each round puts a checklist, a table and a fenced code block before the example in a temporary file. The test changes window width, edits every body cell, adds rows and columns, checks Undo and Redo, switches views and tabs, compares saved bytes twice and restores the session. Rounds vary line endings, outer pipes and click positions. Omit the path to use the built-in sample. The regular suite runs one round.

```bash
ITSYPAD_TEST_MARKDOWN_PATH="$HOME/Local/TEST.md" ITSYPAD_MARKDOWN_ROUNDS=30 swift test --filter MarkdownWebViewTests.testNativeMarkdownFileRoundTrip
```

The [2.0 release checks](QA.md) include a longer run that varies the window, click position, selection, text and Undo sequence. Each seed makes 25 edits in one document and compares every edit against the expected UTF-8 bytes. The regular suite runs one seed. To replay a failure, set `ITSYPAD_MARKDOWN_SEED` to the reported seed and omit `ITSYPAD_MARKDOWN_SEEDS`.

```bash
ITSYPAD_MARKDOWN_SEED=1 ITSYPAD_MARKDOWN_SEEDS=50 swift test --filter testNativeVariedEditsAcrossBlocks
swift test --filter testNativeQueuedTypingUndoAndRedo
```

For inline formatting changes, run `swift test --filter testInlineFormatRangesRoundTripThroughDocumentRenderer`. It applies each style to every nonblank range with no leading or trailing whitespace in a set of examples. It checks both the rendered paragraph and the text you get when reopening the editor. Keep a native mouse or keyboard test for selection and focus as well.

For scroll changes, run `swift test --filter testNativeScrolledPassageSurvivesModeSwitch`. This checks source offsets in a long note, then repeats the Document to Split transition in a narrow pane to catch cumulative drift. The views share a Markdown block position, so line wrapping can change where that block starts.

On a failed GitHub Actions run, download `Itsypad-test-results` and open `Itsypad.xcresult` in Xcode. Look for the interaction trace and viewport under the failing test. If the process crashed, start with the crash report.

Before release, try the packaged app on the oldest supported macOS and a current Mac. Check trackpad selection and scrolling, input methods, VoiceOver and window focus. Save a copy of a real note, reopen it in Source and compare the file with the expected edits.

## Both distribution flavours

The app builds as two schemes from one codebase: `itsypad` (direct/DMG) and `itsypad-appstore` (App Store, `APPSTORE` compilation condition). If your change touches entitlements, sandboxing or platform APIs, make sure both still build.
