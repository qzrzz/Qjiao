//
//  DiagnosticsView.swift
//  kero
//


import AppKit
import Combine
import Foundation

@MainActor
final class DiagnosticsViewModel {
    struct ReportItem: Identifiable, Hashable, Sendable {
        let url: URL
        let modifiedAt: Date
        let byteCount: Int64

        var id: URL { url }
    }

    enum Selection: Hashable {
        case live
        case report(URL)
    }

    private(set) var snapshot: RuntimeDiagnostics.LiveSnapshot?
    private(set) var reports: [ReportItem] = []
    private(set) var reportText = ""
    private(set) var reportError: String?
    private(set) var selection: Selection = .live

    var onChange: (() -> Void)?
    private var reloadID = UUID()

    func reload() async {
        let id = UUID()
        reloadID = id
        let payload = await Task.detached(priority: .utility) {
            let snapshot = RuntimeDiagnostics.shared.liveSnapshot()
            let reports = Self.loadReports()
            return (snapshot, reports)
        }.value
        guard reloadID == id, !Task.isCancelled else { return }
        defer { onChange?() }
        snapshot = payload.0
        reports = payload.1

        if case let .report(url) = selection {
            if reports.contains(where: { $0.url == url }) {
                await loadReport(url)
            } else {
                selection = .live
                reportText = ""
                reportError = nil
            }
        }
    }

    func select(_ selection: Selection) {
        self.selection = selection
        reportText = ""
        reportError = nil
        defer { onChange?() }
        guard case let .report(url) = selection else {
            reportText = ""
            reportError = nil
            return
        }
        Task { await loadReport(url) }
    }

    func generateReport() {
        RuntimeDiagnostics.shared.generateManualReport()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            await self?.reload()
            guard let self, let report = self.reports.first else { return }
            self.select(.report(report.url))
        }
    }

    func revealSelectionInFinder() {
        let directory = RuntimeDiagnostics.diagnosticsDirectoryURL
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if case let .report(url) = selection {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(directory)
        }
    }

    func copyReport() {
        guard case .report = selection, !reportText.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(reportText, forType: .string)
    }

    private func loadReport(_ url: URL) async {
        let result = await Task.detached(priority: .utility) { () -> Result<String, Error> in
            Result { try String(contentsOf: url, encoding: .utf8) }
        }.value
        guard selection == .report(url) else { return }
        defer { onChange?() }
        switch result {
        case let .success(text):
            reportText = text
            reportError = nil
        case let .failure(error):
            reportText = ""
            reportError = error.localizedDescription
        }
    }

    private nonisolated static func loadReports() -> [ReportItem] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: RuntimeDiagnostics.diagnosticsDirectoryURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return urls.compactMap { url in
            guard url.lastPathComponent.hasPrefix("runtime-"), url.pathExtension == "json",
                  let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return ReportItem(
                url: url,
                modifiedAt: values.contentModificationDate ?? .distantPast,
                byteCount: Int64(values.fileSize ?? 0)
            )
        }.sorted { $0.modifiedAt > $1.modifiedAt }
    }
}

/// 诊断窗独立于 SwiftUI Scene，关闭后停止采样，重复打开复用同一窗口。
@MainActor
final class DiagnosticsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = DiagnosticsWindowController()
    private let diagnostics = DiagnosticsViewController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.contentViewController = diagnostics
        window.minSize = NSSize(width: 760, height: 480)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("QjiaoDiagnostics")
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        window?.title = L10n.t("Diagnostics")
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        diagnostics.startRefreshing()
    }

    func windowWillClose(_ notification: Notification) {
        diagnostics.stopRefreshing()
    }
}

