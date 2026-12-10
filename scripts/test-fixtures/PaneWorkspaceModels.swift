// 只替代终端/文件后端；被测分屏树、几何、控件与鼠标逻辑均使用生产代码。
import AppKit
import Combine

@MainActor
final class TerminalSession: ObservableObject {
    nonisolated let id = UUID()
    @Published var title = "Terminal"
    #if NATIVE_MAIN_TEST
    @Published var isInitialized = true
    #endif
    var currentDirectoryPath = "/tmp"
    var appearsUnused = false
    let terminalView = NSView()
}
@MainActor
final class FileTab: ObservableObject {
    nonisolated let id = UUID()
    let name: String
    var isDirty = false
    var saveError: String?
    var editorView: NSView?
    init(_ name: String) { self.name = name }
    func save() {}
}
#if !WORKSPACE_BROWSER_TEST
@MainActor
final class BrowserTab: ObservableObject {
    nonisolated let id = UUID()
    @Published var title = "Browser"
    var urlString = "about:blank"
    var isBlank = true
    let webView = NSView()
}
#endif
#if !WORKSPACE_DIFF_TEST
@MainActor
final class DiffTab: ObservableObject {
    nonisolated let id = UUID()
    let name = "Diff"
    let title = "Diff"
    var isDirty = false
    var saveError: String?
    func save() {}
}
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    @Published var showPaneHeaders = true
    #if NATIVE_MAIN_TEST
    @Published var tabsLayoutMode = TabsLayoutMode.elastic
    @Published var windowBackgroundOpacity: Double = 1
    var visualEffectAlpha: Double = 1
    var visualEffectState = "followsApp"
    var resolvedVisualEffectState: NSVisualEffectView.State? { nil }
    var resolvedVisualEffectMaterial: NSVisualEffectView.Material { .underWindowBackground }
    var resolvedVisualEffectBlendingMode: NSVisualEffectView.BlendingMode { .behindWindow }
    #endif
}
@MainActor
enum Theme {
    final class Changes: ObservableObject {}
    static let changes = Changes()
    static let background = NSColor.windowBackgroundColor
    static let cursor = NSColor.controlAccentColor
    static let accent = NSColor.controlAccentColor
    #if NATIVE_MAIN_TEST
    static let divider = NSColor.separatorColor
    static let foreground = NSColor.labelColor
    static let secondaryForeground = NSColor.secondaryLabelColor
    #endif
}
#endif
