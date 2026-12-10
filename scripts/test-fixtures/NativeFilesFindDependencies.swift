import AppKit
import Combine

final class L10n: ObservableObject {
    static let shared = L10n()
    nonisolated static func t(_ string: String) -> String { string }
    nonisolated static func format(_ string: String, _ args: CVarArg...) -> String {
        String(format: string, arguments: args)
    }
}
enum Theme {
    static let cursor = NSColor.systemBlue
    static let accent = NSColor.systemBlue
    static let divider = NSColor.separatorColor
    static let secondaryForeground = NSColor.secondaryLabelColor
}
final class NativeMaterialFileIconView: NSImageView {
    func configure(fileName: String, isDirectory: Bool, isExpanded: Bool, isRoot: Bool, size: CGFloat, isDark: Bool) {
        image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
    }
}
