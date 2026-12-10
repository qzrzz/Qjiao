import AppKit
import GhosttyTerminal

final class TerminalParkingContainerView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        alphaValue = 0
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func mount(_ sessions: [TerminalSession]) {
        let activeSessions = sessions.filter(\.isInitialized)
        let desired = Set(activeSessions.map { ObjectIdentifier($0.terminalView) })
        for subview in subviews where !desired.contains(ObjectIdentifier(subview)) {
            subview.removeFromSuperview()
        }

        for session in activeSessions {
            let terminal = session.terminalView
            // 已停在这里的终端早已隐藏；主窗口刷新都会走到这里，
            // 不再对每个后台终端重复调用 Ghostty 的遮挡接口。
            guard terminal.superview !== self else { continue }
            // 后台会话仍保持挂载和事件处理，但不再持有持续合成的可见 surface。
            terminal.setSurfaceVisible(false)
            let parkedSize = terminal.frame.size
            if terminal.window?.firstResponder === terminal {
                terminal.window?.makeFirstResponder(nil)
            }
            terminal.removeFromSuperview()
            terminal.translatesAutoresizingMaskIntoConstraints = true
            let hasUsableSize =
                parkedSize.width.isFinite && parkedSize.height.isFinite
                && parkedSize.width > 0 && parkedSize.height > 0
            terminal.frame = NSRect(
                origin: .zero,
                size: hasUsableSize
                    ? parkedSize
                    : NSSize(width: 800, height: 600)
            )
            addSubview(terminal)
        }
    }

    func unmountAll() {
        for subview in subviews { subview.removeFromSuperview() }
    }
}


/// Focuses the terminal when its pane is the focused one — on first appearance
/// and when navigation moves focus here. `TerminalHostView` drives the edge;
/// this only performs the makeFirstResponder.
final class TerminalHostView: NSView {
    private var mountedSessionID: UUID?
    private var wasFocused = false

    func configure(session: TerminalSession, isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        let terminal = session.terminalView
        let remounted = mountedSessionID != session.id || terminal.superview !== self
        focusOnAppear = isFocused
        updateCornerRadius(hasMultiplePanes: hasMultiplePanes)
        if remounted {
            for child in subviews { child.removeFromSuperview() }
            terminal.setSurfaceVisible(true)
            session.applyThemeIfStale()
            self.terminal = terminal
            let scrollbar = session.overlayScrollbar
            terminal.translatesAutoresizingMaskIntoConstraints = false
            scrollbar.translatesAutoresizingMaskIntoConstraints = false
            addSubview(terminal)
            addSubview(scrollbar, positioned: .above, relativeTo: terminal)
            // 固定宽度属于长期保留的滚动条，仅创建一次，避免反复挂载时累积约束。
            let widthID = "QjiaoTerminalScrollbarWidth"
            if !scrollbar.constraints.contains(where: { $0.identifier == widthID }) {
                let width = scrollbar.widthAnchor.constraint(equalToConstant: OverlayScrollbarView.stripWidth)
                width.identifier = widthID
                width.isActive = true
            }
            NSLayoutConstraint.activate([
                terminal.leadingAnchor.constraint(equalTo: leadingAnchor),
                terminal.trailingAnchor.constraint(equalTo: trailingAnchor),
                terminal.topAnchor.constraint(equalTo: topAnchor),
                terminal.bottomAnchor.constraint(equalTo: bottomAnchor),
                scrollbar.trailingAnchor.constraint(equalTo: trailingAnchor),
                scrollbar.topAnchor.constraint(equalTo: topAnchor),
                scrollbar.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            mountedSessionID = session.id
        }
        terminal.onBecomeFirstResponder = actions.onFocused
        terminal.splitTarget.onSplit = actions.onSplit
        terminal.splitTarget.onNewBrowserTab = actions.onNewBrowserTab
        terminal.splitTarget.onNewBrowserPane = actions.onNewBrowserPane
        terminal.splitTarget.onNewFileTab = actions.onNewFileTab
        terminal.splitTarget.onNewFilePane = actions.onNewFilePane
        terminal.splitTarget.onClose = actions.onClose
        if isFocused && (!wasFocused || remounted) { requestTerminalFocus() }
        wasFocused = isFocused
    }
    weak var terminal: NSView?
    var focusOnAppear = true {
        didSet {
            if !focusOnAppear { pendingFocusRequest = false }
        }
    }
    private var pendingFocusRequest = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    func updateCornerRadius(hasMultiplePanes: Bool) {
        let radius: CGFloat = hasMultiplePanes ? 6 : 0
        if layer?.cornerRadius != radius {
            layer?.cornerRadius = radius
            layer?.masksToBounds = hasMultiplePanes
            layer?.cornerCurve = .continuous
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
        if let window {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidBecomeKey(_:)),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
        }
        guard focusOnAppear else { return }
        requestTerminalFocus()
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        guard focusOnAppear, pendingFocusRequest else { return }
        focusTerminalIfPossible()
    }

    func requestTerminalFocus() {
        pendingFocusRequest = true
        focusTerminalIfPossible()
    }

    private func focusTerminalIfPossible() {
        guard NSApp.isActive, let window, window.isKeyWindow, let terminal else {
            return
        }
        DispatchQueue.main.async { [weak self, weak window, weak terminal] in
            guard
                let self,
                let window,
                let terminal,
                self.focusOnAppear,
                NSApp.isActive,
                window.isKeyWindow,
                terminal.window === window
            else { return }
            if window.makeFirstResponder(terminal) {
                self.pendingFocusRequest = false
            }
        }
    }
}
