import AppKit

@main
struct NativeGitEditTest {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) {
        if !value() { fatalError(message) }
    }

    static func settle(_ view: NSView, until ready: () -> Bool, limit: TimeInterval = 2) {
        let deadline = Date(timeIntervalSinceNow: limit)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            view.layoutSubtreeIfNeeded()
        } while !ready() && Date() < deadline
        require(ready(), "timed out")
    }

    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    static func fill(_ field: NSTextField, _ value: String, in view: NativeGitCommitEditView) {
        if let editor = field.currentEditor() { editor.string = value }
        else { field.stringValue = value }
        view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-git-edit-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.resolvingSymlinksInPath().path
        @discardableResult func git(_ arguments: String...) -> String {
            let result = GitScanner.raw(arguments, in: root)
            require(result.exitCode == 0, "git \(arguments): \(String(decoding: result.stderr, as: UTF8.self))")
            return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
        }
        git("init", "-b", "fixture")
        git("config", "commit.gpgsign", "false")
        git("config", "user.name", "Before")
        git("config", "user.email", "before@example.test")
        git("config", "core.hooksPath", directory.appendingPathComponent("hooks").path)
        try "first".write(to: directory.appendingPathComponent("tracked.txt"), atomically: true, encoding: .utf8)
        git("add", "tracked.txt")
        git("commit", "-m", "Initial")
        let firstHead = git("rev-parse", "HEAD")
        try "second".write(to: directory.appendingPathComponent("tracked.txt"), atomically: true, encoding: .utf8)
        git("add", "tracked.txt")
        git("commit", "-m", "Before edit", "-m", "Before body")
        try "staged".write(to: directory.appendingPathComponent("index.txt"), atomically: true, encoding: .utf8)
        git("add", "index.txt")
        let head = git("rev-parse", "HEAD")
        let originalTree = git("rev-parse", "HEAD^{tree}")

        let window = NSWindow(contentRect: NSRect(x: 80, y: 100, width: 580, height: 480), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        var saves = 0
        func show(_ hash: String, head: String, branch: String = "fixture") -> (NativeGitCommitEditView, NSButton) {
            NativeGitCommitEditView.present(in: window,
                target: .init(repoRoot: root, hash: hash, shortHash: String(hash.prefix(7)), branch: branch, headOID: head),
                onSaved: { saves += 1 })
            let view = window.attachedSheet!.contentView as! NativeGitCommitEditView
            let save = views(view).compactMap { $0 as? NSButton }.first { $0.title == "Save Changes" }!
            settle(view, until: { save.isEnabled })
            return (view, save)
        }
        let (messageView, messageSave) = show(head, head: head)
        let controls = views(messageView)
        require(controls.contains { $0 is NSGlassEffectView }, "commit sheet did not mount the native glass header")
        let subject = controls.compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "Subject" }!
        let body = controls.compactMap { $0 as? GitCommitTextView }.first!
        require(subject.stringValue == "Before edit" && body.string.contains("Before body"), "details did not load")
        fill(subject, "Reworded title", in: messageView)
        body.string = "Multiline\nBody"
        require(messageSave.isEnabled, "message save was unavailable")
        let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                        windowNumber: window.attachedSheet!.windowNumber, context: nil,
                                        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        body.keyDown(with: shortcut)
        settle(window.contentView!, until: { window.attachedSheet == nil }, limit: 6)
        require(saves == 1 && git("log", "-1", "--format=%B") == "Reworded title\n\nMultiline\nBody", "saved message differs")
        require(git("rev-parse", "HEAD^{tree}") == originalTree, "reword picked up staged content")
        require(git("diff", "--cached", "--name-only") == "index.txt", "reword did not preserve the index")

        let updated = git("rev-parse", "HEAD")
        let (authorView, authorSave) = show(updated, head: updated)
        let authorControls = views(authorView)
        let mode = authorControls.compactMap { $0 as? NSSegmentedControl }.first!
        mode.selectedSegment = 1
        _ = mode.sendAction(mode.action, to: mode.target)
        let name = authorControls.compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "Author Name" }!
        let mail = authorControls.compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "Author Email" }!
        fill(name, "Updated Author", in: authorView)
        fill(mail, "updated@example.test", in: authorView)
        authorSave.performClick(nil)
        settle(window.contentView!, until: { window.attachedSheet == nil }, limit: 6)
        require(saves == 2 && git("log", "-1", "--format=%an <%ae>") == "Updated Author <updated@example.test>", "author change failed")
        require(git("rev-parse", "HEAD^{tree}") == originalTree && git("diff", "--cached", "--name-only") == "index.txt",
                "author edit changed tree or index")

        let authored = git("rev-parse", "HEAD")
        let (staleView, staleSave) = show(authored, head: authored)
        git("switch", "-c", "other")
        staleSave.performClick(nil)
        settle(staleView, until: {
            views(staleView).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("Branch or HEAD changed") }
        }, limit: 6)
        require(saves == 2 && git("rev-parse", "HEAD") == authored, "stale sheet wrote to another branch")
        staleView.cancelOperation(nil)
        require(window.attachedSheet == nil, "cancel did not dismiss the sheet")

        git("switch", "fixture")
        git("restore", "--staged", "index.txt")
        let (historyView, historySave) = show(firstHead, head: authored)
        let historySubject = views(historyView).compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "Subject" }!
        fill(historySubject, "New initial message", in: historyView)
        historySave.performClick(nil)
        settle(window.contentView!, until: { window.attachedSheet == nil }, limit: 8)
        require(git("branch", "--show-current") == "fixture" && git("log", "-1", "--format=%s", "HEAD^") == "New initial message",
                "history edit did not remain attached to the original branch")
        print("PASS: AppKit Git sheet loaded target, HEAD message and author edits preserved staged files, stale branch was rejected, linear history reword kept branch")
        window.close()
    }
}
