import AppKit
import Combine

/// 菜单按当前按键窗口校验命令，菜单关闭时不会因终端输出重建。
final class QjiaoMenuController: NSObject, NSMenuDelegate {
    private let windows: QjiaoWindowCoordinator
    private let updater = Updater.shared
    private var localeObserver: AnyCancellable?
    private var projectItems: [NSMenuItem] = []
    private var tabItems: [NSMenuItem] = []
    private weak var projectsMenu: NSMenu?
    private weak var tabsMenu: NSMenu?
    private weak var gitMenu: NSMenu?
    private weak var clearGitPath: NSMenuItem?

    private let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
    private let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
    private let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
    private let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)

    init(windows: QjiaoWindowCoordinator) { self.windows = windows; super.init() }

    func install() {
        rebuildMenu()
        localeObserver = L10n.shared.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.rebuildMenu() }
        }
    }

    private func rebuildMenu() {
        let bar = NSMenu()
        func append(_ menu: NSMenu) {
            let parent = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            parent.submenu = menu
            bar.addItem(parent)
        }
        append(appMenu())
        append(fileMenu())
        append(editMenu())
        append(viewMenu())
        append(makeGitMenu())
        append(makeProjectsMenu())
        append(browserMenu())
        append(makeTabsMenu())

        let window = menu("Window", [
            standard("Minimize", "performMiniaturize:", key: "m"),
            standard("Zoom", "performZoom:"),
            .separator(),
            standard("Bring All to Front", "arrangeInFront:"),
        ])
        append(window)
        let help = menu("Help", [
            command("Diagnostics…", run: { DiagnosticsWindowController.shared.present() }),
        ])
        append(help)
        NSApp.mainMenu = bar
        NSApp.windowsMenu = window
        for item in NSApp.windows where (item.isVisible || item.isMiniaturized) && !item.isExcludedFromWindowsMenu && !item.title.isEmpty {
            NSApp.addWindowsItem(item, title: item.title, filename: false)
        }
        NSApp.helpMenu = help
    }

    private func appMenu() -> NSMenu {
        let services = menu("Services", [])
        let servicesItem = NSMenuItem(title: services.title, action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        return menu("Qjiao", [
            standard("About Qjiao", "orderFrontStandardAboutPanel:"),
            command("Check for Updates…", enabled: { [weak self] in self?.updater.canCheckForUpdates == true }) {
                [weak self] in self?.updater.checkForUpdates()
            },
            .separator(),
            command("Settings…", key: ",") { [weak windows] in windows?.openSettings() },
            .separator(),
            servicesItem,
            .separator(),
            standard("Hide Qjiao", "hide:", key: "h"),
            standard("Hide Others", "hideOtherApplications:", key: "h", flags: [.command, .option]),
            standard("Show All", "unhideAllApplications:"),
            .separator(),
            standard("Quit Qjiao", "terminate:", key: "q"),
        ])
    }

    private func fileMenu() -> NSMenu {
        menu("File", [
            action("New Project", key: "n") { $0.newProject() },
            action("New Session", key: "t") { $0.newSession() },
            action("New Browser Tab") { $0.newBrowserTab() },
            command("New Window", key: "n", flags: [.command, .shift]) { [weak windows] in windows?.openMainWindow() },
            command("Close Pane", key: "w", enabled: { NSApp.keyWindow != nil }) { [weak windows] in
                if let manager = windows?.focusedManager, manager.selectedProject != nil {
                    manager.closeSelectedTab()
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            },
            .separator(),
            action("Save", key: "s") { $0.saveSelectedFile() },
            command("Auto Save", checked: { AppSettings.shared.isAutoSaveEnabled }) {
                let settings = AppSettings.shared
                settings.setAutoSaveEnabled(!settings.isAutoSaveEnabled)
            },
        ])
    }

    private func editMenu() -> NSMenu {
        let find = NSMenuItem(title: L10n.t("Find"), action: nil, keyEquivalent: "")
        find.submenu = menu("Find", [
            action("Search in Files…", key: "f", flags: [.command, .shift], when: { $0.selectedProject != nil }) {
                $0.openSearchInFiles()
            },
            .separator(),
            action("Find…", key: "f", when: { $0.canFind }) { $0.performFindAction(.show) },
            action("Find and Replace…", key: "f", flags: [.command, .option], when: { $0.canReplace }) { $0.performFindAction(.replace) },
            action("Find Next", key: "g", when: { $0.canFind }) { $0.performFindAction(.next) },
            action("Find Previous", when: { $0.canFind }) { $0.performFindAction(.previous) },
            action("Use Selection for Find", key: "e", when: { $0.canFind }) { $0.performFindAction(.useSelection) },
        ])
        return menu("Edit", [
            standard("Undo", "undo:", key: "z"),
            standard("Redo", "redo:", key: "z", flags: [.command, .shift]),
            .separator(),
            standard("Cut", "cut:", key: "x"),
            standard("Copy", "copy:", key: "c"),
            standard("Paste", "paste:", key: "v"),
            standard("Paste and Match Style", "pasteAsPlainText:", key: "v", flags: [.command, .option, .shift]),
            standard("Delete", "delete:"),
            standard("Select All", "selectAll:", key: "a"),
            .separator(),
            find,
            .separator(),
            action("Clear Terminal", key: "k", when: { $0.canClearActiveTerminal }) { $0.clearActiveTerminal() },
        ])
    }

    private func viewMenu() -> NSMenu {
        menu("View", [
            action("Command Palette…", key: "p") { $0.toggleCommandPalette() },
            .separator(),
            action("Toggle Left Sidebar", key: "b") { $0.toggleLeftSidebar() },
            action("Toggle Right Sidebar", key: "b", flags: [.command, .shift], when: { $0.selectedProject != nil }) {
                $0.toggleSidebar()
            },
            action("Toggle Files Panel", key: "e", flags: [.command, .shift], when: { $0.selectedProject != nil }) {
                $0.togglePanel(.files)
            },
            action("Toggle Git Panel", key: "g", flags: [.command, .shift], when: { $0.selectedProject != nil }) {
                $0.togglePanel(.git)
            },
            action("Toggle Info Panel", key: "i", flags: [.command, .shift], when: { $0.selectedProject != nil }) {
                $0.togglePanel(.info)
            },
            .separator(),
            standard("Enter Full Screen", "toggleFullScreen:", key: "f", flags: [.command, .control]),
        ])
    }

    private func makeGitMenu() -> NSMenu {
        let clear = action("Clear Custom Git Repository Path", when: { $0.selectedProject?.customGitPath != nil }) {
            $0.clearCustomGitRepositoryPath()
        }
        let menu = menu("Git", [
            action("Specify Git Repository Path…", when: { $0.selectedProject != nil }) {
                $0.selectCustomGitRepositoryPath()
            },
            clear,
        ])
        menu.delegate = self
        gitMenu = menu
        clearGitPath = clear
        return menu
    }

    private func makeProjectsMenu() -> NSMenu {
        projectItems = (0..<9).map { index in
            let item = action("", key: String(index + 1), when: { $0.visibleProjects.indices.contains(index) }) {
                $0.selectProject(index: index)
            }
            item.allowsKeyEquivalentWhenHidden = true
            return item
        }
        let menu = menu("Projects", [
            action("Next Project", key: "]", flags: [.command, .option]) { $0.selectNextProject() },
            action("Previous Project", key: "[", flags: [.command, .option]) { $0.selectPreviousProject() },
            .separator(),
        ] + projectItems)
        menu.delegate = self
        projectsMenu = menu
        return menu
    }

    private func browserMenu() -> NSMenu {
        menu("Browser", [
            action("Focus Address Bar", key: "l", when: { $0.hasSelectedBrowser }) { $0.focusBrowserAddressBar() },
            action("Reload Page", key: "r", when: { $0.hasSelectedBrowser }) { $0.reloadSelectedBrowser() },
            action("Stop Loading", when: { $0.hasSelectedBrowser }) { $0.stopSelectedBrowser() },
            .separator(),
            action("Copy Address", when: { $0.hasSelectedBrowser }) { $0.copySelectedBrowserAddress() },
            action("Open in Default Browser", when: { $0.hasSelectedBrowser }) { $0.openSelectedPageInDefaultBrowser() },
        ])
    }

    private func makeTabsMenu() -> NSMenu {
        let directional: NSEvent.ModifierFlags = [.command, .option]
        let resize: NSEvent.ModifierFlags = [.command, .control]
        let resizeItem = NSMenuItem(title: L10n.t("Resize Pane"), action: nil, keyEquivalent: "")
        resizeItem.submenu = menu("Resize Pane", [
            action("Up", key: up, flags: resize, when: { $0.hasSplitPanes }) { $0.resizePaneUp() },
            action("Down", key: down, flags: resize, when: { $0.hasSplitPanes }) { $0.resizePaneDown() },
            action("Left", key: left, flags: resize, when: { $0.hasSplitPanes }) { $0.resizePaneLeft() },
            action("Right", key: right, flags: resize, when: { $0.hasSplitPanes }) { $0.resizePaneRight() },
        ])
        tabItems = (0..<9).map { index in
            let item = action("", key: String(index + 1), flags: [.control], when: {
                $0.selectedProject?.tabs.indices.contains(index) == true
            }) { $0.selectTab(index: index) }
            item.allowsKeyEquivalentWhenHidden = true
            return item
        }
        let menu = menu("Tabs", [
            action("Split Right", key: "d", when: { $0.canSplit }) { $0.splitRight() },
            action("Split Down", key: "d", flags: [.command, .shift], when: { $0.canSplit }) { $0.splitDown() },
            action("Split Left", when: { $0.canSplit }) { $0.splitLeft() },
            action("Split Up", when: { $0.canSplit }) { $0.splitUp() },
            .separator(),
            action("Focus Pane Left", key: left, flags: directional) { $0.focusPaneLeft() },
            action("Focus Pane Right", key: right, flags: directional) { $0.focusPaneRight() },
            action("Focus Pane Up", key: up, flags: directional) { $0.focusPaneUp() },
            action("Focus Pane Down", key: down, flags: directional) { $0.focusPaneDown() },
            action("Focus Previous Pane", key: "[") { $0.focusPreviousPane() },
            action("Focus Next Pane", key: "]") { $0.focusNextPane() },
            .separator(),
            action("Toggle Pane Zoom", key: "\r", flags: [.command, .shift], when: { $0.hasSplitPanes }) { $0.togglePaneZoom() },
            action("Equalize Panes", key: "=", flags: resize, when: { $0.hasSplitPanes }) { $0.equalizePanes() },
            resizeItem,
            .separator(),
            action("Next Tab", key: "]", flags: [.command, .shift]) { $0.selectNextTab() },
            action("Previous Tab", key: "[", flags: [.command, .shift]) { $0.selectPreviousTab() },
            .separator(),
        ] + tabItems)
        menu.delegate = self
        tabsMenu = menu
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let manager = windows.focusedManager
        if menu === projectsMenu {
            let projects = manager?.visibleProjects ?? []
            for (index, item) in projectItems.enumerated() {
                item.isHidden = !projects.indices.contains(index)
                if !item.isHidden { item.title = projects[index].name }
            }
        } else if menu === tabsMenu {
            let tabs = manager?.selectedProject?.tabs ?? []
            for (index, item) in tabItems.enumerated() {
                item.isHidden = !tabs.indices.contains(index)
                if !item.isHidden { item.title = tabs[index].displayTitle ?? L10n.format("Tab %d", index + 1) }
            }
        } else if menu === gitMenu {
            clearGitPath?.isHidden = manager?.selectedProject?.customGitPath == nil
        }
    }

    private func menu(_ key: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: L10n.t(key))
        items.forEach { menu.addItem($0) }
        return menu
    }

    private func standard(_ title: String, _ selector: String, key: String = "",
                          flags: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: L10n.t(title), action: Selector(selector), keyEquivalent: key)
        item.keyEquivalentModifierMask = flags
        return item
    }

    private func action(_ title: String, key: String = "", flags: NSEvent.ModifierFlags = [.command],
                        when: @escaping (TerminalManager) -> Bool = { _ in true },
                        run: @escaping (TerminalManager) -> Void) -> NSMenuItem {
        command(title, key: key, flags: flags, enabled: { [weak windows] in
            windows?.focusedManager.map(when) == true
        }) { [weak windows] in
            guard let manager = windows?.focusedManager, when(manager) else { return }
            run(manager)
        }
    }

    private func command(_ title: String, key: String = "", flags: NSEvent.ModifierFlags = [.command],
                         enabled: @escaping () -> Bool = { true }, checked: (() -> Bool)? = nil,
                         run: @escaping () -> Void) -> NSMenuItem {
        let target = QjiaoMenuTarget(enabled: enabled, checked: checked, run: run)
        let item = NSMenuItem(title: L10n.t(title), action: #selector(QjiaoMenuTarget.invoke), keyEquivalent: key)
        item.target = target
        item.representedObject = target
        item.keyEquivalentModifierMask = flags
        return item
    }
}

private final class QjiaoMenuTarget: NSObject, NSMenuItemValidation {
    private let enabled: () -> Bool
    private let checked: (() -> Bool)?
    private let run: () -> Void

    init(enabled: @escaping () -> Bool, checked: (() -> Bool)?, run: @escaping () -> Void) {
        self.enabled = enabled
        self.checked = checked
        self.run = run
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let checked { menuItem.state = checked() ? .on : .off }
        return enabled()
    }

    @objc func invoke() { if enabled() { run() } }
}