/// 表格按可见行复用视图；采样只更新指标与数据源，不重建窗口层级。
@MainActor
final class DiagnosticsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let model = DiagnosticsViewModel()
    private var subscriptions = Set<AnyCancellable>()
    private var refreshTask: Task<Void, Never>?
    var isRefreshing: Bool { refreshTask != nil }
    private let reportsTable = NSTableView()
    private let eventsTable = NSTableView()
    private let reportText = NSTextView()
    private let reportScroll = NSScrollView()
    private let eventsScroll = NSScrollView()
    private let detailTitle = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")
    private let copyButton = NSButton()
    private var localizedButtons: [(NSButton, String)] = []
    private var metricTitles: [NSTextField] = []
    private var metricValues: [NSTextField] = []
    private let metricKeys = [
        "Open File Descriptors", "File Descriptor Limit", "Active Operations",
        "Recorded Events", "Reports",
    ]
    private var needsSidebarReload = true
    private var isRendering = false
    private var renderedReports: [DiagnosticsViewModel.ReportItem] = []
    private var eventRows: [(title: String, detail: String)] = []

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        let toolbar = makeToolbar()
        let metrics = makeMetrics()
        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        configureTable(reportsTable)
        configureTable(eventsTable)
        reportsTable.style = .sourceList
        reportsTable.rowHeight = 44
        eventsTable.rowHeight = 46
        let sidebar = scrollView(for: reportsTable)
        sidebar.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
        let detail = makeDetail()
        detail.widthAnchor.constraint(greaterThanOrEqualToConstant: 480).isActive = true
        split.addArrangedSubview(sidebar)
        split.addArrangedSubview(detail)
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        for child in [toolbar, metrics, split] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            toolbar.heightAnchor.constraint(equalToConstant: 44),
            metrics.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
            metrics.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            metrics.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            metrics.heightAnchor.constraint(equalToConstant: 54),
            split.topAnchor.constraint(equalTo: metrics.bottomAnchor, constant: 12),
            split.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            split.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        model.onChange = { [weak self] in self?.render() }
        L10n.shared.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.localize() }
        }.store(in: &subscriptions)
        localize()
    }

    func startRefreshing() {
        loadViewIfNeeded()
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let model = self?.model else { return }
                await model.reload()
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
            }
        }
    }

    func stopRefreshing() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func makeToolbar() -> NSView {
        let glass = NSGlassEffectView()
        glass.cornerRadius = 12
        if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        let title = NSTextField(labelWithString: L10n.t("Diagnostics"))
        title.identifier = NSUserInterfaceItemIdentifier("diagnosticsTitle")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        stack.addArrangedSubview(title)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(spacer)
        for (key, symbol, action) in [
            ("Generate Report", "doc.badge.plus", #selector(generateReport)),
            ("Refresh", "arrow.clockwise", #selector(refresh)),
            ("Open in Finder", "folder", #selector(reveal)),
        ] {
            let button = NSButton(title: L10n.t(key), target: self, action: action)
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.bezelStyle = .rounded
            button.controlSize = .small
            localizedButtons.append((button, key))
            stack.addArrangedSubview(button)
        }
        glass.contentView = stack
        return glass
    }

    private func makeMetrics() -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 12
        for key in metricKeys {
            let title = NSTextField(labelWithString: L10n.t(key))
            title.font = .systemFont(ofSize: 11)
            title.textColor = .secondaryLabelColor
            title.lineBreakMode = .byTruncatingTail
            let value = NSTextField(labelWithString: "—")
            value.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
            let metric = NSStackView(views: [title, value])
            metric.orientation = .vertical
            metric.alignment = .leading
            metric.spacing = 4
            stack.addArrangedSubview(metric)
            metricTitles.append(title)
            metricValues.append(value)
        }
        return stack
    }

    private func configureTable(_ table: NSTableView) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("content"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.delegate = self
        table.dataSource = self
        table.allowsEmptySelection = false
    }

    private func scrollView(for document: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        return scroll
    }

    private func makeDetail() -> NSView {
        let container = NSView()
        detailTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        copyButton.target = self
        copyButton.action = #selector(copyReport)
        copyButton.bezelStyle = .rounded
        copyButton.controlSize = .small
        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        copyButton.imagePosition = .imageLeading
        eventsScroll.hasVerticalScroller = true
        eventsScroll.autohidesScrollers = true
        eventsScroll.documentView = eventsTable
        reportScroll.hasVerticalScroller = true
        reportScroll.hasHorizontalScroller = true
        reportScroll.autohidesScrollers = true
        reportText.isEditable = false
        reportText.isSelectable = true
        reportText.isRichText = false
        reportText.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        reportText.textContainerInset = NSSize(width: 14, height: 14)
        reportText.isHorizontallyResizable = true
        reportText.isVerticallyResizable = true
        reportText.autoresizingMask = [.width]
        reportText.textContainer?.widthTracksTextView = false
        reportText.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        reportScroll.documentView = reportText
        emptyLabel.textColor = .secondaryLabelColor
        for child in [detailTitle, copyButton, eventsScroll, reportScroll, emptyLabel] {
            child.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(child)
        }
        NSLayoutConstraint.activate([
            detailTitle.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            detailTitle.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            copyButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            copyButton.centerYAnchor.constraint(equalTo: detailTitle.centerYAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        for scroll in [eventsScroll, reportScroll] {
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: container.topAnchor, constant: 42),
                scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }
        return container
    }

    private func localize() {
        view.window?.title = L10n.t("Diagnostics")
        for (button, key) in localizedButtons { button.title = L10n.t(key) }
        if let glass = view.subviews.first as? NSGlassEffectView,
           let stack = glass.contentView as? NSStackView,
           let title = stack.arrangedSubviews.first as? NSTextField {
            title.stringValue = L10n.t("Diagnostics")
        }
        for (title, key) in zip(metricTitles, metricKeys) { title.stringValue = L10n.t(key) }
        copyButton.title = L10n.t("Copy Report")
        needsSidebarReload = true
        render()
    }

    private func render() {
        guard !isRendering else { return }
        isRendering = true
        defer { isRendering = false }
        let snapshot = model.snapshot
        let values: [String] = [
            snapshot.map { String($0.openFileDescriptors) } ?? "—",
            snapshot?.softFileDescriptorLimit.map { String($0) } ?? "—",
            snapshot.map { String($0.activeOperations.count) } ?? "—",
            snapshot.map { String($0.recordedEventCount) } ?? "—",
            String(model.reports.count),
        ]
        for (label, value) in zip(metricValues, values) where label.stringValue != value {
            label.stringValue = value
        }
        if needsSidebarReload || renderedReports != model.reports {
            needsSidebarReload = false
            renderedReports = model.reports
            reportsTable.reloadData()
        }
        let selectedRow: Int
        switch model.selection {
        case .live: selectedRow = 0
        case let .report(url): selectedRow = (model.reports.firstIndex { $0.url == url }).map { $0 + 1 } ?? 0
        }
        if reportsTable.selectedRow != selectedRow {
            reportsTable.selectRowIndexes(IndexSet(integer: selectedRow), byExtendingSelection: false)
        }
        let isLive = model.selection == .live
        detailTitle.stringValue = L10n.t(isLive ? "Live Events" : "Report Details")
        copyButton.isHidden = isLive
        copyButton.isEnabled = !model.reportText.isEmpty
        reportScroll.isHidden = isLive || model.reportError != nil
        eventsScroll.isHidden = !isLive
        if isLive {
            let operationRows: [(title: String, detail: String)] = (snapshot?.activeOperations ?? []).map {
                ("\(L10n.t("Active Operations")) · \($0.category) · \($0.name)", L10n.format("%d ms", $0.elapsedMilliseconds))
            }
            let recordedRows: [(title: String, detail: String)] = (snapshot?.events ?? []).map { event in
                var parts = [event.phase]
                if let elapsed = event.elapsedMilliseconds { parts.append(L10n.format("%d ms", elapsed)) }
                parts += event.metadata.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
                return ("\(event.timestamp.formatted(date: .omitted, time: .standard))  \(event.category) · \(event.name)", parts.joined(separator: "  "))
            }
            eventRows = operationRows + recordedRows
            eventsTable.reloadData()
            emptyLabel.stringValue = L10n.t("No diagnostic events yet.")
            emptyLabel.isHidden = !eventRows.isEmpty
        } else {
            if reportText.string != model.reportText { reportText.string = model.reportText }
            emptyLabel.stringValue = model.reportError.map { "\(L10n.t("Unable to Read Report"))\n\($0)" } ?? ""
            emptyLabel.isHidden = model.reportError == nil
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === reportsTable ? model.reports.count + 1 : eventRows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("diagnosticRow")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? NSTextField)
            ?? NSTextField(labelWithString: "")
        cell.identifier = identifier
        cell.maximumNumberOfLines = 2
        cell.lineBreakMode = .byTruncatingTail
        cell.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        if tableView === reportsTable {
            if row == 0 {
                cell.stringValue = L10n.t("Live Status")
                cell.toolTip = model.reports.isEmpty ? L10n.t("No diagnostic reports yet.") : nil
            } else {
                let report = model.reports[row - 1]
                cell.stringValue = "\(report.modifiedAt.formatted(date: .abbreviated, time: .standard))\n\(ByteCountFormatter.string(fromByteCount: report.byteCount, countStyle: .file))"
                cell.toolTip = report.url.lastPathComponent
            }
        } else {
            let event = eventRows[row]
            cell.stringValue = "\(event.title)\n\(event.detail)"
            cell.toolTip = cell.stringValue
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isRendering, notification.object as? NSTableView === reportsTable else { return }
        let row = reportsTable.selectedRow
        guard row >= 0, row <= model.reports.count else { return }
        let selection: DiagnosticsViewModel.Selection = row == 0 ? .live : .report(model.reports[row - 1].url)
        if model.selection != selection { model.select(selection) }
    }

    @objc private func generateReport() { model.generateReport() }
    @objc private func refresh() { Task { await model.reload() } }
    @objc private func reveal() { model.revealSelectionInFinder() }
    @objc private func copyReport() { model.copyReport() }
}
