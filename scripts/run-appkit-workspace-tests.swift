import AppKit
import Combine

/// 用生产 PaneNode/PaneTab 和真实 NSView 验证分屏；内容后端用可计数的原生视图隔离。
@main
struct AppKitWorkspaceTests {
    @MainActor
    final class Surface: NSView, PaneContentSurface {
        var surfaceView: NSView { self }
        var actions = PaneContentActions()
        var visible = true
        func update(isFocused: Bool, hasMultiplePanes: Bool, actions: PaneContentActions) { self.actions = actions }
        func setVisible(_ visible: Bool) { self.visible = visible }
    }

    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        let first = FileTab("First.swift")
        let second = FileTab("Second.swift")
        let tab = PaneTab(content: .file(first))
        let firstID = tab.focusedPaneID
        let secondPane = Pane(content: .file(second))
        tab.split(secondPane, toward: .right)
        let drag = TabSplitDragController()
        let root = PaneWorkspaceView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
        var surfaces: [UUID: Surface] = [:]
        var creations = 0
        root.makeSurface = { content, _, _, _ in
            let surface = Surface()
            surfaces[content.id] = surface
            creations += 1
            return surface
        }
        var requestedEdge: PaneDropEdge?
        root.actions.onSplit = { requestedEdge = $0 }
        let window = NSWindow(contentRect: root.bounds, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = root
        root.globalOrigin = NSPoint(x: 100, y: 50)
        root.configure(tab: tab, splitDrag: drag)
        root.layoutSubtreeIfNeeded()
        precondition(creations == 2)
        let initialFirst = surfaces[first.id]!
        let initialSecond = surfaces[second.id]!
        let initialFrame = initialFirst.superview!.frame
        precondition(initialFrame.minX == 10 && initialFrame.minY == 10)
        precondition(drag.paneFrames[firstID] == initialFrame.offsetBy(dx: 100, dy: 50))

        guard let divider = root.subviews.first(where: { $0 is PaneDividerView }) as? PaneDividerView,
              let placement = tab.layout.geometry(in: root.bounds.insetBy(dx: 10, dy: 10), gap: 10).dividers.first else {
            fatalError("Missing native divider")
        }
        var publications = 0
        let observation = tab.$layout.dropFirst().sink { _ in publications += 1 }
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 500, y: 300), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        divider.mouseDown(with: down)
        for delta in 1...100 {
            let event = NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: 500 + delta, y: 300), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: delta, clickCount: 1, pressure: 1)!
            divider.mouseDragged(with: event)
            root.layoutSubtreeIfNeeded()
        }
        precondition(publications == 0, "Divider must not publish the model during drag")
        precondition(initialFirst.superview!.frame.width > initialFrame.width)
        precondition(creations == 2, "Resize must reuse pane surfaces")
        divider.mouseUp(with: down)
        precondition(publications == 1, "Release must commit the split exactly once")
        precondition(abs(tab.layout.fraction(of: placement.id)! - (0.5 + 100 / placement.availableLength)) < 0.0001)
        await settle(root)
        precondition(surfaces[first.id] === initialFirst && surfaces[second.id] === initialSecond)

        // 原生菜单动作先聚焦所属 pane，再把操作交给外层管理器。
        initialFirst.actions.onSplit(.bottom)
        precondition(tab.focusedPaneID == firstID && requestedEdge == .bottom)
        await settle(root)
        tab.toggleZoom()
        await settle(root)
        precondition(!initialSecond.visible && initialFirst.visible)
        precondition(drag.paneFrames.count == 1)
        tab.toggleZoom()
        await settle(root)
        precondition(initialSecond.visible && creations == 2)

        // 取消拖动必须恢复已提交尺寸，保留终端/编辑器身份。
        let beforeCancel = initialFirst.superview!.frame
        root.resize(placement.id, translation: -1000, available: placement.availableLength)
        root.layoutSubtreeIfNeeded()
        root.cancelInteractions()
        root.layoutSubtreeIfNeeded()
        precondition(initialFirst.superview!.frame == beforeCancel)
        precondition(publications == 1)

        // 拖动原生标题栏，将左侧 pane 移到右侧；内容视图保持原身份。
        let firstTile = initialFirst.superview!
        let header = firstTile.subviews.first { String(describing: type(of: $0)) == "PaneHeaderStrip" }!
        let sourcePoint = header.convert(NSPoint(x: 20, y: 4), to: nil)
        let targetFrame = initialSecond.superview!.frame
        let targetPoint = root.convert(NSPoint(x: targetFrame.maxX - 8, y: targetFrame.midY), to: nil)
        func mouse(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        header.mouseDown(with: mouse(.leftMouseDown, at: sourcePoint))
        header.mouseDragged(with: mouse(.leftMouseDragged, at: targetPoint))
        header.mouseUp(with: mouse(.leftMouseUp, at: targetPoint))
        await settle(root)
        precondition(tab.allPanes.map(\.id) == [secondPane.id, firstID])
        precondition(tab.focusedPaneID == firstID && creations == 2)
        precondition(surfaces[first.id] === initialFirst && surfaces[second.id] === initialSecond)

        let replacement = FileTab("Replacement.swift")
        tab.replaceContent(in: firstID, with: .file(replacement))
        await settle(root)
        precondition(initialFirst.window == nil && !initialFirst.visible)
        precondition(surfaces[second.id] === initialSecond && creations == 3)
        precondition(tab.removePane(secondPane.id))
        await settle(root)
        precondition(initialSecond.window == nil && !initialSecond.visible)
        precondition(root.subviews.allSatisfy { !($0 is PaneDividerView) })
        precondition(drag.paneFrames.count == 1)

        root.detach()
        precondition(drag.paneFrames.isEmpty)
        precondition(surfaces[replacement.id]?.visible == false)
        observation.cancel()
        window.orderOut(nil)
        print("PASS: native divider mouse events, single commit, view reuse, zoom, native pane movement, pane replacement/removal, frame coordinates, cancellation")
    }

    @MainActor
    private static func settle(_ view: NSView) async {
        try? await Task.sleep(for: .milliseconds(30))
        view.layoutSubtreeIfNeeded()
    }
}
