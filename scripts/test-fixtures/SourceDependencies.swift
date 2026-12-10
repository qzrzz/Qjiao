import AppKit
import Combine
import STTextView

@MainActor
final class AppSettings: ObservableObject {
    enum AutoSave { case off, afterDelay, onFocusChange, onWindowChange }
    static let shared = AppSettings()
    var fileAutoSave = AutoSave.off
    var fileAutoSaveDelay = 1000
    var terminalBackgroundOpacity: Double = 1
    var editorThemeDark = ""
    var editorThemeLight = ""
    var showEditorStatusBar = true
    @Published var wrapLines = true
    var isAutoSaveEnabled: Bool { fileAutoSave != .off }
    func setAutoSaveEnabled(_ enabled: Bool) { fileAutoSave = enabled ? .afterDelay : .off; objectWillChange.send() }
}
@MainActor
enum Theme {
    static func hex(_ color: NSColor) -> String { "111111" }
    final class Changes: ObservableObject {}
    static let changes = Changes()
    static let cursor = NSColor.controlAccentColor
    static let accent = NSColor.controlAccentColor
    static let foreground = NSColor.labelColor
    static let background = NSColor.textBackgroundColor
    static func editorTerminal(_ name: String, dark: Bool) -> (colors: (foreground: NSColor, background: NSColor, cursor: NSColor), isDark: Bool) {
        ((.labelColor, .textBackgroundColor, .controlAccentColor), dark)
    }
}
enum SyntaxHighlighting {
    struct ThemeConfiguration { let theme: String; let key: String }
    static func precompile(for path: String) {}
    static func theme(themeName: String, dark: Bool) -> ThemeConfiguration { .init(theme: themeName, key: themeName) }
    static func plugin(for path: String, theme: String, onCoordinatorReady: @escaping (SyntaxHighlightCoordinator) -> Void) -> SourceTestPlugin? { nil }
}
final class SyntaxHighlightCoordinator {
    func refreshVisibleHighlighting() {}
    func update(theme: String) {}
}
struct SourceTestPlugin: STPlugin { func setUp(context: any Context) {} }
enum TerminalFont { static func current() -> NSFont { .monospacedSystemFont(ofSize: 13, weight: .regular) } }
@MainActor
final class ScriptRunner: ObservableObject {
    static let shared = ScriptRunner()
    @Published var running = false
    private(set) var runPaths: [String] = []
    private(set) var stoppedPaths: [String] = []
    func canRun(filePath: String) -> Bool { filePath.hasSuffix(".js") }
    func isRunning(filePath: String) -> Bool { running }
    func stop(filePath: String) { stoppedPaths.append(filePath); running = false }
    func runInSplitPane(filePath: String) throws { runPaths.append(filePath); running = true }
}
nonisolated enum LocalAIExecutableLocator {
    static func findExecutable(name: String) -> String? { nil }
    static func augmentedPATH(_ existing: String?) -> String { existing ?? "/usr/bin:/bin" }
}
enum PaneDropEdge { case left, right, top, bottom }
struct PaneContentActions {
    var onFocused: () -> Void = {}
    var onSplit: (PaneDropEdge) -> Void = { _ in }
    var onNewBrowserTab: (String?) -> Void = { _ in }
    var onNewBrowserPane: (String?) -> Void = { _ in }
    var onNewFileTab: (String) -> Void = { _ in }
    var onNewFilePane: (String) -> Void = { _ in }
    var onClose: (() -> Void)?
}
@MainActor
protocol PaneContentSurface: AnyObject {
    var surfaceView: NSView { get }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions)
    func setVisible(_ visible: Bool)
}
final class SplitMenuTarget: NSObject {
    var onSplit: ((PaneDropEdge) -> Void)?
    var onNewBrowserTab: ((String?) -> Void)?
    var onNewBrowserPane: ((String?) -> Void)?
    func menuItems() -> [NSMenuItem] { [] }
    func browserMenuItems() -> [NSMenuItem] { [] }
}
