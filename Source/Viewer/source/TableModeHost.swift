// Copyright (C) 2026 The Das Commander contributors. Subject to GNU General Public License version 3.
// Adapted from PreviewViewController.swift of CSV Quick Look (MIT, see CSVCore/README.md).
import AppKit
import QuartzCore
import WebKit
import os

// CSVDocument and CSVCancellation are documented as safe to use from several threads; the engine
// files stay byte-identical to their source, so the conformances are declared here.
extension CSVDocument: @unchecked Sendable {}
extension CSVCancellation: @unchecked Sendable {}

private let timingLog = Logger(subsystem: "pro.ekotov.dascommander", category: "PreviewTiming")

private func nowMS() -> Double { CACurrentMediaTime() * 1000 }

/// Shows a CSV/TSV file as a table in a web view without loading the whole file.
///
/// The first rows are parsed and sent with the page. The rest of the file is indexed in the
/// background, and the page asks for rows as it scrolls (`op: "rows"`). Filter and sort run
/// natively over the whole file (`op: "query"`) and produce a row view that the page then reads
/// in the same way. Leaving the window, or opening another file, cancels the work at once.
///
/// The opposite-panel Viewer makes a new host for every file. Starting a web view each time means
/// starting a WebKit content process each time, which occasionally blocked the main thread for
/// seconds while stepping quickly through files. So a host that leaves its window parks its web
/// view, with the page loaded and cleared, and the next host takes it over.
@objc(NCViewerTableModeHost)
@MainActor
public final class TableModeHost: NSView {
    private static let pageSize = 200

    /// The folder with table.html, table.js and table.css.
    @objc public static var resourceDirectory: URL?

    /// Called once per file with the milliseconds from `open` to the first rows on screen (in a
    /// hidden window, which draws nothing, to the first rows laid out).
    @objc public var firstRowsPainted: ((Double) -> Void)?
    /// Whether the last `firstRowsPainted` came from a hidden page.
    @objc public private(set) var lastPaintWasLayoutOnly = false
    /// Called whenever the indexing of the current file progresses: rows found, and whether done.
    @objc public var indexProgressed: ((Int, Bool) -> Void)?

    @objc public var webView: WKWebView? { web }
    @objc public private(set) var filterHasFocus = false

    private var web: TableWebView?
    private var session: Session?
    private var path: String?
    private var pageLoaded: Bool { web?.isPageLoaded ?? false }
    private var theme: [String: Any] = [:]
    private var reopenPending = false
    private var lastReopen = -Double.infinity
    // Unique across hosts, as a web view moves from host to host.
    private static var nextGeneration = 1

    // The web view parked by the last host that left its window, kept for a minute.
    private static var parked: TableWebView?
    private static var parkToken = 0
    @objc public static var hasParkedWebView: Bool { parked != nil }
    @objc public static func dropParkedWebView() { parked = nil }

    private static let indexQueue = DispatchQueue(
        label: "pro.ekotov.dascommander.table.index", qos: .userInitiated, attributes: .concurrent)
    private static let readQueue = DispatchQueue(
        label: "pro.ekotov.dascommander.table.read", qos: .userInitiated, attributes: .concurrent)
    private static let queryQueue = DispatchQueue(
        label: "pro.ekotov.dascommander.table.query", qos: .userInitiated, attributes: .concurrent)

    /// The state of one opened file. Its work is cancelled when it is replaced or released.
    private final class Session {
        let generation: Int
        let url: URL
        let start = nowMS()
        let indexCancellation = CSVCancellation()
        var queryCancellation = CSVCancellation()
        var document: CSVDocument?
        var firstRows: [[String]] = []
        var status: CSVDocument.IndexStatus?
        var error: String?
        var views: [Int: CSVRowView] = [:]
        var nextViewID = 1
        var lastStatusPush = 0.0
        var initSent = false
        var painted = false

        init(generation: Int, url: URL) {
            self.generation = generation
            self.url = url
        }

