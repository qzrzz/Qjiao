import AppKit

@MainActor
enum SessionInfoPanelContent {
    static func make(model: SessionInfoModel, manager: TerminalManager, projectID: UUID, prefersLight: Bool, runPackage: @escaping (String, UniversalScriptRunMode) -> Void, editPackage: @escaping () -> Void) -> SessionInfoContent {
        let directory = model.cwdPath
        let sessionID = manager.selectedProject?.selectedSession?.id
        let shellPid = model.shellPid
        let isCurrent = { manager.selectedProjectID == projectID && manager.selectedProject?.selectedSession?.id == sessionID && model.cwdPath == directory && model.shellPid == shellPid }
        let copy: (String) -> Void = { text in NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
        var content = SessionInfoContent()
        content.contextID = projectID.uuidString + ":" + (sessionID?.uuidString ?? "file") + ":" + directory
        content.header.title = model.shellName.isEmpty ? L10n.t("Session") : model.shellName
        content.header.subtitle = shellPid > 0 ? "pid \(shellPid)" : nil
        content.header.path = directory
        content.header.displayedPath = directory.isEmpty ? "—" : (AppSettings.shared.displayShortDirPath ? (directory as NSString).abbreviatingWithTildeInPath : directory)
        let icon = headerIcon(manager: manager, prefersLight: prefersLight)
        content.header.icon = icon.0
        content.header.running = icon.1
        content.header.busy = model.isRefreshing
        content.refresh = { [weak model] in if isCurrent() { model?.refresh() } }
        content.copyPath = { if isCurrent() && !directory.isEmpty { copy(directory) } }
        content.revealPath = { if isCurrent() && !directory.isEmpty { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: directory)]) } }
        if let sessionID, let snapshot = AgentWatcher.shared.snapshot(for: sessionID), snapshot.status != .none, let kind = snapshot.kind { content.agent = .init(kind: kind, status: snapshot.status) }
        content.tools = tools(path: directory, manager: manager, prefersLight: prefersLight, isCurrent: isCurrent)
        content.tasks = TasksPanelContent.sections(model: model, projectID: projectID, manager: manager, isCurrent: isCurrent, runPackage: runPackage, editPackage: editPackage)
        content.processes = model.processes.map { process in
            SessionInfoProcessItem(data: process, kill: { force in
                guard isCurrent(), model.processes.contains(where: { $0.pid == process.pid && $0.executable == process.executable }) else { return }
                model.kill(process.pid, force: force)
            }, copy: copy)
        }
        content.ports = model.ports.map { port in
            SessionInfoPortItem(data: port, kill: { force in
                guard isCurrent(), model.ports.contains(where: { $0.id == port.id }) else { return }
                model.kill(port.pid, force: force)
            }, copy: copy, open: { if let url = port.url { NSWorkspace.shared.open(url) } })
        }
        return content
    }
    static func headerIcon(manager: TerminalManager, prefersLight: Bool) -> (NSImage?, Bool) {
        if let session = manager.selectedProject?.selectedSession {
            if let source = session.foregroundAppIcon {
                let icon = NativeTerminalAppIconView.presentation(source: source, size: 16, isDark: !prefersLight).image
                return (icon ?? NSImage(systemSymbolName: "terminal", accessibilityDescription: nil), false)
            }
            return (nil, manager.isRightSidebarCommandRunning(sessionID: session.id))
        }
        if case .file(let file)? = manager.selectedProject?.selectedTab?.focusedContent {
            return (MaterialFileIconCatalog.shared.image(fileName: file.name, isDirectory: false, prefersLight: prefersLight, pointSize: 16), false)
        }
        return (nil, false)
    }
    private static func toolIcon(image: NSImage?, source: TerminalAppIconSource?, fallback: String) -> NSImage? {
        guard let image else { return NSImage(systemSymbolName: fallback, accessibilityDescription: nil) }
        guard let source, TerminalAppIconCatalog.shared.isTemplate(source) else { return image }
        let copy = (image.copy() as? NSImage) ?? image
        copy.isTemplate = true
        return copy
    }
    private static func tools(path: String, manager: TerminalManager, prefersLight: Bool, isCurrent: @escaping () -> Bool) -> [SidebarToolGroup] {
        var groups: [SidebarToolGroup] = []
        let editors = CodeEditorRegistry.shared
        if let preferred = editors.preferredEditor {
            let choices = editors.installedEditors.map { editor in
                SidebarToolChoice(id: editor.id, name: editor.displayName, icon: toolIcon(image: editor.iconImage(size: 16, prefersLight: prefersLight), source: TerminalAppIconCatalog.shared.source(forProcessNames: [editor.displayName.lowercased(), editor.bundleId.lowercased()]), fallback: editor.symbolName), selected: editor.id == preferred.id, open: {
                    guard isCurrent() else { return }
                    if editors.preferredBundleId != editor.bundleId { editors.preferredBundleId = editor.bundleId }
                    if !path.isEmpty { editors.open(path: path, with: editor) }
                })
            }
            groups.append(.init(id: "editor", title: L10n.t("Choose code editor"), choices: choices, enabled: !path.isEmpty))
        }
        let ai = AIToolRegistry.shared
        if let preferred = ai.preferredTool {
            let choices = ai.installedTools.map { tool in
                SidebarToolChoice(id: tool.id, name: tool.displayName, icon: toolIcon(image: tool.iconImage(size: 16, prefersLight: prefersLight), source: TerminalAppIconCatalog.shared.source(forProcessName: tool.cliCommand ?? tool.displayName.lowercased()) ?? tool.bundleId.flatMap { TerminalAppIconCatalog.shared.source(forProcessName: $0) }, fallback: tool.symbolName), selected: tool.id == preferred.id, section: tool.kind == .cli ? L10n.t("CLI") : nil, open: {
                    guard isCurrent() else { return }
                    if ai.preferredToolId != tool.id { ai.preferredToolId = tool.id }
                    if !path.isEmpty { ai.open(path: path, with: tool, terminalManager: manager) }
                })
            }
            groups.append(.init(id: "ai", title: L10n.t("Choose AI tool"), choices: choices, enabled: !path.isEmpty))
        }
        return groups
    }
}
