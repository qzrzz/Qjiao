import AppKit
import Combine

final class L10n: ObservableObject {
    enum Language: String { case english; var id: String { rawValue } }
    static let shared = L10n()
    let language: Language = .english
    static func t(_ key: String) -> String { key }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: key, arguments: arguments) }
}
final class ThemeSignal: ObservableObject {}
enum Theme {
    static let cursor = NSColor.systemBlue
    static let secondaryForeground = NSColor.secondaryLabelColor
    static let changes = ThemeSignal()
}
enum SidebarTypography {
    static var rowMinHeight: CGFloat = 22
    static let bodySize: CGFloat = 13
    static let captionSize: CGFloat = 12
    static let sectionSize: CGFloat = 11
    static let microSize: CGFloat = 10.5
}
class WindowDragNSView: NSView {}
final class NativeMaterialFileIconView: NSImageView {
    func configure(fileName: String, isDirectory: Bool, isExpanded: Bool, isRoot: Bool, size: CGFloat, isDark: Bool) {
        image = NSImage(systemSymbolName: isDirectory ? "folder" : "doc", accessibilityDescription: nil)
    }
}
final class GitStatusModel: ObservableObject {
    struct Entry: Equatable {
        let path: String
        var staged: Character = "."
        var unstaged: Character = "M"
        var origPath: String? = nil
        var repositoryRoot = ""
        var isUntracked: Bool { staged == "?" }
        var isWorktreeCopy: Bool { unstaged == "C" && origPath != nil }
        var isWorktreeRename: Bool { unstaged == "R" && origPath != nil }
        var fileName: String { (path as NSString).lastPathComponent }
        var directory: String { (path as NSString).deletingLastPathComponent }
        var isDirectoryEntry: Bool { path.hasSuffix("/") }
    }
    struct RecentCommit: Equatable, Sendable {
        struct FileChange: Equatable, Sendable {
            let status: Character
            let path: String
            var id: String { "\(status)/\(path)" }
            var fileName: String { (path as NSString).lastPathComponent }
            var directory: String { (path as NSString).deletingLastPathComponent }
        }
        let hash: String
        let shortHash: String
        let subject: String
        let author: String
        let relativeDate: String
        var references: [String]
        var files: [FileChange]
    }
    struct Operation {
        enum State { case running, succeeded, failed }
        var state: State = .succeeded
        var statusLabel = "Finished"
        var output = ""
        var isRunning: Bool { state == .running }
    }

    @Published var rootPath = ""
    @Published var repositoryIdentity = ""
    @Published var repoRoot = ""
    @Published var branch: String? = "main"
    @Published var headOID: String? = "head"
    @Published var isRepo = true
    @Published var changedEntries: [Entry] = []
    @Published var stagedEntries: [Entry] = []
    @Published var operation: Operation?
    var branches = ["main", "other"]
    var remotes: [String] = []
    var upstream: String?
    var ahead = 0
    var behind = 0
    var stashCount = 0
    var mergeEntries: [Entry] = []
    var recentCommits: [RecentCommit] = []
    var repositoryOperation: String?
    var statusError: String?
    var isBusy = false
    var isInteractionLocked = false
    var isLoadingMoreCommits = false
    var isRecovering = false
    var isResolvingInitialStatus = false
    var isSwitchingRoot = false
    var statusLimitHit = false
    var hasUpstream = false
    var hasMoreRecentCommits = false
    var canPullWithRebase = false
    var totalChangeCount: Int { stagedEntries.count + changedEntries.count + mergeEntries.count }
    var switchedBranches: [String] = []
    var commits: [(String, Bool)] = []
    var confirmedDiscards: [Entry] = []
    var rejectedDiscards = 0

    func absolutePath(for entry: Entry) -> String { (repoRoot as NSString).appendingPathComponent(entry.path) }
    func isCurrent(_ entry: Entry) -> Bool { entry.repositoryRoot == repoRoot }
    func commit(message: String, includeAll: Bool, amend: Bool, completion: (Bool) -> Void) {
        commits.append((message, includeAll))
        completion(true)
    }
    func commitSimple(message: String, checkedEntries: [Entry], uncheckedEntries: [Entry], amend: Bool, completion: (Bool) -> Void) {
        commits.append((message, false))
        completion(true)
    }
    func createBranch(named name: String, completion: (Bool) -> Void) { completion(true) }
    func switchBranch(to branch: String) { switchedBranches.append(branch) }
    func stageAll(completion: ((Bool) -> Void)? = nil) { completion?(true) }
    func unstageAll() {}
    func stage(_ entry: Entry) {}
    func unstage(_ entry: Entry) {}
    func discard(_ entry: Entry) { confirmedDiscards.append(entry) }
    func discardChanges(_ entries: [Entry]) { confirmedDiscards += entries }
    func cancelStaleDiscard() { rejectedDiscards += 1 }
    func dismissOperation() { operation = nil }
    func refresh() {}
    func forceRefresh() {}
    func ensureDetailsFresh() {}
    func loadMoreCommits() {}
    func publish(to remote: String) {}
    func pull() {}
    func pullRebase() {}
    func push() {}
    func syncChanges() {}
    func stash(includeUntracked: Bool) {}
    func stashPop() {}
    func sync(root: String) { rootPath = root }
    func fetch() {}
    func initializeRepository() {}
}
enum GitOperationMode { case traditional, simple }
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    var gitOperationMode: GitOperationMode = .traditional
    var displayShortDirPath = false
    var gitCommitMessageEmoji = false
    var sidebarFontSize = 13.0
    var aiWritingLanguage = "en"
}
final class Project {
    var customGitPath: String?
    var projectDirectory = ""
    var resolvedAIWritingLanguage = "en"
    func isValidCustomGitPath(_ path: String) -> Bool { path.hasPrefix(projectDirectory) }
    func gitRoot(followingSessionAt: String) -> String { projectDirectory }
}
final class TerminalSession {
    var currentDirectoryPath = ""
    func sendCommand(_ command: String) {}
}
enum LocalAI { static let isEnabled = false }
final class LocalAIGitCommitTaskStore: ObservableObject {
    struct State { var lastMessage: String?; var lastError: String?; var isRunning = false }
    static let shared = LocalAIGitCommitTaskStore()
    func state(for path: String) -> State { State() }
    func consumeMessage(_ path: String) -> String? { nil }
    func isRunning(_ path: String) -> Bool { false }
    func clearError(_ path: String) {}
    func cancel(_ path: String, clearError: Bool) {}
    func start(repoRoot: String, targetPaths: [String]?, language: String, useEmoji: Bool) {}
}
enum GitScanner { static let statusEntryLimit = 5_000 }
enum GitCommitEditor {
    static func isCurrent(repoRoot: String, branch: String?, headOID: String?) async -> Bool { false }
    static func amendIntoCommit(in repo: String, commitHash: String, isHead: Bool) async {}
    static func dropCommit(in repo: String, commitHash: String, isHead: Bool) async {}
}
enum NativeGitCommitEditView {
    struct Target { let repoRoot: String; let hash: String; let shortHash: String; let branch: String?; let headOID: String? }
    static func present(in window: NSWindow, target: Target, onSaved: () -> Void) {}
}
