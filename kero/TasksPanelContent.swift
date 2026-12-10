import AppKit

@MainActor
enum TasksPanelContent {
    static func sections(model: ProjectPanelModel, project: Project, manager: TerminalManager, runPackage: @escaping (String, UniversalScriptRunMode) -> Void, editPackage: @escaping () -> Void) -> [NativeTaskSection] {
        let catalog = SidebarScriptCatalog(packageInfo: nil, packageScripts: model.packageScripts, gradleScripts: model.gradleScripts, justScripts: model.justScripts, cargoScripts: model.cargoScripts, cmakeScripts: model.cmakeScripts, makefileScripts: model.makefileScripts)
        let root = model.rootPath
        return sections(catalog: catalog, root: root, projectID: project.id, manager: manager, isCurrent: { manager.selectedProjectID == project.id && model.rootPath == root }, runPackage: runPackage, editPackage: editPackage)
    }
    static func sections(model: SessionInfoModel, projectID: UUID, manager: TerminalManager, isCurrent: @escaping () -> Bool, runPackage: @escaping (String, UniversalScriptRunMode) -> Void, editPackage: @escaping () -> Void) -> [NativeTaskSection] {
        let catalog = SidebarScriptCatalog(packageInfo: nil, packageScripts: model.packageScripts, gradleScripts: model.gradleScripts, justScripts: model.justScripts, cargoScripts: model.cargoScripts, cmakeScripts: model.cmakeScripts, makefileScripts: model.makefileScripts)
        return sections(catalog: catalog, root: model.cwdPath, projectID: projectID, manager: manager, isCurrent: isCurrent, runPackage: runPackage, editPackage: editPackage)
    }
    private static func sections(catalog: SidebarScriptCatalog, root: String, projectID: UUID, manager: TerminalManager, isCurrent: @escaping () -> Bool, runPackage: @escaping (String, UniversalScriptRunMode) -> Void, editPackage: @escaping () -> Void) -> [NativeTaskSection] {
        var sections: [NativeTaskSection] = []
        func section(id: String, configuration: UniversalTasksSectionConfiguration, scripts: [UniversalProjectScript], npm: Bool = false) -> NativeTaskSection {
            let tasks = scripts.map { script in
                let key = script.executionKey(projectID: projectID)
                let record = manager.packageScriptRecords[key]
                let tooltip = npm && !script.command.isEmpty ? script.command : script.category.buildExecutionCommand(scriptName: script.name, rawCommand: script.command, directory: script.directory)
                let data = NativeTaskData(id: key, name: script.name, tooltip: tooltip, status: record?.status ?? .idle, port: record?.boundPort, isNpm: npm, hasPackageEditor: npm)
                return NativeTaskItem(data: data, run: { mode in
                    guard isCurrent() else { return }
                    if npm { runPackage(script.name, mode) } else { manager.runProjectScript(script, mode: mode) }
                }, stop: { if isCurrent() { manager.stopProjectScript(script, fallbackDirectory: root) } }, restart: { mode in
                    guard isCurrent() else { return }
                    if npm { manager.restartPackageScript(script.name, mode: mode, directory: root) }
                    else { manager.runProjectScript(script, mode: mode) }
                }, editPackage: npm ? { if isCurrent() { editPackage() } } : nil, openPort: record?.boundPort.map { port in
                    { if isCurrent(), let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) } }
                })
            }
            return NativeTaskSection(id: id, title: configuration.title, emptyText: L10n.t(configuration.emptyText), warning: configuration.isToolInstalled ? nil : configuration.missingToolText.map(L10n.t), tasks: tasks)
        }
        if !catalog.packageScripts.isEmpty {
            let scripts = catalog.packageScripts.map { UniversalProjectScript(name: $0.name, command: $0.command, category: .npm, directory: root) }
            sections.append(section(id: "npm", configuration: .init(title: L10n.t("NPM SCRIPTS"), emptyText: "No package scripts in package.json", missingToolText: nil, isToolInstalled: true), scripts: scripts, npm: true))
        }
        if !catalog.gradleScripts.isEmpty { sections.append(section(id: "gradle", configuration: .gradle, scripts: catalog.gradleScripts)) }
        if !catalog.justScripts.isEmpty || JustScriptProvider.isJustProject(at: root) { sections.append(section(id: "just", configuration: .just, scripts: catalog.justScripts)) }
        if !catalog.cargoScripts.isEmpty || CargoScriptProvider.isCargoProject(at: root) { sections.append(section(id: "cargo", configuration: .cargo, scripts: catalog.cargoScripts)) }
        if !catalog.cmakeScripts.isEmpty || CMakeScriptProvider.isCMakeProject(at: root) { sections.append(section(id: "cmake", configuration: .cmake, scripts: catalog.cmakeScripts)) }
        if !catalog.makefileScripts.isEmpty || MakefileScriptProvider.isMakefileProject(at: root) { sections.append(section(id: "makefile", configuration: .makefile, scripts: catalog.makefileScripts)) }
        return sections
    }
}
