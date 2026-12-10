import AppKit
import Combine
import WebKit

/// 网页和导航控件都由 AppKit 常驻管理，加载进度只刷新当前浏览器的控件。
final class BrowserPaneView: NSView, PaneContentSurface, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    var surfaceView: NSView { self }
    private let browser: BrowserTab
    private let toolbar = NSGlassEffectView()
    private let controls = NSView()
    private let addressBox = NSView()
    private let address = BrowserAddressTextField()
    private let addressIcon = NSImageView()
    private let back = NSButton()
    private let forward = NSButton()
    private let reload = NSButton()
    private let copy = NSButton()
    private let external = NSButton()
    private let overflow = NSButton()
    private let progress = NSView()
    private let blank = BrowserPlaceholderView()
    private let error = BrowserPlaceholderView()
    private let errorTitle = NSTextField(labelWithString: "")
    private let errorMessage = NSTextField(wrappingLabelWithString: "")
    private let retry = NSButton()
    private var subscriptions = Set<AnyCancellable>()
    private var actions = PaneContentActions()
    private var isFocused = false
    private var paneVisible = true
    private var pendingRender = false
    private var handledInitialFocus = false
    private var handledAddressRequest: UInt = 0
    private var focusGeneration = 0
    private var pendingFocus: BrowserTab.InitialFocus?

    init(browser: BrowserTab) {
        self.browser = browser
        super.init(frame: .zero)
        wantsLayer = true
        toolbar.cornerRadius = 10
        if #available(macOS 27.0, *) { toolbar.effectIsInteractive = true }
        toolbar.contentView = controls
        addressBox.wantsLayer = true
        addressBox.layer?.cornerRadius = 8
        addressBox.layer?.borderWidth = 1
        address.delegate = self
        address.isBezeled = false
        address.drawsBackground = false
        address.focusRingType = .none
        address.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        address.usesSingleLineMode = true
        address.cell?.wraps = false
        address.cell?.isScrollable = true
        address.stringValue = browser.urlString
        addressBox.addSubview(addressIcon)
        addressBox.addSubview(address)
        controls.addSubview(addressBox)
        for (button, symbol, action) in [
            (back, "chevron.left", #selector(goBack)),
            (forward, "chevron.right", #selector(goForward)),
            (reload, "arrow.clockwise", #selector(reloadOrStop)),
            (copy, "doc.on.doc", #selector(copyAddress)),
            (external, "arrow.up.right.square", #selector(openExternal)),
            (overflow, "ellipsis", #selector(showOverflow)),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.isBordered = false
            button.target = self
            button.action = action
            controls.addSubview(button)
        }
        blank.setSymbol("globe")
        blank.passesThroughClicks = true
        error.setSymbol("exclamationmark.triangle")
        errorTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        errorTitle.alignment = .center
        errorMessage.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        errorMessage.textColor = .secondaryLabelColor
        errorMessage.maximumNumberOfLines = 3
        errorMessage.alignment = .center
        retry.target = self
        retry.action = #selector(retryPage)
        retry.bezelStyle = .rounded
        let stack = NSStackView(views: [errorTitle, errorMessage, retry])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        error.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: error.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: error.centerYAnchor, constant: -12),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: error.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: error.trailingAnchor, constant: -24),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
        ])
        progress.wantsLayer = true
        browser.webView.removeFromSuperview()
        addSubview(browser.webView)
        addSubview(blank)
        addSubview(error)
        addSubview(progress)
        addSubview(toolbar)
        browser.webView.onFocused = { [weak self] in self?.actions.onFocused() }
        browser.webView.onNewBrowserTab = { [weak self] in self?.actions.onNewBrowserTab($0) }
        browser.webView.onNewBrowserPane = { [weak self] in self?.actions.onNewBrowserPane($0) }
        browser.objectWillChange.sink { [weak self] in self?.scheduleRender() }.store(in: &subscriptions)
        Theme.changes.objectWillChange.sink { [weak self] in self?.scheduleRender() }.store(in: &subscriptions)
        L10n.shared.objectWillChange.sink { [weak self] in self?.scheduleRender() }.store(in: &subscriptions)
        render()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        self.actions = actions
        let gainedFocus = isFocused && !self.isFocused
        self.isFocused = isFocused
        if gainedFocus && !address.isActivelyEditing { restoreFocus() }
    }

    func setVisible(_ visible: Bool) {
        guard paneVisible != visible else { return }
        paneVisible = visible
        focusGeneration += 1
        if visible && isFocused { restoreFocus() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey), name: NSWindow.didBecomeKeyNotification, object: window)
        }
        if window == nil { focusGeneration += 1 }
        else if isFocused { restoreFocus() }
    }

    @objc private func windowBecameKey(_ notification: Notification) {
        if let pendingFocus { requestFocus(pendingFocus) }
    }

    private func scheduleRender() {
        guard !pendingRender else { return }
        pendingRender = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingRender = false
            self.render()
        }
    }

    private func render() {
        layer?.backgroundColor = Theme.background.cgColor
        blank.updateBackground()
        error.updateBackground()
        if !address.isActivelyEditing { address.stringValue = browser.urlString }
        address.placeholderString = L10n.t("Search or enter website name")
        address.setAccessibilityLabel(L10n.t("Search or enter website name"))
        address.textColor = .labelColor
        addressIcon.contentTintColor = .secondaryLabelColor
        let scheme = browser.webView.url?.scheme?.lowercased()
        let symbol = browser.isBlank ? "magnifyingglass" : (scheme == "https" ? "lock.fill" : (scheme == "http" ? "globe" : "doc"))
        addressIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        back.isEnabled = browser.canGoBack
        forward.isEnabled = browser.canGoForward
        reload.isEnabled = !browser.isBlank || browser.isLoading
        reload.image = NSImage(systemSymbolName: browser.isLoading ? "xmark" : "arrow.clockwise", accessibilityDescription: nil)
        copy.isEnabled = !browser.urlString.isEmpty
        external.isEnabled = browser.shareURL != nil
        for (button, key) in [(back, "Back"), (forward, "Forward"), (reload, browser.isLoading ? "Stop" : "Reload Page"), (copy, "Copy Address"), (external, "Open in Default Browser"), (overflow, "More")] {
            button.toolTip = L10n.t(key)
            button.setAccessibilityLabel(L10n.t(key))
        }
        blank.isHidden = !browser.isBlank
        error.isHidden = browser.errorMessage == nil
        errorTitle.stringValue = L10n.t("This webpage couldn’t be loaded.")
        errorMessage.stringValue = browser.errorMessage ?? ""
        retry.title = L10n.t("Try Again")
        progress.isHidden = !browser.isLoading
        progress.layer?.backgroundColor = Theme.accent.cgColor
        addressBox.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(address.isActivelyEditing ? 0.09 : 0.065).cgColor
        addressBox.layer?.borderColor = (address.isActivelyEditing ? Theme.accent.withAlphaComponent(0.65) : NSColor.labelColor.withAlphaComponent(0.08)).cgColor
        if handledAddressRequest != browser.focusAddressRequest {
            handledAddressRequest = browser.focusAddressRequest
            requestFocus(.addressBar)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        toolbar.frame = NSRect(x: 6, y: 4, width: max(0, bounds.width - 12), height: 34)
        let width = toolbar.bounds.width
        let compact = width < 340
        copy.isHidden = compact
        external.isHidden = compact
        overflow.isHidden = !compact
        for (index, button) in [back, forward, reload].enumerated() {
            button.frame = NSRect(x: 4 + CGFloat(index) * 28, y: 3, width: 28, height: 28)
        }
        let rightWidth: CGFloat = compact ? 32 : 60
        let available = max(0, width - 92 - rightWidth - 4)
        let addressWidth = min(720, available)
        addressBox.frame = NSRect(x: 92 + (available - addressWidth) / 2, y: 3, width: addressWidth, height: 28)
        addressIcon.frame = NSRect(x: 8, y: 8, width: 12, height: 12)
        address.frame = NSRect(x: 26, y: 5, width: max(0, addressWidth - 34), height: 20)
        overflow.frame = NSRect(x: width - 32, y: 3, width: 28, height: 28)
        copy.frame = NSRect(x: width - 60, y: 3, width: 28, height: 28)
        external.frame = NSRect(x: width - 32, y: 3, width: 28, height: 28)
        let content = NSRect(x: 0, y: 42, width: bounds.width, height: max(0, bounds.height - 42))
        if browser.webView.superview === self { browser.webView.frame = content }
        blank.frame = content
        error.frame = content
        progress.frame = NSRect(x: 0, y: 42, width: bounds.width * max(0.04, min(1, browser.estimatedProgress)), height: 2)
    }

    private func restoreFocus() {
        guard paneVisible, isFocused else { return }
        if handledInitialFocus { requestFocus(browser.isBlank ? .addressBar : .webContent) }
        else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, self.window != nil, self.paneVisible, self.isFocused, !self.handledInitialFocus else { return }
                self.handledInitialFocus = true
                self.requestFocus(self.browser.consumeInitialFocus() ?? (self.browser.isBlank ? .addressBar : .webContent))
            }
        }
    }

    private func requestFocus(_ strategy: BrowserTab.InitialFocus, attempts: Int = 6) {
        guard paneVisible, isFocused else { return }
        if case .none = strategy { return }
        pendingFocus = strategy
        focusGeneration += 1
        focus(strategy, generation: focusGeneration, attempts: attempts)
    }
    private func focus(_ strategy: BrowserTab.InitialFocus, generation: Int, attempts: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.focusGeneration, self.paneVisible, self.isFocused else { return }
            guard let window = self.window, window.isKeyWindow, NSApp.isActive else {
                if attempts > 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.focus(strategy, generation: generation, attempts: attempts - 1) }
                }
                return
            }
            switch strategy {
            case .addressBar: _ = self.address.focusAndSelectAll()
            case .webContent: window.makeFirstResponder(self.browser.webView)
            case .none: break
            }
            self.pendingFocus = nil
        }
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        address.isActivelyEditing = true
        focusGeneration += 1
        pendingFocus = nil
        handledInitialFocus = true
        _ = browser.consumeInitialFocus()
        actions.onFocused()
        render()
    }
    func controlTextDidEndEditing(_ notification: Notification) { address.isActivelyEditing = false; render() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            browser.navigate(to: textView.string)
            window?.makeFirstResponder(browser.webView)
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            address.stringValue = browser.urlString
            window?.makeFirstResponder(browser.webView)
            return true
        }
        return false
    }
    @objc private func goBack() { actions.onFocused(); browser.goBack() }
    @objc private func goForward() { actions.onFocused(); browser.goForward() }
    @objc private func reloadOrStop() { actions.onFocused(); browser.reloadOrStop() }
    @objc private func copyAddress() { actions.onFocused(); browser.copyAddress() }
    @objc private func openExternal() { actions.onFocused(); browser.openInDefaultBrowser() }
    @objc private func retryPage() { browser.reload() }
    @objc private func showOverflow() {
        let menu = NSMenu()
        for (key, action, enabled) in [("Copy Address", #selector(copyAddress), !browser.urlString.isEmpty), ("Open in Default Browser", #selector(openExternal), browser.shareURL != nil)] {
            let item = NSMenuItem(title: L10n.t(key), action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
        }
        menu.autoenablesItems = false
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: overflow.bounds.maxY), in: overflow)
    }
}

private final class BrowserPlaceholderView: NSView {
    private let icon = NSImageView()
    var passesThroughClicks = false
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(icon)
        icon.contentTintColor = .tertiaryLabelColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setSymbol(_ symbol: String) { icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    func updateBackground() { layer?.backgroundColor = Theme.background.cgColor }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: bounds.midX - 17, y: bounds.midY + (passesThroughClicks ? -17 : 60), width: 34, height: 34)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { passesThroughClicks ? nil : super.hitTest(point) }
}
