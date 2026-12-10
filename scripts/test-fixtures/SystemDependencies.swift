import AppKit
import Combine
@MainActor
final class AppSettings: ObservableObject { static let shared = AppSettings() }
@MainActor
enum Theme {
    final class Changes: ObservableObject {}
    static let changes = Changes()
    static let cursor = NSColor.controlAccentColor
}
@MainActor
enum SidebarTypography {
    static var scale: CGFloat = 1
    static var sectionSize: CGFloat { 11 * scale }
    static var microSize: CGFloat { 10.5 * scale }
}
