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
    static let emptyInlineIconSize: CGFloat = 20
    static var scale: CGFloat = 1
    static var bodySize: CGFloat { 13 * scale }
    static var secondarySize: CGFloat { 12.5 * scale }
    static var captionSize: CGFloat { 12 * scale }
    static var sectionSize: CGFloat { 11 * scale }
    static var rowMinHeight: CGFloat { 22 * scale }
}
