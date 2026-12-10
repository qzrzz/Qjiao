import AppKit
import GhosttyTerminal

/// 终端、查找与帮助栏常驻同一原生宿主，不随搜索结果或终端标题重建。
final class TerminalPaneView: NSView, PaneContentSurface {
    override var isFlipped: Bool { true }
    var surfaceView: NSView { self }
    private let session: TerminalSession
    private var paneVisible: Bool?
    private let terminal = TerminalHostView()
    private let findBar: TerminalFindBar
    private let helpBar: TerminalHelpBar

    init(session: TerminalSession) {
        self.session = session
        findBar = TerminalFindBar(find: session.find)
        helpBar = TerminalHelpBar(session: session)
        super.init(frame: .zero)
        addSubview(terminal)
        addSubview(helpBar)
        addSubview(findBar)
        helpBar.onVisibilityChanged = { [weak self] in self?.needsLayout = true }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {
        terminal.configure(session: session, isFocused: isFocused && !session.find.isPresented, hasMultiplePanes: hasMultiplePanes, actions: actions)
    }

    func setVisible(_ visible: Bool) {
        guard paneVisible != visible else { return }
        paneVisible = visible
        // 后台终端由停车区接管；只切换当前宿主仍拥有的 surface，避免干扰重挂载。
        if session.terminalView.superview === terminal {
            session.terminalView.setSurfaceVisible(visible)
        }
        helpBar.setVisible(visible)
        findBar.isPaneVisible = visible
    }

    override func layout() {
        super.layout()
        let helpHeight: CGFloat = helpBar.showsHelp ? 25 : 0
        terminal.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - helpHeight))
        helpBar.frame = NSRect(x: 0, y: bounds.height - helpHeight, width: bounds.width, height: helpHeight)
        let width = min(max(0, bounds.width - 24), 330)
        findBar.frame = NSRect(x: max(8, bounds.width - width - 16), y: 10, width: width, height: 30)
    }
}