        func cancel() {
            indexCancellation.cancel()
            queryCancellation.cancel()
        }

        deinit {
            indexCancellation.cancel()
            queryCancellation.cancel()
        }
    }

    @objc public override init(frame: NSRect) {
        super.init(frame: frame)
        attachWebView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Public interface

    /// Shows the file at `path`, or nothing for `nil`, cancelling the work for the previous file.
    @objc public func open(path: String?) {
        self.path = path
        startSession()
    }

    /// Cancels all work and releases the file, keeping the view.
    @objc public func close() {
        path = nil
        stopSession()
    }

    /// Colours as CSS values and the cell font.
    @objc public func setTheme(
        background: String, text: String, selection: String, fontFamily: String, fontSize: Double, isDark: Bool
    ) {
        theme = [
            "background": background, "text": text, "selection": selection,
            "fontFamily": fontFamily, "fontSize": fontSize, "isDark": isDark,
        ]
        if pageLoaded, session?.initSent == true {
            evaluate("csvApplyTheme(\(json(theme)));")
        }
    }

    /// Moves the keyboard focus into the filter field.
    @objc public func focusFilter() {
        guard let web else { return }
        window?.makeFirstResponder(web)
        // Keys typed straight away belong to the field, before the page confirms its focus.
        filterHasFocus = true
        evaluate("csvFocusFilter();")
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            // The Viewer moved on (another file, another mode, closed): stop reading this one now.
            stopSession()
            parkWebView()
        } else {
            attachWebView()
            if session == nil, path != nil { startSession() }
        }
    }

    // MARK: - Web view

    private func attachWebView() {
        guard web == nil else { return }
        let web = Self.parked ?? TableWebView.make()
        Self.parked = nil
        web.owner = self
        web.bridge.owner = self
        web.frame = bounds
        addSubview(web)
        self.web = web
        filterHasFocus = false
    }

