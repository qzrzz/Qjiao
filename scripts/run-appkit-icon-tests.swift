import AppKit

/// 原生图标的实际资源 / 缓存 / 明暗与剪影渲染回归。
@main
struct AppKitIconTests {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-icons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func svg(_ name: String, fill: String) throws -> URL {
            let url = directory.appendingPathComponent(name)
            let data = "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16'><rect x='4' y='4' width='8' height='8' fill='\(fill)'/></svg>"
            try data.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let light = try svg("light.svg", fill: "#000000")
        let dark = try svg("dark.svg", fill: "currentColor")
        let white = try svg("white.svg", fill: "#FFFFFF")
        let source = TerminalAppIconSource.imageFile(path: light.path, darkPath: dark.path)
        let icon = NativeTerminalAppIconView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        icon.configure(source: source, size: 16, isSelected: false, isDark: false)
        precondition(icon.image != nil && icon.image!.isTemplate == false && abs(icon.alphaValue - 0.72) < 0.001)
        let cached = icon.image
        icon.configure(source: source, size: 16, isSelected: false, isDark: false)
        precondition(icon.image === cached)
        icon.configure(source: source, size: 16, isSelected: true, isDark: true)
        precondition(icon.image!.isTemplate && icon.alphaValue == 1 && icon.contentTintColor == Theme.cursor)
        let whiteSource = TerminalAppIconSource.imageFile(path: white.path, darkPath: nil)
        let original = TerminalAppIconCatalog.shared.image(for: whiteSource, pointSize: 16, prefersLight: true)!
        precondition(!original.isTemplate)
        icon.configure(source: whiteSource, size: 16, isSelected: false, isDark: false)
        precondition(icon.image!.isTemplate && icon.alphaValue == 1)
        precondition(!original.isTemplate, "A silhouette must not change the cached original")
        icon.configure(source: .imageFile(path: directory.appendingPathComponent("missing.svg").path, darkPath: nil), size: 16, isSelected: true, isDark: false)
        precondition(icon.image != nil && icon.alphaValue == 1)
        let file = NativeMaterialFileIconView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        file.configure(fileName: "unknown.qjiao-test", isDirectory: false, isExpanded: false, isRoot: false, size: 16, isDark: false)
        precondition(file.image != nil)
        file.configure(fileName: "folder", isDirectory: true, isExpanded: true, isRoot: false, size: 16, isDark: true)
        precondition(file.image != nil)
        print("PASS: native icon identity/cache, dark resource selection, template tint, low-contrast silhouette without mutating original and missing-file fallbacks")
    }
}
