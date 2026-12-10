import AppKit
import Combine

struct GitListContext: Equatable {
    let root: String
    let branch: String?
    let head: String?
}

enum GitListCommand: Equatable {
    case open, openFile, openToSide, stage, unstage, discard, discardAll, stageAll, unstageAll, check, checkAll
    case editCommit, amendCommit, dropCommit, startAI, cancelAI, copyHash, copyMessage, loadMore
    case reveal, copyPath, copyRelativePath, insertPath
}

enum GitListRow: Equatable {
    enum Group: String {
        case merge, staged, changes, history
    }

    enum FileKind: String {
        case merge, staged, unstaged, simple
    }

    struct Action: Equatable {
        let command: GitListCommand
        let symbol: String
        let title: String
        var enabled = true
        var busy = false
        var active = false
    }

    struct Section: Equatable {
        let group: Group
        let title: String
        let count: Int
        let collapsed: Bool
        var actions: [Action] = []
    }

    struct Change: Equatable {
        let entry: GitStatusModel.Entry
        let kind: FileKind
        let status: Character
        let disabled: Bool
        let checked: Bool
        let action: Action
        let canInsertInTerminal: Bool

        var statusName: String {
            let key: String
            switch status {
            case "M": key = "Modified"
            case "A": key = "Added"
            case "?": key = "Untracked"
            case "D": key = "Deleted"
            case "R": key = "Renamed"
            case "C": key = "Copied"
            case "U": key = "Conflict"
            default: key = "Changed"
            }
            return L10n.t(key)
        }

        var discardTitle: String {
            if entry.isUntracked || entry.isWorktreeCopy { return L10n.t("Move to Trash…") }
            if entry.isWorktreeRename { return L10n.t("Undo Rename…") }
            return L10n.t("Discard Changes…")
        }
    }

    struct Commit: Equatable {
        let entry: GitStatusModel.RecentCommit
        let expanded: Bool
        let first: Bool
        let last: Bool
        let disabled: Bool
        let hasStaged: Bool
        let canAI: Bool
        let runningAI: Bool

        var reference: String? {
            entry.references.first { $0.contains("/") && !$0.hasPrefix("HEAD -> ") && !$0.contains("/HEAD") }
                ?? entry.references.first.map { $0.hasPrefix("HEAD -> ") ? String($0.dropFirst("HEAD -> ".count)) : $0 }
        }
    }

    case section(Section)
    case change(Change)
    case commit(Commit)
    case commitFile(GitStatusModel.RecentCommit, GitStatusModel.RecentCommit.FileChange?, continues: Bool, disabled: Bool)
    case notice(id: String, title: String, symbol: String, busy: Bool = false, warning: Bool = false)
    case more(count: Int, busy: Bool, disabled: Bool)

    var id: String {
        switch self {
        case .section(let section): "section/" + section.group.rawValue
        case .change(let change): "file/\(change.kind.rawValue)/" + change.entry.path
        case .commit(let commit): "commit/" + commit.entry.hash
        case .commitFile(let commit, let file, _, _): "commit-file/" + commit.hash + "/" + (file?.id ?? "")
        case .notice(let id, _, _, _, _): "notice/" + id
        case .more: "load-more"
        }
    }

    var height: CGFloat {
        switch self {
        case .commit: max(36, SidebarTypography.rowMinHeight + 14)
        case .section: SidebarTypography.rowMinHeight + 6
        case .notice: SidebarTypography.rowMinHeight + 8
        default: SidebarTypography.rowMinHeight + 4
        }
    }

    var canActivate: Bool {
        switch self {
        case .notice, .commitFile(_, nil, _, _), .commitFile(_, _, _, true), .more(_, _, true), .more(_, true, _): false
        default: true
        }
    }
}

