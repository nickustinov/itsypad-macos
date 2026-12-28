import Cocoa

private enum SearchRowStyle {
    static let height: CGFloat = 36
    static let inset: CGFloat = 12
    static let iconWidth: CGFloat = 17
    static let spacing: CGFloat = 9
    static let matchInset = inset + iconWidth + spacing + 16
    static let title = NSFont.systemFont(ofSize: 13, weight: .medium)
    static let highlight = NSFont.systemFont(ofSize: title.pointSize, weight: .bold)
    static let detail = NSFont.systemFont(ofSize: 11)
}

private extension SearchQuery.Scope {
    var title: String {
        switch self {
        case .all: return String(localized: "search.scope.all", defaultValue: "All")
        case .text: return String(localized: "search.scope.text", defaultValue: "Text")
        case .headings: return String(localized: "search.scope.headings", defaultValue: "Headings")
        case .line: return String(localized: "search.scope.line", defaultValue: "Line")
        }
    }

    var placeholder: String {
        switch self {
        case .all: return String(localized: "search.goto.placeholder", defaultValue: "Tabs, files and text · #heading, :line, >text")
        case .text: return String(localized: "search.global.placeholder", defaultValue: "Search all tabs…")
        case .headings: return String(localized: "menu.go_heading", defaultValue: "Go to heading…")
        case .line: return String(localized: "menu.go_line", defaultValue: "Go to line…")
        }
    }
}

/// One picker for navigation and grouped matches in open tabs.
final class GlobalSearchView: NSView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {

    static let emptyHeight: CGFloat = 118
    var onClose: (() -> Void)?
    var navigationProvider: () -> ([TabData], TabData?) = { ([], nil) }
    var onNavigate: ((GoToResult.Target) -> Void)?
    var onResultsHeight: ((CGFloat) -> Void)?
    private var explicitScope: SearchQuery.Scope = .all
    private var query: SearchQuery { SearchQuery(searchField.stringValue, scope: explicitScope) }
    var scope: SearchQuery.Scope { query.scope }
    private var navigationChoice: GoToResult.Target?
    private(set) var pending = false
    private var activateWhenReady = false
    private let navigation = GoToSearch()

    private enum Row {
        case header(GlobalSearchTabResult)
        case match(tabID: UUID, GlobalSearchMatch)
        case destination(GoToResult, matchCount: Int)

        var target: GoToResult.Target? {
            switch self {
            case .header: return nil
            case .match(let id, let match): return .match(id, match.range)
            case .destination(let result, _): return result.target
            }
        }

        var selectable: Bool { target != nil }

        static func grouped(_ destinations: [GoToResult], _ groups: [GlobalSearchTabResult]) -> [Row] {
            // Merge by ID, since several open tabs can have exactly the same title.
            var remaining = Dictionary(uniqueKeysWithValues: groups.map { ($0.tabID, $0.matches) })
            var rows: [Row] = []
            for result in destinations {
                if case .tab(let id) = result.target, let matches = remaining.removeValue(forKey: id) {
                    rows.append(.destination(result, matchCount: matches.count))
                    rows.append(contentsOf: matches.map { .match(tabID: id, $0) })
                } else {
                    rows.append(.destination(result, matchCount: 0))
                }
            }
            // Text-only hits keep their non-selectable group label and original tab order.
            for group in groups where remaining[group.tabID] != nil {
                rows.append(.header(group))
                rows.append(contentsOf: group.matches.map { .match(tabID: group.tabID, $0) })
            }
            return rows
        }
    }

