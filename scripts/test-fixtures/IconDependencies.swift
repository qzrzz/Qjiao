import AppKit
import Combine

/// 仅用于编译图标模块，不读取应用配置或启动任何进程。
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    static let configURL = URL(fileURLWithPath: "/tmp/qjiao-icon-typecheck/config.toml")
}
@MainActor
enum Theme {
    final class Changes: ObservableObject {}
    static let changes = Changes()
    static let cursor = NSColor.controlAccentColor
    static let foreground = NSColor.labelColor
    static let secondaryForeground = NSColor.secondaryLabelColor
}
