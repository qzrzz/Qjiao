import AppKit

struct ProjectIconChoice {
    let icon: ProjectIcon
    let label: String
}

final class ProjectIconGrid: NSScrollView, NSCollectionViewDataSource {
    private let collection = NSCollectionView()
    private let grid = NSCollectionViewFlowLayout()
    private static let identifier = NSUserInterfaceItemIdentifier("ProjectIconChoice")
    private var choices: [ProjectIconChoice] = []
    private var current: ProjectIcon?
    var onChoose: (ProjectIcon) -> Void = { _ in }

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        grid.minimumLineSpacing = 7
        grid.minimumInteritemSpacing = 7
        grid.sectionInset = NSEdgeInsets(top: 1, left: 1, bottom: 1, right: 1)
        collection.collectionViewLayout = grid
        collection.dataSource = self
        collection.backgroundColors = [.clear]
        collection.autoresizingMask = [.width]
        collection.register(ProjectIconGridItem.self, forItemWithIdentifier: Self.identifier)
        documentView = collection
        contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportResized),
                                               name: NSView.frameDidChangeNotification, object: contentView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let viewport = contentSize
        if collection.frame.width != viewport.width || collection.frame.height < viewport.height {
            collection.setFrameSize(NSSize(width: viewport.width, height: max(viewport.height, collection.frame.height)))
        }
        let itemSize = NSSize(width: max(32, floor((viewport.width - 37) / 6)), height: 40)
        if grid.itemSize != itemSize {
            grid.itemSize = itemSize
            grid.invalidateLayout()
        }
    }

    @objc private func viewportResized() { needsLayout = true }

    func display(_ choices: [ProjectIconChoice], selected: ProjectIcon?, resetScroll: Bool) {
        self.choices = choices
        current = selected
        collection.reloadData()
        if resetScroll {
            contentView.scroll(to: .zero)
            reflectScrolledClipView(contentView)
        }
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { choices.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: Self.identifier, for: indexPath) as! ProjectIconGridItem
        let choice = choices[indexPath.item]
        item.configure(choice, selected: choice.icon == current) { [weak self] in self?.onChoose(choice.icon) }
        return item
    }
}

private final class ProjectIconGridItem: NSCollectionViewItem {
    override func loadView() { view = ProjectIconGridButton() }

    func configure(_ choice: ProjectIconChoice, selected: Bool, action: @escaping () -> Void) {
        (view as? ProjectIconGridButton)?.configure(choice, selected: selected, action: action)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        (view as? ProjectIconGridButton)?.reset()
    }
}

private final class ProjectIconGridButton: NSButton {
    private let preview = NativeProjectIconPreview()
    private var onPress: () -> Void = {}
    private var highlightsCurrent = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        isBordered = false
        target = self
        action = #selector(choose)
        addSubview(preview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ choice: ProjectIconChoice, selected: Bool, action: @escaping () -> Void) {
        highlightsCurrent = selected
        onPress = action
        toolTip = choice.label
        setAccessibilityLabel(choice.label)
        setAccessibilitySelected(selected)
        preview.configure(choice.icon, size: 22, tint: selected ? Theme.cursor : .labelColor)
        refreshBackground()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshBackground()
    }

    override func layout() {
        super.layout()
        preview.frame = bounds.insetBy(dx: 4, dy: 4)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    func reset() {
        preview.reset()
        onPress = {}
    }

    private func refreshBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = highlightsCurrent ? Theme.cursor.withAlphaComponent(0.18) : NSColor.labelColor.withAlphaComponent(0.05)
            layer?.backgroundColor = fill.cgColor
            layer?.borderWidth = highlightsCurrent ? 1 : 0
            layer?.borderColor = Theme.cursor.withAlphaComponent(0.55).cgColor
        }
    }

    @objc private func choose() { onPress() }
}
