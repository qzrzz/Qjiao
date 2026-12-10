import AppKit

/// AppKit viewport for the model's already-flattened file tree.
final class NativeFileTreeTable: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    typealias Item = FileTreeModel.Item
    private let table = FileTreeEventTable()
    private let column = NSTableColumn(identifier: .init("file-tree"))
    private var model: FileTreeModel?
    private var rows: [Item] = []
    private var indexes: [String: Int] = [:]
    private var root = ""
    private var editingPath: String?
    private var focusedEditingPath: String?
    private var rowHeight: CGFloat = 28
    private var pendingRootOffset: CGFloat?
    private weak var previousAnchor: NSView?
    private var previousAnchorPath: String?
    private var updating = false
    var decoration: (Item) -> GitStatusModel.FileDecoration? = { _ in nil }
    var onOpen: (Item) -> Void = { _ in }
    var onRename: (String, String) -> Void = { _, _ in }
    var onMutation: () -> Void = {}
    var onMenu: (Item?) -> NSMenu? = { _ in nil }
    var onMove: ([String], String) -> Void = { _, _ in }
    var onAnchor: (String?, NSView?) -> Void = { _, _ in }
    var selectedFilePath: String?
    var hasTreeFocus: Bool { table.hasTreeFocus }

    init() {
        super.init(frame: .zero)
        table.addTableColumn(column)
        table.style = .plain
        table.backgroundColor = .clear
        table.headerView = nil
        table.intercellSpacing = .zero
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([.fileURL])
        table.onClick = { [weak self] in self?.click(row: $0, modifiers: $1, count: $2) }
        table.pathAtRow = { [weak self] row in
            guard let self, rows.indices.contains(row) else { return nil }
            return rows[row].path
        }
        table.dragPaths = { [weak self] in self?.dragPaths(row: $0) ?? [] }
        table.menuForRow = { [weak self] row in
            guard let self else { return nil }
            if rows.indices.contains(row) {
                let item = rows[row]
                return item.isDraft || item.isLoading ? nil : onMenu(item)
            }
            return onMenu(nil)
        }
        table.onSelectAll = { [weak self] in
            guard let self, let model else { return }
            model.selectAllVisible(visibleItems: rows)
        }
        table.onCopy = { [weak self] in
            guard let self, let model, !model.selectedItems.isEmpty else { return }
            model.copySelectionToPasteboard()
        }
        table.onPaste = { [weak self] in
            guard let self, let model, FileTreeModel.canPasteFromPasteboard else { return }
            model.pasteFromPasteboard()
        }
        table.canSelectAll = { [weak self] in !(self?.rows.isEmpty ?? true) }
        table.canCopy = { [weak self] in !(self?.model?.selectedItems.isEmpty ?? true) }
        table.canPaste = { FileTreeModel.canPasteFromPasteboard }
        documentView = table
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = false
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let width = contentSize.width
        if column.width != width { column.width = width }
        if table.frame.width != width || table.frame.height < contentSize.height {
            table.setFrameSize(NSSize(width: width, height: max(contentSize.height, table.frame.height)))
        }
    }

    func display(_ next: [Item], model: FileTreeModel) {
        let oldRoot = root
        let rootChanged = model.rootPath != root
        let height = FileTreeFont.rowMinHeight + 4
        let orderChanged = rows.count != next.count || !zip(rows, next).allSatisfy { $0.path == $1.path }
        let proposedEdit = model.renamingPath ?? next.first(where: \.isDraft)?.path
        let editingInPlace = !rootChanged && editingPath == proposedEdit && editingPath.flatMap { indexes[$0] }.map {
            (table.view(atColumn: 0, row: $0, makeIfNecessary: false) as? NativeFileTreeCell)?.isEditing == true
        } == true
        let postpone = editingInPlace && orderChanged
        let layoutChanged = rootChanged || (!postpone && (orderChanged || height != rowHeight))
        let oldTop = table.rows(in: table.visibleRect).location
        let anchor = !rootChanged && rows.indices.contains(oldTop) ? rows[oldTop].path : nil
        let offset = anchor == nil ? 0 : table.visibleRect.minY - table.rect(ofRow: oldTop).minY
        if rootChanged {
            if pendingRootOffset == nil { self.model?.rememberScrollOffset(contentView.bounds.minY, for: oldRoot) }
            pendingRootOffset = model.scrollOffset(for: model.rootPath)
        }

        updating = true
        self.model = model
        root = model.rootPath
        let nextEdit = proposedEdit
        let editChanged = editingPath != nextEdit || rootChanged
        editingPath = nextEdit
        if editChanged { focusedEditingPath = nil }
        if layoutChanged {
            rows = next
            rowHeight = height
            table.rowHeight = height
            indexes = Dictionary(next.enumerated().map { ($0.element.path, $0.offset) }, uniquingKeysWith: { first, _ in first })
            table.reloadData()
            if let saved = pendingRootOffset {
                scroll(to: saved)
                if abs(contentView.bounds.minY - saved) < 1 { pendingRootOffset = nil }
            } else if rootChanged {
                scroll(to: 0)
            } else if let anchor, let row = indexes[anchor] {
                scroll(to: table.rect(ofRow: row).minY + offset)
            }
        } else if !postpone { rows = next }
        let selection = IndexSet(model.selectedPaths.compactMap { indexes[$0] })
        if selection != table.selectedRowIndexes {
            table.selectRowIndexes(selection, byExtendingSelection: false)
        }
        table.enumerateAvailableRowViews { [weak self] _, row in
            guard let self, rows.indices.contains(row),
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NativeFileTreeCell else { return }
            configure(cell, row: row)
        }
        updating = false
        if editChanged, let editingPath { focusEditor(path: editingPath) }
        scheduleAnchor()
    }

    func reveal(_ item: Item, centered: Bool = false) {
        guard let row = indexes[item.path] else { return }
        if centered { scroll(to: table.rect(ofRow: row).midY - contentSize.height / 2) }
        else { table.scrollRowToVisible(row) }
    }

    func takeFocus() { window?.makeFirstResponder(table) }

    func disconnect() {
        updating = true
        if table.hasTreeFocus { window?.makeFirstResponder(nil) }
        model?.rememberScrollOffset(contentView.bounds.minY, for: root)
        onAnchor = { _, _ in }
        previousAnchor = nil
        previousAnchorPath = nil
        updating = false
    }

    private func focusEditor(path: String) {
        guard let row = indexes[path], focusedEditingPath != path else { return }
        table.scrollRowToVisible(row)
        let root = root
        Task { @MainActor [weak self] in
            guard let self, window != nil, self.root == root, editingPath == path,
                  let index = indexes[path],
                  let cell = table.view(atColumn: 0, row: index, makeIfNecessary: true) as? NativeFileTreeCell else { return }
            focusedEditingPath = path
            cell.focusEditor()
        }
    }

    private func scroll(to y: CGFloat) {
        let maxY = max(0, table.frame.height - contentSize.height)
        contentView.scroll(to: NSPoint(x: 0, y: min(maxY, max(0, y))))
        reflectScrolledClipView(contentView)
    }

    @objc private func scrolled() {
        guard !updating else { return }
        pendingRootOffset = nil
        model?.rememberScrollOffset(contentView.bounds.minY, for: root)
        scheduleAnchor()
    }

    private var anchorScheduled = false
    private func scheduleAnchor() {
        guard !anchorScheduled else { return }
        anchorScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            anchorScheduled = false
            let path = model?.selectedPaths.count == 1 ? model?.selectedPaths.first : nil
            let range = self.table.rows(in: self.table.visibleRect)
            let anchor = path.flatMap { self.indexes[$0] }.flatMap {
                NSLocationInRange($0, range) ? self.table.view(atColumn: 0, row: $0, makeIfNecessary: false) : nil
            }
            let visiblePath = anchor == nil ? nil : path
            if previousAnchor !== anchor || previousAnchorPath != visiblePath {
                previousAnchor = anchor
                previousAnchorPath = visiblePath
                onAnchor(visiblePath, anchor)
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("file-tree-selection")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? FileTreeSelectionView ?? FileTreeSelectionView()
        view.identifier = id
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("file-tree-cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NativeFileTreeCell ?? NativeFileTreeCell()
        cell.identifier = id
        configure(cell, row: row)
        return cell
    }

    private func configure(_ cell: NativeFileTreeCell, row: Int) {
        guard let model, model.rootPath == root else { return }
        let item = rows[row]
        let root = root
        let selected = model.isSelected(item.path)
        let size: FileTreeModel.FolderSizeState = item.isDirectory ? model.folderSizeState(for: item.path) : .idle
        cell.configure(item, expanded: model.isExpanded(item), selected: selected, current: item.path == selectedFilePath,
                       editing: editingPath == item.path, size: size, decoration: decoration(item),
                       multiple: selected && model.selectedPaths.count > 1) { [weak self] action in
            guard let self, model.rootPath == root, self.root == root, indexes[item.path] != nil else { return }
            switch action {
            case .expand: takeFocus(); model.toggle(item)
            case .newFolder: model.beginNewFolder(in: item.path)
            case .size(let recalculate):
                let paths = selected && model.selectedPaths.count > 1
                    ? model.selectedItems.filter(\.isDirectory).map(\.path) : [item.path]
                model.requestFolderSizes(for: paths, recalculate: recalculate)
            case .cancel:
                if item.isDraft { model.cancelDraft() }
                else { model.cancelRename() }
            case .commit(let name):
                guard !updating else { return }
                if item.isDraft, model.draft != nil {
                    if let created = model.commitDraft(name: name) {
                        onOpen(Item(name: (created as NSString).lastPathComponent, path: created,
                                    isDirectory: false, depth: item.depth, fileSize: nil, modificationDate: nil))
                        onMutation()
                    }
                } else if model.renamingPath == item.path, let path = model.rename(item, to: name) {
                    onRename(item.path, path)
                    onMutation()
                }
            }
        }
    }

    private func click(row: Int, modifiers: NSEvent.ModifierFlags, count: Int) {
        guard let model, model.rootPath == root else { return }
        if !rows.indices.contains(row) { model.clearSelection(); return }
        let item = rows[row]
        guard !item.isLoading, !item.isDraft, item.path != editingPath else { return }
        model.selectClick(item, modifiers: count > 1 ? [] : modifiers, visibleItems: rows)
        if count > 1 {
            if item.isDirectory { model.toggle(item) }
            else { onOpen(item) }
        }
    }

    private func dragPaths(row: Int) -> [String] {
        guard let model, model.rootPath == root, rows.indices.contains(row) else { return [] }
        let item = rows[row]
        guard !item.isLoading, !item.isDraft, item.path != editingPath else { return [] }
        if !model.isSelected(item.path) { model.selectClick(item, modifiers: [], visibleItems: rows) }
        return model.selectedItems.map(\.path)
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        let paths = (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path)
        guard !paths.isEmpty, !root.isEmpty, model?.rootPath == root else { return [] }
        let target = table.row(at: table.convert(info.draggingLocation, from: nil))
        if rows.indices.contains(target), !rows[target].isDraft, !rows[target].isLoading {
            table.setDropRow(target, dropOperation: .on)
        } else { table.setDropRow(-1, dropOperation: .on) }
        return info.draggingSourceOperationMask.contains(.move) ? .move : .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let paths = (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path)
        guard !paths.isEmpty, !root.isEmpty, model?.rootPath == root else { return false }
        let directory: String
        if rows.indices.contains(row), !rows[row].isDraft, !rows[row].isLoading {
            let item = rows[row]
            directory = item.isDirectory ? item.path : (item.path as NSString).deletingLastPathComponent
        } else { directory = root }
        let root = root
        Task { @MainActor [weak self] in
            guard let self, window != nil, model?.rootPath == root else { return }
            onMove(paths, directory)
        }
        return true
    }
}

private final class FileTreeSelectionView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        Theme.cursor.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 4, yRadius: 4).fill()
    }
}

