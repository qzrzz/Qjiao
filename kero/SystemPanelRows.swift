import AppKit

@MainActor
enum SystemPanelTypography {
    static var rowHeight: CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .medium)
        return max(18, ceil(font.ascender - font.descender + font.leading) + 2)
    }
    static var metricTitleWidth: CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .semibold)
        let width = ["CPU", "Mem", "Disk"].map { (L10n.t($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        // NSTextField 留出文字单元格的左右边距，避免 Mem 被截断。
        return max(28 * scale, ceil(width) + 4)
    }
    static var scale: CGFloat { SidebarTypography.microSize / 10.5 }
    static func label(size: CGFloat, weight: NSFont.Weight = .regular, selectable: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
        field.isSelectable = selectable
        return field
    }
    static func button(symbol: String, title: String, target: AnyObject?, action: Selector?) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!, target: target, action: action)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.toolTip = L10n.t(title)
        button.setAccessibilityLabel(L10n.t(title))
        button.contentTintColor = .secondaryLabelColor
        return button
    }
}

final class SystemMetricRowView: NSView {
    private let ring = SystemRingView()
    private let title = SystemPanelTypography.label(size: 10.5, weight: .semibold)
    private let percent = SystemPanelTypography.label(size: 11, weight: .medium)
    private let detail = SystemPanelTypography.label(size: 10.5)
    private let chart = SystemSparklineView()
    private let refresh = SystemPanelTypography.button(symbol: "arrow.clockwise", title: "Refresh", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private var showsRefresh = false
    private var busy = false
    var onRefresh: () -> Void = {}
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.textColor = .secondaryLabelColor
        detail.textColor = .tertiaryLabelColor
        refresh.target = self
        refresh.action = #selector(refreshNow)
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        for child in [ring, title, percent, detail, chart, refresh, spinner] { addSubview(child) }
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(title: String, percent: String?, detail: String?, tooltip: String?, history: [Double], capacity: Int, fraction: Double, hasValue: Bool, tint: NSColor, showsRefresh: Bool = false, busy: Bool = false) {
        self.title.stringValue = title
        self.percent.stringValue = percent ?? "—"
        self.detail.stringValue = detail ?? ""
        self.title.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .semibold)
        self.percent.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .medium)
        self.detail.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .regular)
        for field in [self.title, self.percent, self.detail] { field.toolTip = tooltip }
        ring.configure(progress: fraction, hasValue: hasValue, tint: tint)
        chart.configure(values: history, capacity: capacity, tint: tint)
        self.showsRefresh = showsRefresh
        self.busy = busy
        updateBusy()
        setAccessibilityLabel([title, percent, detail, tooltip].compactMap { $0 }.joined(separator: ", "))
        needsLayout = true
    }
    private func updateBusy() {
        refresh.isHidden = !showsRefresh || busy
        refresh.isEnabled = !busy
        spinner.isHidden = !showsRefresh || !busy
        if busy && showsRefresh && window != nil { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        refresh.toolTip = L10n.t(busy ? "Refreshing…" : "Refresh")
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateBusy() }
    private static func textHeight(of field: NSTextField, fallback: CGFloat) -> CGFloat {
        ceil(field.cell?.cellSize.height ?? fallback)
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        ring.frame = NSRect(x: 1, y: floor((height - 11) / 2), width: 11, height: 11)
        let titleWidth = SystemPanelTypography.metricTitleWidth
        let titleH = Self.textHeight(of: title, fallback: height)
        title.frame = NSRect(x: 17, y: floor((height - titleH) / 2), width: titleWidth, height: titleH)
        let percentWidth = percent.fittingSize.width
        let percentH = Self.textHeight(of: percent, fallback: height)
        percent.frame = NSRect(x: title.frame.maxX + 4, y: floor((height - percentH) / 2), width: percentWidth, height: percentH)
        var x = percent.frame.maxX + 4
        if showsRefresh {
            refresh.frame = NSRect(x: x, y: floor((height - 14) / 2), width: 14, height: 14)
            spinner.frame = NSRect(x: x + 2, y: floor((height - 10) / 2), width: 10, height: 10)
            x += 18
        }
        let chartWidth = min(72, max(36, bounds.width - x - (detail.stringValue.isEmpty ? 2 : 28)))
        chart.frame = NSRect(x: max(x, bounds.width - chartWidth), y: floor((height - 14) / 2), width: chartWidth, height: 14)
        let detailH = Self.textHeight(of: detail, fallback: height)
        detail.frame = NSRect(x: x, y: floor((height - detailH) / 2), width: max(0, chart.frame.minX - x - 2), height: detailH)
    }
    @objc private func refreshNow() { onRefresh() }
}

