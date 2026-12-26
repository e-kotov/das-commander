// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.

import Cocoa

// The Settings window: a sidebar of panes in titled groups with a search field, in the style of macOS
// System Settings. The panes are the existing preference view controllers, shown unchanged on the right;
// a pane can also hand in several pages of its own (`SettingsPagesProvider`). Search
// indexes their views (`NCSettingsSearch`), so it finds every label, checkbox and section, and a
// result opens its pane, switches to its section and outlines it.

private typealias Pane = NSViewController & PreferencesViewControllerProtocol

/// A pane that the sidebar shows as several pages of its own, like Panels: Behaviour, Layouts and so on.
@objc(NCSettingsPagesProvider)
protocol SettingsPagesProvider {
    var settingsPages: [NSViewController & PreferencesViewControllerProtocol] { get }
}

/// A titled group of panes in the sidebar.
private struct SettingsGroup {
    let title: String
    let panes: [Pane]
}

/// The sidebar's groups and the panes in them, by pane identifier. A pane not listed here goes last.
private func groupLayout() -> [(title: String, identifiers: [String])] {
    [
        (localized("General", "Settings sidebar group"),
         ["PreferencesWindowGeneralTab", "PreferencesWindowThemesTab", "PreferencesWindowLanguageTab"]),
        (localized("File Panels", "Settings sidebar group"),
         ["PanelsBehaviour", "PanelsLayouts", "PanelsPresentation", "PanelsQuickSearch", "PanelsTags"]),
        (localized("Viewer", "Settings sidebar group"),
         ["PreferencesWindowViewerTab", "PreferencesWindowViewerModesTab"]),
        (localized("Integrations", "Settings sidebar group"),
         ["PreferencesWindowExternalEditorsTab", "PreferencesWindowTerminalTab", "PreferencesWindowCompressionTab",
          "PreferencesWindowToolsTab"]),
        (localized("Keyboard", "Settings sidebar group"), ["PreferencesWindowHotkeysTab"]),
    ]
}

private func makeGroups(_ panes: [Pane]) -> [SettingsGroup] {
    var remaining = panes
    var groups: [SettingsGroup] = []
    for (title, identifiers) in groupLayout() {
        let members = identifiers.compactMap { identifier in remaining.first { $0.identifier == identifier } }
        remaining.removeAll { pane in members.contains { $0 === pane } }
        if !members.isEmpty {
            groups.append(SettingsGroup(title: title, panes: members))
        }
    }
    if !remaining.isEmpty {
        groups.append(SettingsGroup(title: localized("Other", "Settings sidebar group"), panes: remaining))
    }
    return groups
}

private enum Metrics {
    static let sidebarWidth: CGFloat = 212
    static let detailMinimumWidth: CGFloat = 520
    static let detailDefaultWidth: CGFloat = 620
    static let detailMaximumFormWidth: CGFloat = 860
    static let defaultHeight: CGFloat = 560
    static let minimumHeight: CGFloat = 380
    static let paneTopPadding: CGFloat = 4
    static let paneBottomPadding: CGFloat = 12
    static let paneRowHeight: CGFloat = 30
    static let headerRowHeight: CGFloat = 30
    static let firstHeaderRowHeight: CGFloat = 20
    static let resultRowHeight: CGFloat = 40
    static let tileSize: CGFloat = 22
    /// Where a sidebar row's text starts: after the 4 pt margin, the tile and an 8 pt gap.
    static let cellTextInset: CGFloat = 4 + tileSize + 8
    static let frameAutosaveName = "SettingsWindow"
}

private func localized(_ key: String, _ comment: String) -> String {
    NSLocalizedString(key, tableName: "Preferences", comment: comment)
}

