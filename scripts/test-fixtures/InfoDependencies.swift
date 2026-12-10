import AppKit
@MainActor
enum Theme {
    static let cursor = NSColor.controlAccentColor
    static let foreground = NSColor.labelColor
    static let secondaryForeground = NSColor.secondaryLabelColor
}
@MainActor
enum SidebarTypography {
    static var scale: CGFloat = 1
    static var bodySize: CGFloat { 13 * scale }
    static var secondarySize: CGFloat { 12.5 * scale }
    static var captionSize: CGFloat { 12 * scale }
    static var sectionSize: CGFloat { 11 * scale }
    static var rowMinHeight: CGFloat { max(22, 22 * scale) }
}
