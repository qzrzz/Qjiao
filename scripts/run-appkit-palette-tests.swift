import AppKit
import Combine

@main
struct AppKitPaletteTests {
    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        L10n.shared.setLanguage(.english)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-palette-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "ignored/\n".write(to: directory.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("ignored"), withIntermediateDirectories: true)
        try "".write(to: directory.appendingPathComponent("ignored/PaletteSecret.swift"), atomically: true, encoding: .utf8)
        for index in 0..<80 {
            try "".write(to: directory.appendingPathComponent("Palette\(index).swift"), atomically: true, encoding: .utf8)
        }
        let gitInit = await Task.detached { GitStatusModel.runGit(["init", "-q"], in: directory.path) }.value
        precondition(gitInit.status == 0)
        var providerCalls = 0
        var events: [String] = []
        var openedPath: String?
        let model = CommandPaletteModel(commands: {
            providerCalls += 1
            return [
                PaletteCommand(id: "session", title: "New Session", systemImage: "terminal") { events.append("session") },
                PaletteCommand(id: "browser", title: "New Browser", systemImage: "globe") { events.append("browser") },
                PaletteCommand(id: "settings", title: "Settings", systemImage: "gear") { events.append("settings") },
            ]
        }, sessions: {
            [PaletteCommand(id: "running", title: "Running Terminal", systemImage: "terminal", section: .session) { events.append("running") }]
        }, root: { directory.path }, openFile: { openedPath = $0 })
        let panel = CommandPalettePanelView(model: model)
        panel.onDismiss = { events.append("dismiss") }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = panel
        panel.layoutSubtreeIfNeeded()
        let descendants = descendants(of: panel)
        precondition(!descendants.contains { String(reflecting: type(of: $0)).hasPrefix("SwiftUI.") })
        precondition(descendants.contains { $0 is NSGlassEffectView })
        let field = descendants.compactMap { $0 as? NSTextField }.first { $0.placeholderString != nil }!
        let editor = NSTextView()
        let callsBeforeNavigation = providerCalls
        for _ in 0..<20 { _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))) }
        precondition(providerCalls == callsBeforeNavigation, "Keyboard selection must not repeat fuzzy filtering")
        precondition(panel.selectedCommandID == "session")
        _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:)))
        precondition(panel.selectedCommandID == "running")

        field.stringValue = "New Browser"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        precondition(panel.selectedCommandID == "browser")
        _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(events == ["dismiss", "browser"], "Dismiss must precede running a selected command")
        events.removeAll()
        _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        precondition(model.query.isEmpty && field.stringValue.isEmpty && events.isEmpty)
        _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        precondition(events == ["dismiss"])

        model.setQuery("Palette")
        try await waitUntil { model.items.filter { $0.section == .file }.count == 50 }
        let files = model.items.filter { $0.section == .file }
        precondition(!files.contains { $0.title == "PaletteSecret.swift" })
        let title = model.attributedTitle(files[0], isSelected: true)
        precondition(title.string == files[0].title)
        var highlighted = false
        title.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: title.length)) { value, _, _ in
            if let color = value as? NSColor, color == Theme.cursor { highlighted = true }
        }
        precondition(highlighted)
        files[0].action()
        precondition(openedPath?.hasSuffix(files[0].title) == true)

        L10n.shared.setLanguage(.chineseSimplified)
        try await Task.sleep(for: .milliseconds(50))
        precondition(field.placeholderString == L10n.t("Search commands, files, and sessions…"))
        panel.stop()
        let callsBeforeStop = providerCalls
        model.setQuery("later")
        try await Task.sleep(for: .milliseconds(50))
        precondition(providerCalls == callsBeforeStop, "Closing the palette must stop later refresh work")
        window.orderOut(nil)
        print("PASS: native palette navigation without rescoring, command dispatch, Escape behavior, real Git ignore/top-50 indexing, highlight ranges, localization, stop lifecycle")
    }
    @MainActor
    private static func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() && Date() < deadline { try await Task.sleep(for: .milliseconds(30)) }
        precondition(condition(), "Palette file index timed out")
    }
    @MainActor
    private static func descendants(of view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants(of: $0) } }
}
