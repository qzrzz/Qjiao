import AppKit
import Combine

/// 任务网格使用 NSCollectionView 复用可见卡片，状态不变时不刷新集合布局。
final class TasksCollectionView: NSView, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    private let scroll = NSScrollView()
    private let collection = TaskCollectionView()
    private let flow = NSCollectionViewFlowLayout()
    private let emptyState = SidebarEmptyStateView()
    private let dragBackground: NSView
    private var sections: [NativeTaskSection] = []
    private var collapsed = Set<String>()
    private var lastCounts: [String: Int] = [:]
    private var rows: [[Row]] = []
    private var hasProject = false
    private var layoutWidth: CGFloat?
    private var subscriptions = Set<AnyCancellable>()
    private enum Row { case task(NativeTaskItem), text(String, warning: Bool) }

    init(dragBackground: NSView = NSView()) {
        self.dragBackground = dragBackground
        super.init(frame: .zero)
        addSubview(dragBackground)
        flow.minimumInteritemSpacing = 6
        flow.minimumLineSpacing = 6
        flow.sectionInset = NSEdgeInsets(top: 0, left: 10, bottom: 8, right: 10)
        collection.collectionViewLayout = flow
        collection.dataSource = self
        collection.delegate = self
        collection.backgroundColors = [.clear]
        collection.isSelectable = false
        collection.autoresizingMask = [.width]
        collection.register(TaskCollectionItem.self, forItemWithIdentifier: .init("task"))
        collection.register(TaskMessageItem.self, forItemWithIdentifier: .init("message"))
        collection.register(TaskSectionHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: .init("header"))
        collection.onEmptyMouseDown = { [weak self] event in self?.dragBackground.mouseDown(with: event) }
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged), name: name, object: scroll.contentView)
        }
        scroll.documentView = collection
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        addSubview(scroll)
        addSubview(emptyState)
        for publisher in [Theme.changes.objectWillChange.eraseToAnyPublisher(), AppSettings.shared.objectWillChange.eraseToAnyPublisher(), L10n.shared.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in Task { @MainActor [weak self] in self?.refreshAppearance() } }.store(in: &subscriptions)
        }
        refreshAppearance()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(sections next: [NativeTaskSection], hasProject: Bool) {
        let unchanged = self.hasProject == hasProject && sections.count == next.count && zip(sections, next).allSatisfy { old, new in
            old.id == new.id && old.title == new.title && old.warning == new.warning && old.emptyText == new.emptyText && old.tasks.map(\.data) == new.tasks.map(\.data)
        }
        if !hasProject { collapsed.removeAll(); lastCounts.removeAll() }
        let nextIDs = Set(next.map(\.id))
        for id in Array(lastCounts.keys) where !nextIDs.contains(id) {
            if lastCounts[id] != 0 { collapsed.insert(id) }
            lastCounts[id] = 0
        }
        for section in next {
            if let old = lastCounts[section.id], old != section.tasks.count {
                if section.tasks.isEmpty { collapsed.insert(section.id) }
                else if old == 0 { collapsed.remove(section.id) }
            }
            lastCounts[section.id] = section.tasks.count
        }
        self.hasProject = hasProject
        sections = next
        rebuildRows()
        if !unchanged { collection.reloadData(); flow.invalidateLayout() }
        else {
            for item in collection.visibleItems() {
                guard let item = item as? TaskCollectionItem, let path = collection.indexPath(for: item),
                      rows.indices.contains(path.section), rows[path.section].indices.contains(path.item),
                      case .task(let task) = rows[path.section][path.item] else { continue }
                (item.view as? NativeTaskCardView)?.configure(task)
            }
        }
        scroll.isHidden = sections.isEmpty
        emptyState.isHidden = !sections.isEmpty
        refreshEmptyState()
    }

    private func rebuildRows() {
        rows = sections.map { section in
            guard !collapsed.contains(section.id) else { return [] }
            var rows: [Row] = []
            if let warning = section.warning { rows.append(.text(warning, warning: true)) }
            if section.tasks.isEmpty { rows.append(.text(section.emptyText, warning: false)) }
            else { rows += section.tasks.map(Row.task) }
            return rows
        }
    }
    private func toggle(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
        rebuildRows()
        collection.reloadData()
        flow.invalidateLayout()
    }
    private func refreshAppearance() {
        refreshEmptyState()
        collection.reloadData()
        flow.invalidateLayout()
    }
    private func refreshEmptyState() {
        emptyState.configure(symbol: "play.square", title: L10n.t(hasProject ? "No scripts or tasks" : "No project selected"), detail: L10n.t(hasProject ? "Add npm scripts, Justfile, Makefile, or other task files" : "Open a project to run tasks"), accessibilityLabel: L10n.t(hasProject ? "No scripts or tasks" : "No project selected for tasks"))
    }
    override func layout() {
        super.layout()
        dragBackground.frame = bounds
        emptyState.frame = bounds
        scroll.frame = bounds
        let viewport = scroll.contentSize
        if collection.frame.width != viewport.width || collection.frame.height < viewport.height {
            collection.setFrameSize(NSSize(width: viewport.width, height: max(viewport.height, collection.frame.height)))
        }
        if layoutWidth != viewport.width {
            layoutWidth = viewport.width
            flow.invalidateLayout()
        }
    }
    @objc private func viewportChanged(_ notification: Notification) {
        // 常驻滚动条出现时 viewport 会变窄，需丢弃旧列宽；滚动本身不重排网格。
        if layoutWidth != scroll.contentSize.width { needsLayout = true }
    }
    override func mouseDown(with event: NSEvent) { dragBackground.mouseDown(with: event) }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { sections.count }
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { rows[section].count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        switch rows[indexPath.section][indexPath.item] {
        case .task(let task):
            let item = collectionView.makeItem(withIdentifier: .init("task"), for: indexPath)
            (item.view as? NativeTaskCardView)?.configure(task)
            return item
        case .text(let text, let warning):
            let item = collectionView.makeItem(withIdentifier: .init("message"), for: indexPath)
            if let label = item.view as? NSTextField {
                label.stringValue = warning ? "⚠︎ \(text)" : text
                label.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
                label.textColor = warning ? .systemOrange : .secondaryLabelColor
            }
            return item
        }
    }
    func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind, at indexPath: IndexPath) -> NSView {
        let header = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: .init("header"), for: indexPath) as! TaskSectionHeader
        let section = sections[indexPath.section]
        header.configure(title: section.title, count: section.tasks.count, collapsed: collapsed.contains(section.id)) { [weak self] in self?.toggle(section.id) }
        return header
    }
    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> NSSize {
        let width = max(0, collectionView.bounds.width - 20)
        switch rows[indexPath.section][indexPath.item] {
        case .task: return NSSize(width: max(0, floor((width - 6) / 2)), height: SidebarTypography.rowMinHeight)
        case .text(let text, _):
            let rect = (text as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)])
            return NSSize(width: width, height: max(22, ceil(rect.height) + 8))
        }
    }
    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> NSSize { NSSize(width: collectionView.bounds.width, height: SidebarTypography.rowMinHeight + 4) }
}