@objc(NCSettingsWindowController)
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private let panes: [Pane]
    private let groups: [SettingsGroup]
    private let sidebar = SettingsSidebarViewController()
    private let detail = SettingsDetailViewController()
    private lazy var detailItem = NSSplitViewItem(viewController: detail)
    private var needsFitToScreen = false
    private let navigationControl = NSSegmentedControl()
    private var history: [String] = []
    private var historyPosition = -1
    private var searchIndex: [NCSettingsSearchEntry] = []
    private static let navigationItemIdentifier = NSToolbarItem.Identifier("SettingsNavigation")

    @objc init(controllers: [NSViewController & PreferencesViewControllerProtocol]) {
        let pages = controllers.flatMap { ($0 as? SettingsPagesProvider)?.settingsPages ?? [$0] }
        groups = makeGroups(pages)
        panes = groups.flatMap(\.panes)
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 520),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                    backing: .buffered,
                                    defer: true)
        window.isReleasedWhenClosed = false
        window.titlebarSeparatorStyle = .automatic
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        super.init(window: window)
        shouldCascadeWindows = false
        window.delegate = self
        window.settingsController = self
        let shortcutSelector = NSSelectorFromString("settingsNavigationActionForKeyEquivalent:")
        if let resolverController = controllers.first(where: { $0.responds(to: shortcutSelector) }) {
            window.onResolveShortcutAction = { [weak resolverController] event in
                guard let resolverController,
                      let number = resolverController.perform(shortcutSelector, with: event)?
                          .takeUnretainedValue() as? NSNumber
                else {
                    return nil
                }
                return number.intValue
            }
        }
        // A display's resolution or the scroller style can change while the window stays open.
        for name in [NSApplication.didChangeScreenParametersNotification,
                     NSScroller.preferredScrollerStyleDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(screenOrScrollersDidChange),
                                                   name: name, object: nil)
        }

        sidebar.owner = self
        sidebar.groups = groups

        let split = NSSplitViewController()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = Metrics.sidebarWidth
        sidebarItem.maximumThickness = Metrics.sidebarWidth
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(detailItem)
        window.contentViewController = split

        let toolbar = NSToolbar(identifier: "SettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        updateMinimumWidth()
        window.setContentSize(idealContentSize)
        if !window.setFrameUsingName(Metrics.frameAutosaveName) {
            window.center()
        }
        fitToScreen()
        window.setFrameAutosaveName(Metrics.frameAutosaveName)

        if let first = panes.first {
            select(paneIdentifier: first.identifier)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Sizes

    /// Largest fixed (non-responsive) pane width, so legacy panes never clip horizontally.
    private var fixedPaneMinimumWidth: CGFloat {
        panes.reduce(Metrics.detailMinimumWidth) { width, pane in
            let view = pane.view
            if view is NCSettingsResponsiveView {
                return width
            }
            return max(width, view.frame.size.width)
        }
    }

    /// The room a vertical scroller takes from the detail when scrollers are always shown. Overlay
    /// scrollers float over the content and take none.
    private var scrollerGutter: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            : 0
    }

    /// Compact System Settings window size: fits the sidebar cleanly and fills the detail area
    /// without leaving large empty margins around shorter panes.
    private var idealContentSize: NSSize {
        guard let window else { return .zero }
        let toolbarHeight = max(0, window.frame.height - window.contentLayoutRect.height)
        let detailWidth = max(Metrics.detailDefaultWidth, fixedPaneMinimumWidth)
        return NSSize(width: Metrics.sidebarWidth + detailWidth + scrollerGutter,
                      height: Metrics.defaultHeight + toolbarHeight)
    }

    /// Wide enough for responsive panes and any non-responsive pane plus a vertical scroller,
    /// without exceeding the screen next to the sidebar.
    private var detailMinimumWidth: CGFloat {
        let screenWidth = (window?.screen ?? NSScreen.main)?.visibleFrame.width ?? .greatestFiniteMagnitude
        let wanted = max(Metrics.detailMinimumWidth, fixedPaneMinimumWidth + scrollerGutter)
        return max(0, min(wanted, screenWidth - Metrics.sidebarWidth))
    }

    private func updateMinimumWidth() {
        let width = detailMinimumWidth
        detailItem.minimumThickness = width
        window?.contentMinSize = NSSize(width: Metrics.sidebarWidth + width, height: Metrics.minimumHeight)
    }

    /// Keeps the window, including a restored frame, inside the screen's visible area and no
    /// narrower than its minimum; a pane that no longer fits scrolls.
    private func fitToScreen() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var frame = window.frame
        let minimumWidth = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).width
        frame.size.width = min(max(frame.width, minimumWidth), visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        if frame != window.frame {
            window.setFrame(frame, display: false)
        }
    }

    // MARK: - Navigation

    fileprivate var currentPane: Pane? { detail.pane }

    fileprivate func select(paneIdentifier: String, recordHistory: Bool = true) {
        guard let pane = panes.first(where: { $0.identifier == paneIdentifier }) else { return }
        if detail.pane !== pane {
            detail.show(pane)
            window?.title = pane.toolbarItemLabel
            let group = groups.first { $0.panes.contains { $0 === pane } }?.title ?? ""
            window?.subtitle = group == pane.toolbarItemLabel ? "" : group
            if recordHistory {
                if historyPosition + 1 < history.count {
                    history.removeSubrange((historyPosition + 1)...)
                }
                history.append(paneIdentifier)
                historyPosition = history.count - 1
            }
        }
        sidebar.paneDidChange()
        updateNavigationControl()
    }

    /// Returns false when the entry's control is gone, e.g. a Panels layout detail after another
    /// layout was selected.
    @discardableResult
    fileprivate func reveal(_ entry: NCSettingsSearchEntry) -> Bool {
        // Check before switching, so a stale result leaves the shown pane and the history alone.
        guard let target = pane(withIdentifier: entry.paneIdentifier),
              NCSettingsSearch.canReveal(entry, in: target.view)
        else { return false }
        select(paneIdentifier: entry.paneIdentifier)
        guard let paneView = detail.pane?.view, NCSettingsSearch.reveal(entry, in: paneView) else { return false }
        // Outline once the pane has laid out the section it may just have switched to.
        DispatchQueue.main.async {
            NCSettingsSearch.flash(entry, in: paneView)
        }
        return true
    }

    fileprivate func applyFilter(_ entry: NCSettingsSearchEntry, query: String) {
        select(paneIdentifier: entry.paneIdentifier)
        guard let paneView = detail.pane?.view else { return }
        NCSettingsSearch.reveal(entry, in: paneView)
        NCSettingsSearch.apply(query: query, to: entry)
    }

    fileprivate func goBack() {
        guard historyPosition > 0 else { return }
        historyPosition -= 1
        select(paneIdentifier: history[historyPosition], recordHistory: false)
    }

    fileprivate func goForward() {
        guard historyPosition + 1 < history.count else { return }
        historyPosition += 1
        select(paneIdentifier: history[historyPosition], recordHistory: false)
    }

    fileprivate func focusSearch() {
        sidebar.focusSearchField()
    }

    private func updateNavigationControl() {
        navigationControl.setEnabled(historyPosition > 0, forSegment: 0)
        navigationControl.setEnabled(historyPosition + 1 < history.count, forSegment: 1)
    }

    @objc private func navigate(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 0 {
            goBack()
        } else {
            goForward()
        }
    }

    // MARK: - Search

    /// Re-read the panes for every query: some show, hide or swap controls as settings change.
    fileprivate func rebuildSearchIndex() {
        searchIndex = groups.flatMap { group in
            group.panes.flatMap {
                NCSettingsSearch.entries(forPaneView: $0.view, identifier: $0.identifier, title: $0.toolbarItemLabel,
                                         group: group.title)
            }
        }
    }

    fileprivate func results(for query: String) -> [NCSettingsSearchEntry] {
        NCSettingsSearch.results(forQuery: query, in: searchIndex)
    }

    fileprivate func pane(withIdentifier identifier: String) -> Pane? {
        panes.first(where: { $0.identifier == identifier })
    }

    // MARK: - NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarTrackingSeparator, Self.navigationItemIdentifier, .flexibleSpace]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard itemIdentifier == Self.navigationItemIdentifier else { return nil }
        let back = localized("Back", "Settings window toolbar button")
        let forward = localized("Forward", "Settings window toolbar button")
        navigationControl.segmentCount = 2
        navigationControl.trackingMode = .momentary
        navigationControl.segmentStyle = .separated
        navigationControl.setImage(NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: back),
                                   forSegment: 0)
        navigationControl.setImage(NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: forward),
                                   forSegment: 1)
        navigationControl.setToolTip(back, forSegment: 0)
        navigationControl.setToolTip(forward, forSegment: 1)
        navigationControl.target = self
        navigationControl.action = #selector(navigate(_:))
        updateNavigationControl()
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.view = navigationControl
        item.label = localized("Back/Forward", "Settings window toolbar item label")
        item.isNavigational = true
        return item
    }

    // MARK: - NSWindowDelegate

    func windowDidChangeScreen(_ notification: Notification) {
        screenOrScrollersDidChange()
    }

    /// A closed window keeps its saved frame until it is shown again.
    @objc private func screenOrScrollersDidChange() {
        updateMinimumWidth()
        if window?.isVisible == true {
            fitToScreen()
        } else {
            needsFitToScreen = true
        }
    }

    override func showWindow(_ sender: Any?) {
        if needsFitToScreen {
            needsFitToScreen = false
            fitToScreen()
        }
        super.showWindow(sender)
    }
}

