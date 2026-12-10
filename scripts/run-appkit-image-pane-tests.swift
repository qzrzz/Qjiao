import AppKit

@main
struct AppKitImagePaneTests {
    @MainActor
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "qjiao.image-pane.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suite)!
        defer {
            try? FileManager.default.removeItem(at: directory)
            preferences.removePersistentDomain(forName: suite)
        }
        let path = directory.appendingPathComponent("image.png")
        try png(width: 20).write(to: path)
        let file = FileTab(path: path.path)
        var openedImages: [(String, NSImage)] = []
        let surface = FilePaneSurface(file: file, preferences: preferences) { path, image in
            openedImages.append((path, image))
            let rect = NSRect(x: 0, y: 0, width: 240, height: 180)
            let sheet = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
            sheet.isReleasedWhenClosed = false
            return sheet
        }
        let frame = NSRect(x: 0, y: 0, width: 680, height: 420)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface
        window.makeKeyAndOrderFront(nil)
        surface.layoutSubtreeIfNeeded()

        let pane = surface.subviews.first as! ImageFilePaneView
        let canvas = descendant(NativeImageCanvas.self, of: pane)!
        let toolbar = descendant(NativeImageToolbar.self, of: pane)!
        let comparison = descendant(NativeImageComparisonView.self, of: pane)!
        let ruler = descendant(NativeImageRuler.self, of: pane)!
        let meta = toolbar.subviews.compactMap { $0 as? NSTextField }.first!
        precondition(canvas.frame.height == 387 && toolbar.frame.height == 32)
        precondition(comparison.isHidden && ruler.isHidden)
        precondition(meta.stringValue.contains("20 × 12"))

        var focus = 0
        var browser = 0
        var actions = PaneContentActions()
        actions.onFocused = { focus += 1 }
        actions.onNewBrowserPane = { _ in browser += 1 }
        surface.update(isFocused: false, hasMultiplePanes: true, actions: actions)
        let middle = NSPoint(x: 130, y: 110)
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: canvas.convert(middle, to: nil), modifierFlags: [],
                                       timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                       clickCount: 1, pressure: 1)!
        canvas.mouseDown(with: event)
        precondition(focus == 1)
        func invoke(_ name: String, submenu: String? = nil) {
            var menu = canvas.menu(for: event)!
            if let submenu { menu = menu.item(withTitle: L10n.t(submenu))!.submenu! }
            let item = menu.item(withTitle: L10n.t(name))!
            menu.performActionForItem(at: menu.index(of: item))
        }

        invoke("New Browser Pane")
        precondition(focus == 2 && browser == 1)
        invoke("Compare Mode")
        precondition(!comparison.isHidden && canvas.dropReceiver === comparison.dropReceiver && canvas.dropReceiver != nil)
        invoke("Show Rulers", submenu: "Rulers & Guides")
        precondition(!ruler.isHidden && !pane.trackingAreas.isEmpty)
        pane.mouseMoved(with: event)
        precondition(ruler.subviews.first?.isHidden == false)
        pane.mouseExited(with: event)
        precondition(ruler.subviews.first?.isHidden == true)
        invoke("White", submenu: "Background Mode")
        precondition(preferences.string(forKey: "imageViewerBackgroundMode") == "White")

        window.setContentSize(NSSize(width: 505, height: 310))
        surface.layoutSubtreeIfNeeded()
        precondition(canvas.frame.size == NSSize(width: 505, height: 277) && !ruler.isHidden)
        let renamed = directory.appendingPathComponent("image@2x.png")
        try FileManager.default.moveItem(at: path, to: renamed)
        file.updatePath(renamed.path)
        try await Task.sleep(for: .milliseconds(50))
        surface.layoutSubtreeIfNeeded()
        precondition(surface.subviews.first === pane && meta.toolTip?.contains("@2x") == true)
        let original = pane.image
        try png(width: 37).write(to: renamed)
        file.checkDiskChanges()
        try await Task.sleep(for: .milliseconds(50))
        surface.layoutSubtreeIfNeeded()
        precondition(surface.subviews.first === pane && pane.image !== original && meta.toolTip?.contains("37 × 12") == true)
        precondition(!comparison.isHidden && !ruler.isHidden)

        invoke("Image Build…")
        precondition(window.attachedSheet != nil && openedImages.last?.0 == renamed.path && openedImages.last?.1 === pane.image)
        surface.setVisible(false)
        precondition(window.attachedSheet == nil && canvas.dropReceiver == nil && pane.trackingAreas.isEmpty)
        surface.setVisible(true)
        precondition(canvas.dropReceiver != nil && !ruler.isHidden)
        invoke("Image Build…")
        precondition(window.attachedSheet != nil && openedImages.count == 2)
        surface.setVisible(false)
        window.close()
        print("PASS: native image route, pane focus, menus, independent ruler pointer, resize, rename, reload, and sheet lifecycle")
    }

    private static func descendant<View: NSView>(_ type: View.Type, of view: NSView) -> View? {
        if let view = view as? View { return view }
        for child in view.subviews {
            if let match = descendant(type, of: child) { return match }
        }
        return nil
    }

    private static func png(width: Int) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 12, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        return bitmap.representation(using: .png, properties: [:])!
    }
}
