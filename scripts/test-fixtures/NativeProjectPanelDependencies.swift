import AppKit
import Combine

enum PackageManagerCommand: String, CaseIterable {
    case auto, npm, pnpm, yarn, bun
    func resolveCommandPrefix(for directory: String?) -> String { "npm run" }
    func resolveDisplayName(for directory: String?) -> String { "npm" }
}
enum LocalAIExecutableLocator {
    static func findExecutable(name: String) -> String? { "/usr/bin/\(name)" }
}
enum ProjectIcon: Codable, Equatable {
    case sfSymbol(String), emoji(String), preset(ProjectPresetIcon), file(String)
}
enum ProjectPresetIcon: Codable, Equatable, Hashable {
    case material(String), bundled(String)
}
enum ProjectLaunchCommandType: String, Codable, CaseIterable, Identifiable {
    case terminal, application, finderFolder, web, agentCLI
    var id: String { rawValue }
    var title: String { rawValue }
    var systemImage: String { "terminal" }
}
enum ProjectLaunchSplit: String, Codable, CaseIterable, Identifiable {
    case none, left, right, top, bottom
    var id: String { rawValue }
    var title: String { rawValue }
}
struct ProjectLaunchCommand: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var type: ProjectLaunchCommandType = .terminal
    var title: String = ""
    var target: String = ""
    var content: String = ""
    var split: ProjectLaunchSplit = .none
    var displayTitle: String { title.isEmpty ? (content.isEmpty ? type.title : content) : title }
    static func resolveFolderURL(_ rawPath: String, projectDirectory: String) -> URL {
        URL(fileURLWithPath: projectDirectory, isDirectory: true)
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let configURL = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-test-config.toml")
    @Published var displayShortDirPath = true
    @Published var packageManagerCommand: PackageManagerCommand = .auto
}

enum Theme {
    static let changes = ObservableObjectPublisherWrapper()
    static let cursor = NSColor.systemBlue
    static let foreground = NSColor.labelColor
    static let secondaryForeground = NSColor.secondaryLabelColor
}
final class ObservableObjectPublisherWrapper: ObservableObject {}

enum SidebarTypography {
    static let bodySize: CGFloat = 13
    static let secondarySize: CGFloat = 12.5
    static let captionSize: CGFloat = 12
    static let sectionSize: CGFloat = 11
    static let rowMinHeight: CGFloat = 22
}

final class WindowDragNSView: NSView {}

final class NativeProjectIconPreview: NSView {
    func configure(_ icon: ProjectIcon?, size: CGFloat, tint: NSColor) {}
}
enum NativeProjectIconPicker {
    static var presentedFor: UUID?
    static func present(for project: Project, in window: NSWindow) { presentedFor = project.id }
}

struct TerminalAppIconSource { let name: String }
final class NativeTerminalAppIconView: NSImageView {
    func configure(source: TerminalAppIconSource, size: CGFloat, isSelected: Bool, isDark: Bool) {}
    static func presentation(source: TerminalAppIconSource, size: CGFloat, isDark: Bool) -> (image: NSImage?, isMask: Bool) { (nil, true) }
}
enum TerminalAppIconCatalog {
    static let shared = Catalog()
    final class Catalog {
        func source(forProcessNames names: [String]) -> TerminalAppIconSource? { nil }
        func source(forProcessName name: String) -> TerminalAppIconSource? { nil }
        func isTemplate(_ source: TerminalAppIconSource) -> Bool { true }
    }
}

enum MaterialFileIconCatalog {
    static let shared = Catalog()
    final class Catalog {
        func image(fileName: String, isDirectory: Bool, isExpanded: Bool = false, isRoot: Bool = false, prefersLight: Bool, pointSize: CGFloat) -> NSImage? { nil }
    }
}

struct CodeEditor: Identifiable {
    let id: String
    let displayName: String
    let bundleId: String
    let symbolName: String
    func iconImage(size: CGFloat, prefersLight: Bool = true) -> NSImage? { nil }
}
final class CodeEditorRegistry: ObservableObject {
    static let shared = CodeEditorRegistry()
    @Published var installedEditors: [CodeEditor] = [
        .init(id: "vscode", displayName: "VS Code", bundleId: "com.microsoft.VSCode", symbolName: "chevron.left.forwardslash.chevron.right"),
        .init(id: "zed", displayName: "Zed", bundleId: "dev.zed.Zed", symbolName: "bolt")
    ]
    @Published var preferredBundleId = "com.microsoft.VSCode"
    var preferredEditor: CodeEditor? { installedEditors.first { $0.bundleId == preferredBundleId } ?? installedEditors.first }
    var opened: [(String, String)] = []
    func open(path: String, with editor: CodeEditor) { opened.append((path, editor.id)) }
}

struct AITool: Identifiable {
    enum Kind { case desktop, cli }
    let id: String
    let displayName: String
    let bundleId: String?
    let cliCommand: String?
    let symbolName: String
    let kind: Kind
    func iconImage(size: CGFloat, prefersLight: Bool = true) -> NSImage? { nil }
}
final class AIToolRegistry: ObservableObject {
    static let shared = AIToolRegistry()
    @Published var installedTools: [AITool] = [
        .init(id: "cursor", displayName: "Cursor", bundleId: "com.todesktop.230313mzl4w4u92", cliCommand: nil, symbolName: "sparkles", kind: .desktop),
        .init(id: "claude", displayName: "Claude Code", bundleId: nil, cliCommand: "claude", symbolName: "terminal", kind: .cli)
    ]
    @Published var preferredToolId = "cursor"
    var preferredTool: AITool? { installedTools.first { $0.id == preferredToolId } ?? installedTools.first }
    var opened: [(String, String)] = []
    func open(path: String, with tool: AITool, terminalManager: TerminalManager? = nil) { opened.append((path, tool.id)) }
}

