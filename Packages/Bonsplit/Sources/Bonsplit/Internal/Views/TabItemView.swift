import SwiftUI
import AppKit

/// Individual tab view with icon, title, close button, and dirty indicator
struct TabItemView: View {
    let tab: TabItem
    let isSelected: Bool
    var isFocused: Bool = true
    let onSelect: () -> Void
    let onClose: () -> Void
    var contextMenuItems: () -> [TabContextMenuItem] = { [] }

    @State private var isHovered = false
    @State private var isCloseHovered = false
    @State private var menuRevision = 0

    var body: some View {
        HStack(spacing: TabBarMetrics.contentSpacing) {
            // Icon
            if let iconName = tab.icon {
                TabIconView(name: iconName, size: TabBarMetrics.iconSize)
                    .foregroundStyle(isSelected ? TabBarColors.activeText : TabBarColors.inactiveText)
            }

            // Title
            Text(tab.title)
                .font(.system(size: TabBarMetrics.titleFontSize))
                .lineLimit(1)
                .foregroundStyle(isSelected ? TabBarColors.activeText : TabBarColors.inactiveText)

            Spacer(minLength: 4)

            // Close button or dirty indicator
            if tab.isClosable {
                closeOrDirtyIndicator
            }
        }
        .padding(.horizontal, TabBarMetrics.tabHorizontalPadding)
        .offset(y: isSelected ? 0.5 : 0)
        .frame(
            minWidth: tab.isPinned ? nil : TabBarMetrics.tabMinWidth,
            maxWidth: tab.isPinned ? nil : TabBarMetrics.tabMaxWidth,
            minHeight: TabBarMetrics.tabHeight,
            maxHeight: TabBarMetrics.tabHeight
        )
        .fixedSize(horizontal: tab.isPinned, vertical: false)
        .padding(.bottom, isSelected ? 1 : 0)
        .background(tabBackground)
        .contentShape(Rectangle())
        .overlay {
            if tab.isClosable {
                MiddleClickOverlay { onClose() }
            }
        }
        .onTapGesture {
            onSelect()
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: TabBarMetrics.hoverDuration)) {
                isHovered = hovering
            }
        }
        .contextMenu {
            // SwiftUI can reuse the previous menu when a toggle changes the
            // document format without changing the tab title or dirty flag.
            TabContextMenu(contextMenuItems: contextMenuItems, onToggle: { menuRevision += 1 })
                .id(menuRevision)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tab.title)
        .accessibilityValue(tab.isDirty ? "Modified" : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Tab Background

    @ViewBuilder
    private var tabBackground: some View {
        ZStack(alignment: .top) {
            // Background fill
            if isSelected {
                Rectangle()
                    .fill(TabBarColors.activeTabBackground)
            } else if isHovered {
                Rectangle()
                    .fill(TabBarColors.hoveredTabBackground)
            } else {
                Color.clear
            }

            // Top accent indicator for selected tab
            if isSelected {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: TabBarMetrics.activeIndicatorHeight)
                    .saturation(isFocused ? 1.0 : 0)
            }

            // Right border separator
            HStack {
                Spacer()
                Rectangle()
                    .fill(TabBarColors.separator)
                    .frame(width: 1)
            }
        }
    }

    // MARK: - Close Button / Dirty Indicator

    @ViewBuilder
    private var closeOrDirtyIndicator: some View {
        ZStack {
            // Dirty indicator (shown when dirty and not hovering)
            if tab.isDirty && !isHovered && !isCloseHovered {
                Circle()
                    .fill(TabBarColors.dirtyIndicator)
                    .frame(width: TabBarMetrics.dirtyIndicatorSize, height: TabBarMetrics.dirtyIndicatorSize)
            }

            // Close button (shown on hover)
            if isHovered || isCloseHovered {
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: TabBarMetrics.closeIconSize, weight: .semibold))
                        .foregroundStyle(isCloseHovered ? TabBarColors.activeText : TabBarColors.inactiveText)
                        .frame(width: TabBarMetrics.closeButtonSize, height: TabBarMetrics.closeButtonSize)
                        .background(
                            Circle()
                                .fill(isCloseHovered ? TabBarColors.hoveredTabBackground : .clear)
                        )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isCloseHovered = hovering
                }
            }
        }
        .frame(width: TabBarMetrics.closeButtonSize, height: TabBarMetrics.closeButtonSize)
        .animation(.easeInOut(duration: TabBarMetrics.hoverDuration), value: isHovered)
        .animation(.easeInOut(duration: TabBarMetrics.hoverDuration), value: isCloseHovered)
    }
}

private struct TabContextMenu: View {
    let contextMenuItems: () -> [TabContextMenuItem]
    let onToggle: () -> Void

    var body: some View {
        ForEach(contextMenuItems()) { item in
            switch item.kind {
            case .separator:
                Divider()
            case .info:
                Button {} label: { menuLabel(item) }
                    .disabled(true)
            case .action:
                if let checked = item.isChecked {
                    Toggle(isOn: Binding(get: { checked }, set: { value in
                        guard value != checked else { return }
                        item.action()
                        onToggle()
                    })) { menuLabel(item) }
                    .disabled(!item.isEnabled)
                } else {
                    Button(action: item.action) { menuLabel(item) }
                        .disabled(!item.isEnabled)
                }
            }
        }
    }

    @ViewBuilder
    private func menuLabel(_ item: TabContextMenuItem) -> some View {
        if let icon = item.icon {
            Label(item.title, systemImage: icon)
        } else {
            Text(item.title)
        }
    }
}

// MARK: - Middle-click overlay

private struct MiddleClickOverlay: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> MiddleClickNSView {
        let view = MiddleClickNSView()
        view.action = action
        return view
    }

    func updateNSView(_ nsView: MiddleClickNSView, context: Context) {
        nsView.action = action
    }
}


private class MiddleClickNSView: NSView {
    var action: (() -> Void)?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { [weak self] event in
                guard let self, event.buttonNumber == 2,
                      self.window != nil else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                self.action?()
                return nil
            }
        } else if window == nil, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