    private func parkWebView() {
        guard let web else { return }
        self.web = nil
        filterHasFocus = false
        web.owner = nil
        web.bridge.owner = nil
        web.removeFromSuperview()
        web.evaluateJavaScript("csvClear(); searchInput.blur();", completionHandler: nil)
        Self.parked = web // a web view parked before is released
        Self.parkToken += 1
        let token = Self.parkToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            if Self.parkToken == token { Self.parked = nil }
        }
    }

    fileprivate func pageDidLoad() {
        sendInitIfReady()
        if let session, let document = session.document {
            reopenIfSourceChanged(document, generation: session.generation)
        }
    }

    fileprivate func pageDidReset() {
        session?.initSent = false
    }

    // MARK: - Sessions

    private func stopSession() {
        session?.cancel()
        session = nil
        if pageLoaded { evaluate("csvClear();") }
    }

    private func startSession() {
        session?.cancel()
        session = nil
        guard let path, !path.isEmpty, window != nil else {
            if pageLoaded { evaluate("csvClear();") }
            return
        }
        let session = Session(generation: Self.nextGeneration, url: URL(fileURLWithPath: path))
        Self.nextGeneration += 1
        self.session = session
        if pageLoaded { evaluate("csvClear();") }

        let generation = session.generation
        let url = session.url
        let cancellation = session.indexCancellation
        let pageSize = Self.pageSize
        Self.indexQueue.async { [weak self] in
            let document: CSVDocument
            do {
                document = try CSVDocument(url: url)
            } catch {
                let message = error.localizedDescription
                let changed = (error as? CSVDocumentError) == .fileChanged
                DispatchQueue.main.async {
                    self?.documentFailed(generation: generation, message: message, fileChanged: changed)
                }
                return
            }
            if cancellation.isCancelled { return }
            document.indexNextChunk()
            let firstRows = document.rows(0..<pageSize)
            let status = document.indexStatus
            // A newer file or a closed view supersedes this one.
            if cancellation.isCancelled { return }
            DispatchQueue.main.async {
                self?.documentOpened(generation: generation, document: document, firstRows: firstRows, status: status)
            }
            // Index the rest of the file, reporting progress to the page.
            document.buildIndex(isCancelled: { cancellation.isCancelled }) { status in
                DispatchQueue.main.async {
                    // Progress queued before a newer file or a closed view must not update the page.
                    guard !cancellation.isCancelled else { return }
                    self?.indexDidProgress(generation: generation, status: status)
                }
            }
        }
    }

    private func current(_ generation: Int) -> Session? {
        guard let session, session.generation == generation else { return nil }
        return session
    }

    private func documentOpened(
        generation: Int, document: CSVDocument, firstRows: [[String]], status: CSVDocument.IndexStatus
    ) {
        guard let session = current(generation) else { return }
        session.document = document
        session.firstRows = firstRows
        session.status = status
        if status.sourceChanged {
            scheduleReopen()
            return
        }
        timingLog.debug(
            "t=\(nowMS(), format: .fixed(precision: 3), privacy: .public) table rows ready \(session.url.lastPathComponent, privacy: .public) after \(Int(nowMS() - session.start), privacy: .public) ms"
        )
        sendInitIfReady()
    }

    private func documentFailed(generation: Int, message: String, fileChanged: Bool) {
        guard let session = current(generation) else { return }
        if fileChanged {
            scheduleReopen()
            return
        }
        session.error = message
        sendInitIfReady()
    }

    /// A file that changed while it was read can give missing, cut or wrong rows, so the table
    /// reads it again from the start. Called after every read and query on the main queue, whatever
    /// became of the request, so the signal is not lost with a discarded reply.
    private func reopenIfSourceChanged(_ document: CSVDocument, generation: Int) {
        guard let session = current(generation), session.document === document, document.indexStatus.sourceChanged
        else { return }
        scheduleReopen()
    }

    // Reopens soon, at most about once a second while the file keeps changing.
    private func scheduleReopen() {
        guard !reopenPending else { return }
        reopenPending = true
        let delay = nowMS() - lastReopen < 1000 ? 1.0 : 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.reopenPending = false
            guard self.window != nil, let path = self.path else { return }
            self.lastReopen = nowMS()
            timingLog.debug("table reopens \((path as NSString).lastPathComponent, privacy: .public): the file changed")
            self.startSession()
        }
    }

    private func sendInitIfReady() {
        guard pageLoaded, let session, !session.initSent else { return }
        var config: [String: Any] = ["generation": session.generation, "theme": theme, "pageSize": Self.pageSize]
        if let document = session.document, let status = session.status {
            config["headers"] = document.headers
            config["rows"] = session.firstRows
            config["status"] = Self.statusObject(status)
        } else if let error = session.error {
            config["error"] = error
        } else {
            return
        }
        session.initSent = true
        session.firstRows = []
        session.lastStatusPush = nowMS()
        evaluate("csvInit(\(json(config)));")
    }

    private static func statusObject(_ status: CSVDocument.IndexStatus) -> [String: Any] {
        ["rowCount": status.rowCount, "fraction": status.fraction, "complete": status.isComplete]
    }

    private func indexDidProgress(generation: Int, status: CSVDocument.IndexStatus) {
        guard let session = current(generation) else { return }
        session.status = status
        if status.sourceChanged {
            scheduleReopen()
            return
        }
        indexProgressed?(status.rowCount, status.isComplete)
        if status.isComplete {
            timingLog.debug(
                "t=\(nowMS(), format: .fixed(precision: 3), privacy: .public) table index complete \(session.url.lastPathComponent, privacy: .public) after \(Int(nowMS() - session.start), privacy: .public) ms: \(status.rowCount, privacy: .public) rows"
            )
        }
        // Throttle updates; always send the final one.
        guard pageLoaded, session.initSent, status.isComplete || nowMS() - session.lastStatusPush > 150 else { return }
        session.lastStatusPush = nowMS()
        evaluate("csvIndexProgress(\(json(Self.statusObject(status))));")
    }

    // MARK: - Page

    private func evaluate(_ script: String) {
        web?.evaluateJavaScript(script, completionHandler: nil)
    }

    private func json(_ object: Any) -> String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: object),
            let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    // MARK: - Messages from the page

    fileprivate func handleMessage(_ body: Any, reply: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let message = body as? [String: Any], let op = message["op"] as? String else {
            reply(nil, "bad message")
            return
        }
        func int(_ key: String) -> Int? { (message[key] as? NSNumber)?.intValue }

        if op == "focus" {
            filterHasFocus = (message["value"] as? Bool) ?? false
            reply(nil, nil)
            return
        }
        guard let session, int("generation") == session.generation, let document = session.document else {
            reply(["stale": true], nil)
            return
        }

        switch op {
        case "rows":
            guard let start = int("start"), let count = int("count"), start >= 0, count >= 0 else {
                reply(nil, "bad rows request")
                return
            }
            let viewID = int("view") ?? 0
            let view = viewID == 0 ? nil : session.views[viewID]
            if viewID != 0 && view == nil {
                reply(["view": viewID, "start": start, "stale": true], nil)
                return
            }
            let cancellation = session.indexCancellation
            let generation = session.generation
            Self.readQueue.async { [weak self] in
                if cancellation.isCancelled {
                    DispatchQueue.main.async { reply(["stale": true], nil) }
                    return
                }
                let rows: [[String]]
                var ids: [Int] = []
                if let view {
                    let range = start..<max(start, min(start + count, view.count))
                    rows = document.rows(in: view, range)
                    ids = view.rowIDs[range].map { Int($0) }
                } else {
                    rows = document.rows(start..<(start + count))
                }
                DispatchQueue.main.async { [weak self] in
                    var result: [String: Any] = ["view": viewID, "start": start, "rows": rows]
                    if view != nil { result["ids"] = ids }
                    reply(result, nil)
                    self?.reopenIfSourceChanged(document, generation: generation)
                }
            }

        case "query":
            session.queryCancellation.cancel()
            let filter = message["filter"] as? String ?? ""
            let sortColumn = int("sortColumn").flatMap { $0 >= 0 ? $0 : nil }
            let ascending = message["ascending"] as? Bool ?? true
            if filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && sortColumn == nil {
                session.views = [:]
                reply(["view": 0], nil)
                reopenIfSourceChanged(document, generation: session.generation)
                return
            }
            let cancellation = CSVCancellation()
            session.queryCancellation = cancellation
            let generation = session.generation
            let started = nowMS()
            Self.queryQueue.async { [weak self] in
                let view = document.makeView(
                    filter: filter, sortColumn: sortColumn, ascending: ascending,
                    isCancelled: { cancellation.isCancelled })
                DispatchQueue.main.async { [weak self] in
                    guard let self else {
                        reply(["cancelled": true], nil)
                        return
                    }
                    defer { self.reopenIfSourceChanged(document, generation: generation) }
                    guard let view, !cancellation.isCancelled, let session = self.current(generation) else {
                        reply(["cancelled": true], nil)
                        return
                    }
                    timingLog.debug("table query took \(Int(nowMS() - started), privacy: .public) ms")
                    let id = session.nextViewID
                    session.nextViewID += 1
                    session.views = [id: view]
                    reply(["view": id, "count": view.count], nil)
                }
            }

        case "painted":
            if !session.painted {
                session.painted = true
                let elapsed = nowMS() - session.start
                let what = (message["layoutOnly"] as? Bool) == true ? "laid out (page hidden)" : "painted"
                timingLog.debug(
                    "t=\(nowMS(), format: .fixed(precision: 3), privacy: .public) table first rows \(what, privacy: .public) \(session.url.lastPathComponent, privacy: .public) after \(Int(elapsed), privacy: .public) ms"
                )
                lastPaintWasLayoutOnly = (message["layoutOnly"] as? Bool) == true
                firstRowsPainted?(elapsed)
            }
            reply(nil, nil)

        default:
            reply(nil, "unknown op")
        }
    }

    // MARK: - Keyboard

    /// Keys the table handles itself while the filter field is not focused.
    fileprivate func tableKey(for event: NSEvent) -> String? {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        guard modifiers.isEmpty, let characters = event.charactersIgnoringModifiers,
            characters.unicodeScalars.count == 1, let scalar = characters.unicodeScalars.first
        else { return nil }
        switch Int(scalar.value) {
        case NSUpArrowFunctionKey: return "up"
        case NSDownArrowFunctionKey: return "down"
        case NSLeftArrowFunctionKey: return "left"
        case NSRightArrowFunctionKey: return "right"
        case NSPageUpFunctionKey: return "pageUp"
        case NSPageDownFunctionKey: return "pageDown"
        case NSHomeFunctionKey: return "home"
        case NSEndFunctionKey: return "end"
        case 0x2F: return "filter" // "/"
        default: return nil
        }
    }

    fileprivate func performTableKey(_ key: String) {
        if key == "filter" {
            focusFilter()
        } else {
            evaluate("csvKey('\(key)');")
        }
    }
}

