import AppKit
import Combine

/// 终端辅助帮助栏触发的模式类型。
enum TerminalHelpMode: String, CaseIterable, Identifiable {
    case vi

    var id: String { rawValue }
}

/// 终端帮助栏可执行的 Vi 操作。
enum TerminalHelpCommand {
    case saveAndExit
    case exitWithoutSaving
    case insertMode
    case normalMode
}

/// 只在可见终端挂载时检查 Vi 状态；后台 pane 不运行 0.3s 的界面轮询。
final class TerminalHelpBar: NSView {
    override var isFlipped: Bool { true }
    private let session: TerminalSession
    private var subscriptions = Set<AnyCancellable>()
    private var timer: Timer?
    private var paneVisible = true
    private var buttons: [NSButton] = []
    private(set) var showsHelp = false
    var onVisibilityChanged: (() -> Void)?

    init(session: TerminalSession) {
        self.session = session
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
        for (key, action) in [
            ("Save & Quit", #selector(saveAndQuit)),
            ("Quit Without Saving", #selector(quitWithoutSaving)),
            ("Edit(insert)", #selector(insertMode)),
            ("Command(normal)", #selector(normalMode)),
        ] {
            let button = NSButton(title: L10n.t(key), target: self, action: action)
            button.bezelStyle = .rounded
            button.controlSize = .mini
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            addSubview(button)
            buttons.append(button)
        }
        AppSettings.shared.$enableTerminalHelpBar.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.updatePolling() }
        }.store(in: &subscriptions)
        L10n.shared.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.localize() }
        }.store(in: &subscriptions)
        localize()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { timer?.invalidate() }

    func setVisible(_ visible: Bool) { paneVisible = visible; updatePolling() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePolling()
    }

    private func updatePolling() {
        let shouldPoll = paneVisible && window != nil && AppSettings.shared.enableTerminalHelpBar
        if shouldPoll && timer == nil {
            let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateMode() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !shouldPoll { timer?.invalidate(); timer = nil }
        updateMode()
    }

    private func updateMode() {
        let next = paneVisible && window != nil && AppSettings.shared.enableTerminalHelpBar && session.activeHelpMode != nil
        if showsHelp != next {
            showsHelp = next
            isHidden = !next
            onVisibilityChanged?()
        }
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.035).cgColor
    }

    private func localize() {
        let keys = ["Save & Quit", "Quit Without Saving", "Edit(insert)", "Command(normal)"]
        for (button, key) in zip(buttons, keys) { button.title = L10n.t(key) }
        buttons[0].title += "  :wq"
        buttons[1].title += "  :q!"
        buttons[0].toolTip = L10n.t("Save changes and exit Vi")
        buttons[1].toolTip = L10n.t("Discard changes and exit Vi")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 6
        for button in buttons.prefix(2) {
            let width = button.fittingSize.width
            button.frame = NSRect(x: x, y: 3, width: width, height: 20)
            x += width + 6
        }
        var right = bounds.width - 6
        for button in buttons.suffix(2).reversed() {
            let width = button.fittingSize.width
            right -= width
            button.frame = NSRect(x: max(x, right), y: 3, width: width, height: 20)
            right -= 6
        }
    }
    @objc private func saveAndQuit() { session.executeHelpCommand(.saveAndExit) }
    @objc private func quitWithoutSaving() { session.executeHelpCommand(.exitWithoutSaving) }
    @objc private func insertMode() { session.executeHelpCommand(.insertMode) }
    @objc private func normalMode() { session.executeHelpCommand(.normalMode) }
}
