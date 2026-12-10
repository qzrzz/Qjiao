import AppKit
import Combine

/// 独立窗口测试提供模型数据与终端占位，生产布局、视图和切换逻辑不替换。
final class TerminalManager {
    #if NATIVE_HEADER_TEST
    @Published var selectedProjectID: UUID?
    @Published var isPanelVisible = false
    @Published var isLeftSidebarVisible = true
    var isPaneZoomed = false
    func toggleSidebar() { isPanelVisible.toggle() }
    func toggleLeftSidebar() { isLeftSidebarVisible.toggle() }
    func togglePaneZoom() { isPaneZoomed.toggle() }
    #endif
    var selectedProject: Project?
    func isRightSidebarCommandRunning(sessionID: UUID) -> Bool { false }
}

final class Project: ObservableObject {
    @Published var tabs: [PaneTab]
    #if NATIVE_HEADER_TEST
    @Published var selectedTabID: UUID?
    @Published var chromeSelectedTabID: UUID?
    var selectedTab: PaneTab? { tabs.first { $0.id == selectedTabID } }
    let projectDirectory = "/tmp"
    var hasFiles: Bool { tabs.contains { $0.focusedContent?.isFile == true } }
    var hasDiffs: Bool { tabs.contains { $0.focusedContent?.isDiff == true } }
    var hasEmptyTabs: Bool { true }
    var merges: [(UUID, PaneDropEdge, UUID)] = []
    func newSession() { tabs.append(PaneTab(content: .session(TerminalSession(initialized: false)))) }
    func close(_ tab: PaneTab) { tabs.removeAll { $0.id == tab.id } }
    func closeOthers(_ tab: PaneTab) { tabs = [tab] }
    func closeToRight(of tab: PaneTab) {}
    func closeFiles() {}
    func closeDiffs() {}
    func closeEmptyTabs() {}
    func closeAll() { tabs = [] }
    func moveTab(_ id: UUID, to target: UUID) {
        var copy = tabs
        let source = copy.firstIndex { $0.id == id }!
        let destination = copy.firstIndex { $0.id == target }!
        copy.insert(copy.remove(at: source), at: destination)
        tabs = copy
    }
    func mergeTab(_ id: UUID, toward edge: PaneDropEdge, of paneID: UUID) { merges.append((id, edge, paneID)) }
    #else
    var selectedTabID: UUID?
    #endif
    var tabsByRecency: [PaneTab] { Array(tabs.reversed()) }
    init(tabs: [PaneTab]) { self.tabs = tabs; selectedTabID = tabs.first?.id }
    func selectTab(_ id: UUID, paintChrome: Bool = true) {
        #if NATIVE_HEADER_TEST
        chromeSelectedTabID = id
        #endif
        selectedTabID = id
    }
}

final class AppSettings {
    static let shared = AppSettings()
    var tabSwitcherSortByRecency = false
    #if NATIVE_HEADER_TEST
    @Published var tabsLayoutMode = TabsLayoutMode.elastic
    var zshIdleTitleStyle = ZshIdleTitleStyle.command
    #endif
}

final class TerminalSession: ObservableObject {
    nonisolated let id = UUID()
    @Published var title = "Terminal"
    #if NATIVE_HEADER_TEST
    struct TabListDetails: Sendable { let directory: String; let memoryLabel: String }
    var shellPid: pid_t? { nil }
    var tabListFallbackDirectory: String { "/tmp" }
    nonisolated static func loadTabListDetails(shellPid: pid_t?, fallbackDirectory: String) -> TabListDetails {
        TabListDetails(directory: fallbackDirectory, memoryLabel: "—")
    }
    func runningDurationLabel(at date: Date) -> String { "00:00" }
    #endif
    var currentDirectoryPath = "/tmp"
    var appearsUnused = false
    var foregroundAppIcon: TerminalAppIconSource?
    var isTaskRunning = false
    var taskHasError = false
    var isInitialized: Bool
    private(set) var previewReads = 0

    init(initialized: Bool) { isInitialized = initialized }
    var terminalView: NSView {
        precondition(isInitialized, "A dormant terminal was accessed")
        previewReads += 1
        return NSView()
    }
}

enum TerminalHistorySerializer {
    static func previewText(from view: NSView, maxLines: Int, maxColumns: Int) -> String? { "$ git status\nReady" }
}

enum TerminalAppIconSource { case example }

final class NativeTerminalAppIconView: NSImageView {
    func configure(source: TerminalAppIconSource, size: CGFloat, isSelected: Bool, isDark: Bool) {}
}

final class NativeMaterialFileIconView: NSImageView {
    func configure(fileName: String, isDirectory: Bool, isExpanded: Bool, isRoot: Bool, size: CGFloat, isDark: Bool) {
        image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
    }
}

final class AgentWatcher {
    enum Status { case working, blocked }
    struct Snapshot { let status: Status }
    static let shared = AgentWatcher()
    func snapshot(for id: UUID) -> Snapshot? { nil }
    func isUnread(sessionID: UUID) -> Bool { false }
}

final class BrowserTab: ObservableObject {
    nonisolated let id = UUID()
    @Published var title = "Page"
    var urlString = "https://example.test"
    var isBlank = false
    var isLoading = false
    var favicon: NSImage?
    #if NATIVE_HEADER_TEST
    var shareURL: URL? { URL(string: urlString) }
    func openInDefaultBrowser() {}
    func copyAddress() {}
    #endif
}

final class FileTab {
    enum Content { case text, image(NSImage), hex, unavailable(String) }
    struct EditorState { var selectionLocation = 0 }
    nonisolated let id = UUID()
    let name: String
    var path: String { "/tmp/" + name }
    var isDirty = false
    var saveError: String?
    var content = Content.text
    var editorState = EditorState()
    var text = "let answer = 42\n" + String(repeating: "return answer\n", count: 20)
    var hexData = Data([24, 64])
    init(_ name: String) { self.name = name }
    func save() {}
    static func asciiPreviewCharacter(for value: UInt8) -> String { "." }
}

final class DiffTab {
    struct Web { var oldContent = "before"; var newContent = "after" }
    nonisolated let id = UUID()
    let name = "Diff.swift"
    let title = "Diff"
    var isDirty = false
    var saveError: String?
    var web = Web()
    func save() {}
}

enum Theme {
    static let background = NSColor.textBackgroundColor
    #if NATIVE_HEADER_TEST
    final class Changes: ObservableObject {}
    static let changes = Changes()
    static let cursor = NSColor.controlAccentColor
    static let divider = NSColor.separatorColor
    static let secondaryForeground = NSColor.secondaryLabelColor
    static let foreground = NSColor.labelColor
    #endif
    static let accent = NSColor.controlAccentColor
    static func terminal(dark: Bool) -> (foreground: NSColor, background: NSColor) {
        (.textColor, .textBackgroundColor)
    }
}


#if NATIVE_HEADER_TEST
enum TabsLayoutMode { case wrap, elastic, scroll }
enum ZshIdleTitleStyle: CaseIterable {
    case command
    var displayName: String { "Command" }
}
enum SidebarTypography { static let bodyNSFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular) }
final class WindowDragNSView: NSView { var includeTabsLayoutMenu = false }
enum MacTooltipPresenter {
    enum Position { case top }
    static func hide(for anchor: NSView) {}
    static func scheduleShow(text: String, shortcut: String?, anchor: NSView, position: Position, delay: TimeInterval) {}
}
#endif
