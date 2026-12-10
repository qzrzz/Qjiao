import AppKit

@main
struct ImageBuildTests {
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("icon.png")
        let other = folder.appendingPathComponent("second.png")
        let image = bitmap(width: 24, height: 16)
        try image.write(to: source)
        try image.write(to: other)

        let session = ImageBuildSession.fromFileTree(paths: [source.path, other.path])
        let model = ImageBuildFormModel(session: session, variants: [
            ImageExportVariant(sizeText: "1x", suffix: "")
        ], variantsDidChange: { _ in })
        let native = NativeImageBuildView(model: model)
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 750, height: 660),
                              styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.makeKeyAndOrderFront(nil)
        let sheet = NSWindow(contentRect: native.frame, styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = native
        parent.beginSheet(sheet, completionHandler: nil)
        defer { if sheet.sheetParent != nil { parent.endSheet(sheet) }; parent.close() }
        native.layoutSubtreeIfNeeded()

        let views = descendants(native)
        let secondThumb = views.compactMap { $0 as? NSButton }.first { $0.toolTip == other.path }!
        secondThumb.performClick(nil)
        precondition(model.selection == 1 && model.filenamePreview == "second.png")
        let firstThumb = views.compactMap { $0 as? NSButton }.first { $0.toolTip == source.path }!
        firstThumb.performClick(nil)
        precondition(model.selection == 0 && model.filenamePreview == "icon.png")
        precondition(views.contains { $0 is NSGlassEffectView })
        let scroll = views.compactMap { $0 as? NSScrollView }.first!
        let start = views.compactMap { $0 as? NSButton }.first { $0.title == L10n.t("Start Build") }!
        let overwrite = views.compactMap { $0 as? NSButton }.first { $0.title == L10n.t("Overwrite source file") }!
        let pane = scroll.documentView!
        precondition(scroll.frame.height > 300 && pane.frame.height > 200 && start.frame.width > 30)
        precondition(start.isEnabled && !overwrite.isHidden)
        try capture(native, name: "qjiao-native-image-build-form.png")
        let modes = views.compactMap { $0 as? NSSegmentedControl }
            .first { $0.accessibilityLabel() == L10n.t("Compression") }!
        modes.selectedSegment = 1
        precondition(NSApp.sendAction(modes.action!, to: modes.target, from: modes))
        precondition(model.mode == .advanced)
        sheet.appearance = NSAppearance(named: .darkAqua)
        native.layoutSubtreeIfNeeded()
        try capture(native, name: "qjiao-native-image-build-advanced-dark.png")
        modes.selectedSegment = 0
        precondition(NSApp.sendAction(modes.action!, to: modes.target, from: modes))
        precondition(model.mode == .simple)
        start.performClick(nil)
        precondition(!model.isRunning && !model.allowOverwrite && overwrite.layer?.backgroundColor != nil)
        let untouched = try Data(contentsOf: source)
        precondition(untouched == image)

        let suffix = views.compactMap { $0 as? NSTextField }.first { $0.placeholderString == L10n.t("Suffix") }!
        suffix.stringValue = "_test"
        native.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: suffix))
        precondition(model.filenamePreview == "icon_test.png" && overwrite.isHidden)
        start.performClick(nil)
        precondition(model.isRunning && !start.isEnabled && model.start() == .unavailable)
        for _ in 0..<200 where model.isRunning {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .finished(let result) = model.status else { preconditionFailure("Image Build timed out") }
        precondition(result.successCount == 2, result.results.compactMap(\.errorMessage).joined(separator: "\n"))
        let icon = folder.appendingPathComponent("icon_test.png")
        let second = folder.appendingPathComponent("second_test.png")
        precondition(NSImage(contentsOf: icon)?.isValid == true && NSImage(contentsOf: second)?.isValid == true)
        let crossing = [ImageExportVariant(sizeText: "1x", suffix: "second", namingMode: .fileName)]
        precondition(ImageBuild.wouldOverwriteAnySource(sourcePaths: [source.path, other.path],
                                                        variants: crossing, format: .png, outputDirectory: folder.path))
        let direct = await ImageBuild.buildBatch(sourcePaths: [source.path, other.path], template: model.options,
                                                 variants: crossing, outputDirectory: folder.path)
        precondition(direct.failureCount == 2)
        let remaining = try Data(contentsOf: other)
        precondition(remaining == image)
        let original = try Data(contentsOf: source)
        precondition(original == image)
        precondition(start.isEnabled)

        parent.endSheet(sheet)
        let next = NativeImageBuildView.makeViewerSheet(path: source.path, image: NSImage(contentsOf: source)!)
        parent.beginSheet(next, completionHandler: nil)
        precondition(next.contentView is NativeImageBuildView && parent.attachedSheet === next)
        let cancel = descendants(next.contentView!).compactMap { $0 as? NSButton }.first { $0.title == L10n.t("Cancel") }!
        cancel.performClick(nil)
        precondition(parent.attachedSheet == nil)
        print("PASS: native Image Build layout, overwrite prompt, editable variant, two PNG exports, duplicate start guard and sheet dismissal")
    }

    static func capture(_ view: NSView, name: String) throws {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "/tmp").appendingPathComponent(name))
    }

    static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    static func bitmap(width: Int, height: Int) -> Data {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<height {
            for x in 0..<width { image.setColor(NSColor(deviceRed: 0.1, green: 0.7, blue: 0.6, alpha: 1), atX: x, y: y) }
        }
        return image.representation(using: .png, properties: [:])!
    }
}
