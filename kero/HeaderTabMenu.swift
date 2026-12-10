import AppKit

enum HeaderTabMenu {
    static func make(project: Project, tab: PaneTab, rename: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ key: String, enabled: Bool = true, _ action: @escaping () -> Void) {
            let item = NativeMenuAction.item(title: L10n.t(key)) { [weak project, weak tab] in
                guard let project, let tab, project.tabs.contains(where: { $0 === tab }) else { return }
                action()
            }
            item.isEnabled = enabled
            menu.addItem(item)
        }
        add("Rename…", rename)
        if tab.customName != nil { add("Use Automatic Title") { tab.customName = nil } }
        let idle = NSMenu()
        let settings = AppSettings.shared
        for style in ZshIdleTitleStyle.allCases {
            idle.addItem(NativeMenuAction.item(title: style.displayName, checked: settings.zshIdleTitleStyle == style) {
                settings.zshIdleTitleStyle = style
            })
        }
        let idleItem = NSMenuItem(title: L10n.t("Zsh Idle title"), action: nil, keyEquivalent: "")
        idleItem.submenu = idle
        menu.addItem(idleItem)
        menu.addItem(.separator())
        if case .file(let file) = tab.focusedContent {
            add("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) }
            add("Copy Absolute Path") { copy(file.path) }
            add("Copy Relative Path") {
                let root = project.projectDirectory
                let prefix = root.hasSuffix("/") ? root : root + "/"
                copy(file.path == root ? "." : (file.path.hasPrefix(prefix) ? String(file.path.dropFirst(prefix.count)) : file.path))
            }
            menu.addItem(.separator())
        }
        if case .browser(let browser) = tab.focusedContent, !browser.urlString.isEmpty {
            add("Open in Default Browser", enabled: browser.shareURL != nil) { browser.openInDefaultBrowser() }
            add("Copy Address") { browser.copyAddress() }
            menu.addItem(.separator())
        }
        add("Close") { project.close(tab) }
        add("Close Others", enabled: project.tabs.count > 1) { project.closeOthers(tab) }
        add("Close Tabs to the Right", enabled: project.tabs.last?.id != tab.id) { project.closeToRight(of: tab) }
        menu.addItem(.separator())
        add("Close Files", enabled: project.hasFiles) { project.closeFiles() }
        add("Close Diffs", enabled: project.hasDiffs) { project.closeDiffs() }
        add("Close Empty Tabs", enabled: project.hasEmptyTabs) { project.closeEmptyTabs() }
        menu.addItem(.separator())
        add("Close All") { project.closeAll() }
        return menu
    }

    private static func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}