    private let searchField = NSSearchField()
    private let scopeButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "")

    private var rows: [Row] = []
    private var selectedRow: Int?

    private static let headerRowID = NSUserInterfaceItemIdentifier("gsHeader")
    private static let matchRowID = NSUserInterfaceItemIdentifier("gsMatch")

    var isDark = false { didSet { applyTheme() } }
    var themeBackground: NSColor = .windowBackgroundColor { didSet { applyTheme() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.sendsSearchStringImmediately = true
        searchField.font = NSFont.systemFont(ofSize: 15)
        searchField.focusRingType = .none
        searchField.delegate = self

        scopeButton.translatesAutoresizingMaskIntoConstraints = false
        scopeButton.addItems(withTitles: SearchQuery.Scope.allCases.map(\.title))
        scopeButton.target = self
        scopeButton.action = #selector(scopeChanged)
        scopeButton.setContentHuggingPriority(.required, for: .horizontal)
        scopeButton.setAccessibilityLabel(String(localized: "search.scope.label", defaultValue: "Search scope"))

        let divider = NSBox()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.boxType = .separator

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("gsColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableClicked)
        tableView.style = .plain
        tableView.rowHeight = SearchRowStyle.height

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.font = NSFont.systemFont(ofSize: 12)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center

        addSubview(searchField)
        addSubview(scopeButton)
        addSubview(divider)
        addSubview(scrollView)
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SearchRowStyle.inset),
            searchField.trailingAnchor.constraint(equalTo: scopeButton.leadingAnchor, constant: -SearchRowStyle.spacing),
            searchField.heightAnchor.constraint(equalToConstant: 28),
            scopeButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            scopeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SearchRowStyle.inset),

            divider.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: scrollView.widthAnchor, constant: -24),
            emptyLabel.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 24),
        ])

        navigation.onResults = { [weak self] destinations, groups, pending in
            self?.display(destinations, groups: groups, pending: pending)
        }
    }

    func prepareForDisplay(query: String = "", scope: SearchQuery.Scope = .all) {
        explicitScope = scope
        searchField.stringValue = query
        NotificationCenter.default.removeObserver(self, name: FileTreeStore.rootChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(startNavigation),
            name: FileTreeStore.rootChanged, object: nil)
        startNavigation()
        focusSearchField()
    }

    private func focusSearchField() {
        window?.makeFirstResponder(searchField)
        searchField.currentEditor()?.selectedRange = NSRange(location: searchField.stringValue.utf16.count, length: 0)
    }

    @objc private func scopeChanged() {
        selectScope(SearchQuery.Scope.allCases[scopeButton.indexOfSelectedItem])
    }

    func selectScope(_ scope: SearchQuery.Scope) {
        // A typed prefix belongs to the old scope. Preserve the actual search terms.
        let value = query.value
        explicitScope = scope
        searchField.stringValue = value
        reload()
        focusSearchField()
    }

    @objc private func startNavigation() {
        let (tabs, current) = navigationProvider()
        navigation.start(tabs: tabs, current: current, root: FileTreeStore.shared.rootURL)
        reload()
    }

    func stopNavigation() {
        NotificationCenter.default.removeObserver(self, name: FileTreeStore.rootChanged, object: nil)
        navigation.stop()
        pending = false
        activateWhenReady = false
        selectedRow = nil
        rows.removeAll()
        tableView.reloadData()
        searchField.stringValue = ""
    }

    @objc private func searchChanged() {
        reload()
    }

    private func reload() {
        navigationChoice = nil
        activateWhenReady = false
        let query = self.query
        scopeButton.selectItem(withTitle: query.scope.title)
        searchField.placeholderString = query.scope.placeholder
        navigation.search(query)
    }

    private func display(_ destinations: [GoToResult], groups: [GlobalSearchTabResult], pending: Bool) {
        self.pending = pending
        rows = Row.grouped(destinations, groups)

        tableView.reloadData()
        emptyLabel.isHidden = !rows.isEmpty
        if pending {
            emptyLabel.stringValue = String(localized: "search.goto.searching", defaultValue: "Searching…")
        } else if scope == .line {
            emptyLabel.stringValue = String(localized: "search.goto.line", defaultValue: "Enter a line number in this tab")
        } else if scope == .text && query.value.isEmpty {
            emptyLabel.stringValue = String(localized: "search.global.hint", defaultValue: "Search across all open tabs")
        } else if rows.isEmpty {
            emptyLabel.stringValue = String(localized: "search.global.no_matches", defaultValue: "No matches")
        }

        // Don't collapse and grow the panel on every keystroke while the other results arrive.
        // Search field, divider and bottom inset occupy 54 pt. Fit up to ten whole rows.
        let height = rows.isEmpty ? Self.emptyHeight : 54 + CGFloat(min(rows.count, 10)) * tableView.rowHeight
        if !pending || (!rows.isEmpty && height > bounds.height) { onResultsHeight?(height) }
        let selected = navigationChoice.flatMap { target in rows.firstIndex { $0.target == target } }
        selectRow(selected ?? firstSelectableRow())
        if activateWhenReady && !pending {
            activateWhenReady = false
            activateRow(selectedRow)
        }
    }

    // MARK: - Selection

    private func firstSelectableRow() -> Int? {
        rows.firstIndex(where: \.selectable)
    }

    private func nextSelectableRow(after row: Int?) -> Int? {
        let start = (row ?? -1) + 1
        guard start < rows.count else { return row }
        for i in start..<rows.count {
            if rows[i].selectable { return i }
        }
        return row
    }

    private func previousSelectableRow(before row: Int?) -> Int? {
        guard let row, row > 0 else { return row }
        for i in stride(from: row - 1, through: 0, by: -1) {
            if rows[i].selectable { return i }
        }
        return row
    }

    private func selectRow(_ index: Int?, userInitiated: Bool = false) {
        selectedRow = index
        if let index {
            if userInitiated { navigationChoice = rows[index].target }
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            tableView.scrollRowToVisible(index)
            // Keep the first snippet's tab or group label in view when scrolling back up.
            if index > 0, case .match = rows[index] {
                switch rows[index - 1] {
                case .header, .destination: tableView.scrollRowToVisible(index - 1)
                case .match: break
                }
            }
        } else {
            tableView.deselectAll(nil)
        }
    }

    private func activateRow(_ index: Int?) {
        guard let index, rows.indices.contains(index) else { return }
        if let target = rows[index].target { onNavigate?(target) }
    }

    // MARK: - NSSearchFieldDelegate

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            selectRow(nextSelectableRow(after: selectedRow), userInitiated: true)
            return true
        case #selector(NSResponder.moveUp(_:)):
            selectRow(previousSelectableRow(before: selectedRow), userInitiated: true)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if selectedRow == nil && pending { activateWhenReady = true }
            else { activateRow(selectedRow) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        default:
            return false
        }
    }

    // MARK: - Table click

    @objc private func tableClicked() {
        let clicked = tableView.clickedRow
        guard clicked >= 0, clicked < rows.count else { return }
        if rows[clicked].selectable {
            selectRow(clicked)
            activateRow(clicked)
            return
        }
        // Keep typing fluid: clicking a header shouldn't steal focus from the field.
        window?.makeFirstResponder(searchField)
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        rows[row].selectable
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        AlwaysEmphasizedRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .match(_, let match):
            let view = (tableView.makeView(withIdentifier: Self.matchRowID, owner: self) as? GlobalSearchMatchCell) ?? {
                let v = GlobalSearchMatchCell()
                v.identifier = Self.matchRowID
                return v
            }()
            view.configure(match: match)
            return view
        case .destination(let result, let count):
            let view = titleCell(in: tableView)
            view.configure(name: result.name, count: count, destination: result)
            return view
        case .header(let group):
            let view = titleCell(in: tableView)
            view.configure(name: group.tabName, count: group.matches.count, destination: nil)
            return view
        }
    }

    private func titleCell(in tableView: NSTableView) -> SearchTitleCell {
        let view = tableView.makeView(withIdentifier: Self.headerRowID, owner: self) as? SearchTitleCell ?? SearchTitleCell()
        view.identifier = Self.headerRowID
        return view
    }

    // MARK: - Theme

    private func applyTheme() {
        layer?.backgroundColor = themeBackground.cgColor
        appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }
}

