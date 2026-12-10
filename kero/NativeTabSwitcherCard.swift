import AppKit
import Combine

final class NativeTabSwitcherCard: NSView {
    private let preview = TabSwitcherPreviewView()
    private let title = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let terminalIcon = NativeTerminalAppIconView()
    private let fileIcon = NativeMaterialFileIconView()
    private let dirtyDot = NSView()
    private let statusDot = NSImageView()
    private let spinner = NSProgressIndicator()
    private var hoverArea: NSTrackingArea?
    private var tab: PaneTab?
    private var index = 0
    private var highlighted = false
    private var previews: [UUID: String] = [:]
    private var onHover: () -> Void = {}
    private var onClick: () -> Void = {}
    private var commandRunning: (UUID) -> Bool = { _ in false }
    private var tabObservation: AnyCancellable?
    private var browserObservation: AnyCancellable?
    private weak var observedBrowser: BrowserTab?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16
        title.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.usesSingleLineMode = true
        icon.imageScaling = .scaleProportionallyDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 3
        icon.layer?.masksToBounds = true
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 12
        preview.layer?.masksToBounds = true
        preview.layer?.borderWidth = 1
        dirtyDot.wantsLayer = true
        dirtyDot.layer?.cornerRadius = 3
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        [preview, title, icon, terminalIcon, fileIcon, dirtyDot, statusDot, spinner].forEach { addSubview($0) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(tab: PaneTab, index: Int, previews: [UUID: String], commandRunning: @escaping (UUID) -> Bool,
                   onHover: @escaping () -> Void, onClick: @escaping () -> Void) {
        self.tab = tab
        self.index = index
        self.previews = previews
        self.commandRunning = commandRunning
        self.onHover = onHover
        self.onClick = onClick
        tabObservation = tab.objectWillChange.sink { [weak self, weak tab] in
            Task { @MainActor [weak self, weak tab] in
                guard let self, tab === self.tab else { return }
                refreshContent()
            }
        }
        refreshContent()
    }

    func reset() {
        tab = nil
        tabObservation = nil
        browserObservation = nil
        observedBrowser = nil
        previews = [:]
        preview.reset()
        spinner.stopAnimation(nil)
        onHover = {}
        onClick = {}
    }

    var showsTerminal: Bool {
        if case .session? = tab?.focusedContent { return true }
        return false
    }

    func updateTerminalPreview(_ text: String?, id: UUID) {
        guard preview.updateTerminal(text, id: id) else { return }
        previews[id] = text
    }

    private func refreshContent() {
        guard let tab else { return }
        title.stringValue = tab.displayTitle ?? L10n.format("Tab %lld", Int64(index + 1))
        title.toolTip = title.stringValue
        setAccessibilityLabel(L10n.format("Tab %lld, %@", Int64(index + 1), tab.displayTitle ?? L10n.t("Untitled")))
        dirtyDot.isHidden = tab.focusedContent?.isDirty != true
        preview.configure(tab: tab, terminalPreviews: previews)
        refreshIcon()
        refreshColors()
        needsLayout = true
    }

    func setHighlighted(_ value: Bool) {
        guard highlighted != value else { return }
        highlighted = value
        setAccessibilitySelected(value)
        setAccessibilityValue(value ? L10n.t("Selected on release") : "")
        refreshColors()
        refreshIcon()
    }

    func refreshIcon() {
        let content = tab?.focusedContent
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let tint = highlighted ? NSColor.labelColor : .secondaryLabelColor
        icon.isHidden = true
        terminalIcon.isHidden = true
        fileIcon.isHidden = true
        var status: (symbol: String?, color: NSColor?, running: Bool) = (nil, nil, false)
        var browser: BrowserTab?
        switch content {
        case .browser(let tab):
            browser = tab
            icon.image = tab.favicon ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            icon.contentTintColor = tint
            icon.isHidden = false
        case .session(let session):
            if let source = session.foregroundAppIcon {
                terminalIcon.configure(source: source, size: 14, isSelected: true, isDark: dark)
                terminalIcon.isHidden = false
            } else {
                icon.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
                icon.contentTintColor = tint
                icon.isHidden = false
            }
            let watcher = AgentWatcher.shared
            if watcher.snapshot(for: session.id)?.status == .working {
                status = ("circle.fill", .systemGreen, false)
            } else if watcher.isUnread(sessionID: session.id) {
                status = ("circle.fill", .systemBlue, false)
            } else if session.isTaskRunning {
                status = (session.taskHasError ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                          session.taskHasError ? .systemRed : .systemBlue, commandRunning(session.id))
            }
        default:
            if let name = content?.materialFileName {
                fileIcon.configure(fileName: name, isDirectory: false, isExpanded: false, isRoot: false, size: 14, isDark: dark)
                fileIcon.isHidden = false
            } else {
                icon.image = NSImage(systemSymbolName: content?.systemImage ?? "terminal", accessibilityDescription: nil)
                icon.contentTintColor = tint
                icon.isHidden = false
            }
        }
        setStatus(symbol: status.symbol, color: status.color, running: status.running)
        if observedBrowser !== browser {
            browserObservation = browser?.objectWillChange.sink { [weak self, weak browser] in
                Task { @MainActor [weak self, weak browser] in
                    guard let self, observedBrowser === browser else { return }
                    refreshContent()
                }
            }
            observedBrowser = browser
        }
    }

    private func setStatus(symbol: String?, color: NSColor?, running: Bool) {
        statusDot.isHidden = symbol == nil || running
        statusDot.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        statusDot.contentTintColor = color
        if running {
            if spinner.isHidden { spinner.isHidden = false; spinner.startAnimation(nil) }
        } else if !spinner.isHidden {
            spinner.stopAnimation(nil)
            spinner.isHidden = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
        refreshIcon()
        preview.needsDisplay = true
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = highlighted ? NSColor.labelColor.withAlphaComponent(0.16).cgColor : nil
            preview.layer?.borderColor = NSColor.separatorColor.cgColor
            dirtyDot.layer?.backgroundColor = NSColor.secondaryLabelColor.cgColor
            title.textColor = highlighted ? .labelColor : .secondaryLabelColor
        }
    }

    override func layout() {
        super.layout()
        preview.frame = NSRect(x: 9, y: 9, width: max(0, bounds.width - 18), height: 119)
        for view in [icon, terminalIcon, fileIcon] { view.frame = NSRect(x: 9, y: 137, width: 16, height: 16) }
        statusDot.frame = NSRect(x: 19, y: 146, width: 8, height: 8)
        spinner.frame = NSRect(x: 17, y: 144, width: 12, height: 12)
        dirtyDot.frame = NSRect(x: bounds.width - 17, y: 142, width: 6, height: 6)
        title.frame = NSRect(x: 33, y: 136, width: max(0, bounds.width - (dirtyDot.isHidden ? 42 : 55)), height: 18)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseEntered(with event: NSEvent) { onHover() }
    override func mouseMoved(with event: NSEvent) { onHover() }
    override func mouseDown(with event: NSEvent) { onClick() }
    override func accessibilityPerformPress() -> Bool { onClick(); return true }
}

private final class TabSwitcherPreviewView: NSView {
    private enum Sample {
        case terminal(String?, title: String, directory: String)
        case text(String)
        case image(NSImage)
        case hex(String, String)
        case placeholder(String)
        case browser(NSImage?, title: String, address: String, loading: Bool)
        case diff(String, String)
    }

    private weak var tab: PaneTab?
    private var samples: [UUID: Sample] = [:]
    override var isFlipped: Bool { true }

    func configure(tab: PaneTab, terminalPreviews: [UUID: String]) {
        self.tab = tab
        samples = Dictionary(tab.allContents.map { content in
            (content.id, sample(content, terminal: terminalPreviews[content.id]))
        }, uniquingKeysWith: { first, _ in first })
        needsDisplay = true
    }

    func reset() { tab = nil; samples.removeAll() }

    func updateTerminal(_ value: String?, id: UUID) -> Bool {
        guard case .terminal(_, let title, let directory) = samples[id] else { return false }
        samples[id] = .terminal(value, title: title, directory: directory)
        needsDisplay = true
        return true
    }

    private func sample(_ content: PaneContent, terminal: String?) -> Sample {
        switch content {
        case .session(let session): return .terminal(terminal, title: session.title, directory: session.currentDirectoryPath)
        case .browser(let browser): return .browser(browser.favicon, title: browser.title, address: browser.urlString, loading: browser.isLoading)
        case .diff(let diff): return .diff(Self.textExcerpt(diff.web.oldContent), Self.textExcerpt(diff.web.newContent))
        case .file(let file):
            switch file.content {
            case .text: return .text(Self.textExcerpt(file.text, aroundUTF16: file.editorState.selectionLocation))
            case .image(let image): return .image(image)
            case .hex:
                let bytes = file.hexData.prefix(96)
                let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
                return .hex(hex, bytes.map { FileTab.asciiPreviewCharacter(for: $0) }.joined())
            case .unavailable(let reason): return .placeholder(reason)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.background.setFill()
        dirtyRect.fill()
        guard let tab else { return }
        if tab.isZoomed, let pane = tab.focusedPane, let sample = samples[pane.content.id] {
            draw(sample, in: bounds)
        } else {
            for placement in tab.layout.geometry(in: bounds, gap: 2).panes {
                if let sample = samples[placement.pane.content.id], placement.frame.intersects(dirtyRect) {
                    draw(sample, in: placement.frame)
                }
            }
        }
    }

    private func draw(_ sample: Sample, in frame: NSRect) {
        guard frame.width > 8, frame.height > 8 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: frame).addClip()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let foreground = Theme.terminal(dark: dark).foreground
        let textRect = frame.insetBy(dx: 5, dy: 5)
        switch sample {
        case .terminal(let value, let title, let directory):
            if let value, !value.isEmpty {
                text(value, in: textRect, size: 5.2, color: foreground, monospace: true, bottom: true)
            } else {
                summary("terminal", image: nil, title: title, subtitle: directory, in: frame)
            }
        case .text(let value):
            text(value, in: textRect, size: 5.2, color: foreground, monospace: true)
        case .image(let image):
            drawImage(image, in: textRect)
        case .hex(let hex, let ascii):
            text(hex + "\n\n" + ascii, in: textRect, size: 5.2, color: foreground, monospace: true)
        case .placeholder(let reason):
            summary("doc", image: nil, title: reason, subtitle: "", in: frame)
        case .browser(let icon, let title, let address, let loading):
            summary(loading ? "globe.americas.fill" : "globe", image: icon, title: title, subtitle: address, in: frame)
        case .diff(let removed, let added):
            let width = (frame.width - 1) / 2
            for (index, value) in [removed, added].enumerated() {
                let side = NSRect(x: frame.minX + CGFloat(index) * (width + 1), y: frame.minY, width: width, height: frame.height)
                let color: NSColor = index == 0 ? .systemRed : .systemGreen
                color.withAlphaComponent(0.07).setFill()
                side.fill()
                text(value, in: side.insetBy(dx: 4, dy: 4), size: 4.5, color: color, monospace: true)
            }
        }
    }

    private func summary(_ symbol: String, image: NSImage?, title: String, subtitle: String, in frame: NSRect) {
        let spacer: CGFloat = subtitle.isEmpty ? 0 : 5
        let origin = max(frame.minY + 3, frame.midY - 15 - spacer)
        let iconRect = NSRect(x: frame.midX - 9, y: origin, width: 18, height: 18)
        if let image {
            drawImage(image, in: iconRect)
        } else if let symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [Theme.accent])) {
            drawImage(symbol, in: iconRect)
        }
        let width = frame.width - 10
        text(title, in: NSRect(x: frame.minX + 5, y: origin + 21, width: width, height: 10),
             size: 8, color: .labelColor, centered: true)
        text(subtitle, in: NSRect(x: frame.minX + 5, y: origin + 32, width: width, height: 17),
             size: 5.5, color: .secondaryLabelColor, monospace: true, centered: true)
    }

    private func drawImage(_ image: NSImage, in frame: NSRect) {
        guard frame.width > 0, frame.height > 0, image.size.width > 0, image.size.height > 0 else { return }
        let scale = min(frame.width / image.size.width, frame.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let destination = NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                 width: size.width, height: size.height)
        image.draw(in: destination, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func text(_ value: String, in area: NSRect, size: CGFloat, color: NSColor, monospace: Bool = false,
                      bottom: Bool = false, centered: Bool = false) {
        guard !value.isEmpty, area.width > 0, area.height > 0 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = centered ? .center : .left
        paragraph.lineBreakMode = centered ? .byTruncatingMiddle : .byCharWrapping
        let font = monospace ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            : NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
        let string = value as NSString
        var frame = area
        if bottom {
            let height = ceil(string.boundingRect(with: NSSize(width: area.width, height: .greatestFiniteMagnitude),
                                                  options: options, attributes: attrs).height)
            frame.origin.y = area.maxY - height
            frame.size.height = height
        }
        string.draw(with: frame, options: options, attributes: attrs)
    }

    /// 先限制 UTF-16 采样范围再分行，避免大文件或 Diff 拖慢切换器。
    private static func textExcerpt(
        _ text: String,
        aroundUTF16 location: Int? = nil
    ) -> String {
        let source = text as NSString
        guard source.length > 0 else { return "" }

        let center = min(max(0, location ?? 0), source.length)
        let prefixLength = location == nil ? 0 : 1_200
        let start = max(0, center - prefixLength)
        let length = min(7_000, source.length - start)
        var sample = source.substring(
            with: NSRange(location: start, length: length)
        )
        if start > 0, let newline = sample.firstIndex(of: "\n") {
            sample.removeSubrange(...newline)
        }

        return sample
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(26)
            .map { String($0.prefix(120)) }
            .joined(separator: "\n")
    }
}
