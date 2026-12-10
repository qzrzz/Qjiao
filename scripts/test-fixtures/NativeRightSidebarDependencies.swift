import AppKit
import Combine

enum RightPanel: String { case start, project, info, files, cwd, git }
final class TestSignal: ObservableObject {}
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    @Published var windowBackgroundOpacity: CGFloat = 1
    let visualEffectAlpha: CGFloat = 1
    let visualEffectState = ""
    let resolvedVisualEffectState: NSVisualEffectView.State? = nil
    let resolvedVisualEffectMaterial: NSVisualEffectView.Material = .sidebar
    let resolvedVisualEffectBlendingMode: NSVisualEffectView.BlendingMode = .behindWindow
}
enum Theme {
    static let changes = TestSignal()
    static let sidebar = NSColor.windowBackgroundColor
    static let cursor = NSColor.systemBlue
    static let foreground = NSColor.labelColor
    static let secondaryForeground = NSColor.secondaryLabelColor
    static let divider = NSColor.separatorColor
}
enum SidebarTypography { static let secondarySize: CGFloat = 12 }
enum L10n {
    static let shared = TestSignal()
    static func t(_ key: String) -> String { key }
}
class WindowDragNSView: NSView {}
final class TerminalSession {
    let id = UUID()
    var workingDirectory: String? = "/a"
    var currentDirectoryPath: String { workingDirectory ?? "" }
    var foregroundDirectoryPath: String?
    let shellName = "zsh"
    let shellPid: pid_t? = 1000
    var commandCompletionSequence: UInt64 = 0
}
final class Project {
    let id = UUID()
    let session = TerminalSession()
    var projectDirectory = "/a"
    var sessions: [TerminalSession] { [session] }
    func gitRoot(followingSessionAt: String, foregroundAt: String?) -> String { projectDirectory }
    func panelRoot(followingSessionAt: String, foregroundAt: String?) -> (root: String, other: Bool) { (projectDirectory, false) }
}
final class TerminalManager: ObservableObject {
    enum PackageScriptRunMode { case normal }
    @Published var isPanelVisible = true
    @Published var panelTab: RightPanel = .files
    @Published var selectedProject: Project? = Project()
    var selectedSession: TerminalSession? { selectedProject?.session }
    func openFile(_ path: String) {}
    func openFileToSide(_ path: String) {}
    func openDiff(repoRoot: String, path: String, staged: Bool, untracked: Bool, origPath: String?) {}
    func openCommitDiff(repoRoot: String, path: String, commitHash: String, parentHash: String?, status: Character, origPath: String?) {}
    func runPackageScript(_ name: String, mode: PackageScriptRunMode, directory: String?) {}
    func updatePackageScriptPorts(with ports: [Int], shellPids: [pid_t]) {}
}
final class FileTreeModel {
    static var roots: [String] = []
    func sync(root: String) { Self.roots.append(root) }
}
final class FilesFindModel {}
final class GitStatusModel: ObservableObject {
    struct Entry {
        let path: String
        let isUntracked: Bool
        let origPath: String?
    }
    struct RecentCommit {
        struct FileChange { let path: String; let status: Character; let originalPath: String? }
        let hash: String
        let parentHash: String?
    }
    static var enabledFlags: [Bool] = []
    static var detailFlags: [Bool] = []
    @Published var isRepo = true
    @Published var totalChangeCount = 4
    var repoRoot = "/a"
    func setAutoRefreshEnabled(_ enabled: Bool) { Self.enabledFlags.append(enabled) }
    func setAppActive(_ active: Bool) {}
    func sync(root: String, refreshIfSameRoot: Bool, includeDetails: Bool) { Self.detailFlags.append(includeDetails) }
}
final class NativeGitPanelView: NSView {
    private(set) weak var project: Project?
    init(model: GitStatusModel, project: Project?, session: TerminalSession?,
         openFile: @escaping (String) -> Void, openToSide: @escaping (String) -> Void,
         openDiff: @escaping (GitStatusModel.Entry, Bool) -> Void,
         openCommitDiff: @escaping (GitStatusModel.RecentCommit, GitStatusModel.RecentCommit.FileChange) -> Void) {
        self.project = project
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setContext(project: Project?, session: TerminalSession?) { self.project = project }
}
final class ProjectPanelModel: ObservableObject {
    @Published var ports: [Int] = []
    var rootPath = ""
    func setFileMonitoringActive(_ active: Bool) {}
    func sync(root: String, shellPids: [pid_t], reloadScripts: Bool) { rootPath = root }
}
final class SessionInfoModel: ObservableObject {
    static var cwdValues: [String] = []
    @Published var ports: [Int] = []
    var cwdPath = ""
    func setFileMonitoringActive(_ active: Bool) {}
    func sync(cwd: String, shellName: String, shellPid: pid_t?, reloadScripts: Bool) {
        cwdPath = cwd
        Self.cwdValues.append(cwd)
    }
}
final class SystemInfoModel { func setActive(_ active: Bool) {} }
final class NoteModel {
    static var projectBindings: [UUID?] = []
    static var flushCount = 0
    func bind(to id: UUID?) { Self.projectBindings.append(id) }
    func flush() { Self.flushCount += 1 }
}
final class AgentWatcher {
    static let shared = AgentWatcher()
    func activate(manager: TerminalManager) {}
    func refresh(session: TerminalSession) {}
}
extension Notification.Name {
    static let qjiaoSidebarShellDidAttach = Self("shell-attached")
    static let qjiaoSidebarPortsDidProbe = Self("ports-probed")
}
final class SessionInfoPanelView: NSView {
    init(dragBackground: NSView) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
}
final class SessionInfoPanelBinding {
    struct Configuration {
        let model: SessionInfoModel
        let manager: TerminalManager
        let projectID: UUID
        let runPackageScript: (String, TerminalManager.PackageScriptRunMode) -> Void
        let openPackageJSON: () -> Void
    }
    static var stops = 0
    func bind(_ panel: Configuration, to view: SessionInfoPanelView) {}
    func stop() { Self.stops += 1 }
}
final class SystemPanelView: NSView {
    init(dragBackground: NSView) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    func stop() {}
}
final class SystemPanelBinding {
    func bind(_ model: SystemInfoModel, to view: SystemPanelView) {}
    func stop() {}
}
final class NoteEditorView: NSView {
    init(dragBackground: NSView) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    func configure(model: NoteModel, hasProject: Bool) {}
    func flushAndStop() { NoteModel.flushCount += 1 }
}
final class TasksCollectionView: NSView {
    init(dragBackground: NSView) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    func configure(sections: [Int], hasProject: Bool) {}
}
final class TasksPanelBinding {
    struct Configuration {
        let model: ProjectPanelModel
        let project: Project
        let manager: TerminalManager
        let runPackageScript: (String, TerminalManager.PackageScriptRunMode) -> Void
        let openPackageJSON: () -> Void
    }
    static var projectBindings: [UUID] = []
    func bind(view: TasksCollectionView, panel: Configuration) { Self.projectBindings.append(panel.project.id) }
    func stop() {}
}
final class NativeProjectPanelView: NSView {
    private(set) weak var project: Project?
    init(model: ProjectPanelModel, project: Project?, manager: TerminalManager) {
        self.project = project
        super.init(frame: .zero)
        identifier = .init("native-project-panel")
    }
    required init?(coder: NSCoder) { fatalError() }
    func setContext(project: Project?) { self.project = project }
}
final class NativeFileTreePanelView: NSView {
    static var refreshCount = 0
    init(manager: TerminalManager, model: FileTreeModel, findModel: FilesFindModel, git: GitStatusModel,
         onImageBuild: @escaping ([String]) -> Void) {
        super.init(frame: .zero)
        identifier = .init("native-files-panel")
    }
    required init?(coder: NSCoder) { fatalError() }
    func scheduleRefresh() { Self.refreshCount += 1 }
}
struct ImageBuildSession {
    static func fromFileTree(paths: [String]) -> Self { .init() }
}
enum NativeImageBuildView {
    static func makeSheet(session: ImageBuildSession) -> NSWindow { NSWindow() }
}
