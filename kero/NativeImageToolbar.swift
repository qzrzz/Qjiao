import AppKit

final class NativeImageToolbar: NSView {
    enum Control: Int, CaseIterable {
        case zoom, fit, actual, rotate, horizontalFlip, verticalFlip, compare, build, rulers, background

        fileprivate var title: String {
            switch self {
            case .zoom: "Zoom Scale Options"
            case .fit: "Fit to Window"
            case .actual: "Actual Size (100%)"
            case .rotate: "Rotate 90°"
            case .horizontalFlip: "Flip Horizontal"
            case .verticalFlip: "Flip Vertical"
            case .compare: "Compare Mode"
            case .build: "Image Build & Export"
            case .rulers: "Rulers & Guides"
            case .background: "Background Mode"
            }
        }

        fileprivate var shortcut: String? {
            switch self {
            case .fit: "⌘0"
            case .actual: "⌘1"
            case .rotate: "⌘R"
            case .horizontalFlip: "⌥H"
            case .verticalFlip: "⌥V"
            case .compare: "⌘D"
            case .build: "⌥B"
            default: nil
            }
        }

        fileprivate var icon: NSImage? {
            let name: String
            switch self {
            case .zoom: name = "magnifyingglass"
            case .fit: name = "arrow.up.left.and.arrow.down.right"
            case .actual: name = "1.square"
            case .rotate: name = "rotate.right"
            case .horizontalFlip: name = "arrow.left.and.right.righttriangle.left.righttriangle.right"
            case .verticalFlip: name = "arrow.up.and.down.righttriangle.up.righttriangle.down"
            case .compare: name = "rectangle.split.2x1"
            case .rulers: name = "ruler"
            case .background: name = "light.panel.fill"
            case .build:
                let asset = NSImage(named: "ImageBuild")?.copy() as? NSImage
                asset?.isTemplate = true
                asset?.size = NSSize(width: 13, height: 13)
                return asset ?? NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            }
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .regular))
        }

        fileprivate var hasMenu: Bool { self == .zoom || self == .rulers || self == .background }
        fileprivate var width: CGFloat { self == .zoom ? 96 : 26 }
    }

    private let glass = NSGlassEffectView()
    private let body = NSView()
    private let metadataLabel = NSTextField(labelWithString: "")
    private let overflow = NSButton()
    private var buttons: [Control: NSButton] = [:]
    private var metadataVariants: [String] = []
    private var active: Set<Control> = []
    var onAction: (Control) -> Void = { _ in }
    var buildMenu: (Control) -> NSMenu? = { _ in nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        glass.cornerRadius = 7
        if #available(macOS 27, *) { glass.effectIsInteractive = true }
        glass.contentView = body
        addSubview(glass)
        metadataLabel.isSelectable = true
        metadataLabel.alignment = .right
        metadataLabel.usesSingleLineMode = true
        metadataLabel.lineBreakMode = .byTruncatingTail
        metadataLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metadataLabel.textColor = .secondaryLabelColor
        addSubview(metadataLabel)
        for control in Control.allCases {
            let button = NSButton()
            configure(button, image: control.icon, action: #selector(invoke(_:)))
            button.tag = control.rawValue
            if control == .zoom { button.imagePosition = .imageLeading }
            buttons[control] = button
            body.addSubview(button)
        }
        configure(overflow, image: NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil),
                  action: #selector(showOverflow))
        body.addSubview(overflow)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configure(_ button: NSButton, image: NSImage?, action: Selector) {
        button.image = image
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        button.target = self
        button.action = action
    }

    func update(zoom: String, metadata: ImageMetadata, active: Set<Control>, buildEnabled: Bool) {
        self.active = active
        if buttons[.zoom]?.title != zoom { buttons[.zoom]?.title = zoom }
        buttons[.build]?.isEnabled = buildEnabled
        for (control, button) in buttons {
            let title = L10n.t(control.title)
            button.toolTip = control.shortcut.map { "\(title)  \($0)" } ?? title
            button.setAccessibilityLabel(control == .zoom ? "\(title), \(zoom)" : title)
            let tint: NSColor = active.contains(control) ? .controlAccentColor : .labelColor
            if button.contentTintColor != tint { button.contentTintColor = tint }
        }
        overflow.toolTip = L10n.t("More")
        overflow.setAccessibilityLabel(overflow.toolTip)

        let dimensions = "\(metadata.pixelWidth) × \(metadata.pixelHeight)"
        let pixels = L10n.format("%@ × %@ px", String(metadata.pixelWidth), String(metadata.pixelHeight))
        let dpi = "\(metadata.dpiX) DPI"
        let scale = metadata.scaleFactor > 1 ? " (@\(Int(metadata.scaleFactor))x)" : ""
        let size = metadata.fileSizeString
        let variants = ["\(pixels)   \(dpi)\(scale)   \(size)", "\(dimensions)   \(dpi)   \(size)",
                        "\(dimensions)   \(size)", dimensions]
        if metadataVariants != variants {
            metadataVariants = variants
            metadataLabel.toolTip = variants.first
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let rowHeight: CGFloat = 26
        let controls = Control.allCases
        let spacing: CGFloat = 4
        let controlWidth = controls.reduce(0) { $0 + $1.width + spacing } - spacing
        let available = max(0, bounds.width - 12)
        let overflowNeeded = controlWidth > available
        var position: CGFloat = 0
        for control in controls {
            guard let button = buttons[control] else { continue }
            button.isHidden = overflowNeeded && position + control.width + spacing + 26 > available
            if !button.isHidden {
                button.frame = NSRect(x: position, y: 0, width: control.width, height: rowHeight)
            }
            position += control.width + spacing
        }
        let visibleWidth = controls.compactMap { buttons[$0] }.filter { !$0.isHidden }.last?.frame.maxX ?? 0
        let groupWidth = overflowNeeded ? min(available, visibleWidth + (visibleWidth > 0 ? spacing : 0) + 26) : controlWidth
        glass.frame = NSRect(x: 6, y: (bounds.height - rowHeight) / 2, width: groupWidth, height: rowHeight)
        body.frame = glass.bounds
        overflow.isHidden = !overflowNeeded
        overflow.frame = NSRect(x: max(0, groupWidth - 26), y: 0, width: min(26, groupWidth), height: rowHeight)

        let metadataWidth = max(0, available - groupWidth - 8)
        let attributes: [NSAttributedString.Key: Any] = [.font: metadataLabel.font!]
        let value = metadataVariants.first { ($0 as NSString).size(withAttributes: attributes).width <= metadataWidth }
        metadataLabel.isHidden = value == nil
        if let value {
            metadataLabel.stringValue = value
            metadataLabel.frame = NSRect(x: glass.frame.maxX + 8, y: (bounds.height - 16) / 2,
                                        width: metadataWidth, height: 16)
        }
    }

    @objc private func invoke(_ sender: NSButton) {
        guard let control = Control(rawValue: sender.tag) else { return }
        if let menu = buildMenu(control) {
            menu.popUp(positioning: nil, at: .zero, in: sender)
        } else {
            onAction(control)
        }
    }

    func overflowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for control in Control.allCases {
            guard let button = buttons[control], button.isHidden else { continue }
            let title = L10n.t(control.title)
            let item = NativeMenuAction.item(title: title, checked: active.contains(control)) { [weak self] in
                self?.onAction(control)
            }
            item.image = button.image
            item.isEnabled = button.isEnabled
            if control.hasMenu {
                item.action = nil
                item.submenu = buildMenu(control)
            }
            menu.addItem(item)
        }
        return menu
    }

    @objc private func showOverflow() {
        overflowMenu().popUp(positioning: nil, at: .zero, in: overflow)
    }
}