private final class TaskCollectionView: NSCollectionView {
    var onEmptyMouseDown: ((NSEvent) -> Void)?
    override func mouseDown(with event: NSEvent) {
        if indexPathForItem(at: convert(event.locationInWindow, from: nil)) == nil { onEmptyMouseDown?(event) }
        else { super.mouseDown(with: event) }
    }
}
private final class TaskCollectionItem: NSCollectionViewItem {
    override func loadView() { view = NativeTaskCardView() }
}
private final class TaskMessageItem: NSCollectionViewItem {
    override func loadView() {
        let label = NSTextField(wrappingLabelWithString: "")
        label.maximumNumberOfLines = 0
        view = label
    }
}
private final class TaskSectionHeader: NSView {
    private let button = NSButton()
    private var action: () -> Void = {}
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        button.isBordered = false
        button.alignment = .left
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(toggle)
        addSubview(button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(title: String, count: Int, collapsed: Bool, action: @escaping () -> Void) {
        self.action = action
        button.title = "\(title)  \(count)"
        button.image = NSImage(systemSymbolName: collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil)
        button.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .semibold)
        button.contentTintColor = .secondaryLabelColor
    }
    override func layout() { super.layout(); button.frame = bounds.insetBy(dx: 6, dy: 0) }
    @objc private func toggle() { action() }
}
