import AppKit
import Combine

/// AppKit 持有窗口和其唯一的 Manager。内容视图的求值不参与窗口生命周期。
final class QjiaoWindowCoordinator: NSObject, NSWindowDelegate {
    private struct MainWindow {
        let window: NSWindow
        let manager: TerminalManager
        let chrome: WindowChromeController
    }

    private var mainWindows: [ObjectIdentifier: MainWindow] = [:]
    static let settingsSize = NSSize(width: 696, height: 600)
    private let settingsChrome = WindowChromeController(buttonCenterY: 24)
    private var settingsWindow: NSWindow?
    private var localeObserver: AnyCancellable?

    var focusedManager: TerminalManager? {
        guard let window = NSApp.keyWindow else { return nil }
        return mainWindows[ObjectIdentifier(window)]?.manager
    }

    var hasMainWindows: Bool { !mainWindows.isEmpty }

    @discardableResult
    func openMainWindow() -> NSWindow {
        let manager = TerminalManager()
        let frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        let window = NSWindow(contentRect: frame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Qjiao"
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.center()
        if let previous = NSApp.keyWindow, mainWindows[ObjectIdentifier(previous)] != nil {
            window.cascadeTopLeft(from: NSPoint(x: previous.frame.minX + 20, y: previous.frame.maxY - 20))
        }
        let chrome = WindowChromeController()
        mainWindows[ObjectIdentifier(window)] = MainWindow(window: window, manager: manager, chrome: chrome)
        window.contentView = QjiaoWindowContent.main(manager: manager)
        window.makeKeyAndOrderFront(nil)
        chrome.attach(to: window)
        manager.attach(to: window)
        AppSettings.shared.applyAppearance()
        manager.refreshAppearance()
        TerminalManager.openRestoredWindows { [weak self] in self?.openMainWindow() }
        return window
    }

    func openSettings() {
        if let settingsWindow {
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }
        let frame = NSRect(origin: .zero, size: Self.settingsSize)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = L10n.t("Settings")
        window.identifier = NSUserInterfaceItemIdentifier("settings")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.minSize = Self.settingsSize
        window.maxSize = Self.settingsSize
        window.delegate = self
        window.contentView = QjiaoWindowContent.settings()
        window.setFrame(frame, display: false)
        window.center()
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        settingsChrome.attach(to: window)
        localeObserver = L10n.shared.objectWillChange.sink { [weak window] _ in
            Task { @MainActor in window?.title = L10n.t("Settings") }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow {
            // 关闭前结束 SecureField 编辑，让系统解除密码建议视图的挂载。
            window.makeFirstResponder(nil)
            window.endEditing(for: nil)
            return
        }
        guard let entry = mainWindows.removeValue(forKey: ObjectIdentifier(window)) else { return }
        entry.chrome.detach()
        window.contentView = nil
        entry.manager.windowClosed()
    }
}
