import AppKit

// MARK: - File Preview Panel Manager (Borderless Floating NSPanel)

@MainActor
final class FilePreviewPopoverManager: NSObject {
    static let shared = FilePreviewPopoverManager()

    private var panel: NSPanel?
    private let content = FileThumbnailPreviewView()
    private(set) var currentPath: String?
    private weak var currentView: NSView?
    private weak var currentClipView: NSClipView?
    private var scrollObserver: Any? = nil

    private func getOrCreatePanel() -> NSPanel {
        if let panel = self.panel {
            return panel
        }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 110),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .normal // 不使用 .floating，与主窗口平级
        p.hidesOnDeactivate = true // 切换至其他 App 时自动隐藏
        p.ignoresMouseEvents = true
        p.isMovableByWindowBackground = false
        p.contentView = content
        self.panel = p
        return p
    }

    func show(
        for path: String,
        targetView: NSView,
        image: NSImage?,
        isVideo: Bool,
        isLoading: Bool
    ) {
        guard let window = targetView.window else {
            close()
            return
        }

        // 检查 targetView 是否在 ScrollView 可见区域内并设置 60/120fps 实时滚动监听
        if let clipView = targetView.enclosingScrollView?.contentView {
            let viewRectInClip = targetView.convert(targetView.bounds, to: clipView)
            if !clipView.bounds.intersects(viewRectInClip) {
                close()
                return
            }
            observeScrollView(clipView)
        }

        let panel = getOrCreatePanel()

        let displaySize = content.configure(image: image, isVideo: isVideo, isLoading: isLoading,
                                            scale: window.screen?.backingScaleFactor ?? window.backingScaleFactor)

        currentPath = path
        currentView = targetView

        // 附加为主窗口子窗口：在 App 内位于最上层，但被其他应用遮盖时自动跟随主窗口下沉
        if panel.parent != window {
            if let oldParent = panel.parent {
                oldParent.removeChildWindow(panel)
            }
            window.addChildWindow(panel, ordered: .above)
        }

        updatePosition(targetView: targetView, panelSize: displaySize)

        if !panel.isVisible {
            panel.orderFront(nil)
        }
    }

    func updateContent(
        for path: String,
        image: NSImage?,
        isVideo: Bool,
        isLoading: Bool
    ) {
        guard currentPath == path, let targetView = currentView else { return }
        show(for: path, targetView: targetView, image: image, isVideo: isVideo, isLoading: isLoading)
    }

    private func observeScrollView(_ clipView: NSClipView) {
        clipView.postsBoundsChangedNotifications = true
        if currentClipView !== clipView {
            removeScrollObserver()
            currentClipView = clipView
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.repositionCurrentPanel()
                }
            }
        }
    }

    private func removeScrollObserver() {
        if let observer = scrollObserver {
            NotificationCenter.default.removeObserver(observer)
            scrollObserver = nil
        }
        currentClipView = nil
    }

    private func repositionCurrentPanel() {
        guard let targetView = currentView, let panel = panel, panel.isVisible else { return }

        if let clipView = targetView.enclosingScrollView?.contentView {
            let viewRectInClip = targetView.convert(targetView.bounds, to: clipView)
            if !clipView.bounds.intersects(viewRectInClip) {
                close()
                return
            }
        }

        updatePosition(targetView: targetView, panelSize: content.displaySize)
    }

    private func updatePosition(targetView: NSView, panelSize: CGSize) {
        guard let window = targetView.window, let panel = panel else { return }

        let rectInWindow = targetView.convert(targetView.bounds, to: nil)
        let rectOnScreen = window.convertToScreen(rectInWindow)

        // 紧贴文件目录树左边缘（右边缘与 sidebar 左界留 6pt 间隙），垂直中心对齐选中行
        let panelX = rectOnScreen.minX - panelSize.width - 6
        let panelY = rectOnScreen.midY - (panelSize.height / 2)

        panel.setFrame(NSRect(x: panelX, y: panelY, width: panelSize.width, height: panelSize.height), display: true, animate: false)
    }

    func close() {
        removeScrollObserver()
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        content.clear()
        currentPath = nil
        currentView = nil
    }
}

private final class FileThumbnailPreviewView: NSView {
    private let effect = NSVisualEffectView()
    private let tint = NSView()
    private let imageView = NSImageView()
    private let spinner = NSProgressIndicator()
    private let errorIcon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let play = NSImageView()
    private(set) var displaySize = NSSize(width: 160, height: 110)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        clipsToBounds = true
        tint.wantsLayer = true
        imageView.imageScaling = .scaleProportionallyDown
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        errorIcon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        errorIcon.contentTintColor = .secondaryLabelColor
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 11)
        play.wantsLayer = true
        play.layer?.cornerRadius = 9
        play.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
        play.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
        play.contentTintColor = .white
        [effect, tint, imageView, spinner, errorIcon, label, play].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(image: NSImage?, isVideo: Bool, isLoading: Bool, scale: CGFloat) -> NSSize {
        if let image {
            let rep = image.representations.first
            // NSImage's logical dimensions are only a fallback for vector thumbnails.
            let size = rep.map { NSSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
            let w = max(1, size.width) / max(1, scale)
            let h = max(1, size.height) / max(1, scale)
            let shrink = min(1, 260 / max(w, h))
            displaySize = NSSize(width: max(32, w * shrink), height: max(32, h * shrink))
        } else { displaySize = NSSize(width: 160, height: 110) }
        effect.material = AppSettings.shared.resolvedVisualEffectMaterial
        effect.blendingMode = AppSettings.shared.resolvedVisualEffectBlendingMode
        effect.state = .active
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tint.layer?.backgroundColor = Theme.sidebar.withAlphaComponent(0.4).cgColor
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.15).cgColor
        }
        imageView.image = image
        imageView.isHidden = image == nil || isLoading
        play.isHidden = imageView.isHidden || !isVideo
        errorIcon.isHidden = image != nil || isLoading
        label.isHidden = errorIcon.isHidden
        label.stringValue = L10n.t("No Preview Available")
        if isLoading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        needsLayout = true
        return displaySize
    }

    func clear() {
        spinner.stopAnimation(nil)
        imageView.image = nil
    }

    override func layout() {
        super.layout()
        effect.frame = bounds
        tint.frame = bounds
        imageView.frame = bounds
        spinner.frame = NSRect(x: bounds.midX - 9, y: bounds.midY - 9, width: 18, height: 18)
        play.frame = NSRect(x: bounds.width - 24, y: 6, width: 18, height: 18)
        errorIcon.frame = NSRect(x: bounds.midX - 9, y: bounds.midY + 2, width: 18, height: 18)
        label.frame = NSRect(x: 5, y: bounds.midY - 15, width: max(0, bounds.width - 10), height: 16)
    }
}
