import AppKit
import Combine

enum RightPanel: String { case start, project, info, files, cwd, git }
enum FilePanelMode: String { case tree, search }
enum ScriptRunModifier: String { case none, time, inspect, inspectBrk, prof }

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    @Published var displayShortDirPath = true
    @Published var displayFileSize = true
    @Published var filesGitDecorations = false
    @Published var filesFontSize: Double = 13
    @Published var filesFontFamily = ""
    let resolvedVisualEffectMaterial: NSVisualEffectView.Material = .sidebar
    let resolvedVisualEffectBlendingMode: NSVisualEffectView.BlendingMode = .behindWindow
}

enum Theme {
    static let changes = ObservableObjectPublisherWrapper()
    static let cursor = NSColor.systemBlue
    static let accent = NSColor.systemBlue
    static let foreground = NSColor.labelColor
    static let secondaryForeground = NSColor.secondaryLabelColor
    static let sidebar = NSColor.windowBackgroundColor
    static let divider = NSColor.separatorColor
}

final class ObservableObjectPublisherWrapper: ObservableObject {}

enum SidebarTypography {
    static let titleSize: CGFloat = 14
    static let bodySize: CGFloat = 13
    static let secondarySize: CGFloat = 12.5
    static let captionSize: CGFloat = 12
    static let rowMinHeight: CGFloat = 22
}

enum FileTreeFont {
    static let bundledFamily = "Inter Variable"
    static let bundledFontName = "InterVariable"
    static var nativeBody: NSFont { .monospacedDigitSystemFont(ofSize: CGFloat(AppSettings.shared.filesFontSize), weight: .regular) }
    static var rowMinHeight: CGFloat { max(SidebarTypography.rowMinHeight, CGFloat(AppSettings.shared.filesFontSize) + 9) }
    static var iconSize: CGFloat { min(20, max(14, CGFloat(AppSettings.shared.filesFontSize) + 3)) }
}

final class WindowDragNSView: NSView {}
final class KeroTerminalView: NSView {}
final class FocusReportingTextView: NSTextView {}

final class NativeMaterialFileIconView: NSImageView {
    func configure(fileName: String, isDirectory: Bool, isExpanded: Bool, isRoot: Bool, size: CGFloat, isDark: Bool) {
        image = NSImage(systemSymbolName: isDirectory ? "folder.fill" : "doc", accessibilityDescription: nil)
    }
}

final class GitStatusModel: ObservableObject {
    enum FileDecoration: Equatable {
        case modified, added, untracked, deleted, renamed, copied, conflict, ignored
    }
    var refreshCount = 0
    func fileDecoration(for path: String, isDirectory: Bool) -> FileDecoration? { nil }
    func refresh(includeDetails: Bool) { refreshCount += 1 }
}

enum SidebarProbe {
    struct PackageScript { let name: String; let command: String }
    struct PackageFileState { let modificationDate: Date?; let size: UInt64? }
    static func packageFileState(directory: String) -> PackageFileState { .init(modificationDate: nil, size: nil) }
    static func loadPackageScripts(directory: String) -> [PackageScript] { [] }
}

enum ScriptRunner {
    static let shared = ScriptRunnerImpl()
    final class ScriptRunnerImpl {
        func canRun(filePath: String) -> Bool { false }
        func supportedModifiers(filePath: String) -> Set<ScriptRunModifier> { [] }
        func run(filePath: String, modifier: ScriptRunModifier, manager: TerminalManager) throws {}
    }
}

enum ImageBuild {
    static func supportsImageExtension(_ ext: String) -> Bool {
        ["png", "jpg", "jpeg", "webp"].contains(ext.lowercased())
    }
}

final class TerminalSession {
    var sentCommands: [String] = []
    func sendCommand(_ command: String) { sentCommands.append(command) }
}

final class FileTab {
    let path: String
    init(path: String) { self.path = path }
}

enum PaneContent {
    case file(FileTab)
}

final class Project {
    var focusedContent: PaneContent?
}

final class TerminalManager: ObservableObject {
    @Published var isPanelVisible = true
    @Published var panelTab: RightPanel = .files
    @Published var filePanelMode: FilePanelMode = .tree
    @Published var selectedProject: Project? = Project()
    @Published var selectedSession: TerminalSession? = TerminalSession()

    var openedFiles: [(String, Int, Int)] = []
    var openedSideFiles: [String] = []
    var renamedFiles: [(String, String)] = []
    var newSessionDirectories: [String] = []

    func openFile(_ path: String, line: Int = 1, column: Int = 0) { openedFiles.append((path, line, column)) }
    func openFileToSide(_ path: String) { openedSideFiles.append(path) }
    func openFileInHexEditor(_ path: String) {}
    func fileRenamed(from oldPath: String, to newPath: String) { renamedFiles.append((oldPath, newPath)) }
    func newSession(directory: String) { newSessionDirectories.append(directory) }
    func runPackageScript(_ name: String, directory: String) {}
}