final class SystemNetworkRowView: NSView {
    private let icon = NSImageView(image: NSImage(systemSymbolName: "network", accessibilityDescription: nil)!)
    private let title = SystemPanelTypography.label(size: 10.5, weight: .semibold)
    private let upload = SystemPanelTypography.label(size: 11, weight: .medium, selectable: true)
    private let download = SystemPanelTypography.label(size: 11, weight: .medium, selectable: true)
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for child in [icon, title, upload, download] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ data: SystemPanelData) {
        icon.contentTintColor = Theme.cursor
        title.stringValue = L10n.t("Net")
        title.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .semibold)
        title.textColor = .secondaryLabelColor
        for field in [upload, download] { field.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .medium) }
        upload.stringValue = "↑ " + (data.snapshot.netUploadBytesPerSec.map(data.formatRate) ?? "—")
        download.stringValue = "↓ " + (data.snapshot.netDownloadBytesPerSec.map(data.formatRate) ?? "—")
        upload.textColor = NSColor(srgbRed: 0.55, green: 0.45, blue: 1, alpha: 1)
        download.textColor = NSColor(srgbRed: 0.35, green: 0.65, blue: 1, alpha: 1)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let height = bounds.height
        icon.frame = NSRect(x: 1, y: floor((height - 11) / 2), width: 11, height: 11)
        let titleH = ceil(title.cell?.cellSize.height ?? height)
        title.frame = NSRect(x: 17, y: floor((height - titleH) / 2), width: 36 * SystemPanelTypography.scale, height: titleH)
        let x = title.frame.maxX + 4
        let width = max(0, (bounds.width - x - 4) / 2)
        let rateH = ceil(upload.cell?.cellSize.height ?? height)
        let rateY = floor((height - rateH) / 2)
        upload.frame = NSRect(x: x, y: rateY, width: width, height: rateH)
        download.frame = NSRect(x: x + width + 4, y: rateY, width: width, height: rateH)
    }
}

final class SystemCopyTokenView: NSView {
    private let text = SystemPanelTypography.label(size: 11, weight: .medium, selectable: true)
    private let copy = SystemPanelTypography.button(symbol: "doc.on.doc", title: "Copy", target: nil, action: nil)
    private var action: (() -> Void)?
    var fittingWidth: CGFloat { text.fittingSize.width + (copy.isHidden ? 0 : 19) }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        copy.target = self
        copy.action = #selector(copyValue)
        addSubview(text)
        addSubview(copy)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(value: String, tooltip: String, copyTitle: String, action: (() -> Void)?) {
        if text.stringValue != value { text.stringValue = value }
        text.toolTip = tooltip
        text.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .medium)
        copy.toolTip = copyTitle
        copy.setAccessibilityLabel(copyTitle)
        copy.isHidden = action == nil
        self.action = action
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let width = min(text.fittingSize.width, max(0, bounds.width - (copy.isHidden ? 0 : 19)))
        let textH = ceil(text.cell?.cellSize.height ?? bounds.height)
        text.frame = NSRect(x: 0, y: floor((bounds.height - textH) / 2), width: width, height: textH)
        copy.frame = NSRect(x: width + 3, y: floor((bounds.height - 16) / 2), width: 16, height: 16)
    }
    @objc private func copyValue() { action?() }
}

