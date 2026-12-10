import AppKit
import Combine

final class L10n: ObservableObject {
    static let shared = L10n()
    nonisolated static func t(_ key: String) -> String { key }
    nonisolated static func format(_ key: String, _ args: CVarArg...) -> String { String(format: key, arguments: args) }
}
enum Theme { static let cursor = NSColor.systemBlue }

nonisolated final class RuntimeDiagnostics: Sendable {
    static let shared = RuntimeDiagnostics()
    func begin(category: String, name: String, warningAfter: Double, metadata: [String: String]) -> UUID { UUID() }
    func end(_ token: UUID, outcome: String, metadata: [String: String]) {}
    func start() {}
}

// The fixture queries a real repository with the same lightweight Git probes as the app scanner.
nonisolated enum GitScanner {
    struct BranchSnapshot: Sendable {
        let headOID: String?
        let branch: String?
    }

    static func raw(_ arguments: [String], in root: String) -> SubprocessRunner.Result {
        SubprocessRunner.run(.init(executable: "/usr/bin/git", arguments: arguments, workingDirectory: root))
    }

    static func value(_ arguments: [String], in root: String) -> String? {
        let result = raw(arguments, in: root)
        guard result.exitCode == 0 else { return nil }
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    static func resolveRepositoryRoot(in root: String) -> String? {
        value(["rev-parse", "--show-toplevel"], in: root).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    }

    static func readBranchSnapshot(in root: String, includeUpstream: Bool) -> BranchSnapshot? {
        .init(headOID: value(["rev-parse", "HEAD"], in: root),
              branch: value(["symbolic-ref", "--short", "HEAD"], in: root) ?? "detached HEAD")
    }
}