private final class FileTreeEventTable: NSTableView {
    var onClick: (Int, NSEvent.ModifierFlags, Int) -> Void = { _, _, _ in }
    var dragPaths: (Int) -> [String] = { _ in [] }
    var pathAtRow: (Int) -> String? = { _ in nil }
    var menuForRow: (Int) -> NSMenu? = { _ in nil }
    var onSelectAll: () -> Void = {}
    var onCopy: () -> Void = {}
    var onPaste: () -> Void = {}
    var canSelectAll: () -> Bool = { false }
    var canCopy: () -> Bool = { false }
    var canPaste: () -> Bool = { false }
    private var pressed: (row: Int, path: String, event: NSEvent)?
    private let dragArea = WindowDragNSView()
    private let dragSource = FileTreeDragSource()
    var hasTreeFocus: Bool {
        window?.firstResponder === self || (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(dragArea)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if event.modifierFlags.contains(.control) { super.mouseDown(with: event); return }
        window?.makeFirstResponder(self)
        if row < 0 {
            onClick(-1, [], 1)
            dragArea.mouseDown(with: event)
            return
        }
        if let path = pathAtRow(row) { pressed = (row, path, event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return }
        self.pressed = nil
        let row = row(at: convert(event.locationInWindow, from: nil))
        if pathAtRow(row) == pressed.path { onClick(row, pressed.event.modifierFlags, pressed.event.clickCount) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed, hypot(event.locationInWindow.x - pressed.event.locationInWindow.x,
                                  event.locationInWindow.y - pressed.event.locationInWindow.y) >= 4 else { return }
        self.pressed = nil
        guard pathAtRow(pressed.row) == pressed.path else { return }
        let paths = dragPaths(pressed.row)
        guard !paths.isEmpty else { return }
        let firstFrame = rect(ofRow: pressed.row)
        let items = paths.enumerated().map { index, path in
            let board = NSPasteboardItem()
            board.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
            board.setString("filetree", forType: .init("com.qjiao.filetree-item"))
            let item = NSDraggingItem(pasteboardWriter: board)
            let icon = NSWorkspace.shared.icon(forFile: path)
            item.setDraggingFrame(NSRect(x: firstFrame.minX + CGFloat(min(index, 3)) * 3,
                                         y: firstFrame.minY, width: 18, height: 18), contents: icon)
            return item
        }
        FileTreeModel.isDraggingFromTree = true
        let session = beginDraggingSession(with: items, event: event, source: dragSource)
        session.draggingFormation = .list
        FileTreeModel.activeTreeDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow(row(at: convert(event.locationInWindow, from: nil)))
    }

    @objc override func selectAll(_ sender: Any?) { onSelectAll() }
    @objc func copy(_ sender: Any?) { onCopy() }
    @objc func paste(_ sender: Any?) { onPaste() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(selectAll(_:)): return canSelectAll()
        case #selector(copy(_:)): return canCopy()
        case #selector(paste(_:)): return canPaste()
        default: return super.validateUserInterfaceItem(item)
        }
    }
}

private final class FileTreeDragSource: NSObject, NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy] : [.copy, .move]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        FileTreeModel.isDraggingFromTree = false
        FileTreeModel.activeTreeDragPasteboardChangeCount = nil
    }
}
