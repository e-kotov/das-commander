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

/// Reads up to `count` bytes at `offset` into the buffer; returns the number read, 0 at the end of
/// the file, or -1 after an error. Called from several threads.
public typealias TableFileReader = @Sendable (Int64, UnsafeMutableRawPointer, Int) -> Int
/// The description of the last error, if any.
public typealias TableFileError = @Sendable () -> String?

/// One opening of a file: its size (negative if it could not be opened), how to read it and why it
/// failed. The file is closed when the handle and its blocks are released, so each reading of the
/// table owns its own handle, and reads still under way finish on the handle they started with.
@objc(NCViewerTableFileHandle)
public final class TableFileHandle: NSObject, @unchecked Sendable {
    @objc public let size: Int64
    let reader: TableFileReader
    let error: TableFileError

    @objc public init(size: Int64, reader: @escaping TableFileReader, error: @escaping TableFileError) {
        self.size = size
        self.reader = reader
        self.error = error
    }
}

/// Opens the file on a background queue. The block it gets says whether the opening is no longer
/// needed.
public typealias TableFileOpener = @Sendable (@escaping @Sendable () -> Bool) -> TableFileHandle

/// The bytes of a file in a virtual file system (an archive, SFTP), through the Viewer's own access.
/// A read stops between the calls to `reader` once the table no longer needs the file.
private final class BlockByteSource: CSVByteSource, @unchecked Sendable {
    let size: Int
    private let reader: TableFileReader
    private let errorText: TableFileError
    private let isCancelled: @Sendable () -> Bool
    private let lock = NSLock()
    private var failed = false

    init(
        size: Int, reader: @escaping TableFileReader, errorText: @escaping TableFileError,
        isCancelled: @escaping @Sendable () -> Bool
    ) {
        self.size = size
        self.reader = reader
        self.errorText = errorText
        self.isCancelled = isCancelled
    }

    /// Why the file could not be read, if a read failed rather than met a shorter file.
    var failure: String? {
        lock.lock()
        let failed = self.failed
        lock.unlock()
        return failed ? (errorText() ?? "The file could not be read.") : nil
    }

    func read(offset: Int, count: Int) -> [UInt8] {
        let wanted = max(0, min(count, size - offset))
        guard wanted > 0 else { return [] }
        return [UInt8](unsafeUninitializedCapacity: wanted) { buffer, initialized in
            var done = 0
            while done < wanted, !isCancelled() {
                let got = reader(Int64(offset + done), buffer.baseAddress! + done, wanted - done)
                if got < 0 {
                    lock.lock()
                    failed = true
                    lock.unlock()
                }
                if got <= 0 { break }
                done += got
            }
            initialized = done
        }
    }
}

/// How many queries run at the same time; tests check that they never overlap.
private final class QueryStatistics: @unchecked Sendable {
    static let shared = QueryStatistics()
    private let lock = NSLock()
    private var running = 0
    private(set) var maxRunning = 0

    func begin() {
        lock.lock()
        running += 1
        maxRunning = max(maxRunning, running)
        lock.unlock()
    }

    func end() {
        lock.lock()
        running -= 1
        lock.unlock()
    }

    func reset() {
        lock.lock()
        maxRunning = running
        lock.unlock()
    }