final class SystemAddressRowView: NSView {
    private let icon = NSImageView()
    private let title = NSButton()
    private let first = SystemCopyTokenView()
    private let second = SystemCopyTokenView()
    private let spinner = NSProgressIndicator()
    private var busy = false
    private var combined = false
    var onRefresh: () -> Void = {}
    var minimumCombinedWidth: CGFloat { 21 + 36 * SystemPanelTypography.scale + first.fittingWidth + second.fittingWidth + 10 }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.isBordered = false
        title.alignment = .left
        title.target = self
        title.action = #selector(refreshNow)
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        for child in [icon, title, first, second, spinner] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(data: SystemPanelData, publicOnly: Bool, combined: Bool, copy: @escaping (String) -> Void) {
        self.combined = combined && data.snapshot.publicIPv4Address != nil
        busy = !publicOnly && data.isRefreshingIP
        icon.image = NSImage(systemSymbolName: publicOnly ? "globe" : "point.3.filled.connected.trianglepath.dotted", accessibilityDescription: nil)
        let hasIP = data.snapshot.localIPv4Address != nil || data.snapshot.publicIPv4Address != nil
        icon.contentTintColor = hasIP ? Theme.cursor : .secondaryLabelColor
        title.title = L10n.t(publicOnly ? "Pub" : "IP")
        title.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .semibold)
        title.contentTintColor = .secondaryLabelColor
        title.toolTip = L10n.t(data.isRefreshingIP ? "Refreshing IP…" : "Click to refresh IP address")
        let local = data.snapshot.localIPv4Address
        let remote = data.snapshot.publicIPv4Address
        let remoteDisplay = [data.snapshot.publicIPLocationEmoji, remote].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        if publicOnly {
            first.configure(value: remoteDisplay, tooltip: data.publicIPHelp, copyTitle: L10n.t("Copy public IP address"), action: remote.map { value in { copy(value) } })
        } else {
            first.configure(value: local ?? "—", tooltip: data.localIPHelp, copyTitle: L10n.t("Copy local IP address"), action: local.map { value in { copy(value) } })
        }
        second.configure(value: remoteDisplay, tooltip: data.publicIPHelp, copyTitle: L10n.t("Copy public IP address"), action: remote.map { value in { copy(value) } })
        second.isHidden = !self.combined
        updateBusy()
        needsLayout = true
    }
    private func updateBusy() {
        spinner.isHidden = !busy
        icon.isHidden = busy
        if busy && window != nil { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateBusy() }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 1, y: floor((bounds.height - 11) / 2), width: 11, height: 11)
        spinner.frame = icon.frame
        let titleH = ceil(title.cell?.cellSize.height ?? bounds.height)
        title.frame = NSRect(x: 15, y: floor((bounds.height - titleH) / 2), width: 36 * SystemPanelTypography.scale + 4, height: titleH)
        let x = title.frame.maxX + 2
        let firstWidth = combined ? first.fittingWidth : max(0, bounds.width - x)
        first.frame = NSRect(x: x, y: 0, width: firstWidth, height: bounds.height)
        second.frame = NSRect(x: first.frame.maxX + 6, y: 0, width: max(0, bounds.width - first.frame.maxX - 6), height: bounds.height)
    }
    override func mouseDown(with event: NSEvent) {
        if convert(event.locationInWindow, from: nil).x <= title.frame.maxX { onRefresh() }
        else { super.mouseDown(with: event) }
    }
    @objc private func refreshNow() { onRefresh() }
}

final class SystemProxyRowView: NSView {
    private let icon = NSImageView()
    private let title = SystemPanelTypography.label(size: 10.5, weight: .semibold)
    private let value = SystemCopyTokenView()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for child in [icon, title, value] { addSubview(child) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ data: SystemPanelData, copy: @escaping (String) -> Void) {
        icon.image = NSImage(systemSymbolName: data.proxyEnabled ? "network.badge.shield.half.filled" : "network", accessibilityDescription: nil)
        icon.contentTintColor = data.proxyEnabled ? Theme.cursor : .secondaryLabelColor
        title.stringValue = L10n.t("Proxy")
        title.textColor = .secondaryLabelColor
        title.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .semibold)
        let command = data.proxyShellExportCommand
        value.configure(value: data.proxyEndpointText, tooltip: data.proxyRowTooltip, copyTitle: command.map { L10n.format("Copy terminal proxy env\n%@", $0) } ?? L10n.t("Copy"), action: command.map { text in { copy(text) } })
        needsLayout = true
    }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 1, y: floor((bounds.height - 11) / 2), width: 11, height: 11)
        let titleH = ceil(title.cell?.cellSize.height ?? bounds.height)
        title.frame = NSRect(x: 17, y: floor((bounds.height - titleH) / 2), width: 36 * SystemPanelTypography.scale, height: titleH)
        value.frame = NSRect(x: title.frame.maxX + 4, y: 0, width: max(0, bounds.width - title.frame.maxX - 4), height: bounds.height)
    }
}
