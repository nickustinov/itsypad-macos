# Itsypad for Mac 2.0 release checks

**29 December 2026.** The [2.0.0 DMG](https://github.com/nickustinov/itsypad-macos/releases/tag/v2.0.0) is live. Mac App Store build 200002 was submitted for review. The unchecked items below still need manual verification.

## Distribution checks for build 200002

- All 687 tests passed locally. The [Intel Mac CI run](https://github.com/nickustinov/itsypad-macos/actions/runs/52509975406) passed on the tagged commit.
- Apple notarized the disk image. Gatekeeper accepted both the stapled DMG and the app inside. The public download matched the signed file byte for byte.
- The [live Sparkle feed](https://itsypad.app/appcast.xml) matched the published feed. The update signature verified against the installed app's public key. An end-to-end update from 1.x still needs testing.

## Release checklist

- [ ] No known loss or corruption of notes, crashes, hangs, or editing failures that require reopening the tab. Any such failure blocks release. Record the steps, add a regression test, fix it, and restart both exploratory passes.
- [x] All SwiftPM and app-hosted tests pass on the same source. Investigate intermittent failures, including those that pass on retry.
- [ ] Two consecutive exploratory passes on the same candidate find no new serious bugs. Change files, windows, keyboard flows and action order between passes.
- [x] Data from 1.18 and 1.20 survives loading, saving and reopening in 2.0 in an isolated profile.
- [ ] Verify a packaged upgrade with disposable 1.x profiles, including sandbox bookmarks, settings and real sync between two test devices. Check the oldest supported macOS (14) and a current Mac.
- [ ] Smoke-test both distribution builds. Check install, launch at login, start hidden, signing, entitlements and the direct build's updater.
- [ ] Use the same candidate for several days of normal work. Document any remaining cosmetic issues and decide explicitly whether to defer them.

## Markdown checks for build 200002

On macOS 15, drag across a list while editing its middle item. Check that the rows stay in place and only the selected items change when switching list styles. Use Shift-Up and Shift-Down from an empty paragraph. With no active editor, use Select All, type a replacement and undo it.

## Stabilization checks on 28 December

- All 685 tests passed in both SwiftPM and the Xcode app host on the same source. The App Store debug configuration also built for Apple silicon. The preceding 684-test version passed three consecutive Xcode iterations before the final empty list item fix.
- The native editing tests used an in-memory copy of `TEST.md` for clicks, typing and Undo, plus temporary copies for five save and reopen cycles. Queued typing with Undo and Redo passed. Ten generated documents (seeds 51–60) passed 25 edits each, including LF and CRLF inputs.
- Regression tests cover link definitions, image drop positions, code and list boundaries, table header deletion, line endings, link field Undo, Save As conflicts and recovery after a failed backup.
- Tests used simulated sync events and a private pasteboard. Before release, check relative images after a sandboxed relaunch (#6), iCloud account changes and large records on test devices (#24), and rapid switching from excluded apps with a real pasteboard (#25). The two exploratory passes remain open.

## Earlier evidence

Local checks use Apple silicon, macOS 27.3.1 and Xcode 27.3. AppKit tests send input into Itsypad windows and check the backing text and file contents. They do not exercise physical trackpads, other apps taking focus, VoiceOver or system input methods.

- Built both Release configurations for arm64 and x86_64. Verified both Apple Development signatures, version 2.0.0 (200001) and a macOS 14.0 deployment target. Compared the bundled Markdown scripts and stylesheet to the tested source. Sparkle was present only in the direct build. Distribution signing and packaging remain open.
- All 645 tests passed in both debug and optimized SwiftPM builds. Three iterations in the Xcode app host passed all 1,935 test executions with no skips. This includes 147 native Markdown interaction tests per run, plus checks for the folder sidebar, search, Go To, settings, launch behaviour, status button, clipboard and session persistence. Six Bonsplit tests passed separately.
- In an isolated Markdown window, selected the last two characters of a checklist item. Inserted and removed 12 other notes via simulated cloud events and renamed the selected note. The next keystroke replaced the selected characters. Undo, Redo and reopening preserved the expected text and line endings.
- Repeated the checklist and two interrupted-save checks in ten fresh test processes. Each run also made 30 randomized changes in headings, lists, body text, quotes, code and tables, comparing the Markdown after each edit. All 300 changes matched. Rechecked both file conflict choices and the two 44-tab upgrade samples after the storage fixes.
- A 61-minute automated run completed 186 rounds on successive editor builds. All 186 file round-trip checks passed. Rounds 75 and 83 reproduced a scrolling failure after resize. All later rounds passed after the fix. The final Tab implementation ran for the last 22 rounds. The Shift-arrow changes came afterwards.
- All 1,600 sequences across 40 randomized sessions passed after the Tab fix. A further 720 sequences across 18 sessions passed after adding Shift-arrow movement between paragraphs. Combined typing, indentation, selection, list conversion, code deletion, table operations, formatting, resizing and undo. Checked the first and last blocks and required every undo sequence to recover the original note.
- In an editor window, typed three new paragraphs. Selected the first two with Shift-Up, deleted them, restored them with Undo, shrank the selection and replaced just the second paragraph. The first and third stayed intact.
- Used an isolated editor window at 777 and 395 points to move checklist items, indent a numbered item, continue numbering after Return, edit code, create a table row with Tab and return to the previous cell with Shift-Tab. Compared the saved Markdown before and after a round trip through Source. Restarting the separate preview preserved the selected tab, unsaved text, dirty flag and document mode.
- The Tab change initially failed two table tests that dispatched key events directly to cells. Handling the event during capture fixed those cases while keeping native table navigation working. Both original assertions and the native tests remain in the suite.
- Generated 44 tabs with each version's original Codable types from `v1.18.0` and `0401def` (1.20). Each session included a pinned scratch note, a dirty Markdown tab whose file differed on disk, CRLF, emoji, two panes and clipboard history. Compared the migrated data on load and after two save/reopen cycles. The file on disk stayed unchanged. Pinning a migrated clip survived both cycles.
- Checked both choices in the external-file conflict dialog. Keeping the edit left the other writer's file untouched until Save. Reloading discarded stale undo history. Another external change still appeared in the editor.
- Tested notes of 100, 1,000 and 5,000 sections at 395 pt, typing near each end and undoing at the top. A separate input check queued 208 keystrokes per block type in paragraphs, headings, lists, quotes, code and table cells. Verified 70 Unicode selections and Undo against the original UTF-8 bytes.
- Probed 128 editable targets in a long Markdown reference, 63 in a feature sample and 54 in an irregular note at 390, 720 and 1,050 pt. The irregular note included nested tasks, continuations, ragged tables, escaped pipes and an unfinished fence.
- The [testing guide](CONTRIBUTING.md) covers the test commands and the optional local Markdown fixture. Use copies for destructive testing and compare saved bytes with an independently constructed expected file.

## Regressions fixed during the session

### Saving, sync and upgrades

The [testing guide](CONTRIBUTING.md#save-sync-and-recovery-checks) includes the command for these 113 tests. Cloud events and failures are simulated locally. The Save As tests substitute a destination for the system picker so they can close or move a tab before the picker returns.

| Reproduction | Expected behavior | Regression test |
| --- | --- | --- |
| Reorder or remove the selected tab during Save As | Save the intended note. If it disappeared, leave the destination untouched. | `testSaveAsFollowsNoteWhenTabsMoveDuringPanel` and `testSaveAsDoesNotOverwriteDestinationIfTargetDisappears` |
| Save a scratch note to disk, type more and receive an edit and a deletion for the old scratch ID | Reopening restores the unsaved draft and the saved file retains its original bytes | `testCloudChangesAfterSaveAsLeaveLocalDraftIntact` |
| Receive an identical newer revision, restart and receive an older edit | Preserve the newer note. Also apply changes to the language lock and Unicode encoding. | `testCloudUnchangedRevisionRejectsDelayedEditAfterRestart` and `testCloudUpdatesRespectLanguageLockAndExactUnicode` |
| Add, rename or remove synced tabs while editing | Preserve keyboard focus and selection. When the current note disappears, restore the visible neighbour or create an editable blank tab. | `testCloudInsertKeepsTypingInOriginalTab`, `testCloudRenameKeepsEditorSelection`, `testCloudRemovalKeepsSessionAndEditorOnSameNeighbor` and `testCloudRemovalOfLastNoteLeavesEditorUsable` |
| Replace an open file with invalid UTF-8 or remove it for 600 ms, then save valid Markdown | Keep the current view until valid text arrives. Preserve the cursor and resume watching. The retry window for a missing file is about two seconds. | `testEditorNoticesValidReplacementAfterUnreadableAtomicSave` and `testEditorNoticesReplacementAfterTemporaryRemoval` |
| Migrate a truncated file, a cleared local file or two clipboard images with conflicting names | Preserve both originals on failure. Keep the local edit, restore the selected note and allow a safe retry. | `testMigrationPreservesBothFilesWhenEitherIsUnreadable`, `testMigrationPreservesClearedFileAndReplacesOnlyEmptyScratch` and `testLegacyClipboardRetryKeepsImagesAndIndexUntilBothAreSaved` |
| Simulate a full disk or missing destination during an old iCloud import | Keep both cloud keys and retry after the write succeeds. Repeating an import does not duplicate entries. | `KVSMigrationTests`, `testLegacyCloudImportRetriesWriteBeforePublishingTabs` and `testLegacyCloudClipboardImportRetriesFailedWrites` |
| Restore two damaged sessions in succession | Preserve a separate recovery copy of each file before saving again | `testSecondCorruptSessionPreservesEachRecoveryCopy` |

### Markdown editing

| Reproduction | Expected behavior | Regression test |
| --- | --- | --- |
| Click a task in a list containing a continuation paragraph or code | Edit the label, toggle the correct checkbox and keep neighboring blocks intact | `testNativeLooseChecklistWithCodeAndContinuation` |
| Press Return at the end of a task with children | Insert the next task after the children. Backspace cancels an empty task. | `testNativeReturnAfterLooseTaskPlacesSiblingAfterChildren` |
| Shift-select checked items above an unchecked one, delete, undo and type | Keep the final item's own checkbox state | `testNativeShiftSelectLooseTasksAcrossRows` |
| Resize a wrapped document and switch modes near the middle and bottom | Keep the same passage visible, including when a scroll immediately follows a resize | `testNativeWrappedPassageSurvivesResizeAndModeSwitch` and `testNativeScrolledPassageSurvivesModeSwitch` |
| Press Shift-Down or Shift-Up across wrapped paragraphs, headings and lists | Extend one visual line at a time. Reverse direction to shrink the selection, then type or delete. | `testNativeShiftDownAcrossParagraphsAndBack`, `testNativeShiftDownThroughHeadingAndList` and `testNativeShiftOutOfListAndBackToParagraph` |
| Select from a new paragraph or shrink a restored selection after Undo | Keep the caret editable and preserve untouched paragraphs, formatting and line endings | `testNativeShiftDownAfterReturnAndTyping`, `testNativeShiftReplaceFromEmptyParagraphAndUndo` and `testNativeShiftDownThenShrinkInsideParagraphAfterUndo` |
| Press Return, Tab and type in a list | Keep focus on the new child item. Backspace on an empty draft leaves the source untouched. | `testNativeTabAfterReturnCreatesNestedDraft` and `testNativeTabRespectsFirstRowAndCancelsDraft` |
| Select rows by dragging or Shift-Up, then Tab, Shift-Tab and Undo | Keep the selection and move any nested rows, code or continuations with their parent | `testNativeTabMovesSelectedListRows`, `testNativeTabAfterTypingAndDrag` and `testNativeTabMovesLooseTaskWithCodeAndContinuation` |
| Press Tab in a paragraph, quote, heading, code block and table | Keep focus. Use the editor's indent in text and code. Move to the next cell in a table. | `testNativeTabInTextKeepsFocus`, `testNativeTabPersistsBetweenWordsAndKeepsFormatting`, `testNativeCodeIndentThenTypeAndUndo` and `testNativeTableWorkflow` |
| Indent a source selection with emoji and mixed line endings, then outdent | Restore the exact bytes. Shift-Tab outdents even when the keyboard sends the ordinary Tab character. | `testIndentSelectionPreservesMixedTerminatorsAndEmoji` and `testMarkdownSourceTabAndBacktab` |

## Candidate walkthrough

Repeat the steps below twice, changing the order, note and window size. A change to the candidate resets the count. The local automated sessions and targeted editor checks above do not count as complete walkthroughs.

| Pass | Build and macOS | Result |
| --- | --- | --- |
| 1 | Pending | Include a packaged upgrade, a long Markdown file and light appearance |
| 2 | Pending | Include a fresh profile, a scratch note, dark appearance and a narrow window |

1. Open a copy of a long note in Document. Select across paragraphs, lists, quotes and code in both directions. Type over it, delete, undo, redo, and type again. Check text, selection, cursor and scroll position.
2. Continue a task list, nest the draft with Tab, then outdent with Shift-Tab. Back out of an empty task, shift-select items, move them together, convert list types, and navigate with arrows. Select code, move over Copy, edit it and delete the block. Exercise links, images, inline styles, escapes, nested formatting and keyboard shortcuts.
3. Insert a table, paste into cells, navigate with Tab and arrows, change rows and columns, and undo. Include missing cells, escaped pipes and tables without outer delimiters.
4. Switch between Source, Document and Split. Resize, move between tabs and panes, save, close, reopen and compare the file. Repeat with an external edit, choosing each side of the conflict prompt on separate copies.
5. On two disposable profiles with sync enabled, let the same scratch note arrive on both Macs. On one Mac use Save As, then type more without saving. On the other Mac edit and delete the original scratch note. Check the first Mac retains the draft after relaunch and that the file on disk still contains only the saved text.
6. Check scratch notes, folder sidebar, search, Go To, settings, menu bar, shortcuts, clipboard exclusions and pins. Test launch and quit with unsaved edits. Repeat with light and dark appearance, a narrow window and a long note.

Record the build, platform, steps, result and any remaining risk for each pass. Keep real notes and clipboard contents out of test reports.
