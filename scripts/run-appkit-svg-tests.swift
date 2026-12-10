import AppKit

@main
struct AppKitSVGTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await runTests() } catch { fatalError("SVG regression: \(error)") }
            app.stop(nil)
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                app.postEvent(event, atStart: true)
            }
        }
        app.run()
    }

    static func runTests() async throws {
        let id = "qjiao-svg-test-\(UUID())"
        let preferences = UserDefaults(suiteName: id)!
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(id + ".svg")
        defer {
            preferences.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: path)
        }
        func svg(_ width: Int) -> String {
            """
            <svg xmlns="http://www.w3.org/2000/svg" width="\(width)" height="48">
              <circle cx="32" cy="24" r="20" fill="#2878ea"/>
            </svg>
            """
        }
        try svg(64).write(to: path, atomically: true, encoding: .utf8)
        let file = FileTab(path: path.path)
        let surface = FilePaneSurface(file: file, preferences: preferences)
        let pane = surface.subviews.first as! TextFilePaneView
        let preview = pane.svgPreview!
        let handle = pane.previewSplit!
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 440), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(100))
        surface.layoutSubtreeIfNeeded()
        let canvas = preview.canvas
        let image = canvas.image!
        precondition(image.size == NSSize(width: 64, height: 48))
        precondition(preview.subviews.contains { $0 is NSGlassEffectView })
        let editor = pane.host.textView

        let count = preview.renderCount
        file.saveError = "fixture"
        try await Task.sleep(for: .milliseconds(20))
        precondition(preview.renderCount == count)
        file.saveError = nil
        file.text = "<svg"
        file.noteTextChanged()
        try await Task.sleep(for: .milliseconds(20))
        precondition(canvas.isSyntaxError && canvas.image === image)
        surface.setVisible(false)
        let hiddenCount = preview.renderCount
        for width in [80, 96] {
            file.text = svg(width)
            file.noteTextChanged()
        }
        try await Task.sleep(for: .milliseconds(20))
        precondition(preview.renderCount == hiddenCount)
        surface.setVisible(true)
        try await Task.sleep(for: .milliseconds(20))
        precondition(preview.renderCount == hiddenCount + 1)
        precondition(!canvas.isSyntaxError && canvas.image?.size.width == 96)

        func mouse(_ type: NSEvent.EventType, _ point: NSPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                               clickCount: clicks, pressure: 1)!
        }
        surface.layoutSubtreeIfNeeded()
        let center = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
        let dragged = NSPoint(x: center.x, y: center.y - 40)
        handle.mouseDown(with: mouse(.leftMouseDown, center))
        handle.mouseDragged(with: mouse(.leftMouseDragged, dragged))
        precondition(handle.fraction > 0.5 && preferences.object(forKey: "svgSplitFraction") == nil)
        handle.mouseUp(with: mouse(.leftMouseUp, dragged))
        precondition(preferences.double(forKey: "svgSplitFraction") > 0.5)
        handle.mouseDown(with: mouse(.leftMouseDown, center, clicks: 2))
        precondition(preferences.double(forKey: "svgSplitFraction") == 0.5)
        let beforeTransform = preview.renderCount
        preview.fit.onInvoke()
        precondition(!canvas.isFitMode && canvas.imageFrame?.width == 96)
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 30, wheel2: 0, wheel3: 0)!
        canvas.scrollWheel(with: NSEvent(cgEvent: wheel)!)
        precondition(canvas.zoomScale > 1)
        let start = canvas.convert(NSPoint(x: 80, y: 80), to: nil)
        let end = canvas.convert(NSPoint(x: 100, y: 105), to: nil)
        canvas.mouseDown(with: mouse(.leftMouseDown, start))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, end))
        canvas.mouseUp(with: mouse(.leftMouseUp, end))
        precondition(canvas.offset == NSPoint(x: 20, y: 25) && window.firstResponder === canvas)
        canvas.mouseDown(with: mouse(.leftMouseDown, start, clicks: 2))
        precondition(canvas.offset == .zero && canvas.isFitMode)
        preview.makeBackgroundMenu().performActionForItem(at: 4)
        precondition(canvas.backgroundMode == .darkCheckerboard)
        precondition(preview.renderCount == beforeTransform && pane.host.textView === editor)
        surface.displayIfNeeded()
        if let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) {
            surface.cacheDisplay(in: surface.bounds, to: bitmap)
            let png = bitmap.representation(using: .png, properties: [:])
            try png?.write(to: URL(fileURLWithPath: "/tmp/qjiao-svg-pane.png"))
        }
        window.close()
        print("PASS: native SVG route, glass control, invalid XML fallback, hidden updates, split commit/reset, focus, pan, fit and background")
    }
}
