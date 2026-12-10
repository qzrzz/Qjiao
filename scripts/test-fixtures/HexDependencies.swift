import AppKit
import Combine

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
    var isAutoSaveEnabled: Bool { fileAutoSave != .off }
    func setAutoSaveEnabled(_ enabled: Bool) { fileAutoSave = enabled ? .afterDelay : .off; objectWillChange.send() }
}
@MainActor
enum Theme {
    final class Changes: ObservableObject {}
    static let changes = Changes()
    static let cursor = NSColor.controlAccentColor
    static let foreground = NSColor.labelColor
    static let background = NSColor.textBackgroundColor
    static func editorTerminal(_ name: String, dark: Bool) -> (colors: (foreground: NSColor, background: NSColor, cursor: NSColor), isDark: Bool) {
        ((.labelColor, .textBackgroundColor, .controlAccentColor), dark)
    }
}
enum SyntaxHighlighting { static func precompile(for path: String) {} }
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
}