/// Handles the window's own shortcuts: ⌘F for search, ⌘[ and ⌘] for back and forward, ⌘W to close. The views
/// come first, so the Hotkeys pane's shortcut recorder can take these keys while it records.
private final class SettingsWindow: NSWindow {
    weak var settingsController: SettingsWindowController?
    var onResolveShortcutAction: ((NSEvent) -> Int?)?

    private static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    private static func findMenuItem(in menu: NSMenu, tag: Int) -> NSMenuItem? {
        for item in menu.items {
            if item.tag == tag {
                return item
            }
            if let submenu = item.submenu, let found = findMenuItem(in: submenu, tag: tag) {
                return found
            }
        }
        return nil
    }

    private func dispatchAction(_ action: Int) -> Bool {
        switch action {
        case 1:
            settingsController?.focusSearch()
            return true
        case 2:
            settingsController?.goBack()
            return true
        case 3:
            settingsController?.goForward()
            return true
        default:
            return false
        }
    }

    private static func menuItemMatches(event: NSEvent, item: NSMenuItem) -> Bool {
        guard !item.keyEquivalent.isEmpty else { return false }
        let eventFlags = event.modifierFlags.intersection(relevantModifiers)
        let itemFlags = item.keyEquivalentModifierMask.intersection(relevantModifiers)
        guard eventFlags == itemFlags else { return false }
        let target = item.keyEquivalent.lowercased()
        if event.charactersIgnoringModifiers?.lowercased() == target {
            return true
        }
        if eventFlags.contains(.shift),
           event.characters(byApplyingModifiers: [])?.lowercased() == target
        {
            return true
        }
        return false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) {
            return true
        }
        let flags = event.modifierFlags.intersection(Self.relevantModifiers)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            // Like every settings window, whatever the app's File › Close does.
            performClose(nil)
            return true
        }
        if let resolver = onResolveShortcutAction {
            if let action = resolver(event) {
                return dispatchAction(action)
            }
            return false
        }
        let bindings: [(tag: Int, action: Int, fallbackKey: String)] = [
            (11050, 1, "f"), // menu.file.find
            (14000, 2, "["), // menu.go.back
            (14010, 3, "]"), // menu.go.forward
        ]
        if let mainMenu = NSApp.mainMenu {
            var foundAnyMenuItem = false
            for binding in bindings {
                if let item = Self.findMenuItem(in: mainMenu, tag: binding.tag) {
                    foundAnyMenuItem = true
                    if Self.menuItemMatches(event: event, item: item) {
                        return dispatchAction(binding.action)
                    }
                }
            }
            if foundAnyMenuItem {
                return false
            }
        }
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
            for binding in bindings where key == binding.fallbackKey {
                return dispatchAction(binding.action)
            }
        }
        return false
    }
}

