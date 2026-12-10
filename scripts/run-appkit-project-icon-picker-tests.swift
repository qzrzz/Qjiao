import AppKit

@main
struct ProjectIconPickerTest {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) {
        if !value() { fatalError(message) }
    }

    static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    static func settle(_ view: NSView) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.24))
        view.layoutSubtreeIfNeeded()
    }

    static func png(_ url: URL, color: CGColor) throws {
        let ctx = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 6, y: 7, width: 8, height: 6))
        try ImageTrim.writePNG(NSImage(cgImage: ctx.makeImage()!, size: .zero), to: url)
    }

    static func main() throws {
        _ = NSApplication.shared
        let root = ProjectConfigStore.projectsRootURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("original.png")
        let replacement = root.appendingPathComponent("replacement.png")
        try png(original, color: NSColor.systemBlue.cgColor)
        try png(replacement, color: NSColor.systemRed.cgColor)
        let project = Project()
        let managed = ProjectIconFileStore.importImage(from: original, projectID: project.id)!
        let before = try Data(contentsOf: managed)
        project.icon = .file(managed.path)
        var draft: ProjectIconFileDraft? = ProjectIconFileDraft(icon: project.icon)
        draft?.choose(replacement)
        require(draft?.selection?.path != managed.path, "file choice mutated managed path")
        draft?.trim()
        for _ in 0..<30 where draft?.isTrimming == true {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        require(draft?.isTrimming == false && draft?.message?.contains("8×6") == true, "transparent image was not trimmed")
        let temp = draft!.selection!
        let stagedPixels = ImageResize.pixelSize(of: NSImage(contentsOf: temp)!)
        require(stagedPixels.width == 8 && stagedPixels.height == 6, "trim pixel output invalid")
        let afterTrim = try Data(contentsOf: managed)
        require(afterTrim == before, "trim overwrote active icon before Apply")
        draft = nil
        require(!FileManager.default.fileExists(atPath: temp.path), "cancel did not remove temp draft")
        let afterCancel = try Data(contentsOf: managed)
        require(afterCancel == before, "cancel altered previous icon")
        let committed = ProjectIconFileDraft(icon: project.icon)
        committed.choose(replacement)
        let icon = committed.commit(for: project)
        require(icon == .file(managed.path), "Apply did not publish managed destination")
        let savedData = try Data(contentsOf: managed)
        let replacementData = try Data(contentsOf: replacement)
        require(savedData == replacementData, "same extension replacement failed")
        let missing = root.appendingPathComponent("missing.jpg")
        require(ProjectIconFileStore.importImage(from: missing, projectID: project.id) == nil, "missing file unexpectedly committed")
        require(FileManager.default.fileExists(atPath: managed.path), "failed replacement removed current icon")
        let board = NSPasteboard.withUniqueName()
        board.writeObjects([NSImage(contentsOf: replacement)!])
        committed.paste(from: board)
        require(committed.selection?.pathExtension == "png" && committed.error == nil, "paste did not stage a bitmap")
        board.releaseGlobally()

        let window = NSWindow(contentRect: NSRect(x: 80, y: 100, width: 680, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        let testProject = Project()
        NativeProjectIconPicker.present(for: testProject, in: window)
        let sheet = window.attachedSheet!
        let picker = sheet.contentView as! NativeProjectIconPicker
        settle(picker)
        let views = descendants(picker)
        require(views.contains { $0 is NSGlassEffectView }, "native glass header missing")
        let collection = views.compactMap { $0 as? NSCollectionView }.first!
        let scroll = collection.enclosingScrollView!
        require(collection.numberOfItems(inSection: 0) == 1_200, "catalog did not populate")
        let visibleStart = collection.visibleItems().count
        require(visibleStart > 0 && visibleStart < 110, "viewport instantiated \(visibleStart) cells")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 560))
        scroll.reflectScrolledClipView(scroll.contentView)
        settle(picker)
        require(collection.indexPathsForVisibleItems().contains { $0.item > 60 }, "could not scroll grid")
        let search = views.compactMap { $0 as? NSSearchField }.first!
        search.stringValue = "icon-1139"
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
        settle(picker)
        require(collection.numberOfItems(inSection: 0) == 1 && scroll.contentView.bounds.minY == 0,
                "debounced search did not filter and reset the grid")
        (collection.visibleItems().first!.view as! NSButton).performClick(nil)
        require(testProject.icon == .preset(.bundled("icon-1139")), "native collection action did not apply")
        require(window.attachedSheet == nil, "applying did not end sheet")
        NativeProjectIconPicker.present(for: testProject, in: window)
        let second = window.attachedSheet!.contentView as! NativeProjectIconPicker
        settle(second)
        let all = descendants(second)
        let switcher = all.compactMap { $0 as? NSSegmentedControl }.first!
        switcher.selectedSegment = 2
        _ = switcher.sendAction(switcher.action, to: switcher.target)
        require(switcher.selectedSegment == 2, "emoji segment failed")
        let emoji = all.compactMap { $0 as? NSTextField }.first { $0.placeholderString == "Emoji" }!
        emoji.stringValue = "🦊"
        _ = second.control(emoji, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        require(testProject.icon == .emoji("🦊") && window.attachedSheet == nil, "emoji apply failed")
        NativeProjectIconPicker.present(for: testProject, in: window)
        let thirdSheet = window.attachedSheet!
        let third = thirdSheet.contentView as! NativeProjectIconPicker
        settle(third)
        let controls = descendants(third)
        let thirdSwitcher = controls.compactMap { $0 as? NSSegmentedControl }.first!
        thirdSwitcher.selectedSegment = 1
        _ = thirdSwitcher.sendAction(thirdSwitcher.action, to: thirdSwitcher.target)
        settle(third)
        let symbols = controls.compactMap { $0 as? NSCollectionView }.first!
        require(symbols.numberOfItems(inSection: 0) > 0, "suggested SF Symbols did not display")
        let field = controls.compactMap { $0 as? NSTextField }.first { $0.placeholderString == "SF Symbol name" }!
        field.stringValue = "gearshape"
        _ = third.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        require(testProject.icon == .sfSymbol("gearshape") && window.attachedSheet == nil, "SF Symbol apply failed")
        NativeProjectIconPicker.present(for: testProject, in: window)
        let lastSheet = window.attachedSheet!
        let last = lastSheet.contentView as! NativeProjectIconPicker
        settle(last)
        let lastControls = descendants(last)
        let sourceButtons = lastControls.compactMap { $0 as? NSSegmentedControl }.first!
        sourceButtons.selectedSegment = 3
        _ = sourceButtons.sendAction(sourceButtons.action, to: sourceButtons.target)
        let fileButton = lastControls.compactMap { $0 as? NSButton }.first { $0.title == "Choose File…" }!
        fileButton.performClick(nil)
        settle(last)
        require(lastSheet.attachedSheet is NSOpenPanel, "file picker did not attach to the project icon sheet")
        lastSheet.endSheet(lastSheet.attachedSheet!, returnCode: .cancel)
        settle(last)
        last.cancelOperation(nil)
        require(testProject.icon == .sfSymbol("gearshape") && window.attachedSheet == nil, "file panel cancel changed icon")
        print("PASS: 1200 catalogue items, \(visibleStart) initially visible, AppKit scrolling/search/cell click, sheet dismissal, emoji, manual SF Symbol, NSOpenPanel, paste, trim, cancel and atomic Apply")
        window.close()
    }
}
