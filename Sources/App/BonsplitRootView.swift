import SwiftUI
import Bonsplit

struct BonsplitRootView: View {
    let coordinator: EditorCoordinator

    var body: some View {
        BonsplitView(controller: coordinator.controller) { tab, paneId in
            let isSelected = coordinator.controller.selectedTab(inPane: paneId)?.id == tab.id

            Group {
                if tab.id == coordinator.clipboardTabID {
                    ClipboardTabView(theme: clipboardTheme, isSelected: isSelected)
                } else if let state = coordinator.editorState(for: tab.id) {
                    if let page = coordinator.markdownPage(for: tab.id) {
                        if isSelected {
                            let document = MarkdownPreviewView(page: page, textView: state.textView, theme: coordinator.cssTheme) { offset in
                                coordinator.showMarkdownSource(for: tab.id, at: offset)
                            }.id(tab.id)
                            if page.mode == .split {
                                HSplitView {
                                    EditorContentView(editorState: state, isSelected: true).frame(minWidth: 140)
                                    document.frame(minWidth: 140)
                                }
                            } else {
                                document
                            }
                        }
                    } else {
                        EditorContentView(editorState: state, isSelected: isSelected)
                    }
                } else {
                    Text(String(localized: "editor.tab_not_found", defaultValue: "Tab not found"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } emptyPane: { paneId in
            Text(String(localized: "editor.no_open_tabs", defaultValue: "No open tabs"))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var clipboardTheme: EditorTheme {
        coordinator.cssTheme
    }
}