final class NativeGitListView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = GitSidebarTable()
    private let column = NSTableColumn(identifier: .init("git-rows"))
    private var rows: [GitListRow] = []
    private var indexes: [String: Int] = [:]
    private var context: GitListContext?
    private var lastPageRequest: Int?
    private var awaitingPage = false
    private var rowHeight: CGFloat = 0
    private var themeSubscription: AnyCancellable?
    var onCommand: (GitListRow, GitListCommand) -> Void = { _, _ in }

    init() {
        super.init(frame: .zero)
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]
        table.dataSource = self
        table.delegate = self
        table.actionForRow = { [weak self] row in
            guard let self, rows.indices.contains(row) else { return nil }
            return action(for: rows[row], command: .open)
        }
        table.menuForRow = { [weak self] row in self?.menu(for: row) }
        documentView = table
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        themeSubscription = nil
        guard window != nil else { return }
        themeSubscription = Theme.changes.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.refreshVisibleCells() }
        }
    }

    override func layout() {
        super.layout()
        column.width = contentSize.width
    }

    func display(_ next: [GitListRow], context nextContext: GitListContext) {
        let contextChanged = nextContext != context
        let nextHeight = SidebarTypography.rowMinHeight
        guard contextChanged || rows != next || nextHeight != rowHeight else { return }
        let sameOrder = !contextChanged && rows.count == next.count && zip(rows, next).allSatisfy { $0.id == $1.id }
        if sameOrder && nextHeight == rowHeight {
            let previous = rows
            rows = next
            table.enumerateAvailableRowViews { [weak self] _, row in
                guard let self, rows.indices.contains(row), previous[row] != rows[row],
                      let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? GitListCell else { return }
                configure(cell, at: row)
            }
            return
        }
        let top = table.rows(in: table.visibleRect).location
        let anchor = !contextChanged && rows.indices.contains(top) ? rows[top].id : nil
        let offset = anchor == nil ? 0 : table.visibleRect.minY - table.rect(ofRow: top).minY
        let selected = !contextChanged && rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].id : nil
        if contextChanged { lastPageRequest = nil; awaitingPage = false }
        context = nextContext
        rows = next
        rowHeight = nextHeight
        indexes = Dictionary(next.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        table.reloadData()
        if let selected, let row = indexes[selected] { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        else { table.deselectAll(nil) }
        if let anchor, let row = indexes[anchor] {
            contentView.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: row).minY + offset))
            reflectScrolledClipView(contentView)
        } else if contextChanged {
            contentView.scroll(to: .zero)
            reflectScrolledClipView(contentView)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rows[row].height }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].canActivate }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("git-list-highlight")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? GitListHighlight ?? GitListHighlight()
        view.identifier = id
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("git-list-cell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? GitListCell ?? GitListCell()
        cell.identifier = identifier
        configure(cell, at: row)
        if case .more(let count, false, false) = rows[row] { scheduleNextPage(count: count) }
        return cell
    }

    private func configure(_ cell: GitListCell, at index: Int) {
        let row = rows[index]
        cell.configure(row) { [weak self, captured = context] command in
            self?.dispatch(row, command, context: captured)
        }
    }

    private func refreshVisibleCells() {
        guard window != nil else { return }
        table.enumerateAvailableRowViews { [weak self] _, row in
            guard let self, rows.indices.contains(row),
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? GitListCell else { return }
            configure(cell, at: row)
        }
    }

    private func scheduleNextPage(count: Int) {
        guard !awaitingPage, lastPageRequest != count else { return }
        awaitingPage = true
        let captured = context
        Task { @MainActor [weak self] in
            guard let self, context == captured else { return }
            awaitingPage = false
            guard let row = indexes["load-more"],
                  case .more(count, false, false) = rows[row],
                  table.rows(in: table.visibleRect).contains(row) else { return }
            lastPageRequest = count
            onCommand(rows[row], .loadMore)
        }
    }

    private func action(for row: GitListRow, command: GitListCommand) -> (() -> Void)? {
        if command == .open, !row.canActivate { return nil }
        return { [weak self, captured = context] in self?.dispatch(row, command, context: captured) }
    }

    private func dispatch(_ row: GitListRow, _ command: GitListCommand, context captured: GitListContext?) {
        guard context == captured, let index = indexes[row.id], rows[index] == row else { return }
        onCommand(row, command)
    }

    private func menu(for index: Int) -> NSMenu? {
        guard rows.indices.contains(index) else { return nil }
        let row = rows[index]
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ command: GitListCommand, enabled: Bool = true) {
            guard let run = action(for: row, command: command) else { return }
            let item = NativeMenuAction.item(title: title, action: run)
            item.isEnabled = enabled
            menu.addItem(item)
        }
        switch row {
        case .change(let change):
            add(L10n.t("Open Changes"), .open)
            add(L10n.t(change.kind == .merge ? "Open Conflicted File" : "Open File"), .openFile)
            add(L10n.t("Open File to the Side"), .openToSide)
            menu.addItem(.separator())
            if change.kind == .unstaged { add(L10n.t("Stage Changes"), .stage, enabled: !change.disabled) }
            add(change.action.command == .discard ? change.discardTitle : change.action.title,
                change.action.command, enabled: !change.disabled)
            menu.addItem(.separator())
            add(L10n.t("Reveal in Finder"), .reveal)
            add(L10n.t("Copy Path"), .copyPath)
            add(L10n.t("Copy Relative Path"), .copyRelativePath)
            if change.canInsertInTerminal { add(L10n.t("Insert Absolute Path in Terminal"), .insertPath) }
        case .commit(let commit):
            add(L10n.t("Edit Commit…"), .editCommit, enabled: !commit.disabled)
            if commit.hasStaged { add(L10n.t("Amend Staged Changes into Commit"), .amendCommit, enabled: !commit.disabled) }
            add(L10n.t("Drop Commit"), .dropCommit, enabled: !commit.disabled)
            menu.addItem(.separator())
            if commit.runningAI { add(L10n.t("Cancel AI Commit Message"), .cancelAI) }
            else { add(L10n.t("AI Commit Message"), .startAI, enabled: !commit.disabled && commit.canAI) }
            menu.addItem(.separator())
            add(L10n.t("Copy Commit Hash"), .copyHash)
            add(L10n.t("Copy Commit Message"), .copyMessage)
        default:
            return nil
        }
        return menu
    }
}

private final class GitSidebarTable: NSTableView {
    var actionForRow: (Int) -> (() -> Void)? = { _ in nil }
    var menuForRow: (Int) -> NSMenu? = { _ in nil }
    private let dragSurface = WindowDragNSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(dragSurface)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row < 0 { dragSurface.mouseDown(with: event); return }
        let run = event.clickCount == 1 && !event.modifierFlags.contains(.control) ? actionForRow(row) : nil
        super.mouseDown(with: event)
        run?()
    }

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76), let run = actionForRow(selectedRow) { run() }
        else { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow(row(at: convert(event.locationInWindow, from: nil)))
    }
}

private final class GitListHighlight: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        Theme.cursor.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 1), xRadius: 4, yRadius: 4).fill()
    }
}
