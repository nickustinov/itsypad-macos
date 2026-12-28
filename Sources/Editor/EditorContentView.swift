import Cocoa
import SwiftUI

struct EditorContentView: View {
    let editorState: EditorState
    let isSelected: Bool
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        let width = settings.focusMode ? settings.focusWidth : 0
        EditorSurface(editorState: editorState, isSelected: isSelected)
            .frame(maxWidth: width > 0 ? CGFloat(width) : .infinity)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: editorState.highlightCoordinator.theme.background))
    }
}

private struct EditorSurface: NSViewRepresentable {
    let editorState: EditorState
    var isSelected: Bool

    final class Coordinator { var wasSelected = false }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true

        let scrollView = editorState.scrollView
        let textView = editorState.textView
        let gutter = editorState.gutterView

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        gutter.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(gutter)
        container.addSubview(scrollView)

        // Attach gutter to the scroll view and text view
        gutter.attach(to: scrollView, textView: textView)

        let showGutter = SettingsStore.shared.showLineNumbers

        // Gutter is always present (1pt spacer when line numbers off) to stabilise layout
        gutter.updateVisibility(showGutter, lineCount: textView.string.components(separatedBy: "\n").count)

        NSLayoutConstraint.activate([
            gutter.topAnchor.constraint(equalTo: container.topAnchor),
            gutter.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            gutter.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        // Apply theme
        let theme = editorState.highlightCoordinator.theme
        container.window?.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)

        // Claim first responder when this tab becomes selected.
        // Always defer to next run loop – Bonsplit switches tabs by hiding/unhiding
        // hosting views, and the text view may not accept first responder until
        // AppKit finishes processing the visibility change.
        defer { context.coordinator.wasSelected = isSelected }
        if isSelected && (!context.coordinator.wasSelected || editorState.textView.pendingMarkdownAnchor != nil) {
            let textView = editorState.textView
            DispatchQueue.main.async {
                if let window = textView.window, window.firstResponder !== textView {
                    window.makeFirstResponder(textView)
                }
                textView.restoreMarkdownAnchorIfNeeded()
            }
        }
    }

}
