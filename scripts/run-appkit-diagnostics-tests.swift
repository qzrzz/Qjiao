// 使用实际 AppKit 控件验证迁移后的窗口，报告读写全部隔离到临时目录。
import AppKit
import Foundation

@main
struct AppKitDiagnosticsTests {
    @MainActor
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("qjiao-diagnostics-test-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        setenv("QJIAO_DIAGNOSTICS_DIRECTORY", directory.path, 1)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = NSApplication.shared
        L10n.shared.setLanguage(.english)

        let model = DiagnosticsViewModel()
        await model.reload()
        precondition(model.reports.isEmpty)
        precondition(model.snapshot != nil)

        let firstPath = directory.appendingPathComponent("runtime-first.json")
        let second = directory.appendingPathComponent("runtime-second.json")
        try "{\"first\":true}".write(to: firstPath, atomically: true, encoding: .utf8)
        try "{\"second\":true}".write(to: second, atomically: true, encoding: .utf8)
        await model.reload()
        precondition(model.reports.count == 2)
        // 选择源自数据源的 URL，避免 /var 与 /private/var 的符号链接身份差异。
        let first = model.reports.first { $0.url.lastPathComponent == "runtime-first.json" }!.url
        model.select(.report(first))
        await model.reload()
        precondition(model.selection == .report(first))
        precondition(model.reportText == "{\"first\":true}")

        // 插入新报告时按 URL 保持选择，删除选中报告时回到实时视图。
        let third = directory.appendingPathComponent("runtime-third.json")
        try "{}".write(to: third, atomically: true, encoding: .utf8)
        await model.reload()
        precondition(model.selection == .report(first))
        try FileManager.default.removeItem(at: first)
        await model.reload()
        precondition(model.selection == .live)
        precondition(model.reportText.isEmpty && model.reportError == nil)

        model.select(.report(first))
        try await Task.sleep(for: .milliseconds(100))
        precondition(model.reportError != nil)
        model.select(.live)
        precondition(model.reportError == nil)

        let windowController = DiagnosticsWindowController.shared
        windowController.present()
        try await Task.sleep(for: .milliseconds(200))
        guard let window = windowController.window,
              let controller = window.contentViewController as? DiagnosticsViewController else {
            fatalError("Missing native diagnostics window")
        }
        window.contentView?.layoutSubtreeIfNeeded()
        let descendants = descendants(of: controller.view)
        // AppKit 自身的按钮和玻璃内部使用 _NSCoreHostingView；这里只禁止应用嵌入 SwiftUI。
        precondition(!descendants.contains { String(reflecting: type(of: $0)).hasPrefix("SwiftUI.") })
        precondition(descendants.contains { $0 is NSGlassEffectView })
        precondition(descendants.filter { $0 is NSTableView }.count == 2)
        precondition(descendants.contains { ($0 as? NSButton)?.title == L10n.t("Generate Report") })
        precondition(descendants.filter { $0 is NSTableView }.allSatisfy { !$0.hasAmbiguousLayout })

        L10n.shared.setLanguage(.chineseSimplified)
        try await Task.sleep(for: .milliseconds(100))
        precondition(window.title == L10n.t("Diagnostics"))
        precondition(descendants.contains { ($0 as? NSButton)?.title == L10n.t("Generate Report") })

        precondition(controller.isRefreshing)
        if let generate = descendants.compactMap({ $0 as? NSButton }).first(where: { $0.title == L10n.t("Generate Report") }) {
            generate.performClick(nil)
            try await Task.sleep(for: .milliseconds(800))
            precondition(descendants.compactMap { $0 as? NSTextView }.contains { $0.string.contains("schemaVersion") })
        } else {
            fatalError("Missing generate report action")
        }
        window.close()
        precondition(!controller.isRefreshing)
        windowController.present()
        precondition(windowController.window === window)
        precondition(controller.isRefreshing)
        window.close()
        print("PASS: native diagnostics, report selection/deletion/errors, localization, report generation, refresh lifecycle, window reuse")
    }

    @MainActor
    private static func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }
}