/// The web view of the table. While the filter field is not focused it scrolls the table with the
/// navigation keys and passes every other key on, as the Text and Hex views do, so the Viewer's own
/// keys keep working.
private final class TableWebView: WKWebView {
    weak var owner: TableModeHost?
    let bridge = ScriptBridge()
    var isPageLoaded = false

    static func make() -> TableWebView {
        let config = WKWebViewConfiguration()
        let web = TableWebView(frame: .zero, configuration: config)
        config.userContentController.addScriptMessageHandler(web.bridge, contentWorld: .page, name: "csv")
        web.navigationDelegate = PageTracker.shared
        web.setValue(false, forKey: "drawsBackground")
        web.autoresizingMask = [.width, .height]
        web.loadPage()
        return web
    }

    func loadPage() {
        isPageLoaded = false
        guard let directory = TableModeHost.resourceDirectory else { return }
        loadFileURL(directory.appendingPathComponent("table.html"), allowingReadAccessTo: directory)
    }

    // WebKit claims key equivalents such as F3, Shift-F3 and Space while it is the first responder,
    // which would keep them from the menu and the Viewer. Outside the filter field only Command
    // shortcuts (Copy, Select All) are left to it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let owner, !owner.filterHasFocus, !event.modifierFlags.contains(.command) {
            return false
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard let owner, !owner.filterHasFocus else {
            super.keyDown(with: event)
            return
        }
        if let key = owner.tableKey(for: event) {
            owner.performTableKey(key)
        } else if let next = nextResponder {
            next.keyDown(with: event)
        }
    }

    // Esc closes the Viewer window or sheet as in the other modes, unless the filter field has it.
    override func cancelOperation(_ sender: Any?) {
        if let owner, owner.filterHasFocus { return }
        nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender)
    }

    override func keyUp(with event: NSEvent) {
        guard let owner, !owner.filterHasFocus else {
            super.keyUp(with: event)
            return
        }
        nextResponder?.keyUp(with: event)
    }
}

/// Tells the web view's host when its page has loaded, and reloads the page if its process ends.
@MainActor
private final class PageTracker: NSObject, WKNavigationDelegate {
    static let shared = PageTracker()

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let web = webView as? TableWebView else { return }
        web.isPageLoaded = true
        web.owner?.pageDidLoad()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let web = webView as? TableWebView else { return }
        web.owner?.pageDidReset()
        web.loadPage()
    }
}

/// Forwards page messages to the web view's current host without retaining it.
@MainActor
private final class ScriptBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var owner: TableModeHost?

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        guard let owner else {
            replyHandler(nil, "table closed")
            return
        }
        owner.handleMessage(message.body, reply: replyHandler)
    }
}
