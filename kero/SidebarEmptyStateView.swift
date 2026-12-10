import AppKit

/// 空状态按可用区域排版，不参与父窗口或侧栏的固有尺寸测量。
final class SidebarEmptyStateView: NSView {
    private let icon = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        icon.contentTintColor = .tertiaryLabelColor
        title.textColor = .secondaryLabelColor
        detail.textColor = .tertiaryLabelColor
        for label in [title, detail] { label.alignment = .center; label.maximumNumberOfLines = 0 }
        for child in [icon, title, detail] { addSubview(child); child.setAccessibilityElement(false) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(symbol: String, title: String, detail: String, accessibilityLabel: String) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        self.title.stringValue = title
        self.detail.stringValue = detail
        self.title.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .medium)
        self.detail.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .regular)
        setAccessibilityLabel(accessibilityLabel)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 24)
        func height(_ label: NSTextField) -> CGFloat {
            ceil((label.stringValue as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: label.font ?? NSFont.systemFont(ofSize: 13)]).height) + 4
        }
        let titleHeight = height(title)
        let detailHeight = height(detail)
        let iconSize = SidebarTypography.emptyInlineIconSize
        var y = (bounds.height - iconSize - titleHeight - detailHeight - 16) / 2
        icon.frame = NSRect(x: (bounds.width - iconSize) / 2, y: y, width: iconSize, height: iconSize)
        y += iconSize + 8
        title.frame = NSRect(x: 12, y: y, width: width, height: titleHeight)
        detail.frame = NSRect(x: 12, y: y + titleHeight + 8, width: width, height: detailHeight)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
