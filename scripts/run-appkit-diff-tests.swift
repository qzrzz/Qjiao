import AppKit
import WebKit

@main
struct AppKitDiffTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run() } catch { fatalError("Diff regression: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                app.postEvent(event, atStart: true)
            }
        }
        app.run()
    }

    static func waitFor(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        fatalError("Timed out waiting for diff state")
    }

    static func webView(in view: NSView) -> WKWebView? {
        if let web = view as? WKWebView { return web }
        for child in view.subviews {
            if let web = webView(in: child) { return web }
        }
        return nil
    }

    static func run() async throws {
        L10n.shared.setLanguage(.english)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-diff-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for command in [["init", "-q"], ["config", "user.name", "Fixture"], ["config", "user.email", "fixture@example.invalid"]] {
            precondition(GitStatusModel.runGit(command, in: root.path).status == 0)
        }
        let path = root.appendingPathComponent("file.txt")
        try "first\n".write(to: path, atomically: true, encoding: .utf8)
        precondition(GitStatusModel.runGit(["add", "file.txt"], in: root.path).status == 0)
        precondition(GitStatusModel.runGit(["-c", "commit.gpgsign=false", "commit", "-qm", "fixture"], in: root.path).status == 0)
        let longChange = (0..<200).map { "changed row \($0)\n" }.joined()
        try longChange.write(to: path, atomically: true, encoding: .utf8)

        let diff = DiffTab(repoRoot: root.path, path: "file.txt", staged: false, untracked: false, origPath: nil)
        let tab = PaneTab(content: .diff(diff))
        let drag = TabSplitDragController()
        let workspace = PaneWorkspaceView()
        var creations = 0
        workspace.makeSurface = { content, _, _, _ in
            guard case .diff(let diff) = content else { return DiffTestSurface() }
            creations += 1
            return DiffPaneView(diff: diff)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = workspace
        window.orderBack(nil)
        try await waitFor { !diff.isLoading }
        precondition(diff.webHostView == nil)
        workspace.configure(tab: tab, splitDrag: drag, openDiffIDs: [diff.id])
        try await waitFor { diff.web.isReady }
        guard let renderer = diff.webHostView, let web = webView(in: workspace) else { fatalError("Missing WebKit surface") }
        precondition(renderer.window === window && diff.web.newContent == longChange)
        precondition(web.superview === renderer, "The tab renderer should mount WKWebView directly")
        let originalPage = try await web.evaluateJavaScript("document.getElementById('diff-container').childElementCount")
        precondition((originalPage as? Int ?? 0) > 0)

        let tile = workspace.subviews.first { webView(in: $0) === web }!
        // 后台测试窗口可能限制 WebKit 的虚拟行绘制。给真实滚动容器
        // 加入确定高度的测试内容，单独检查挂载与滚动偏移生命周期。
        let initialScroll = try await web.evaluateJavaScript("""
        (() => {
            const container = document.querySelector("#diff-container");
            const fixture = document.createElement("div");
            fixture.style.height = "1000px";
            container.appendChild(fixture);
            container.scrollTop = 180;
            return container.scrollTop;
        })()
        """) as? Int
        precondition(initialScroll == 180)
        let anotherTab = PaneTab(content: .file(FileTab("Other.txt")))
        workspace.configure(tab: anotherTab, splitDrag: drag, openDiffIDs: [diff.id])
        precondition(tile.isHidden && tile.superview === workspace && renderer.window === window)
        workspace.configure(tab: tab, splitDrag: drag, openDiffIDs: [diff.id])
        try await waitFor { !diff.isLoading }
        let restoredScroll = try await web.evaluateJavaScript("document.querySelector('#diff-container').scrollTop") as? Int
        precondition(restoredScroll == initialScroll)

        workspace.configure(tab: nil, splitDrag: drag, openDiffIDs: [diff.id])
        precondition(tile.isHidden && tile.superview === workspace)
        try "third\n".write(to: path, atomically: true, encoding: .utf8)
        precondition(renderer.window === window && webView(in: workspace) === web)
        precondition(!DiffViewPreferences.shared.prefersEditing, "Run with -diffView.mode review")
        workspace.configure(tab: tab, splitDrag: drag, openDiffIDs: [diff.id])
        try await waitFor { diff.web.newContent == "third\n" }
        precondition(diff.webHostView === renderer && webView(in: workspace) === web)
        precondition(creations == 1 && !tile.isHidden && tile.superview === workspace)
        // 外观变化走原 WebKit 实例；两种编辑消息均经过真实脚本消息处理器。
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(120))
        _ = try await web.evaluateJavaScript("""
        (() => {
          const setTheme = window.pierreBridge.setTheme.bind(window.pierreBridge);
          window.pierreBridge.setTheme = (theme) => {
            window.qjiaoTestTheme = theme;
            setTheme(theme);
          };
        })(); true;
        """)
        window.appearance = NSAppearance(named: .darkAqua)
        for _ in 0..<50 {
            if try await web.evaluateJavaScript("window.qjiaoTestTheme ?? ''") as? String == "dark" { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        let theme = try await web.evaluateJavaScript("window.qjiaoTestTheme ?? ''") as? String
        precondition(theme == "dark" && webView(in: workspace) === web)
        _ = try await web.evaluateJavaScript("""
        window.webkit.messageHandlers.diffBridge.postMessage({
          type: "fileEditChanged", fileId: "file.txt", contents: "edited"
        }); true;
        """)
        try await waitFor { diff.isDirty }
        _ = try await web.evaluateJavaScript("""
        window.webkit.messageHandlers.diffBridge.postMessage({
          type: "fileEditCompleted", fileId: "file.txt", contents: "edited"
        }); true;
        """)
        try await waitFor { diff.web.newContent == "edited" }
        diff.save()
        let saved = try String(contentsOf: path, encoding: .utf8)
        precondition(saved == "edited" && !diff.isDirty)
        workspace.configure(tab: anotherTab, splitDrag: drag, openDiffIDs: [diff.id])
        workspace.configure(tab: anotherTab, splitDrag: drag, openDiffIDs: [])
        precondition(tile.superview == nil && renderer.window == nil)
        window.close()
        print("PASS: AppKit diff pane, deferred WebKit first frame, renderer identity, scroll restoration, selection refresh, edit bridge and save")
    }
}


private final class DiffTestSurface: NSView, PaneContentSurface {
    var surfaceView: NSView { self }
    func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) {}
}
