import AppKit

enum TabsLayoutMode: String, CaseIterable {
    case compact
    var displayName: String { rawValue }
}
enum RightPanel { case files, git, info }
enum FindAction { case show, replace, next, previous, useSelection }

final class AppSettings {
    static let shared = AppSettings()
    var tabsLayoutMode = TabsLayoutMode.compact
    var isAutoSaveEnabled = false
    func applyAppearance() {}
    func setAutoSaveEnabled(_ enabled: Bool) { isAutoSaveEnabled = enabled }
}

final class Updater {
    static let shared = Updater()
    var canCheckForUpdates = true
    func checkForUpdates() {}
}

final class DiagnosticsWindowController {
    static let shared = DiagnosticsWindowController()
    func present() {}
}

final class TerminalManager {
    struct Tab { let displayTitle: String? }
    struct Project {
        let name: String
        let tabs = [Tab(displayTitle: "Shell"), Tab(displayTitle: "Browser")]
        var customGitPath: String?
    }
    private(set) static var managers: [TerminalManager] = []
    private static var didRestore = false
    static var restores = 0
    static var receivedDirectories: [String] = []

    var selectedProject: Project? = Project(name: "Sample")
    var visibleProjects = [Project(name: "Sample"), Project(name: "Tests")]
    var canFind = false
    var canReplace = false
    var canClearActiveTerminal = false
    var canSplit = false
    var hasSplitPanes = false
    var hasSelectedBrowser = false
    private(set) var actions: [String] = []
    private(set) weak var window: NSWindow?
    private(set) var closed = false

    init() { Self.managers.append(self) }

    static func openRestoredWindows(_ open: @escaping () -> Void) {
        guard !didRestore else { return }
        didRestore = true
        for _ in 0..<restores { open() }
    }

    static func openDirectories(_ directories: [String]) { receivedDirectories = directories }
    func attach(to window: NSWindow) { self.window = window }
    func refreshAppearance() {}
    func windowClosed() { closed = true }
    func performFindAction(_ action: FindAction) { actions.append("find") }
    func togglePanel(_ panel: RightPanel) {}
    func selectProject(index: Int) { actions.append("project \(index)") }
    func selectTab(index: Int) { actions.append("tab \(index)") }
    func clearActiveTerminal() { actions.append("clearActiveTerminal") }
    func clearCustomGitRepositoryPath() { actions.append("clearCustomGitRepositoryPath") }
    func closeSelectedTab() { actions.append("closeSelectedTab") }
    func copySelectedBrowserAddress() { actions.append("copySelectedBrowserAddress") }
    func equalizePanes() { actions.append("equalizePanes") }
    func focusBrowserAddressBar() { actions.append("focusBrowserAddressBar") }
    func focusNextPane() { actions.append("focusNextPane") }
    func focusPaneDown() { actions.append("focusPaneDown") }
    func focusPaneLeft() { actions.append("focusPaneLeft") }
    func focusPaneRight() { actions.append("focusPaneRight") }
    func focusPaneUp() { actions.append("focusPaneUp") }
    func focusPreviousPane() { actions.append("focusPreviousPane") }
    func newBrowserTab() { actions.append("newBrowserTab") }
    func newProject() { actions.append("newProject") }
    func newSession() { actions.append("newSession") }
    func openSearchInFiles() { actions.append("openSearchInFiles") }
    func openSelectedPageInDefaultBrowser() { actions.append("openSelectedPageInDefaultBrowser") }
    func reloadSelectedBrowser() { actions.append("reloadSelectedBrowser") }
    func resizePaneDown() { actions.append("resizePaneDown") }
    func resizePaneLeft() { actions.append("resizePaneLeft") }
    func resizePaneRight() { actions.append("resizePaneRight") }
    func resizePaneUp() { actions.append("resizePaneUp") }
    func saveSelectedFile() { actions.append("saveSelectedFile") }
    func selectCustomGitRepositoryPath() { actions.append("selectCustomGitRepositoryPath") }
    func selectNextProject() { actions.append("selectNextProject") }
    func selectNextTab() { actions.append("selectNextTab") }
    func selectPreviousProject() { actions.append("selectPreviousProject") }
    func selectPreviousTab() { actions.append("selectPreviousTab") }
    func splitDown() { actions.append("splitDown") }
    func splitLeft() { actions.append("splitLeft") }
    func splitRight() { actions.append("splitRight") }
    func splitUp() { actions.append("splitUp") }
    func stopSelectedBrowser() { actions.append("stopSelectedBrowser") }
    func toggleCommandPalette() { actions.append("toggleCommandPalette") }
    func toggleLeftSidebar() { actions.append("toggleLeftSidebar") }
    func togglePaneZoom() { actions.append("togglePaneZoom") }
    func toggleSidebar() { actions.append("toggleSidebar") }
}

enum QjiaoWindowContent {
    static func main(manager: TerminalManager) -> NSView { NSView() }
    static func settings() -> NSView { NSView() }
}