final class Project: ObservableObject, Identifiable {
    let id: UUID
    @Published var customName: String?
    @Published var useAutoTitle = false
    @Published var description: String?
    @Published var icon: ProjectIcon?
    @Published var launchCommands: [ProjectLaunchCommand] = []
    var name: String { customName ?? "TestProject" }
    var newSessionDirectories: [String] = []

    init(id: UUID = UUID(), name: String? = "TestProject") {
        self.id = id
        self.customName = name
    }
    func newSession(directory: String) { newSessionDirectories.append(directory) }
    func addLaunchCommand(_ cmd: ProjectLaunchCommand) { launchCommands.append(cmd) }
    func updateLaunchCommand(_ cmd: ProjectLaunchCommand) {
        if let idx = launchCommands.firstIndex(where: { $0.id == cmd.id }) { launchCommands[idx] = cmd }
    }
    func removeLaunchCommands(at offsets: IndexSet) {
        for idx in offsets.sorted(by: >) { launchCommands.remove(at: idx) }
    }
    func moveLaunchCommand(id: UUID, before targetID: UUID) {
        guard let from = launchCommands.firstIndex(where: { $0.id == id }),
              let to = launchCommands.firstIndex(where: { $0.id == targetID }),
              from != to else { return }
        let moved = launchCommands.remove(at: from)
        let insertIndex = from < to ? to - 1 : to
        launchCommands.insert(moved, at: insertIndex)
    }
}

struct SidebarScriptCatalog {
    let packageInfo: SidebarProbe.PackageInfo?
    let packageScripts: [SidebarProbe.PackageScript]
    let gradleScripts: [UniversalProjectScript]
    let justScripts: [UniversalProjectScript]
    let cargoScripts: [UniversalProjectScript]
    let cmakeScripts: [UniversalProjectScript]
    let makefileScripts: [UniversalProjectScript]
}

final class SessionInfoModel {
    var cwdPath = ""
    var packageScripts: [SidebarProbe.PackageScript] = []
    var gradleScripts: [UniversalProjectScript] = []
    var justScripts: [UniversalProjectScript] = []
    var cargoScripts: [UniversalProjectScript] = []
    var cmakeScripts: [UniversalProjectScript] = []
    var makefileScripts: [UniversalProjectScript] = []
}

final class ProjectPanelModel: ObservableObject {
    typealias PackageScript = SidebarProbe.PackageScript
    typealias PackageInfo = SidebarProbe.PackageInfo
    typealias ProcessItem = SidebarProbe.ProcessItem
    typealias PortItem = SidebarProbe.PortItem

    @Published var rootPath = ""
    @Published var packageInfo: PackageInfo?
    @Published var packageScripts: [PackageScript] = []
    @Published var gradleScripts: [UniversalProjectScript] = []
    @Published var justScripts: [UniversalProjectScript] = []
    @Published var cargoScripts: [UniversalProjectScript] = []
    @Published var cmakeScripts: [UniversalProjectScript] = []
    @Published var makefileScripts: [UniversalProjectScript] = []
    @Published var processes: [ProcessItem] = []
    @Published var ports: [PortItem] = []
    @Published var sessionShellCount = 2
    @Published var isRefreshing = false

    var refreshCount = 0
    var killedPIDs: [(pid_t, Bool)] = []
    func refresh() { refreshCount += 1 }
    func kill(_ pid: pid_t, force: Bool) { killedPIDs.append((pid, force)) }
}

final class TerminalManager: ObservableObject {
    typealias PackageScriptRunMode = UniversalScriptRunMode
    @Published var selectedProjectID: UUID?
    @Published var selectedProject: Project?
    @Published var packageScriptRecords: [String: UniversalScriptExecutionRecord] = [:]

    var launchedCommands: [ProjectLaunchCommand] = []
    var ranAllCount = 0
    var ranScripts: [(String, UniversalScriptRunMode)] = []
    var stoppedScripts: [String] = []
    var rawCommands: [(String, String)] = []
    var openedFiles: [String] = []

    func runLaunchCommand(_ command: ProjectLaunchCommand) { launchedCommands.append(command) }
    func runAllLaunchCommands() { ranAllCount += 1 }
    func runPackageScript(_ name: String, mode: PackageScriptRunMode = .normal, directory: String? = nil) { ranScripts.append((name, mode)) }
    func restartPackageScript(_ name: String, mode: PackageScriptRunMode = .normal, directory: String? = nil) { ranScripts.append((name, mode)) }
    func runProjectScript(_ script: UniversalProjectScript, mode: UniversalScriptRunMode = .normal) { ranScripts.append((script.name, mode)) }
    func stopProjectScript(_ script: UniversalProjectScript, fallbackDirectory: String? = nil) { stoppedScripts.append(script.name) }
    func runRawCommand(_ command: String, title: String, directory: String) { rawCommands.append((command, directory)) }
    func openFile(_ path: String) { openedFiles.append(path) }
}