// MARK: - Detail

/// Shows the pane at its own size, centred horizontally under the toolbar, and scrolls it when the
/// window is smaller than the pane.
private final class SettingsDetailViewController: NSViewController {
    private(set) var pane: Pane?
    private let scrollView = NSScrollView()
    private let document = SettingsDetailDocumentView()
    private var isLayingOutPane = false

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = true
        scrollView.documentView = document
        view = scrollView
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutPane()
    }

    func show(_ newPane: Pane) {
        _ = view
        if let oldView = pane?.view {
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: oldView)
            oldView.removeFromSuperview()
        }
        pane = newPane
        newPane.view.autoresizingMask = []
        newPane.view.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(paneFrameDidChange),
                                               name: NSView.frameDidChangeNotification, object: newPane.view)
        document.addSubview(newPane.view)
        layoutPane()
        document.scroll(.zero)
    }

    @objc private func paneFrameDidChange() {
        guard !isLayingOutPane else { return }
        isLayingOutPane = true
        defer { isLayingOutPane = false }
        syncDocumentToPaneSize()
    }

    private func layoutPane() {
        guard let paneView = pane?.view else { return }
        isLayingOutPane = true
        defer { isLayingOutPane = false }
        let insets = scrollView.contentInsets
        let visible = NSSize(width: max(0, scrollView.contentView.bounds.width - insets.left - insets.right),
                             height: max(0, scrollView.contentView.bounds.height - insets.top - insets.bottom))
        if let responsive = paneView as? NCSettingsResponsiveView {
            let maxWidth = (paneView is NCSettingsFormView) ? Metrics.detailMaximumFormWidth : visible.width
            let targetWidth = min(max(visible.width, Metrics.detailMinimumWidth), max(Metrics.detailMinimumWidth, maxWidth))
            let targetMinHeight = max(0, visible.height - Metrics.paneTopPadding - Metrics.paneBottomPadding)
            responsive.settingsLayout(forWidth: targetWidth, minimumHeight: targetMinHeight)
        }
        syncDocumentToPaneSize()
    }

    private func syncDocumentToPaneSize() {
        guard let paneView = pane?.view else { return }
        let insets = scrollView.contentInsets
        let visible = NSSize(width: max(0, scrollView.contentView.bounds.width - insets.left - insets.right),
                             height: max(0, scrollView.contentView.bounds.height - insets.top - insets.bottom))
        let size = paneView.frame.size
        let width = max(visible.width, size.width)
        let height = max(visible.height, size.height + Metrics.paneTopPadding + Metrics.paneBottomPadding)
        if document.frame.size != NSSize(width: width, height: height) {
            document.setFrameSize(NSSize(width: width, height: height))
        }
        paneView.setFrameOrigin(NSPoint(x: ((width - size.width) / 2).rounded(), y: Metrics.paneTopPadding))
    }
}

