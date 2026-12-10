import AppKit

@main
struct AppKitImageCanvasTests {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let frame = NSRect(x: 0, y: 0, width: 120, height: 100)
        let canvas = NativeImageCanvas(frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        window.orderBack(nil)
        let original = image { x, y in
            switch (x < 2, y == 0) {
            case (true, true): return .red
            case (false, true): return .green
            case (true, false): return .blue
            case (false, false): return .yellow
            }
        }
        let compare = image { _, _ in .magenta }
        func update(rotation: Double = 0, flip: Bool = false, split: CGFloat? = nil,
                    comparison: NSImage? = nil, background: ImageBackgroundMode = .white,
                    offset: NSSize = .zero, zoom: CGFloat = 2) {
            canvas.update(.init(image: original, comparison: comparison, imageSize: NSSize(width: 80, height: 40),
                                offset: offset, rotation: rotation, horizontalFlip: flip, verticalFlip: false,
                                zoom: zoom, background: background, splitOffset: split))
        }
        func snapshot() -> NSBitmapImageRep {
            let bitmap = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
            canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
            return bitmap
        }
        func pixel(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> NSColor {
            let px = min(bitmap.pixelsWide - 1, x * bitmap.pixelsWide / Int(canvas.bounds.width))
            let py = min(bitmap.pixelsHigh - 1, y * bitmap.pixelsHigh / Int(canvas.bounds.height))
            return bitmap.colorAt(x: px, y: py)!.usingColorSpace(.deviceRGB)!
        }
        func expect(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int, _ expected: NSColor) {
            let actual = pixel(bitmap, x, y)
            let target = expected.usingColorSpace(.deviceRGB)!
            // Window capture includes the display's color profile. Distinguish
            // the marker channels without requiring identical RGB encodings.
            func matches(_ actual: CGFloat, _ target: CGFloat) -> Bool {
                target > 0.5 ? actual > 0.65 : actual < 0.38
            }
            precondition(matches(actual.redComponent, target.redComponent) &&
                         matches(actual.greenComponent, target.greenComponent) &&
                         matches(actual.blueComponent, target.blueComponent),
                         "Pixel (\(x), \(y)): \(actual) expected \(target)")
        }

        update()
        let initial = snapshot()
        expect(initial, 30, 35, .red)
        expect(initial, 90, 35, .green)
        expect(initial, 30, 65, .blue)
        expect(initial, 90, 65, .yellow)
        expect(initial, 8, 9, .white)
        update(flip: true)
        expect(snapshot(), 30, 35, .green)

        update(rotation: 90)
        let rotated = snapshot()
        expect(rotated, 43, 20, .blue)
        expect(rotated, 76, 20, .red)
        expect(rotated, 43, 80, .yellow)
        expect(rotated, 76, 80, .green)

        update(split: -10, comparison: compare)
        let split = snapshot()
        expect(split, 48, 35, .red)
        expect(split, 52, 35, .magenta)
        update(split: -10)
        expect(snapshot(), 85, 35, .white)
        update(background: .black, offset: NSSize(width: 12, height: 10))
        let panned = snapshot()
        expect(panned, 22, 34, .black)
        expect(panned, 38, 47, .red)

        update(background: .checkerboard)
        let checkerboard = snapshot()
        let light = pixel(checkerboard, 4, 4)
        let dark = pixel(checkerboard, 12, 4)
        precondition(light.redComponent - dark.redComponent > 0.1)

        let cache = ImageMetadataCache()
        let two = cache.value(for: original, path: "image@2x.png")
        let three = cache.value(for: original, path: "image@3x.png")
        precondition(two.pixelWidth == 4 && two.scaleFactor == 2 && three.scaleFactor == 3)
        verifyViewport(canvas, in: window)
        verifyRulers(in: window)
        verifyGuides(in: window)
        try! verifyComparison(in: window, original: original, comparison: compare)
        verifyToolbar(in: window, metadata: two)
        window.close()
        print("PASS: native image canvas rotation, flip, compare clipping, pan, checkerboard, metadata, viewport input, ruler and guide drag, comparison input and divider, toolbar overflow")
    }

    static func verifyViewport(_ canvas: NativeImageCanvas, in window: NSWindow) {
        var transform = ImageViewportTransform()
        var focusCount = 0
        canvas.onFocused = { focusCount += 1 }
        let viewport = canvas.bounds.size
        canvas.onInput = { transform.apply($0, presetZoom: 1, viewport: viewport) }
        let contextMenu = NSMenu()
        canvas.buildMenu = { contextMenu }
        func mouse(_ type: NSEvent.EventType, at local: NSPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: canvas.convert(local, to: nil), modifierFlags: [],
                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        let anchor = NSPoint(x: 40, y: 35)
        canvas.mouseDown(with: mouse(.leftMouseDown, at: NSPoint(x: 20, y: 20)))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, at: anchor))
        canvas.mouseUp(with: mouse(.leftMouseUp, at: anchor))
        precondition(transform.offset == NSSize(width: 20, height: 15) && focusCount == 1)
        canvas.mouseDown(with: mouse(.leftMouseDown, at: anchor, clicks: 2))
        precondition(transform.offset == .zero && focusCount == 2)
        precondition(canvas.menu(for: mouse(.rightMouseDown, at: anchor)) === contextMenu)

        func wheel(flags: CGEventFlags = [], vertical: Int32 = 1, horizontal: Int32 = 0) -> NSEvent {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                wheel1: vertical, wheel2: horizontal, wheel3: 0)!
            event.flags = flags
            event.location = window.convertPoint(toScreen: canvas.convert(anchor, to: nil))
            return NSEvent(cgEvent: event)!
        }
        let scrollEvent = wheel()
        // NSEvent(cgEvent:) has no window, so its location is global. Verify
        // the anchor independently, then exercise the native pan responder.
        let input = ImageViewportTransform.input(forScroll: scrollEvent, at: anchor)!
        transform.apply(input, presetZoom: 1, viewport: canvas.bounds.size)
        let zoom = transform.customZoom!
        let relative = NSSize(width: anchor.x - canvas.bounds.midX, height: anchor.y - canvas.bounds.midY)
        precondition(abs((relative.width - transform.offset.width) / zoom - relative.width) < 0.001)
        precondition(abs((relative.height - transform.offset.height) / zoom - relative.height) < 0.001)
        let beforeCommand = transform.offset
        let command = wheel(flags: .maskCommand)
        canvas.scrollWheel(with: command)
        precondition(transform.offset.width == beforeCommand.width)
        precondition(transform.offset.height == beforeCommand.height + command.deltaY * 10)
        let beforeShift = transform.offset
        let shift = wheel(flags: .maskShift)
        let horizontalDelta = abs(shift.deltaX) > abs(shift.deltaY) ? shift.deltaX : shift.deltaY
        precondition(horizontalDelta != 0)
        canvas.scrollWheel(with: shift)
        precondition(transform.offset.width == beforeShift.width + horizontalDelta * 10)
        precondition(transform.offset.height == beforeShift.height)
        let horizontalOnly = wheel(vertical: 0, horizontal: 2)
        precondition(ImageViewportTransform.input(forScroll: horizontalOnly, at: anchor) == nil)
        transform.apply(.zoom(factor: 100, point: nil), presetZoom: 1, viewport: canvas.bounds.size)
        precondition(transform.customZoom == 20 && transform.offset == NSSize(width: beforeShift.width + horizontalDelta * 10, height: beforeShift.height))
    }

    static func verifyRulers(in window: NSWindow) {
        let ticks = NativeImageRuler.ticks(origin: 140, scale: 1, visible: 20...150)
        precondition(ticks.filter { $0.label != nil }.map(\.label) == [-100, -50, 0])
        precondition(ticks.contains { $0.position == 65 && $0.length == 4 })
        precondition(NativeImageRuler.ticks(origin: .infinity, scale: 1, visible: 20...150).isEmpty)

        let ruler = NativeImageRuler(axis: .horizontal)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        window.contentView = root
        window.setContentSize(root.frame.size)
        ruler.frame = NSRect(x: 0, y: 80, width: 200, height: 20)
        root.addSubview(ruler)
        ruler.update(origin: 140, scale: 1, pointer: 70)
        let pointer = ruler.subviews.first!
        precondition(pointer.frame.midX == 70 && !pointer.isHidden)
        let bitmap = ruler.bitmapImageRepForCachingDisplay(in: ruler.bounds)!
        ruler.cacheDisplay(in: ruler.bounds, to: bitmap)
        let ratio = bitmap.pixelsWide / Int(ruler.bounds.width)
        let background = bitmap.colorAt(x: 36 * ratio, y: 16 * ratio)!
        let major = bitmap.colorAt(x: 40 * ratio, y: 16 * ratio)!
        precondition(!background.isEqual(major), "The visible main tick must be drawn")
        ruler.update(origin: 140, scale: 1, pointer: 8)
        precondition(pointer.isHidden)
        ruler.update(origin: 140, scale: 1, pointer: 110)
        precondition(pointer.frame.midX == 110 && !pointer.isHidden)

        var doubleClick: NSPoint?
        var updates: [NSPoint] = []
        var end: NSPoint?
        ruler.onDoubleClick = { doubleClick = $0 }
        ruler.onGuideDrag = { updates.append($0) }
        ruler.onGuideEnd = { end = $0 }
        func event(_ type: NSEvent.EventType, at point: NSPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: ruler.convert(point, to: nil), modifierFlags: [],
                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        let start = NSPoint(x: 70, y: 6)
        let across = NSPoint(x: 72, y: 48)
        ruler.mouseDown(with: event(.leftMouseDown, at: start, clicks: 2))
        precondition(doubleClick == start)
        ruler.mouseDown(with: event(.leftMouseDown, at: start))
        ruler.mouseDragged(with: event(.leftMouseDragged, at: NSPoint(x: 71, y: 6)))
        precondition(updates.isEmpty)
        ruler.mouseDragged(with: event(.leftMouseDragged, at: across))
        ruler.mouseUp(with: event(.leftMouseUp, at: across))
        precondition(updates == [across] && end == across)

        let vertical = NativeImageRuler(axis: .vertical)
        vertical.frame = NSRect(x: 0, y: 0, width: 20, height: 100)
        root.addSubview(vertical)
        vertical.update(origin: 15, scale: 2, pointer: 45)
        let marker = vertical.subviews.first!
        precondition(marker.frame.midY == 45 && !marker.isHidden)
        precondition(marker.frame.width == vertical.bounds.width)
    }

    static func verifyGuides(in window: NSWindow) {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 160))
        let overlay = NativeImageGuides(frame: NSRect(x: 0, y: 0, width: 200, height: 160))
        window.contentView = root
        window.setContentSize(root.frame.size)
        root.addSubview(overlay)
        let geometry = ImageGuideGeometry(origin: NSPoint(x: 30, y: 30), scale: 1,
                                          pixels: NSSize(width: 120, height: 100), rulerInset: 20)
        let horizontal = GuideLine(orientation: .horizontal, pixelPosition: 30)
        let vertical = GuideLine(orientation: .vertical, pixelPosition: 55)
        var publications: [[GuideLine]] = []
        overlay.onChange = { publications.append($0) }
        func update(_ locked: Bool) {
            overlay.update(geometry: geometry, guides: [horizontal, vertical], draft: nil, locked: locked, pointer: nil)
        }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: overlay.convert(NSPoint(x: x, y: y), to: nil),
                               modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? {
            overlay.hitTest(overlay.convert(NSPoint(x: x, y: y), to: root))
        }
        update(false)
        precondition(hit(50, 60) === overlay && hit(50, 100) == nil)
        precondition(hit(10, 60) == nil, "The ruler should continue to receive input")
        overlay.mouseDown(with: mouse(.leftMouseDown, 50, 60))
        overlay.mouseDragged(with: mouse(.leftMouseDragged, 50, 77))
        precondition(publications.isEmpty)
        overlay.mouseUp(with: mouse(.leftMouseUp, 50, 77))
        precondition(publications.count == 1 && publications[0][0].pixelPosition == 50)

        overlay.mouseDown(with: mouse(.leftMouseDown, 85, 100))
        overlay.mouseDragged(with: mouse(.leftMouseDragged, 10, 100))
        overlay.mouseUp(with: mouse(.leftMouseUp, 10, 100))
        precondition(publications.count == 2 && publications[1].map(\.id) == [horizontal.id])
        update(true)
        precondition(hit(50, 60) == nil)
        overlay.mouseDown(with: mouse(.leftMouseDown, 50, 60))
        overlay.mouseDragged(with: mouse(.leftMouseDragged, 50, 90))
        overlay.mouseUp(with: mouse(.leftMouseUp, 50, 90))
        precondition(publications.count == 2)
    }

    static func verifyComparison(in window: NSWindow, original: NSImage, comparison: NSImage) throws {
        let frame = NSRect(x: 0, y: 0, width: 490, height: 240)
        let view = NativeImageComparisonView(frame: frame)
        window.setContentSize(frame.size)
        window.contentView = view
        let receiver = ImageComparisonDropReceiver()
        view.dropReceiver = receiver
        let pasteboard = NSPasteboard.withUniqueName()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = directory.appendingPathComponent("reference@2x.tiff")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            pasteboard.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
        let data = comparison.tiffRepresentation!
        try data.write(to: url)
        var results: [ImageComparisonAsset] = []
        receiver.onAsset = { results.append($0) }
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        precondition(receiver.canReceive(pasteboard) && receiver.receive(pasteboard))
        precondition(results.last?.path == url.path && results.last?.metadata.scaleFactor == 2)
        pasteboard.clearContents()
        pasteboard.setString(url.path, forType: .string)
        precondition(receiver.canReceive(pasteboard) && receiver.receive(pasteboard))
        precondition(results.count == 2 && results.last?.path == url.path)
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .tiff)
        precondition(receiver.canReceive(pasteboard) && receiver.receive(pasteboard))
        precondition(results.count == 3 && results.last?.path == nil && results.last?.metadata.pixelWidth == 4)
        let jpeg = NSPasteboard.PasteboardType("public.jpeg")
        precondition(ImageComparisonDropReceiver.types.contains(jpeg))
        pasteboard.clearContents()
        let bitmap = NSBitmapImageRep(data: data)!
        pasteboard.setData(bitmap.representation(using: .jpeg, properties: [:]), forType: jpeg)
        precondition(receiver.canReceive(pasteboard) && receiver.receive(pasteboard))
        precondition(results.count == 4 && results.last?.metadata.pixelWidth == 4)
        pasteboard.clearContents()
        pasteboard.setString("invalid", forType: .string)
        precondition(!receiver.canReceive(pasteboard) && !receiver.receive(pasteboard))

        let before = NativeImageComparisonView.PhotoInfo(title: "Original", metadata: ImageMetadata(image: original, path: ""))
        let after = NativeImageComparisonView.PhotoInfo(title: "Compare", metadata: results[0].metadata)
        view.update(before: before, after: nil, splitOffset: 0, span: 490, ratio: 0.5, highlighted: true)
        view.layoutSubtreeIfNeeded()
        precondition(view.after.isHidden)
        precondition(view.hitTest(NSPoint(x: 90, y: 120)) == nil)
        precondition(view.hitTest(NSPoint(x: 245, y: 120)) === view.divider)
        precondition(view.hitTest(NSPoint(x: 360, y: 120)) != nil)
        view.update(before: before, after: after, splitOffset: 0, span: 490, ratio: 0.5, highlighted: false)
        view.layoutSubtreeIfNeeded()
        precondition(!view.after.isHidden && view.after.contentView != nil)
        precondition(view.hitTest(NSPoint(x: 360, y: 120)) == nil)

        func mouse(_ type: NSEvent.EventType, x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(NSPoint(x: x, y: 120), to: nil),
                               modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        var ratio: CGFloat = 0.5
        view.divider.onRatio = { updated in
            ratio = updated
            view.update(before: before, after: after, splitOffset: 490 * (ratio - 0.5),
                        span: 490, ratio: ratio, highlighted: false)
            view.layoutSubtreeIfNeeded()
        }
        view.divider.mouseDown(with: mouse(.leftMouseDown, x: 245))
        view.divider.mouseDragged(with: mouse(.leftMouseDragged, x: 343))
        precondition(abs(ratio - 0.7) < 0.001)
        precondition(abs(view.divider.frame.midX - 343) < 0.001)
        view.divider.mouseUp(with: mouse(.leftMouseUp, x: 489))
        precondition(ratio == 0.95)
    }

    static func verifyToolbar(in window: NSWindow, metadata: ImageMetadata) {
        let frame = NSRect(x: 0, y: 0, width: 760, height: 32)
        let toolbar = NativeImageToolbar(frame: frame)
        window.setContentSize(frame.size)
        window.contentView = toolbar
        toolbar.update(zoom: "100%", metadata: metadata, active: [.actual, .compare], buildEnabled: false)
        toolbar.layoutSubtreeIfNeeded()
        precondition(toolbar.subviews.contains { $0 is NSGlassEffectView })
        precondition(toolbar.overflowMenu().items.isEmpty)
        let label = toolbar.subviews.compactMap { $0 as? NSTextField }.first!
        precondition(!label.isHidden && label.stringValue.contains("4 × 2"))

        var invoked: NativeImageToolbar.Control?
        toolbar.onAction = { invoked = $0 }
        toolbar.buildMenu = { control in
            guard control == .rulers else { return nil }
            let menu = NSMenu()
            menu.addItem(NativeMenuAction.item(title: L10n.t("Show Rulers"), checked: true) {})
            return menu
        }
        window.setContentSize(NSSize(width: 190, height: 32))
        toolbar.layoutSubtreeIfNeeded()
        precondition(label.isHidden)
        let overflow = toolbar.overflowMenu()
        let compare = overflow.items.first { $0.title == L10n.t("Compare Mode") }!
        let build = overflow.items.first { $0.title == L10n.t("Image Build & Export") }!
        let rulers = overflow.items.first { $0.title == L10n.t("Rulers & Guides") }!
        precondition(compare.state == .on && !build.isEnabled && rulers.submenu?.items.first?.state == .on)
        precondition(NSApp.sendAction(compare.action!, to: compare.target, from: compare))
        precondition(invoked == .compare)

        window.setContentSize(frame.size)
        toolbar.layoutSubtreeIfNeeded()
        precondition(toolbar.overflowMenu().items.isEmpty && !label.isHidden)
    }

    static func image(_ makeColor: (Int, Int) -> NSColor) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 2, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<2 {
            for x in 0..<4 {
                let color = makeColor(x, y).usingColorSpace(.deviceRGB)!
                var samples = [UInt(color.redComponent * 255), UInt(color.greenComponent * 255),
                               UInt(color.blueComponent * 255), 255]
                rep.setPixel(&samples, atX: x, y: y)
            }
        }
        rep.size = NSSize(width: 4, height: 2)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
