import AppKit

struct NativeFileTreeMenus {
    let model: FileTreeModel
    let manager: TerminalManager
    let git: GitStatusModel
    let session: TerminalSession?
    let visible: [FileTreeModel.Item]
    let openFile: (String) -> Void
    let openToSide: (String) -> Void
    var onImageBuild: (([String]) -> Void)?

    func menu(for item: FileTreeModel.Item?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let root = model.rootPath
        let targets = item.map {
            model.isSelected($0.path) && model.selectedPaths.count > 1 ? model.selectedItems : [$0]
        } ?? []
        let paths = targets.map(\.path)
        let files = targets.filter { !$0.isDirectory }
        let single = targets.count == 1 ? targets[0] : nil

        func add(_ title: String, to parent: NSMenu, icon: String? = nil, checked: Bool = false,
                 enabled: Bool = true, _ action: @escaping () -> Void) {
            let entry = NativeMenuAction.item(title: title, checked: checked) {
                guard enabled, root == model.rootPath else { return }
                if let item {
                    let all = Set(model.items.lazy.filter { !$0.isLoading && !$0.isDraft }.map(\.path))
                    guard all.contains(item.path), paths.allSatisfy(all.contains) else { return }
                    model.prepareContextSelection(for: item)
                }
                action()
            }
            entry.image = icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            entry.isEnabled = enabled
            parent.addItem(entry)
        }

        func add(_ title: String, icon: String? = nil, enabled: Bool = true, _ action: @escaping () -> Void) {
            add(title, to: menu, icon: icon, enabled: enabled, action)
        }

        guard let item else {
            guard !root.isEmpty else { return menu }
            add(L10n.t("Refresh")) { model.forceReload() }
            menu.addItem(.separator())
            add(L10n.t("New File…")) { model.beginNewFile(in: root) }
            add(L10n.t("New Folder…")) { model.beginNewFolder(in: root) }
            add(L10n.t("Select All")) { model.selectAllVisible(visibleItems: visible) }
            if FileTreeModel.canPasteFromPasteboard {
                add(L10n.t("Paste")) { model.pasteFromPasteboard() }
            }
            menu.addItem(.separator())
            add(L10n.t("Reveal in Finder"), icon: "finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root)]) }
            add(L10n.t("Open in Terminal"), icon: "terminal") { manager.newSession(directory: root) }
            return menu
        }

        if !files.isEmpty {
            add(files.count == 1 ? L10n.t("Open") : L10n.format("Open %d Files", files.count)) {
                for file in files { openFile(file.path) }
            }
        }
        if let single, !single.isDirectory {
            add(L10n.t("Open to the Side")) { openToSide(single.path) }
            add(L10n.t("Open in Hex Editor"), icon: "number") { manager.openFileInHexEditor(single.path) }
        }
        add(L10n.t("Open in Default App")) {
            for path in paths { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
        add(L10n.t("Reveal in Finder"), icon: "finder") {
            NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
        }
        add(L10n.t("Open in Terminal"), icon: "terminal") {
            let target = single ?? item
            manager.newSession(directory: target.isDirectory ? target.path : (target.path as NSString).deletingLastPathComponent)
        }

        if let single, !single.isDirectory {
            if single.name.lowercased() == "package.json" {
                menu.addItem(.separator())
                let title = L10n.t("npm scripts")
                let child = NSMenu(title: title)
                child.autoenablesItems = false
                let placeholder = NSMenuItem()
                placeholder.isEnabled = false
                child.addItem(placeholder)
                let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                parent.image = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
                parent.submenu = child
                let loader = FileScriptsMenuLoader { submenu in
                    let directory = (single.path as NSString).deletingLastPathComponent
                    let scripts = PackageJSONScriptsCache.scripts(at: single.path)
                    if scripts.isEmpty {
                        let item = NSMenuItem(title: L10n.t("No package scripts in package.json"), action: nil, keyEquivalent: "")
                        submenu.addItem(item)
                    }
                    for script in scripts {
                        add(script.name, to: submenu) { manager.runPackageScript(script.name, directory: directory) }
                        submenu.items.last?.toolTip = script.command
                    }
                }
                parent.representedObject = loader
                child.delegate = loader
                menu.addItem(parent)
            }
            if ScriptRunner.shared.canRun(filePath: single.path) {
                menu.addItem(.separator())
                add(L10n.t("Run"), icon: "play.fill") {
                    do { try ScriptRunner.shared.run(filePath: single.path, modifier: .none, manager: manager) }
                    catch { NSAlert(error: error).runModal() }
                }
                let submenu = NSMenu(title: L10n.t("Run with..."))
                submenu.autoenablesItems = false
                let supported = ScriptRunner.shared.supportedModifiers(filePath: single.path)
                for (name, modifier) in [("Run with time", ScriptRunModifier.time), ("Run with --inspect", .inspect),
                                         ("Run with --inspect-brk", .inspectBrk), ("Run with --prof", .prof)] {
                    add(L10n.t(name), to: submenu, enabled: supported.contains(modifier)) {
                        do { try ScriptRunner.shared.run(filePath: single.path, modifier: modifier, manager: manager) }
                        catch { NSAlert(error: error).runModal() }
                    }
                }
                let parent = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
                parent.submenu = submenu
                menu.addItem(parent)
            }
        }

        let images = files.map(\.path).filter { ImageBuild.supportsImageExtension(($0 as NSString).pathExtension) }
        if let onImageBuild, !images.isEmpty {
            menu.addItem(.separator())
            add(images.count == 1 ? L10n.t("Image Build…") : L10n.format("Image Build (%d)…", images.count)) {
                onImageBuild(images)
            }
            menu.items.last?.image = NSImage(named: "ImageBuild")
        }

        menu.addItem(.separator())
        add(L10n.t(paths.count == 1 ? "Copy Path" : "Copy Paths")) { copy(paths.joined(separator: "\n")) }
        add(L10n.t(paths.count == 1 ? "Copy Relative Path" : "Copy Relative Paths")) {
            let prefix = root.hasSuffix("/") ? root : root + "/"
            copy(paths.map { path in
                if path == root { return "." }
                return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
            }.joined(separator: "\n"))
        }
        add(paths.count == 1 ? L10n.t("Copy") : L10n.format("Copy %d Items", paths.count)) { model.copyToPasteboard(paths: paths) }
        if FileTreeModel.canPasteFromPasteboard {
            add(L10n.t("Paste")) { model.pasteFromPasteboard(into: model.pasteDestinationDirectory(for: item)) }
        }

        if let single, single.isDirectory {
            menu.addItem(.separator())
            add(L10n.t("cd Here")) { session?.sendCommand("cd " + rightSidebarShellQuote(single.path) + "\n") }
            add(L10n.t("New File…")) { model.beginNewFile(in: single.path) }
            add(L10n.t("New Folder…")) { model.beginNewFolder(in: single.path) }
        }
        let directories = targets.filter(\.isDirectory)
        if !directories.isEmpty {
            add(directories.count == 1 ? L10n.t("Calculate Size") : L10n.format("Calculate Size (%d)", directories.count)) {
                model.requestFolderSizes(for: directories.map(\.path), recalculate: true)
            }
        }
        menu.addItem(.separator())
        if let single { add(L10n.t("Rename")) { model.beginRename(single) } }
        add(paths.count == 1 ? L10n.t("Move to Trash") : L10n.format("Move %d Items to Trash", paths.count)) {
            model.moveToTrash(paths: Set(paths))
            git.refresh(includeDetails: false)
        }
        return menu
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// 将路径转义为可安全传给 shell 的单引号参数。
func rightSidebarShellQuote(_ path: String) -> String {
    "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

private final class FileScriptsMenuLoader: NSObject, NSMenuDelegate {
    private var load: ((NSMenu) -> Void)?
    init(_ load: @escaping (NSMenu) -> Void) { self.load = load }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let load else { return }
        self.load = nil
        menu.removeAllItems()
        load(menu)
    }
}
