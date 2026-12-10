import AppKit

/// 独立编辑草稿，提交前不触碰采样配置；关闭面板时可以取消 sheet。
final class SystemSiteEditor: NSObject, NSTextFieldDelegate {
    let alert = NSAlert()
    let nameField = NSTextField(string: "")
    let urlField = NSTextField(string: "https://")
    let methodControl = NSSegmentedControl(labels: ["GET", "HEAD"], trackingMode: .selectOne, target: nil, action: nil)
    private let commit: (String, String, ReachabilityHTTPMethod) -> Void
    init(site: SystemReachabilityItem?, commit: @escaping (String, String, ReachabilityHTTPMethod) -> Void) {
        self.commit = commit
        super.init()
        alert.messageText = L10n.t(site == nil ? "Add Site" : "Edit Site")
        alert.addButton(withTitle: L10n.t(site == nil ? "Add" : "Save"))
        alert.addButton(withTitle: L10n.t("Cancel"))
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 100))
        nameField.stringValue = site?.name ?? ""
        urlField.stringValue = site?.url ?? "https://"
        nameField.placeholderString = L10n.t("Name")
        urlField.placeholderString = L10n.t("URL")
        nameField.setAccessibilityLabel(L10n.t("Name"))
        urlField.setAccessibilityLabel(L10n.t("URL"))
        methodControl.setAccessibilityLabel(L10n.t("HTTP method"))
        methodControl.selectedSegment = site?.method == .head ? 1 : 0
        for (index, field) in [urlField, nameField].enumerated() {
            field.frame = NSRect(x: 0, y: 38 + CGFloat(index) * 32, width: 320, height: 24)
            field.delegate = self
            content.addSubview(field)
        }
        methodControl.frame = NSRect(x: 0, y: 0, width: 320, height: 26)
        content.addSubview(methodControl)
        alert.accessoryView = content
        alert.window.initialFirstResponder = nameField
        validate()
    }
    func controlTextDidChange(_ obj: Notification) { validate() }
    private func validate() { alert.buttons.first?.isEnabled = draft != nil }
    var draft: (String, String, ReachabilityHTTPMethod)? {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !url.isEmpty else { return nil }
        return (name, url, methodControl.selectedSegment == 1 ? .head : .get)
    }
    func present(on window: NSWindow, finished: @escaping () -> Void) {
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn, let self, let draft = self.draft { self.commit(draft.0, draft.1, draft.2) }
            finished()
        }
    }
    func cancel() {
        if let parent = alert.window.sheetParent { parent.endSheet(alert.window, returnCode: .alertSecondButtonReturn) }
    }
}