private final class SettingsDetailDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Sidebar

private final class SettingsSidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSSearchFieldDelegate {
    private enum Row {
        case header(String)
        case pane(Pane)
        case result(NCSettingsSearchEntry)

        var isHeader: Bool {
            if case .header = self { return true }
            return false
        }
    }

    weak var owner: SettingsWindowController?
    var groups: [SettingsGroup] = [] {
        didSet { rows = browsingRows }
    }

    /// The groups' headers, each followed by its panes.
    private var browsingRows: [Row] {
        groups.flatMap { [Row.header($0.title)] + $0.panes.map { Row.pane($0) } }
    }

    private let searchField = NSSearchField()
    private let tableView = SettingsSidebarTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var rows: [Row] = []
    private var query = ""
    private var updatingSelection = false

    override func loadView() {
        let view = NSView()

        searchField.placeholderString = localized("Search", "Settings window search field placeholder")
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.setAccessibilityLabel(localized("Search Settings", "Settings window search field label"))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Main"))
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .sourceList
        tableView.rowSizeStyle = .custom
        tableView.backgroundColor = .clear
        tableView.allowsEmptySelection = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.focusRingType = .none
        tableView.target = self
        tableView.action = #selector(rowClicked(_:))
        tableView.onReturn = { [weak self] in
            guard let self else { return }
            self.activate(row: self.tableView.selectedRow)
        }
        tableView.onMove = { [weak self] delta in
            self?.moveSelection(by: delta)
        }

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byWordWrapping
        emptyLabel.maximumNumberOfLines = 3
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(searchField)
        view.addSubview(scrollView)
        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            searchField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 28),
            emptyLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            emptyLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
        ])
        self.view = view
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        tableView.reloadData()
        paneDidChange()
    }

    func focusSearchField() {
        view.window?.makeFirstResponder(searchField)
    }

    /// Mark the shown pane in the list when not searching.
    func paneDidChange() {
        guard query.isEmpty, let current = owner?.currentPane,
              let index = rows.firstIndex(where: { if case let .pane(pane) = $0 { return pane === current }; return false })
        else { return }
        setSelection(index)
    }

    private func setSelection(_ index: Int?) {
        updatingSelection = true
        if let index {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            tableView.scrollRowToVisible(index)
        } else {
            tableView.deselectAll(nil)
        }
        updatingSelection = false
    }

    private func setQuery(_ newQuery: String) {
        let trimmed = newQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            owner?.rebuildSearchIndex()
        }
        query = trimmed
        if query.isEmpty {
            rows = browsingRows
            emptyLabel.isHidden = true
            tableView.reloadData()
            paneDidChange()
            return
        }
        rows = (owner?.results(for: query) ?? []).map { .result($0) }
        // The label takes the place of the first row: with only a "Search Hotkeys for …" row it was
        // drawn over that row.
        emptyLabel.stringValue = String(format: localized("No Results for “%@”", "Settings search, no matches"), query)
        emptyLabel.isHidden = !rows.isEmpty
        tableView.reloadData()
        setSelection(nil)
    }

    private func activate(row: Int) {
        guard row >= 0, row < rows.count else { return }
        switch rows[row] {
        case .header:
            break
        case let .pane(pane):
            owner?.select(paneIdentifier: pane.identifier)
        case let .result(entry):
            if entry.kind == .filter {
                owner?.applyFilter(entry, query: query)
            } else if owner?.reveal(entry) == false {
                // The pane changed since the search: show what matches now, near the same place.
                setQuery(query)
                if !rows.isEmpty {
                    setSelection(min(row, rows.count - 1))
                }
            }
        }
    }

    // MARK: NSSearchFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        setQuery(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() {
            return false
        }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if query.isEmpty { return false }
            guard !rows.isEmpty else { return true }
            let row = max(tableView.selectedRow, 0)
            setSelection(row)
            activate(row: row)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if searchField.stringValue.isEmpty { return false }
            searchField.stringValue = ""
            setQuery("")
            return true
        default:
            return false
        }
    }

    /// Up and Down from the search field: switch panes when browsing, but only highlight a search
    /// result, which Return or a click then opens.
    private func moveSelection(by delta: Int) {
        guard !rows.isEmpty else { return }
        let current = tableView.selectedRow
        var next = current < 0 ? (delta > 0 ? 0 : rows.count - 1) : min(max(current + delta, 0), rows.count - 1)
        // Group headers are skipped; at either end the selection stays where it is.
        while rows.indices.contains(next), rows[next].isHeader {
            next += delta > 0 ? 1 : -1
        }
        guard rows.indices.contains(next) else { return }
        if query.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            tableView.scrollRowToVisible(next)
        } else {
            setSelection(next)
        }
    }

    @objc private func rowClicked(_ sender: Any?) {
        // Browsing switches panes through the selection; a search result opens on every click,
        // also when it is already highlighted.
        guard !query.isEmpty, tableView.clickedRow >= 0 else { return }
        activate(row: tableView.clickedRow)
    }

    // MARK: NSTableViewDataSource, NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header:
            return row == 0 ? Metrics.firstHeaderRowHeight : Metrics.headerRowHeight
        case .pane:
            return Metrics.paneRowHeight
        case let .result(entry):
            return entry.kind == .pane || entry.kind == .filter ? Metrics.paneRowHeight : Metrics.resultRowHeight
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        !rows[row].isHeader
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if case let .header(title) = rows[row] {
            let header = (tableView.makeView(withIdentifier: SettingsSidebarHeaderCell.identifier, owner: self)
                as? SettingsSidebarHeaderCell) ?? SettingsSidebarHeaderCell()
            header.title.stringValue = title
            return header
        }
        let cell = (tableView.makeView(withIdentifier: SettingsSidebarCell.identifier, owner: self)
            as? SettingsSidebarCell) ?? SettingsSidebarCell()
        switch rows[row] {
        case .header:
            break
        case let .pane(pane):
            cell.configure(icon: SettingsTile.image(for: pane), title: pane.toolbarItemLabel)
        case let .result(entry):
            let pane = owner?.pane(withIdentifier: entry.paneIdentifier)
            let icon = pane.map { SettingsTile.image(for: $0) } ?? NSImage()
            switch entry.kind {
            case .filter:
                let title = String(format: localized("Search %@ for “%@”", "Settings search, forward the query to a pane's filter"),
                                   entry.paneTitle, query)
                cell.configure(icon: icon, title: title)
            case .pane:
                cell.configure(icon: icon, title: entry.title)
            default:
                cell.configure(icon: icon, title: entry.title, breadcrumbOf: entry)
            }
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingSelection, query.isEmpty else { return }
        activate(row: tableView.selectedRow)
    }
}

