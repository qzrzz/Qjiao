import AppKit
import Combine

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    @Published var showPaneHeaders = true
    @Published var terminalBackgroundOpacity = 1.0
    @Published var fontFamily = "Menlo"
    @Published var fontSize: CGFloat = 13
}

enum TerminalFont {
    static let bundledFamily = "JetBrains Mono"
}

enum Theme {
    final class Changes: ObservableObject {}
    static let changes = Changes()
    static let background = NSColor.windowBackgroundColor
    static let cursor = NSColor.controlAccentColor
    static let divider = NSColor.separatorColor
}

nonisolated enum GitStatusModel {
    static func runGit(_ args: [String], in root: String) -> (status: Int32, stdout: String) {
        let result = SubprocessRunner.run(.init(executable: "/usr/bin/git", arguments: args, workingDirectory: root, timeout: 10))
        return (result.exitCode, String(decoding: result.stdout, as: UTF8.self))
    }
}
