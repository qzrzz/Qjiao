import AppKit
import Combine

enum ProjectPresetIcon: Hashable { case material(String), bundled(String) }
enum ProjectIcon: Equatable { case sfSymbol(String), emoji(String), preset(ProjectPresetIcon), file(String) }
final class Project {
    let id = UUID()
    let name = "Icon test project"
    @Published var icon: ProjectIcon? { didSet { ProjectIconThumbnailCache.clearCache() } }
    init(icon: ProjectIcon? = nil) { self.icon = icon }
}
final class L10n {
    static let shared = L10n()
    @Published var language = "en"
    nonisolated static func t(_ key: String) -> String { key }
    nonisolated static func format(_ key: String, _ args: CVarArg...) -> String { String(format: key, arguments: args) }
}
enum Theme { static let cursor = NSColor.systemBlue }
enum LocalAI { static let isEnabled = true }
struct LocalAIIconTaskState: Equatable {
    var isRunning = false
    var lastError: String?
    var providerLabel: String?
}
final class LocalAIIconTaskStore {
    static let shared = LocalAIIconTaskStore()
    @Published var states: [UUID: LocalAIIconTaskState] = [:]
    func state(for id: UUID) -> LocalAIIconTaskState { states[id] ?? .init() }
    func isRunning(_ id: UUID) -> Bool { state(for: id).isRunning }
    func clearError(_ id: UUID) { states[id]?.lastError = nil }
    func start(for project: Project) { states[project.id] = .init(isRunning: true, providerLabel: "Test") }
    func cancel(_ id: UUID) { states[id] = .init() }
}
enum TerminalAppIconSource {
    case imageFile(path: String, darkPath: String?), material(String)
}
final class TerminalAppIconCatalog {
    static let shared = TerminalAppIconCatalog()
    let bundledFileLabels: [String: String] = [:]
    func bundledIconFileNames() -> [String] { (0..<1_200).map { "icon-\($0)" } }
    func bundledIconSource(named name: String) -> TerminalAppIconSource? { nil }
    func isBundledFileTemplate(_ name: String) -> Bool { false }
}
final class MaterialFileIconCatalog {
    static let shared = MaterialFileIconCatalog()
    let allIconNames = ["website", "typescript"]
    func fileURL(forIconName name: String) -> URL? { nil }
    nonisolated static func loadSizedImage(at url: URL, pointSize: CGFloat) -> NSImage? { NSImage(contentsOf: url) }
}
enum ProjectConfigStore {
    static let projectsRootURL = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-icon-store-test-\(UUID().uuidString)")
    static let legacyIconsDirectoryURL = projectsRootURL.appendingPathComponent("legacy")
    static func projectDirectoryURL(for id: UUID) -> URL { projectsRootURL.appendingPathComponent(id.uuidString) }
}
enum ImageResizeMode { case none, percent(Double), exact(Int?, Int?, Bool), maxEdge(Int) }
enum ImageBuildError: Error { case invalidResize, cannotLoadImage(String), encodeFailed(String) }
