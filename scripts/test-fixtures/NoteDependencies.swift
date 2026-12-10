import AppKit
import Combine

@MainActor
enum ProjectConfigStore {
    static var root = FileManager.default.temporaryDirectory
    static func load(for id: UUID) {}
    static func projectDirectoryURL(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func noteFileURL(for id: UUID) -> URL { projectDirectoryURL(for: id).appendingPathComponent("note.txt") }
}
@MainActor
final class AppSettings: ObservableObject { static let shared = AppSettings() }
@MainActor
enum SidebarTypography {
    static let emptyInlineIconSize: CGFloat = 20
    static let bodySize: CGFloat = 13
    static let sectionSize: CGFloat = 11
}
@MainActor
enum Theme {
    final class Changes: ObservableObject {}
    struct Colors { let foreground: NSColor }
    static let changes = Changes()
    static let cursor = NSColor.controlAccentColor
    static func terminal(dark: Bool) -> Colors { Colors(foreground: dark ? .white : .black) }
}
