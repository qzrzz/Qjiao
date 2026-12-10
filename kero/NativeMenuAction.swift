import AppKit

/// 原生菜单持有独立动作，菜单存续期间不随行视图复用改换目标。
final class NativeMenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
    static func item(title: String, checked: Bool = false, action: @escaping () -> Void) -> NSMenuItem {
        let handler = NativeMenuAction(action)
        let item = NSMenuItem(title: title, action: #selector(NativeMenuAction.invoke), keyEquivalent: "")
        item.target = handler
        item.representedObject = handler
        item.state = checked ? .on : .off
        return item
    }
}