/// A group's title above its panes, like "File Panels".
private final class SettingsSidebarHeaderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("SettingsSidebarHeaderCell")
    let title = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        title.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false
        title.setAccessibilityRole(.staticText)
        addSubview(title)
        textField = title
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            title.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Opens the highlighted search result on Return when the list has the focus, and moves with Up and Down
/// past the group headers.
private final class SettingsSidebarTableView: NSTableView {
    var onReturn: (() -> Void)?
    var onMove: ((Int) -> Void)?

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
        } else if flags.isEmpty, event.keyCode == 125 || event.keyCode == 126, let onMove {
            onMove(event.keyCode == 125 ? 1 : -1)
        } else {
            super.keyDown(with: event)
        }
    }
}

private final class SettingsSidebarCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("SettingsSidebarCell")
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let stack = NSStackView()
    private var breadcrumbEntry: NCSettingsSearchEntry?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier

        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        title.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: NSFont.systemFontSize)
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        subtitle.textColor = .secondaryLabelColor
        for label in [title, subtitle] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(subtitle)
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(icon)
        addSubview(stack)
        imageView = icon
        textField = title
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Metrics.tileSize),
            icon.heightAnchor.constraint(equalToConstant: Metrics.tileSize),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.cellTextInset),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Shows the entry's breadcrumb as the subtitle, shortened by whole sections to fit the cell.
    func configure(icon image: NSImage, title text: String, breadcrumbOf entry: NCSettingsSearchEntry? = nil) {
        icon.image = image
        title.stringValue = text
        let breadcrumb = entry?.breadcrumb ?? ""
        breadcrumbEntry = breadcrumb.isEmpty ? nil : entry
        subtitle.isHidden = breadcrumb.isEmpty
        toolTip = breadcrumb.isEmpty ? nil : "\(text)\n\(breadcrumb)"
        updateSubtitle()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateSubtitle()
    }

    private func updateSubtitle() {
        guard let entry = breadcrumbEntry else {
            subtitle.stringValue = ""
            return
        }
        // The text's room: the cell minus the icon and the gaps around it. Auto Layout places the
        // label by its alignment rect, which already leaves out the label's own padding.
        let width = bounds.width - Metrics.cellTextInset - 4
        let text = width > 0
            ? NCSettingsSearch.breadcrumb(for: entry, fittingWidth: width, font: subtitle.font ?? .systemFont(ofSize: 0))
            : entry.breadcrumb
        if subtitle.stringValue != text {
            subtitle.stringValue = text
        }
    }
}

