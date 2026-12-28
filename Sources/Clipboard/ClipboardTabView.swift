import Cocoa
import SwiftUI

struct ClipboardTabView: NSViewRepresentable {
    let theme: EditorTheme
    var isSelected: Bool = false

    func makeNSView(context: Context) -> ClipboardContentView {
        ClipboardContentView(frame: .zero)
    }

    func updateNSView(_ view: ClipboardContentView, context: Context) {
        view.update(theme: theme, isSelected: isSelected)
    }
}
