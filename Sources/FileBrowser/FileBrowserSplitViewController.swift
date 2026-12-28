import AppKit

final class FileBrowserSplitViewController: NSSplitViewController {
    private let sidebarItem: NSSplitViewItem
    private let contentItem: NSSplitViewItem
    private let fileBrowserContainer: FileBrowserContainerView
    private let store: FileTreeStore
    private var collapseObservation: NSKeyValueObservation?
    private let preferredWidth: NSLayoutConstraint

    init(contentView: NSView, store: FileTreeStore = .shared) {
        self.store = store
        fileBrowserContainer = FileBrowserContainerView(store: store)
        let sidebarVC = NSViewController()
        sidebarVC.view = fileBrowserContainer

        let contentVC = NSViewController()
        contentVC.view = contentView

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.canCollapse = true
        sidebarItem.minimumThickness = 180
        sidebarItem.maximumThickness = 400
        // AppKit's frame autosave also restores hidden state and temporary
        // widths from small windows. Remember the user's divider choice only.
        let saved = CGFloat(store.defaults.double(forKey: "fileBrowserSidebarWidth"))
        let range = sidebarItem.minimumThickness...sidebarItem.maximumThickness
        preferredWidth = fileBrowserContainer.widthAnchor.constraint(equalToConstant: range.contains(saved) ? saved : 224)
        preferredWidth.priority = .init(251)
        preferredWidth.isActive = true
        sidebarItem.holdingPriority = .defaultLow
        sidebarItem.preferredThicknessFraction = NSSplitViewItem.unspecifiedDimension
        sidebarItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        sidebarItem.isCollapsed = !store.defaults.bool(forKey: "fileBrowserSidebarVisible")

        contentItem = NSSplitViewItem(viewController: contentVC)
        contentItem.minimumThickness = 320

        super.init(nibName: nil, bundle: nil)

        addSplitViewItem(sidebarItem)
        addSplitViewItem(contentItem)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        splitView.dividerStyle = .thin

        collapseObservation = sidebarItem.observe(\.isCollapsed, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, !self.inFocusMode else { return }
                self.store.defaults.set(self.isSidebarVisible, forKey: "fileBrowserSidebarVisible")
                if self.isSidebarVisible { self.store.restoreFolder() }
            }
        }
        if isSidebarVisible { store.restoreFolder() }
    }

    override func splitView(_ splitView: NSSplitView, constrainSplitPosition position: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let available = splitView.bounds.width - contentItem.minimumThickness
        let width = min(position, available, sidebarItem.maximumThickness)
        if width >= sidebarItem.minimumThickness, width != preferredWidth.constant {
            preferredWidth.constant = width
            store.defaults.set(Double(width), forKey: "fileBrowserSidebarWidth")
        }
        return position
    }

    // MARK: - Public

    var onFileSelected: ((URL) -> Void)? {
        get { fileBrowserContainer.onFileSelected }
        set { fileBrowserContainer.onFileSelected = newValue }
    }

    private var restoreSidebar = false
    private var inFocusMode = false

    func applyTheme(_ theme: EditorTheme) {
        fileBrowserContainer.applyTheme(theme)
    }

    func setFocusMode(_ enabled: Bool) {
        guard enabled != inFocusMode else { return }
        if enabled {
            inFocusMode = true
            restoreSidebar = isSidebarVisible
            sidebarItem.isCollapsed = true
        } else {
            sidebarItem.isCollapsed = !restoreSidebar
            inFocusMode = false
        }
    }

    func toggleSidebar() {
        let collapse = !sidebarItem.isCollapsed
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            sidebarItem.animator().isCollapsed = collapse
        }
    }

    func openFolder() {
        if store.openFolder(), sidebarItem.isCollapsed {
            toggleSidebar()
        }
    }

    var isSidebarVisible: Bool {
        !sidebarItem.isCollapsed
    }
}