// MARK: - Icons

/// The coloured, rounded tiles System Settings uses for its panes.
@MainActor
private enum SettingsTile {
    private static let styles: [String: (symbol: String, color: NSColor)] = [
        "PreferencesWindowGeneralTab": ("gearshape.fill", .systemGray),
        "PreferencesWindowThemesTab": ("paintbrush.fill", .systemPurple),
        "PanelsBehaviour": ("slider.horizontal.3", .systemBlue),
        "PanelsLayouts": ("rectangle.split.3x1.fill", .systemBlue),
        "PanelsPresentation": ("textformat", .systemBlue),
        "PanelsQuickSearch": ("magnifyingglass", .systemBlue),
        "PanelsTags": ("tag.fill", .systemBlue),
        "PreferencesWindowViewerTab": ("doc.text.magnifyingglass", .systemOrange),
        "PreferencesWindowViewerModesTab": ("doc.viewfinder", .systemOrange),
        "PreferencesWindowExternalEditorsTab": ("square.and.pencil", .systemGreen),
        "PreferencesWindowTerminalTab": ("apple.terminal.fill", NSColor(white: 0.25, alpha: 1)),
        "PreferencesWindowCompressionTab": ("doc.zipper", .systemBrown),
        "PreferencesWindowHotkeysTab": ("keyboard.fill", .systemIndigo),
        "PreferencesWindowToolsTab": ("wrench.and.screwdriver.fill", .systemRed),
        "PreferencesWindowLanguageTab": ("globe", .systemTeal),
    ]
    private static var cache: [String: NSImage] = [:]

    static func image(for pane: Pane) -> NSImage {
        if let image = cache[pane.identifier] {
            return image
        }
        let style = styles[pane.identifier]
        let color = style?.color ?? .systemGray
        let glyph: NSImage
        if let style, let symbol = NSImage(systemSymbolName: style.symbol, accessibilityDescription: nil) {
            glyph = symbol.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))) ?? symbol
        } else {
            glyph = whiteCopy(of: pane.toolbarItemImage)
        }
        let side = Metrics.tileSize
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 5.5, yRadius: 5.5)
            let gradient = NSGradient(starting: color.blended(withFraction: 0.18, of: .white) ?? color,
                                      ending: color)
            gradient?.draw(in: tile, angle: -90)
            var size = glyph.size
            let limit = side - 8
            if size.width > limit || size.height > limit {
                let scale = min(limit / size.width, limit / size.height)
                size = NSSize(width: size.width * scale, height: size.height * scale)
            }
            glyph.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                  width: size.width, height: size.height))
            return true
        }
        image.accessibilityDescription = pane.toolbarItemLabel
        cache[pane.identifier] = image
        return image
    }

    /// A pane's own toolbar image, drawn white so it shows on the tile.
    private static func whiteCopy(of image: NSImage) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            NSColor.white.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}
