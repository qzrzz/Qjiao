import AppKit
import Combine

@MainActor
enum CommandPaletteCommands {
    static func commands(for manager: TerminalManager, showSettings: @escaping () -> Void) -> [PaletteCommand] {
        var items: [PaletteCommand] = [
            PaletteCommand(id: "new-session", title: L10n.t("New Session"), systemImage: "terminal", shortcut: "⌘T") {
                manager.newSession()
            },
            PaletteCommand(
                id: "new-browser-tab",
                title: L10n.t("New Browser Tab"),
                systemImage: "globe"
            ) {
                manager.newBrowserTab()
            },
            PaletteCommand(
                id: "new-browser-pane",
                title: L10n.t("New Browser Pane"),
                systemImage: "globe"
            ) {
                manager.newBrowserPane()
            },
            PaletteCommand(id: "clear-terminal", title: L10n.t("Clear Terminal"), systemImage: "eraser", shortcut: "⌘K") {
                manager.clearActiveTerminal()
            },
            PaletteCommand(id: "split-right", title: L10n.t("Split Right"), systemImage: "rectangle.split.2x1", shortcut: "⌘D") {
                manager.splitRight()
            },
            PaletteCommand(id: "split-left", title: L10n.t("Split Left"), systemImage: "rectangle.split.2x1") {
                manager.splitLeft()
            },
            PaletteCommand(id: "split-down", title: L10n.t("Split Down"), systemImage: "rectangle.split.1x2", shortcut: "⇧⌘D") {
                manager.splitDown()
            },
            PaletteCommand(id: "split-up", title: L10n.t("Split Up"), systemImage: "rectangle.split.1x2") {
                manager.splitUp()
            },
            PaletteCommand(id: "focus-pane-left", title: L10n.t("Focus Pane Left"), systemImage: "arrow.left", shortcut: "⌥⌘←") {
                manager.focusPaneLeft()
            },
            PaletteCommand(id: "focus-pane-right", title: L10n.t("Focus Pane Right"), systemImage: "arrow.right", shortcut: "⌥⌘→") {
                manager.focusPaneRight()
            },
            PaletteCommand(id: "focus-pane-up", title: L10n.t("Focus Pane Up"), systemImage: "arrow.up", shortcut: "⌥⌘↑") {
                manager.focusPaneUp()
            },
            PaletteCommand(id: "focus-pane-down", title: L10n.t("Focus Pane Down"), systemImage: "arrow.down", shortcut: "⌥⌘↓") {
                manager.focusPaneDown()
            },
            PaletteCommand(id: "focus-prev-pane", title: L10n.t("Focus Previous Pane"), systemImage: "arrow.backward.square", shortcut: "⌘[") {
                manager.focusPreviousPane()
            },
            PaletteCommand(id: "focus-next-pane", title: L10n.t("Focus Next Pane"), systemImage: "arrow.forward.square", shortcut: "⌘]") {
                manager.focusNextPane()
            },
            PaletteCommand(id: "toggle-pane-zoom", title: L10n.t("Toggle Pane Zoom"), systemImage: "arrow.up.left.and.arrow.down.right", shortcut: "⇧⌘↩") {
                manager.togglePaneZoom()
            },
            PaletteCommand(id: "equalize-panes", title: L10n.t("Equalize Panes"), systemImage: "rectangle.split.3x1", shortcut: "⌃⌘=") {
                manager.equalizePanes()
            },
            PaletteCommand(id: "resize-pane-up", title: L10n.t("Resize Pane Up"), systemImage: "arrow.up.to.line", shortcut: "⌃⌘↑") {
                manager.resizePaneUp()
            },
            PaletteCommand(id: "resize-pane-down", title: L10n.t("Resize Pane Down"), systemImage: "arrow.down.to.line", shortcut: "⌃⌘↓") {
                manager.resizePaneDown()
            },
            PaletteCommand(id: "resize-pane-left", title: L10n.t("Resize Pane Left"), systemImage: "arrow.left.to.line", shortcut: "⌃⌘←") {
                manager.resizePaneLeft()
            },
            PaletteCommand(id: "resize-pane-right", title: L10n.t("Resize Pane Right"), systemImage: "arrow.right.to.line", shortcut: "⌃⌘→") {
                manager.resizePaneRight()
            },
            PaletteCommand(id: "new-project", title: L10n.t("New Project"), systemImage: "folder.badge.plus", shortcut: "⌘N") {
                manager.newProject()
            },
            PaletteCommand(id: "close-tab", title: L10n.t("Close Tab"), systemImage: "xmark.square", shortcut: "⌘W") {
                manager.closeSelectedTab()
            },
            PaletteCommand(id: "save-file", title: L10n.t("Save File"), systemImage: "square.and.arrow.down", shortcut: "⌘S") {
                manager.saveSelectedFile()
            },
            PaletteCommand(id: "toggle-left-sidebar", title: L10n.t("Toggle Left Sidebar"), systemImage: "sidebar.left", shortcut: "⌘B") {
                manager.toggleLeftSidebar()
            },
            PaletteCommand(id: "toggle-sidebar", title: L10n.t("Toggle Right Sidebar"), systemImage: "sidebar.right", shortcut: "⇧⌘B") {
                manager.toggleSidebar()
            },
            PaletteCommand(id: "toggle-files", title: L10n.t("Toggle Files Panel"), systemImage: "doc.text", shortcut: "⇧⌘E") {
                manager.togglePanel(.files)
            },
            PaletteCommand(id: "toggle-git", title: L10n.t("Toggle Git Panel"), systemImage: "arrow.triangle.branch", shortcut: "⇧⌘G") {
                manager.togglePanel(.git)
            },
            PaletteCommand(id: "toggle-project", title: L10n.t("Toggle Project Panel"), systemImage: "shippingbox", shortcut: nil) {
                manager.togglePanel(.project)
            },
            PaletteCommand(id: "toggle-info", title: L10n.t("Toggle Info Panel"), systemImage: "info.circle", shortcut: "⇧⌘I") {
                manager.togglePanel(.info)
            },
            PaletteCommand(id: "next-tab", title: L10n.t("Next Tab"), systemImage: "arrow.right", shortcut: "⇧⌘]") {
                manager.selectNextTab()
            },
            PaletteCommand(id: "prev-tab", title: L10n.t("Previous Tab"), systemImage: "arrow.left", shortcut: "⇧⌘[") {
                manager.selectPreviousTab()
            },
            PaletteCommand(id: "next-project", title: L10n.t("Next Project"), systemImage: "arrow.right.square", shortcut: "⌥⌘]") {
                manager.selectNextProject()
            },
            PaletteCommand(id: "prev-project", title: L10n.t("Previous Project"), systemImage: "arrow.left.square", shortcut: "⌥⌘[") {
                manager.selectPreviousProject()
            },
        ]

        if let project = manager.selectedProject {
            items.append(
                PaletteCommand(id: "close-project", title: L10n.format("Close Project: %@", project.name), systemImage: "folder.badge.minus") {
                    manager.closeProject(project)
                }
            )
            items.append(
                PaletteCommand(id: "delete-project", title: L10n.format("Delete Project: %@", project.name), systemImage: "trash") {
                    manager.deleteProject(project)
                }
            )
        }

        let visible = manager.visibleProjects
        for project in manager.projects where project.id != manager.selectedProjectID {
            let visibleIndex = visible.firstIndex(where: { $0.id == project.id })
            items.append(
                PaletteCommand(
                    id: "switch-project-\(project.id)",
                    title: L10n.format("Switch to Project: %@", project.name),
                    systemImage: "folder",
                    shortcut: visibleIndex.flatMap { $0 < 9 ? "⌘\($0 + 1)" : nil }
                ) {
                    manager.revealProjectInSidebar(project)
                }
            )
        }

        items.append(
            PaletteCommand(id: "settings", title: L10n.t("Settings…"), systemImage: "gearshape", shortcut: "⌘,") {
                showSettings()
            }
        )
        return items
    }

