import AppKit
import Combine

enum TabsLayoutMode { case wrap, elastic }
enum SidebarTypography { static let bodyNSFont = NSFont.systemFont(ofSize: 13) }
final class WorkspaceProject: ObservableObject {
    let id = UUID()
    @Published var tabs: [PaneTab]
    @Published var selectedTabID: UUID?
    @Published var chromeSelectedTabID: UUID?
    var selectedTab: PaneTab? { tabs.first { $0.id == selectedTabID } }
    var sessions: [TerminalSession] { tabs.flatMap(\.sessions) }
    init(_ tabs: [PaneTab]) { self.tabs = tabs; selectedTabID = tabs.first?.id }
}

final class TerminalManager: ObservableObject {
    @Published var projects: [WorkspaceProject] = []
    @Published var selectedProjectID: UUID?
    @Published var isLeftSidebarVisible = true
    @Published var isPanelVisible = false
    @Published var isCommandPaletteVisible = false
    private(set) var restoredFocus = 0
    private(set) var createdProjects = 0
    private(set) var createdSessions = 0
    var selectedProject: WorkspaceProject? { projects.first { $0.id == selectedProjectID } }
    var isPaneZoomed: Bool { selectedProject?.selectedTab?.isZoomed == true }
    var openDiffIDs: Set<UUID> { Set(projects.flatMap(\.tabs).flatMap(\.diffs).map(\.id)) }
    func split(toward edge: PaneDropEdge) {}
    func newBrowserTab(initialURL: String?) {}
    func newBrowserPane(initialURL: String?) {}
    func openFile(_ path: String) {}
    func openFileToSide(_ path: String) {}
    func closePane(_ content: PaneContent) {}
    func newSession() { createdSessions += 1 }
    func newProject() { createdProjects += 1 }
    func addProject(at url: URL) -> Bool { true }
    func reloadActiveProjectTheme() {}
    func refreshAppearance() {}
    func dismissCommandPalette() { isCommandPaletteVisible = false }
    func restoreFocusAfterCommandPalette() { restoredFocus += 1 }
}

final class AgentWatcher {
    static let shared = AgentWatcher()
    func activate(manager: TerminalManager) {}
}

enum FileTreeModel {
    static var isDraggingFromTree = false
    static var activeTreeDragPasteboardChangeCount: Int?
}

class FixturePaneView: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {}
    func setVisible(_ visible: Bool) {}
}

final class TerminalPaneView: FixturePaneView {
    init(session: TerminalSession) {
        super.init(frame: .zero)
        session.terminalView.removeFromSuperview()
        addSubview(session.terminalView)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class TerminalParkingContainerView: NSView {
    func mount(_ sessions: [TerminalSession]) {
        unmountAll()
        for session in sessions {
            session.terminalView.removeFromSuperview()
            addSubview(session.terminalView)
        }
    }
    func unmountAll() { subviews.forEach { $0.removeFromSuperview() } }
}

final class BrowserPaneView: FixturePaneView {
    init(browser: BrowserTab) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class FilePaneSurface: FixturePaneView {
    init(file: FileTab, makeImageBuildSheet: @MainActor (String, NSImage) -> NSWindow) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

final class DiffPaneView: FixturePaneView {
    init(diff: DiffTab) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

enum NativeImageBuildView {
    static func makeViewerSheet(path: String, image: NSImage) -> NSWindow { NSWindow() }
}
enum QjiaoApplicationDelegate { static func openSettings() {} }
enum CommandPaletteCommands {
    static func makeModel(manager: TerminalManager, showSettings: @escaping () -> Void) {}
}
final class CommandPalettePanelView: NSView {
    var onDismiss: () -> Void = {}
    private(set) var stopped = false
    init(model: Void) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func stop() { stopped = true }
    func updateAppearance(needsMaterial: Bool) {}
}
final class NativeTabSwitcherView: NSView {
    func configure(manager: TerminalManager) {}
    func detach() {}
}
final class WindowDragNSView: NSView {}
