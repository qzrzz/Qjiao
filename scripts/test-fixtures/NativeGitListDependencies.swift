import AppKit
import Combine

enum L10n { static func t(_ key: String) -> String { key } }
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
enum GitStatusModel {
    struct Entry: Equatable {
        let path: String
        var staged: Character = "."
        var unstaged: Character = "M"
        var origPath: String? = nil
        var isUntracked: Bool { staged == "?" }
        var isWorktreeCopy: Bool { unstaged == "C" && origPath != nil }
        var isWorktreeRename: Bool { unstaged == "R" && origPath != nil }
        var fileName: String { (path as NSString).lastPathComponent }
        var directory: String { (path as NSString).deletingLastPathComponent }
        var isDirectoryEntry: Bool { path.hasSuffix("/") }
    }
    struct RecentCommit: Equatable {
        struct FileChange: Equatable {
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
}
