import AppKit

final class FileBrowserContainerView: NSView {
    private let headerView = NSView()
    private let folderLabel = NSTextField(labelWithString: "")
    private let store: FileTreeStore
    private let outlineViewController: FileBrowserOutlineView
    private let emptyState = NSStackView()
    private let divider = NSView()

    var onFileSelected: ((URL) -> Void)? {
        get { outlineViewController.onFileSelected }
        set { outlineViewController.onFileSelected = newValue }
    }

    init(store: FileTreeStore) {
        self.store = store
        outlineViewController = FileBrowserOutlineView(store: store)
        super.init(frame: .zero)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true
        registerForDraggedTypes([.fileURL])

        // Header
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true
        addSubview(headerView)

        folderLabel.translatesAutoresizingMaskIntoConstraints = false
        folderLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folderLabel.textColor = .secondaryLabelColor
        headerView.addSubview(folderLabel)

        let openButton = NSButton(image: NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: nil)!, target: self, action: #selector(openFolderAction))
        openButton.translatesAutoresizingMaskIntoConstraints = false
        openButton.isBordered = false
        openButton.toolTip = String(localized: "file_browser.open_folder_tooltip", defaultValue: "Open folder")
        headerView.addSubview(openButton)

        let closeFolderButton = NSButton(image: NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil)!, target: self, action: #selector(closeFolderAction))
        closeFolderButton.translatesAutoresizingMaskIntoConstraints = false
        closeFolderButton.isBordered = false
        closeFolderButton.contentTintColor = .secondaryLabelColor
        closeFolderButton.toolTip = String(localized: "file_browser.close_folder_tooltip", defaultValue: "Close folder")
        headerView.addSubview(closeFolderButton)

        // Outline view
        let outlineContainer = outlineViewController.view
        outlineContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(outlineContainer)

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 32, weight: .light)
        icon.contentTintColor = .secondaryLabelColor
        icon.setAccessibilityElement(false)

        let button = NSButton(title: String(localized: "file_browser.open_folder_button", defaultValue: "Open folder..."),
                              target: self, action: #selector(openFolderAction))
        button.bezelStyle = .rounded
        let hint = NSTextField(wrappingLabelWithString: String(localized: "file_browser.drop_hint", defaultValue: "⇧⌘O or drag a folder"))
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center

        emptyState.translatesAutoresizingMaskIntoConstraints = false
        emptyState.orientation = .vertical
        emptyState.alignment = .centerX
        emptyState.spacing = 8
        emptyState.addArrangedSubview(icon)
        emptyState.addArrangedSubview(button)
        emptyState.addArrangedSubview(hint)
        emptyState.setCustomSpacing(14, after: icon)
        addSubview(emptyState)

        divider.wantsLayer = true
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 34),

            folderLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 12),
            folderLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            folderLabel.trailingAnchor.constraint(lessThanOrEqualTo: openButton.leadingAnchor, constant: -4),

            closeFolderButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -8),
            closeFolderButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            closeFolderButton.widthAnchor.constraint(equalToConstant: 20),
            closeFolderButton.heightAnchor.constraint(equalToConstant: 20),

            openButton.trailingAnchor.constraint(equalTo: closeFolderButton.leadingAnchor, constant: -2),
            openButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            openButton.widthAnchor.constraint(equalToConstant: 20),
            openButton.heightAnchor.constraint(equalToConstant: 20),

            outlineContainer.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            outlineContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            outlineContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            outlineContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            emptyState.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyState.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            emptyState.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            hint.widthAnchor.constraint(equalTo: emptyState.widthAnchor),
            button.widthAnchor.constraint(lessThanOrEqualTo: emptyState.widthAnchor),

            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
        ])

        applyTheme(EditorTheme.current(for: SettingsStore.shared.appearanceOverride))
        updateState()

        store.onTreeChanged = { [weak self] in
            self?.outlineViewController.reloadData()
            self?.updateState()
        }
    }

    private func updateState() {
        let hasFolder = store.rootURL != nil
        emptyState.isHidden = hasFolder
        outlineViewController.view.isHidden = !hasFolder
        headerView.isHidden = !hasFolder
        folderLabel.stringValue = store.rootURL?.lastPathComponent ?? ""
        folderLabel.toolTip = store.rootURL?.path
    }

    func applyTheme(_ theme: EditorTheme) {
        appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        let background = theme.background.blended(withFraction: theme.isDark ? 0.18 : 0.05, of: .black)
        layer?.backgroundColor = (background ?? theme.background).cgColor
        divider.layer?.backgroundColor = theme.foreground.withAlphaComponent(0.13).cgColor
        outlineViewController.applyTheme(theme)
    }

    @objc private func openFolderAction() {
        store.openFolder()
    }

    @objc private func closeFolderAction() {
        store.closeFolder()
    }

    // MARK: - Drag and drop

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard folderURLFrom(sender) != nil else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let url = folderURLFrom(sender) else { return false }
        store.setRootFolder(url)
        return true
    }

    private func folderURLFrom(_ sender: any NSDraggingInfo) -> URL? {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] else { return nil }
        var isDir: ObjCBool = false
        guard let url = urls.first,
              FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              isDir.boolValue else { return nil }
        return url
    }
}