private final class SearchTitleCell: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    func configure(name: String, count: Int, destination: GoToResult?) {
        if icon.superview == nil {
            title.font = SearchRowStyle.title
            detail.font = SearchRowStyle.detail
            detail.textColor = .secondaryLabelColor
            title.lineBreakMode = .byTruncatingTail
            detail.lineBreakMode = .byTruncatingMiddle
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            countLabel.font = SearchRowStyle.detail
            countLabel.textColor = .secondaryLabelColor
            countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            countLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(countLabel)
            let stack = NSStackView(views: [icon, title, detail])
            stack.spacing = SearchRowStyle.spacing
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            textField = title
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SearchRowStyle.inset),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -SearchRowStyle.spacing),
                countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SearchRowStyle.inset),
                countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: SearchRowStyle.iconWidth)
            ])
        }
        icon.image = NSImage(systemSymbolName: destination?.symbol ?? "doc.text", accessibilityDescription: nil)
        icon.contentTintColor = destination == nil ? .secondaryLabelColor : nil
        title.textColor = destination == nil ? .secondaryLabelColor : .labelColor
        title.stringValue = name
        detail.stringValue = destination?.detail ?? ""
        detail.isHidden = detail.stringValue.isEmpty
        toolTip = detail.isHidden ? name : detail.stringValue
        countLabel.isHidden = count < 2
        countLabel.stringValue = count < 2 ? "" : String(localized: "search.global.match_many", defaultValue: "\(count) matches")
        title.setAccessibilityHelp(count == 1 ? String(localized: "search.global.match_one", defaultValue: "1 match") : nil)
    }
}

/// Draws an accent-coloured selection even while the search field holds first responder,
/// so the highlighted result always reads as "current" (Spotlight-style).
private final class AlwaysEmphasizedRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set { }
    }
}

// MARK: - Match cell

private final class GlobalSearchMatchCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = SearchRowStyle.title
        label.lineBreakMode = .byTruncatingTail
        label.cell?.usesSingleLineMode = true
        addSubview(label)
        textField = label

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SearchRowStyle.matchInset),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SearchRowStyle.inset),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func configure(match: GlobalSearchMatch) {
        // Only the font weight encodes the highlight (no colour), so it reads correctly
        // both normally and on the emphasized selection background.
        let attributed = NSMutableAttributedString(string: match.snippet, attributes: [.font: SearchRowStyle.title])
        if match.highlightRange.location != NSNotFound,
           NSMaxRange(match.highlightRange) <= (match.snippet as NSString).length {
            attributed.addAttribute(.font, value: SearchRowStyle.highlight, range: match.highlightRange)
        }
        label.attributedStringValue = attributed
    }
}