    var maximum: Int {
        lock.lock()
        defer { lock.unlock() }
        return maxRunning
    }
}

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
    nonisolated private static let pageSize = 200
    /// Characters of each cell sent with rows (more than a cell shows); the tooltip asks for the whole
    /// cell (`op: "cell"`).
    nonisolated private static let pageCellLength = 200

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
    private var source: Source?
    private var pendingFocusFilter = false
    private var pageLoaded: Bool { web?.isPageLoaded ?? false }
    private var theme: [String: Any] = [:]
    private var lastReopen = -Double.infinity
    // Reopens because the file changed, since the last time it was read to its end unchanged.
    private var reopensInARow = 0
    private static let maxReopensInARow = 3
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
    // Serial: a sort of millions of rows takes hundreds of megabytes, so at most one runs at a time,
    // and a new query cancels the previous one, which then stops quickly.
    private static let queryQueue = DispatchQueue(label: "pro.ekotov.dascommander.table.query", qos: .userInitiated)

    /// The most queries that ran at the same time since `resetQueryStatistics`.
    @objc public static var maxConcurrentQueries: Int { QueryStatistics.shared.maximum }
    @objc public static func resetQueryStatistics() { QueryStatistics.shared.reset() }

    /// Where the rows come from: a file opened and read through the Viewer's own access to it (RoutedIO for
    /// local files, the virtual file system for others).
    private struct Source {
        let name: String
        let opener: TableFileOpener
        var fileName: String { (name as NSString).lastPathComponent }
    }

    /// The state of one opened file. Its work is cancelled when it is replaced or released.
    private final class Session {
        let generation: Int
        let name: String
        let start = nowMS()
        let indexCancellation = CSVCancellation()
        var queryCancellation = CSVCancellation()
        var document: CSVDocument?
        var byteSource: BlockByteSource?
        var firstRowsJSON: String?
        // Rows per page: fewer than 200 when long rows would make a page large.
        var pageSize = TableModeHost.pageSize
        var status: CSVDocument.IndexStatus?
        var error: String?
        var views: [Int: CSVRowView] = [:]
        var nextViewID = 1
        var lastStatusPush = 0.0
        var reopenScheduled = false
        var initSent = false
        var painted = false

        init(generation: Int, name: String) {
            self.generation = generation
            self.name = name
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

    /// Shows a file, opened by `opener` each time the table reads it from the start.
    @objc public func open(name: String, opener: @escaping TableFileOpener) {
        source = Source(name: name, opener: opener)
        reopensInARow = 0
        startSession()
    }

    /// Cancels all work and releases the file, keeping the view.
    @objc public func close() {
        source = nil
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
        guard pageLoaded else {
            // The field exists once the page has loaded.
            pendingFocusFilter = true
            return
        }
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
            if session == nil, source != nil { startSession() }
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
        pendingFocusFilter = false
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
        if pendingFocusFilter {
            pendingFocusFilter = false
            focusFilter()
        }
    }

    // The page was reloaded after its process ended: send the file again; the page fetches its rows.
    fileprivate func pageDidReset() {
        session?.initSent = false
        filterHasFocus = false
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
        guard let source, window != nil else {
            if pageLoaded { evaluate("csvClear();") }
            return
        }
        let session = Session(generation: Self.nextGeneration, name: source.fileName)
        Self.nextGeneration += 1
        self.session = session
        if pageLoaded { evaluate("csvClear();") }

        let generation = session.generation
        let cancellation = session.indexCancellation
        let pageSize = Self.pageSize
        let isCancelled: @Sendable () -> Bool = { cancellation.isCancelled }
        Self.indexQueue.async { [weak self] in
            let document: CSVDocument
            var byteSource: BlockByteSource?
            do {
                let ext = (source.fileName as NSString).pathExtension.lowercased()
                let preferred: UInt8? = ext == "tsv" || ext == "tab" ? 0x09 : nil
                let handle = source.opener(isCancelled)
                if cancellation.isCancelled { return }
                guard handle.size >= 0 else {
                    let message = handle.error() ?? CSVDocumentError.unreadableFile.localizedDescription
                    DispatchQueue.main.async {
                        self?.documentFailed(generation: generation, message: message, fileChanged: false)
                    }
                    return
                }
                let blocks = BlockByteSource(
                    size: Int(handle.size), reader: handle.reader, errorText: handle.error, isCancelled: isCancelled)
                byteSource = blocks
                document = try CSVDocument(source: blocks, preferredDelimiter: preferred, isCancelled: isCancelled)
            } catch CSVDocumentError.cancelled {
                return // the table no longer needs the file
            } catch CSVDocumentError.fileTooLarge {
                let message = CSVDocumentError.fileTooLarge.localizedDescription
                DispatchQueue.main.async { self?.cannotShow(generation: generation, message: message) }
                return
            } catch {
                if cancellation.isCancelled { return }
                let message = byteSource?.failure ?? error.localizedDescription
                let changed = byteSource?.failure == nil && (error as? CSVDocumentError) == .fileChanged
                DispatchQueue.main.async {
                    self?.documentFailed(generation: generation, message: message, fileChanged: changed)
                }
                return
            }
            if cancellation.isCancelled { return }
            document.indexNextChunk()
            // At most about CSVDocument.maxPageBytes of the file per page; long rows make smaller pages,
            // so that each page stays about the same size. Serialized here, not on the main thread.
            let firstPage = document.pageRows(0..<pageSize, maxCellLength: Self.pageCellLength, isCancelled: isCancelled)
            let firstRows = Self.jsonText(firstPage.rows)
            let rowsPerPage = Self.rowsPerPage(firstPage, pageSize: pageSize)
            let status = document.indexStatus
            // A newer file or a closed view supersedes this one.
            if cancellation.isCancelled { return }
            DispatchQueue.main.async { [byteSource] in
                self?.documentOpened(
                    generation: generation, document: document, byteSource: byteSource, firstRows: firstRows,
                    pageSize: rowsPerPage, status: status)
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
        generation: Int, document: CSVDocument, byteSource: BlockByteSource?, firstRows: String,
        pageSize: Int, status: CSVDocument.IndexStatus
    ) {
        guard let session = current(generation) else { return }
        session.document = document
        session.byteSource = byteSource
        session.firstRowsJSON = firstRows
        session.pageSize = pageSize
        session.status = status
        if status.sourceChanged {
            fileChangedWhileRead(session)
            return
        }
        timingLog.debug(
            "t=\(nowMS(), format: .fixed(precision: 3), privacy: .public) table rows ready \(session.name, privacy: .public) after \(Int(nowMS() - session.start), privacy: .public) ms"
        )
        sendInitIfReady()
    }

    private func documentFailed(generation: Int, message: String, fileChanged: Bool) {
        guard let session = current(generation) else { return }
        if fileChanged {
            fileChangedWhileRead(session)
            return
        }
        showError(message, in: session)
    }

    /// A file that changed while it was read can give missing, cut or wrong rows, so the table
    /// reads it again from the start. Called after every read and query on the main queue, whatever
    /// became of the request, so the signal is not lost with a discarded reply.
    private func reopenIfSourceChanged(_ document: CSVDocument, generation: Int) {
        guard let session = current(generation), session.document === document, document.indexStatus.sourceChanged
        else { return }
        fileChangedWhileRead(session)
    }

    // A short read: either the file shrank, then it is read again (a few times in a row at most), or
    // reading failed, then the error is shown instead of reading again and again.
    private func fileChangedWhileRead(_ session: Session) {
        if let failure = session.byteSource?.failure {
            showError(failure, in: session)
            return
        }
        guard reopensInARow < Self.maxReopensInARow else {
            showError("The file keeps changing while it is read. Open it again later.", in: session)
            return
        }
        scheduleReopen(of: session)
    }

    /// For tests: as if the current file had changed while it was read.
    @objc public func simulateFileChangeForTests() {
        if let session { fileChangedWhileRead(session) }
    }

    /// Called when the table cannot show the file at all, e.g. a UTF-16 file too large to convert;
    /// the Viewer then shows it in another mode. Without a handler, the reason is shown in the table.
    @objc public var cannotShowTable: ((String) -> Void)?

    private func cannotShow(generation: Int, message: String) {
        guard let session = current(generation) else { return }
        if let cannotShowTable {
            timingLog.debug("table hands \(session.name, privacy: .public) back to the Viewer: \(message, privacy: .public)")
            session.cancel()
            cannotShowTable(message)
        } else {
            showError(message, in: session)
        }
    }

    private func showError(_ message: String, in session: Session) {
        guard session.error == nil else { return }
        timingLog.debug("table cannot show \(session.name, privacy: .public): \(message, privacy: .public)")
        session.cancel()
        // The file is closed once work still under way lets go of it.
        session.document = nil
        session.byteSource = nil
        session.firstRowsJSON = nil
        session.views = [:]
        session.error = message
        session.initSent = false
        sendInitIfReady()
    }

    // Reopens soon, at most about once a second while the file keeps changing. The reopening belongs to
    // the session that asked for it: if that session was replaced (another file, a refresh) or ended with
    // an error in the meantime, it is dropped.
    private func scheduleReopen(of session: Session) {
        guard !session.reopenScheduled else { return }
        session.reopenScheduled = true
        reopensInARow += 1
        let generation = session.generation
        let delay = nowMS() - lastReopen < 1000 ? 1.0 : 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let session = self.current(generation), session.error == nil, self.window != nil
            else { return }
            self.lastReopen = nowMS()
            timingLog.debug("table reopens \(session.name, privacy: .public): the file changed")
            self.startSession()
        }
    }

    private func sendInitIfReady() {
        guard pageLoaded, let session, !session.initSent else { return }
        var config: [String: Any] = [
            "generation": session.generation, "theme": theme, "pageSize": session.pageSize,
        ]
        // Sent once; after a reload of the page it asks for its rows instead.
        var rows = "null"
        if let document = session.document, let status = session.status {
            config["headers"] = document.headers
            config["totalColumns"] = document.totalColumnCount
            if let firstRows = session.firstRowsJSON { rows = firstRows }
            config["status"] = Self.statusObject(status)
        } else if let error = session.error {
            config["error"] = error
        } else {
            return
        }
        session.initSent = true
        session.firstRowsJSON = nil
        session.lastStatusPush = nowMS()
        evaluate("csvInit(\(json(config)), \(rows));")
    }

    private static func statusObject(_ status: CSVDocument.IndexStatus) -> [String: Any] {
        ["rowCount": status.rowCount, "fraction": status.fraction, "complete": status.isComplete]
    }

    private func indexDidProgress(generation: Int, status: CSVDocument.IndexStatus) {
        guard let session = current(generation) else { return }
        session.status = status
        if status.sourceChanged {
            fileChangedWhileRead(session)
            return
        }
        if status.isComplete { reopensInARow = 0 } // read to its end unchanged
        indexProgressed?(status.rowCount, status.isComplete)
        if status.isComplete {
            timingLog.debug(
                "t=\(nowMS(), format: .fixed(precision: 3), privacy: .public) table index complete \(session.name, privacy: .public) after \(Int(nowMS() - session.start), privacy: .public) ms: \(status.rowCount, privacy: .public) rows"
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

    /// Rows per page so that a page holds about CSVDocument.maxPageBytes: as many as the first page
    /// had when it was cut, or, when only a few rows were indexed yet, as many as fit at their size.
    nonisolated private static func rowsPerPage(_ firstPage: (rows: [[String]], cut: Bool), pageSize: Int) -> Int {
        if firstPage.cut { return max(1, firstPage.rows.count) }
        let bytes = firstPage.rows.reduce(0) { $0 + $1.reduce(0) { $0 + $1.utf8.count + 1 } }
        guard bytes > 0, !firstPage.rows.isEmpty else { return pageSize }
        let fit = firstPage.rows.count * CSVDocument.maxPageBytes / bytes
        return min(pageSize, max(1, fit))
    }

    nonisolated private static func jsonText(_ object: Any) -> String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: object),
            let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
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
                // Long rows can make fewer rows come back; the page asks for the rest.
                let page: (rows: [[String]], cut: Bool)
                var ids: [Int] = []
                if let view {
                    let range = max(0, min(start, view.count))..<max(0, min(start + count, view.count))
                    page = document.pageRows(in: view, range, maxCellLength: Self.pageCellLength)
                    ids = view.rowIDs[range.prefix(page.rows.count)].map { Int($0) }
                } else {
                    page = document.pageRows(
                        start..<(start + count), maxCellLength: Self.pageCellLength,
                        isCancelled: { cancellation.isCancelled })
                }
                // Serialized here, not on the main thread; the page parses the text.
                var result: [String: Any] = ["view": viewID, "start": start, "rows": page.rows]
                if view != nil { result["ids"] = ids }
                let text = Self.jsonText(result)
                DispatchQueue.main.async { [weak self] in
                    reply(text, nil)
                    self?.reopenIfSourceChanged(document, generation: generation)
                }
            }

        case "cell":
            // The whole text of one cell (up to the document's cell length), for a tooltip.
            guard let row = int("row"), let column = int("column"), row >= 0 else {
                reply(nil, "bad cell request")
                return
            }
            let viewID = int("view") ?? 0
            let view = viewID == 0 ? nil : session.views[viewID]
            if viewID != 0 && view == nil {
                reply(["stale": true], nil)
                return
            }
            let cancellation = session.indexCancellation
            let generation = session.generation
            Self.readQueue.async { [weak self] in
                // View rows by their position in the view, file rows by their data row.
                let rows: [[String]]
                if let view {
                    rows = row < view.count ? document.rows(in: view, row..<(row + 1)) : []
                } else {
                    rows = document.rows(row..<(row + 1), isCancelled: { cancellation.isCancelled })
                }
                var text: String?
                if let cells = rows.first, column >= 0, column < cells.count { text = cells[column] }
                DispatchQueue.main.async { [weak self] in
                    var result: [String: Any] = ["view": viewID, "row": row, "column": column]
                    if let text { result["text"] = text }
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
                QueryStatistics.shared.begin()
                var memoryLimitReached = false
                let view =
                    cancellation.isCancelled
                    ? nil
                    : document.makeView(
                        filter: filter, sortColumn: sortColumn, ascending: ascending,
                        isCancelled: { cancellation.isCancelled },
                        onMemoryLimitReached: { memoryLimitReached = true })
                QueryStatistics.shared.end()
                DispatchQueue.main.async { [weak self] in
                    guard let self else {
                        reply(["cancelled": true], nil)
                        return
                    }
                    defer { self.reopenIfSourceChanged(document, generation: generation) }
                    guard !cancellation.isCancelled, let session = self.current(generation) else {
                        reply(["cancelled": true], nil)
                        return
                    }
                    if memoryLimitReached {
                        let action = sortColumn != nil ? "sort" : "filter"
                        reply([
                            "error": "Too much data to \(action) within the memory limit. Narrow the filter and try again."
                        ], nil)
                        return
                    }
                    guard let view else {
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
                    "t=\(nowMS(), format: .fixed(precision: 3), privacy: .public) table first rows \(what, privacy: .public) \(session.name, privacy: .public) after \(Int(elapsed), privacy: .public) ms"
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