    /// Every open terminal session across all projects, as a jump-to entry.
    /// The directory shows as a subtitle and the project name folds into the
    /// searchable text, so typing a repo or folder name finds its sessions.
    static func sessions(for manager: TerminalManager) -> [PaletteCommand] {
        manager.projects.flatMap { project in
            project.sessions.map { session in
                let directory = sessionDirectory(session)
                let search = [session.title, project.name, directory]
                    .compactMap { $0 }
                    .joined(separator: " ")
                return PaletteCommand(
                    id: "session-\(session.id)",
                    title: session.title,
                    systemImage: "terminal",
                    subtitle: directory,
                    section: .session,
                    searchText: search
                ) {
                    manager.revealSession(session)
                }
            }
        }
    }

    /// Tilde-abbreviated working directory for a session's subtitle, or nil
    /// when the shell hasn't reported one yet.
    private static func sessionDirectory(_ session: TerminalSession) -> String? {
        guard let dir = session.workingDirectory else { return nil }
        let path = URL(string: dir)?.path ?? dir
        guard !path.isEmpty else { return nil }
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + String(path.dropFirst(home.count)) }
        return path
    }

    /// 当前项目用于文件快速打开的根目录；主目录属于账户边界，不进行整目录索引。
    static func fileIndexRoot(for manager: TerminalManager) -> String? {
        guard let project = manager.selectedProject
        else { return nil }

        let root: String?
        if !project.projectDirectory.isEmpty,
           FileManager.default.fileExists(atPath: project.projectDirectory) {
            root = project.projectDirectory
        } else if let session = project.selectedSession {
            root = session.currentDirectoryPath
        } else {
            root = nil
        }
        guard let root, !root.isEmpty else { return nil }

        let standardizedRoot = URL(fileURLWithPath: root).standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        return standardizedRoot == home ? nil : root
    }

    static func makeModel(manager: TerminalManager, showSettings: @escaping () -> Void) -> CommandPaletteModel {
        let model = CommandPaletteModel(
            commands: { commands(for: manager, showSettings: showSettings) },
            sessions: { sessions(for: manager) },
            root: { fileIndexRoot(for: manager) },
            openFile: { manager.openFile($0) }
        )
        model.observe(manager.objectWillChange.eraseToAnyPublisher())
        model.observe(L10n.shared.objectWillChange.eraseToAnyPublisher())
        return model
    }
}
