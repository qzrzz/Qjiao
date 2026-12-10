import AppKit
import Combine

/// 仅隔离主题与 GitStatusModel 大型界面模型；Git 命令仍经生产子进程执行器运行。
@MainActor
enum Theme {
    final class Changes: ObservableObject {}
    static let changes = Changes()
    static let cursor = NSColor.controlAccentColor
    static let background = NSColor.windowBackgroundColor
}
nonisolated enum GitStatusModel {
    static func runGit(_ arguments: [String], in directory: String) -> (status: Int32, stdout: String) {
        let result = SubprocessRunner.run(.init(executable: "/usr/bin/git", arguments: ["-c", "core.fsmonitor=false"] + arguments, workingDirectory: directory, environment: ["LC_ALL": "C"], timeout: 10))
        return (result.exitCode, String(decoding: result.stdout, as: UTF8.self))
    }
}
