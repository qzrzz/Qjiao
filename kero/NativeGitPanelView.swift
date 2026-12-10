//
//  RightSidebarGitPanel.swift
//  kero
//

import AppKit
import Combine

// MARK: - Git panel

/// Git 操作目标指示，用于在按钮上展示转圈中状态并进行交互锁死
private enum GitActionTarget: Equatable {
    case stageAll
    case unstageAll
    case discardAll
    case stage(path: String)
    case unstage(path: String)
    case discard(path: String)
    case commit
    case sync
    case push
    case pullRebase
    case branchMenu
    case moreMenu
    case commitMenu
    case initializeRepository
}

final class NativeGitPanelView: NSView {
    private struct FileFingerprint: Equatable {
        let exists: Bool
        let size: UInt64
        let modificationDate: Date?
        let fileNumber: UInt64?
        let symbolicLinkDestination: String?
    }

    private struct PendingDiscard {
        let entry: GitStatusModel.Entry
        let fingerprints: [String: FileFingerprint]
        let branch: String?
        let headOID: String?
    }

    /// Borrow raw snapshots so unrelated draft/status updates skip filtering and flattening.
    private struct ListSnapshot: Equatable {
        let context: GitListContext
        let merge: [GitStatusModel.Entry]
        let staged: [GitStatusModel.Entry]
        let changed: [GitStatusModel.Entry]
        let commits: [GitStatusModel.RecentCommit]
        let filter: String
        let collapsed: [Bool]
        let checked: Set<String>
        let expanded: Set<String>
        let operation: GitActionTarget?
        let mode: GitOperationMode
        let fontSize: Double
        let language: String
        let switching: Bool
        let limited: Bool
        let disabled: Bool
        let syncPending: Bool
        let paging: Bool
        let more: Bool
        let canAI: Bool
        let runningAI: Bool
        let hasSession: Bool
    }

    let model: GitStatusModel
    private weak var project: Project?
    private weak var session: TerminalSession?
    private let openFile: (String) -> Void
    private let openToSide: (String) -> Void
    private let openDiff: (GitStatusModel.Entry, Bool) -> Void
    private let openCommitDiff: (GitStatusModel.RecentCommit, GitStatusModel.RecentCommit.FileChange) -> Void

    private let settings = AppSettings.shared
    private let aiCommitTasks = LocalAIGitCommitTaskStore.shared
    private var observations = Set<AnyCancellable>()
    private var scheduled = false
    private var observedRoot: String?
    private var observedRepository: String?
    private var observedAIMessage: String?
    private var selectionSnapshot: (staged: [GitStatusModel.Entry], changed: [GitStatusModel.Entry])?
    private var lastList: ListSnapshot?
    private weak var discardSheet: NSWindow?
    private let controls = NativeGitPanelControls()
    private let list = NativeGitListView()
    private var commitMessage = ""
    private var mergeCollapsed = false
    private var stagedCollapsed = false
    private var changesCollapsed = false
    private var historyCollapsed = true
    private var filterText = ""
    private var showFilter = false
    private var showBranchCreator = false
    private var newBranchName = ""
    private var operationExpanded = false
    private var isPendingAICommit = false
    private var activeActionTarget: GitActionTarget?
    private var checkedPaths: Set<String> = []
    private var knownPaths: Set<String> = []
    private var expandedCommitIDs: Set<String> = []
    override var isFlipped: Bool { true }

    init(model: GitStatusModel, project: Project?, session: TerminalSession?,
         openFile: @escaping (String) -> Void, openToSide: @escaping (String) -> Void,
         openDiff: @escaping (GitStatusModel.Entry, Bool) -> Void,
         openCommitDiff: @escaping (GitStatusModel.RecentCommit, GitStatusModel.RecentCommit.FileChange) -> Void) {
        self.model = model
        self.project = project
        self.session = session
        self.openFile = openFile
        self.openToSide = openToSide
        self.openDiff = openDiff
        self.openCommitDiff = openCommitDiff
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(controls)
        addSubview(list)
        controls.onAction = { [weak self] action in self?.perform(action) }
        controls.onText = { [weak self] edit in self?.apply(edit) }
        controls.menuForAction = { [weak self] action in self?.makeMenu(action) }
        list.onCommand = { [weak self] row, command in
            guard let self, let context = lastList?.context,
                  model.repoRoot == context.root, model.branch == context.branch, model.headOID == context.head else { return }
            handleListCommand(command, row: row, context: context)
            schedule()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setContext(project: Project?, session: TerminalSession?) {
        guard self.project !== project || self.session !== session else { return }
        self.project = project
        self.session = session
        schedule()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observations.removeAll()
        guard window != nil else {
            if let sheet = discardSheet { sheet.sheetParent?.endSheet(sheet, returnCode: .cancel) }
            return
        }
        for publisher in [model.objectWillChange.eraseToAnyPublisher(), settings.objectWillChange.eraseToAnyPublisher(),
                          aiCommitTasks.objectWillChange.eraseToAnyPublisher(), L10n.shared.objectWillChange.eraseToAnyPublisher(),
                          Theme.changes.objectWillChange.eraseToAnyPublisher()] {
            publisher.sink { [weak self] in self?.schedule() }.store(in: &observations)
        }
        reconcile()
    }

    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            scheduled = false
            if window != nil { reconcile() }
        }
    }

    private func reconcile() {
        if model.rootPath != observedRoot {
            observedRoot = model.rootPath
            showBranchCreator = false
            newBranchName = ""
            isPendingAICommit = false
            activeActionTarget = nil
            checkedPaths.removeAll()
            knownPaths.removeAll()
            selectionSnapshot = nil
            if let sheet = discardSheet { sheet.sheetParent?.endSheet(sheet, returnCode: .cancel) }
        }
        if model.repositoryIdentity != observedRepository {
            observedRepository = model.repositoryIdentity
            observedAIMessage = nil
            resetRepositoryDrafts()
        }
        if !model.isBusy { activeActionTarget = nil }
        let staged = model.stagedEntries
        let changed = model.changedEntries
        if selectionSnapshot?.staged != staged || selectionSnapshot?.changed != changed {
            selectionSnapshot = (staged, changed)
            updateSimpleSelection()
        }
        let ai = aiCommitTasks.state(for: model.repoRoot)
        if ai.lastMessage != observedAIMessage {
            observedAIMessage = ai.lastMessage
            if let message = ai.lastMessage, !message.isEmpty, let consumed = aiCommitTasks.consumeMessage(model.repoRoot) {
                setCommitDraft(from: consumed)
                if isPendingAICommit {
                    isPendingAICommit = false
                    if settings.gitOperationMode == .simple { performSimpleCommit() }
                    else { performCommit(includeAll: false) }
                }
            }
        }
        if !ai.isRunning, ai.lastMessage?.isEmpty != false { isPendingAICommit = false }
        controls.configure(makeControls())
        list.isHidden = (model.isRecovering && !model.isRepo) || model.statusError != nil || !model.isRepo
        if !list.isHidden { refreshList() }
        needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        let height = list.isHidden ? bounds.height : min(bounds.height, controls.chromeHeight)
        controls.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
        list.frame = NSRect(x: 0, y: height, width: bounds.width, height: max(0, bounds.height - height))
    }

    private func apply(_ edit: NativeGitPanelControls.Edit) {
        switch edit {
        case .message(let text): commitMessage = text
        case .filter(let text): filterText = text
        case .branch(let text): newBranchName = text
        }
        schedule()
    }

    private func makeControls() -> NativeGitPanelControls.Configuration {
        var data = NativeGitPanelControls.Configuration()
        data.repository = model.isRepo && model.statusError == nil
        data.branch = model.isRepo ? (model.branch ?? L10n.t("Detached HEAD")) : L10n.t("Git")
        data.path = settings.displayShortDirPath ? (model.rootPath as NSString).abbreviatingWithTildeInPath : model.rootPath
        if model.isRepo {
            data.buttons[.branchMenu] = .init(title: "", symbol: "arrow.triangle.branch",
                                               help: L10n.t("Switch or Create Branch"), busy: activeActionTarget == .branchMenu)
            data.buttons[.filter] = .init(title: "", symbol: "line.3.horizontal.decrease",
                                            help: L10n.t("Filter Changed Files"), prominent: showFilter)
            data.buttons[.refresh] = .init(title: "", symbol: "arrow.clockwise", help: L10n.t("Refresh"),
                                             busy: model.isBusy || model.isResolvingInitialStatus || model.isSwitchingRoot)
            data.buttons[.moreMenu] = .init(title: "", symbol: "ellipsis",
                                              help: L10n.t("More Actions…"), busy: activeActionTarget == .moreMenu)
        }
        if let current = model.operation {
            let icon: String
            let tint: NSColor
            switch current.state {
            case .running: (icon, tint) = ("hourglass", Theme.cursor)
            case .succeeded: (icon, tint) = ("checkmark.circle.fill", .systemGreen)
            case .failed: (icon, tint) = ("exclamationmark.triangle.fill", .systemRed)
            }
            data.operation = .init(title: current.statusLabel, symbol: icon, tint: tint, busy: current.isRunning,
                                   output: operationExpanded ? current.output : "",
                                   recovery: model.canPullWithRebase ? L10n.t("Branches have diverged. Rebase local commits onto the remote branch.") : "",
                                   hasRecoveryAction: model.canPullWithRebase)
            if !current.output.isEmpty {
                data.buttons[.operationOutput] = .init(title: "", symbol: operationExpanded ? "chevron.down" : "chevron.right",
                    help: L10n.t(operationExpanded ? "Hide Git Output" : "Show Git Output"))
            }
            if !current.isRunning {
                data.buttons[.dismissOperation] = .init(title: "", symbol: "xmark", help: L10n.t("Dismiss Git Result"))
            }
            if model.canPullWithRebase {
                data.buttons[.rebase] = .init(title: L10n.t("Pull with Rebase"), symbol: "arrow.triangle.merge",
                    help: L10n.t("Rebase local commits onto the remote branch"), enabled: !model.isInteractionLocked,
                    busy: activeActionTarget == .pullRebase)
            }
        }
        if !data.repository {
            configureEmpty(&data)
            return data
        }
        if let branch = model.branch {
            data.tracking = model.upstream ?? L10n.t(branch == "detached HEAD" ? "Detached HEAD" : "Unpublished branch")
            data.trackingSymbol = model.hasUpstream ? "arrow.triangle.2.circlepath" : "icloud.slash"
            data.incoming = model.behind
            if model.ahead > 0 {
                data.buttons[.push] = .init(title: "↑\(model.ahead)", help: L10n.format("%lld outgoing commits", Int64(model.ahead)),
                    enabled: !model.isInteractionLocked, busy: activeActionTarget == .push)
            }
        }
        if let notice = model.repositoryOperation {
            data.repositoryNotice = .init(title: notice, symbol: "arrow.triangle.merge", tint: .systemPurple,
                recovery: model.mergeEntries.isEmpty ? L10n.t("Finish or abort from the terminal") :
                    L10n.format("Resolve and stage %lld conflicted files", Int64(model.mergeEntries.count)))
        }
        if showBranchCreator {
            data.branchDraft = newBranchName
            data.buttons[.createBranch] = .init(title: L10n.t("Create"), help: L10n.t("Create New Branch…"),
                enabled: !newBranchName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isInteractionLocked)
            data.buttons[.cancelBranch] = .init(title: "", symbol: "xmark", help: L10n.t("Cancel Branch Creation"))
        }
        data.filter = showFilter ? filterText : nil
        if showFilter && !filterText.isEmpty {
            data.buttons[.clearFilter] = .init(title: "", symbol: "xmark.circle.fill", help: L10n.t("Clear Git Filter"))
        }
        let running = aiCommitTasks.isRunning(model.repoRoot)
        data.commitMessage = commitMessage
        data.commitPlaceholder = commitMessagePlaceholder
        data.aiError = aiCommitTasks.state(for: model.repoRoot).lastError ?? ""
        data.buttons[.generate] = .init(title: "", symbol: "sparkles.2", help: L10n.t(running ? "Cancel AI Commit Message" :
            LocalAI.isEnabled ? "Generate commit message with AI" : "Configure an AI provider in Settings → AI"),
            enabled: running || (LocalAI.isEnabled && canGenerateAICommitMessage), busy: running)
        data.buttons[.commit] = .init(title: commitButtonTitle, symbol: "checkmark",
            help: L10n.t("Commit staged changes") + " (⌘↩)", enabled: canCommitPrimary, busy: activeActionTarget == .commit, prominent: true)
        data.buttons[.commitMenu] = .init(title: "", symbol: "chevron.down", help: L10n.t("Commit Options"),
                                         busy: activeActionTarget == .commitMenu)
        if showSyncButton {
            data.buttons[.sync] = .init(title: syncButtonTitle, symbol: "arrow.triangle.2.circlepath",
                help: L10n.t("Pull remote commits, then push local ones"), enabled: !model.isInteractionLocked,
                busy: activeActionTarget == .sync)
        }
        return data
    }

    private func configureEmpty(_ data: inout NativeGitPanelControls.Configuration) {
        if (model.isRecovering && !model.isRepo) || model.statusError != nil {
            let title = L10n.t(model.isRecovering ? "Recovering Git Status…" : "Git Status Unavailable")
            let detail = model.isRecovering && (model.statusError ?? "").isEmpty
                ? L10n.t("Repairing fsmonitor and rescanning the repository…") : ""
            data.empty = .init(title: title, text: detail, symbol: "exclamationmark.triangle",
                               diagnostic: model.statusError ?? "", actions: [.retry])
            data.buttons[.retry] = .init(title: L10n.t(model.isRecovering ? "Recovering…" : "Retry"),
                help: L10n.t(model.isRecovering ? "Recovering Git status… Click again to restart recovery." :
                    "Retry from scratch: repair fsmonitor and rescan."),
                enabled: !model.isBusy || model.isRecovering, busy: model.isRecovering)
        } else if model.isResolvingInitialStatus || model.isBusy {
            data.empty = .init(title: L10n.t(model.isResolvingInitialStatus ? "Finding repository…" : "Finishing Git operation…"),
                               text: "", symbol: model.isResolvingInitialStatus ? "arrow.clockwise" : "hourglass")
        } else {
            let detail: String
            if let path = project?.customGitPath, project?.isValidCustomGitPath(path) == true {
                detail = L10n.format("Specified path: %@", (path as NSString).lastPathComponent)
            } else {
                detail = L10n.t("Initialize the terminal’s current directory to start tracking changes.")
            }
            var actions: [NativeGitPanelControls.Action] = [.initialize, .chooseRoot]
            data.buttons[.initialize] = .init(title: L10n.t("Initialize Repository"),
                enabled: !model.rootPath.isEmpty && !model.isInteractionLocked,
                busy: activeActionTarget == .initializeRepository, prominent: true)
            data.buttons[.chooseRoot] = .init(title: L10n.t("Specify Git Repository Directory…"),
                                              enabled: project != nil && !model.isInteractionLocked)
            if project?.customGitPath != nil {
                actions.append(.clearRoot)
                data.buttons[.clearRoot] = .init(title: L10n.t("Clear Custom Git Repository Path"))
            }
            data.empty = .init(title: L10n.t("No Git Repository"), text: detail, symbol: "arrow.triangle.branch", actions: actions)
        }
    }

    private func perform(_ action: NativeGitPanelControls.Action) {
        switch action {
        case .branchMenu, .moreMenu, .commitMenu: break
        case .filter:
            showFilter.toggle()
            if !showFilter { filterText = "" }
        case .refresh, .retry: model.forceRefresh()
        case .createBranch: createBranch()
        case .cancelBranch: showBranchCreator = false
        case .clearFilter: filterText = ""
        case .operationOutput: operationExpanded.toggle()
        case .dismissOperation:
            operationExpanded = false
            model.dismissOperation()
        case .rebase: beginGitAction(.pullRebase) { model.pullRebase() }
        case .push: beginGitAction(.push) { model.push() }
        case .commit: performPrimaryAction()
        case .sync: performSync()
        case .generate:
            if aiCommitTasks.isRunning(model.repoRoot) { aiCommitTasks.cancel(model.repoRoot, clearError: true) }
            else if canGenerateAICommitMessage && LocalAI.isEnabled { startAICommitMessage() }
        case .initialize: beginGitAction(.initializeRepository) { model.initializeRepository() }
        case .chooseRoot: selectCustomGitRepositoryPath()
        case .clearRoot: clearCustomGitRepositoryPath()
        }
        schedule()
    }

    private func makeMenu(_ action: NativeGitPanelControls.Action) -> NSMenu? {
        let result = NSMenu()
        result.autoenablesItems = false
        let context = GitListContext(root: model.repoRoot, branch: model.branch, head: model.headOID)
        let append: (NSMenu, String, Bool, Bool, @escaping () -> Void) -> Void = { [weak self] menu, title, enabled, checked, invoke in
            let item = NativeMenuAction.item(title: title, checked: checked) { [weak self] in
                guard enabled, let self, window != nil, model.repoRoot == context.root,
                      model.branch == context.branch, model.headOID == context.head else { return }
                invoke()
                schedule()
            }
            item.isEnabled = enabled
            menu.addItem(item)
        }
        func add(_ title: String, enabled: Bool = true, checked: Bool = false, _ invoke: @escaping () -> Void) {
            append(result, L10n.t(title), enabled, checked, invoke)
        }
        let enabled = !model.isInteractionLocked
        switch action {
        case .branchMenu:
            for branch in model.branches {
                append(result, branch, enabled && branch != model.branch, branch == model.branch) { [self] in
                    beginGitAction(.branchMenu) { model.switchBranch(to: branch) }
                }
            }
            if !model.branches.isEmpty { result.addItem(.separator()) }
            add("Create New Branch…", enabled: enabled) { [self] in
                newBranchName = ""
                showBranchCreator = true
            }
        case .commitMenu:
            let simple = settings.gitOperationMode == .simple
            add(simple ? "Commit Selected" : "Commit Staged", enabled: canCommit(includeAll: false)) { [self] in
                if simple { performSimpleCommit(trigger: .commitMenu) }
                else { performCommit(includeAll: false, trigger: .commitMenu) }
            }
            if !simple {
                add("Stage All & Commit", enabled: canCommit(includeAll: true)) { [self] in
                    performCommit(includeAll: true, trigger: .commitMenu)
                }
            }
            result.addItem(.separator())
            add("AI Complete Changes Commit", enabled: canAICompleteChangesCommit) { [self] in performAICompleteChangesCommit() }
            result.addItem(.separator())
            add("Amend Last Commit", enabled: canAmend(includeAll: false)) { [self] in
                if simple { performSimpleCommit(amend: true, trigger: .commitMenu) }
                else { performCommit(includeAll: false, amend: true, trigger: .commitMenu) }
            }
            if !simple {
                add("Stage All & Amend", enabled: canAmend(includeAll: true)) { [self] in
                    performCommit(includeAll: true, amend: true, trigger: .commitMenu)
                }
            }
        case .moreMenu:
            add("Fetch", enabled: enabled && !model.remotes.isEmpty) { [self] in beginGitAction(.moreMenu) { model.fetch() } }
            add("Pull (Fast-forward Only)", enabled: enabled && model.hasUpstream) { [self] in beginGitAction(.moreMenu) { model.pull() } }
            add("Pull (Rebase)", enabled: enabled && model.hasUpstream) { [self] in beginGitAction(.moreMenu) { model.pullRebase() } }
            if model.hasUpstream {
                add("Push", enabled: enabled) { [self] in beginGitAction(.moreMenu) { model.push() } }
            } else if model.remotes.count > 1 {
                let title = L10n.t("Publish Branch to")
                let submenu = NSMenu(title: title)
                submenu.autoenablesItems = false
                for remote in model.remotes {
                    append(submenu, remote, enabled && model.branch != "detached HEAD", false) { [self] in
                        beginGitAction(.moreMenu) { model.publish(to: remote) }
                    }
                }
                let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                parent.submenu = submenu
                parent.isEnabled = enabled && model.branch != "detached HEAD"
                result.addItem(parent)
            } else {
                add("Publish Branch", enabled: enabled && !model.remotes.isEmpty && model.branch != "detached HEAD") { [self] in
                    beginGitAction(.moreMenu) { model.push() }
                }
            }
            add("Sync Changes", enabled: enabled && !model.remotes.isEmpty && (model.hasUpstream || model.remotes.count == 1)
                && model.branch != "detached HEAD") { [self] in beginGitAction(.moreMenu) { model.syncChanges() } }
            result.addItem(.separator())
            add("Stash All Changes", enabled: enabled && model.totalChangeCount > 0) { [self] in
                beginGitAction(.moreMenu) { model.stash(includeUntracked: true) }
            }
            append(result, model.stashCount == 1 ? L10n.t("Pop Stash") : L10n.format("Pop Stash (%d)", model.stashCount),
                   enabled && model.stashCount > 0, false) { [self] in beginGitAction(.moreMenu) { model.stashPop() } }
            result.addItem(.separator())
            add("Copy Changed Paths", enabled: model.totalChangeCount > 0) { [self] in copyChangedPaths() }
            add("Copy Repository Path") { [self] in copyToPasteboard(context.root) }
            add("Reveal Repository in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: context.root)]) }
            result.addItem(.separator())
            add("Specify Git Repository Path…", enabled: project != nil) { [self] in selectCustomGitRepositoryPath() }
            if project?.customGitPath != nil {
                add("Clear Custom Git Repository Path") { [self] in clearCustomGitRepositoryPath() }
            }
        default:
            return nil
        }
        return result
    }

    private func requestDiscard(_ entries: [GitStatusModel.Entry], all: Bool) {
        guard let parent = window, parent.attachedSheet == nil, !entries.isEmpty, !model.isInteractionLocked else { return }
        let reviewed = entries.map(makePendingDiscard)
        let context = GitListContext(root: model.repoRoot, branch: model.branch, head: model.headOID)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = all
            ? L10n.format("Discard the %lld reviewed changes? Untracked and moved files go to the Trash.", Int64(entries.count))
            : discardTitle(for: entries.first)
        let discard = alert.addButton(withTitle: all ? L10n.t("Discard All Changes") : discardActionTitle(for: entries.first))
        discard.hasDestructiveAction = true
        discard.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: L10n.t("Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        discardSheet = alert.window
        alert.beginSheetModal(for: parent) { [weak self, weak parent] response in
            guard let self else { return }
            discardSheet = nil
            guard response == .alertFirstButtonReturn, let parent, window === parent, !model.isInteractionLocked else { return }
            guard context.root == model.repoRoot, context.branch == model.branch, context.head == model.headOID,
                  reviewed.allSatisfy(discardSnapshotIsCurrent) else {
                model.cancelStaleDiscard()
                return
            }
            if all {
                beginGitAction(.discardAll) { self.model.discardChanges(reviewed.map(\.entry)) }
            } else if let entry = entries.first {
                beginGitAction(.discard(path: entry.path)) { self.model.discard(entry) }
            }
            schedule()
        }
    }

    private func createBranch() {
        let name = newBranchName
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !model.isInteractionLocked else { return }
        model.createBranch(named: name) { [weak self] success in
            guard let self, success else { return }
            newBranchName = ""
            showBranchCreator = false
            schedule()
        }
    }


    /// 当前是否可发起 AI Commit Message（有变更、有仓库、未忙）。
    private var canGenerateAICommitMessage: Bool {
        model.isRepo
            && !model.repoRoot.isEmpty
            && !model.isInteractionLocked
            && !aiCommitTasks.isRunning(model.repoRoot)
            && (model.totalChangeCount > 0 || !model.stagedEntries.isEmpty || !model.changedEntries.isEmpty)
    }


    /// 启动 AI 生成 commit message（全局语言 + 项目覆盖 + Gitmoji 开关）。
    private func startAICommitMessage() {
        guard model.isRepo, !model.repoRoot.isEmpty else { return }
        aiCommitTasks.clearError(model.repoRoot)
        let language = project?.resolvedAIWritingLanguage ?? settings.aiWritingLanguage

        let targetPaths: [String]?
        if settings.gitOperationMode == .simple {
            let simplePaths = Set(allSimpleEntries.map(\.path))
            let checked = checkedPaths.filter { simplePaths.contains($0) }
            targetPaths = checked.isEmpty ? nil : Array(checked)
        } else {
            targetPaths = nil
        }

        aiCommitTasks.start(
            repoRoot: model.repoRoot,
            targetPaths: targetPaths,
            language: language,
            useEmoji: settings.gitCommitMessageEmoji
        )
    }


    /// 是否可以发起 AI 完成变更提交（有仓库、未忙、开启 AI、无进行中 AI 任务、有变更且无冲突）。
    private var canAICompleteChangesCommit: Bool {
        model.isRepo
            && !model.repoRoot.isEmpty
            && !model.isInteractionLocked
            && LocalAI.isEnabled
            && !aiCommitTasks.isRunning(model.repoRoot)
            && (model.totalChangeCount > 0 || !model.stagedEntries.isEmpty || !model.changedEntries.isEmpty)
            && model.mergeEntries.isEmpty
    }

    /// 执行 AI 完成变更提交：先全选/暂存，然后 AI 生成 Commit Message，成功后自动提交。
    private func performAICompleteChangesCommit() {
        guard canAICompleteChangesCommit else { return }
        isPendingAICommit = true
        if settings.gitOperationMode == .simple {
            for entry in allSimpleEntries {
                checkedPaths.insert(entry.path)
            }
            startAICommitMessage()
        } else {
            let root = model.repoRoot
            beginGitAction(.stageAll) {
                model.stageAll { [weak self] success in
                    guard let self, model.repoRoot == root, window != nil else { return }
                    guard success else {
                        isPendingAICommit = false
                        activeActionTarget = nil
                        return
                    }
                    startAICommitMessage()
                }
            }
        }
    }

    /// 设置操作进度 target 后调用 model；若 model 早退（校验失败 / isBusy /
    /// failImmediately）从未进入 busy，立刻清掉 target，避免 spinner 永久卡住。
    /// 正常进入 busy 时由模型观察回调在结束后清除标记。
    /// 发起新操作时折叠上一个操作的输出展开区。
    private func beginGitAction(_ target: GitActionTarget, _ work: () -> Void) {
        operationExpanded = false
        activeActionTarget = target
        work()
        if !model.isBusy {
            activeActionTarget = nil
        }
    }


    private func performSync() {
        guard !model.isBusy else { return }
        beginGitAction(.sync) {
            model.syncChanges()
        }
    }

    private var commitMessagePlaceholder: String {
        if settings.gitOperationMode == .simple {
            if checkedEntriesCount == 0 {
                return L10n.t("Commit Message (first line is Subject; select changes to use ⌘⏎)")
            }
            if let branch = model.branch {
                return L10n.format("Commit Message (first line is Subject; ⌘⏎ to commit on \"%@\")", branch)
            }
            return L10n.t("Commit Message (first line is Subject; ⌘⏎ to commit)")
        }
        if model.stagedEntries.isEmpty {
            return model.recentCommits.isEmpty
                ? L10n.t("Commit Message (first line is Subject; stage changes to use ⌘⏎)")
                : L10n.t("Commit Message (first line is Subject; stage changes to use ⌘⏎, or choose Amend)")
        }
        if let branch = model.branch {
            return L10n.format("Commit Message (first line is Subject; ⌘⏎ to commit on \"%@\")", branch)
        }
        return L10n.t("Commit Message (first line is Subject; ⌘⏎ to commit)")
    }

    /// 标题是 Git commit message 的必填首行；正文可以为空。
    private var hasCommitSubject: Bool {
        guard let firstLine = normalizedCommitMessage.split(separator: "\n", omittingEmptySubsequences: false).first else {
            return false
        }
        return !firstLine.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 以 Git 标准的「标题 + 空行 + 正文」格式组装最终提交信息。
    private var composedCommitMessage: String {
        let normalized = normalizedCommitMessage
        guard let firstLineEnd = normalized.firstIndex(of: "\n") else { return normalized }
        let subject = String(normalized[..<firstLineEnd]).trimmingCharacters(in: .whitespaces)
        let bodyStart = normalized.index(after: firstLineEnd)
        let body = String(normalized[bodyStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty else { return body }
        return body.isEmpty ? subject : subject + "\n\n" + body
    }

    /// 统一换行符并去除提交信息首尾空白，保留第一行标题与后续正文结构。
    private var normalizedCommitMessage: String {
        commitMessage
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 将 AI 返回的完整 message 写入同一个多行输入框。
    private func setCommitDraft(from message: String) {
        let normalized = message
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            clearCommitDraft()
            return
        }
        commitMessage = normalized
    }

    /// 清空提交信息，切换仓库或提交成功后共用。
    private func clearCommitDraft() {
        commitMessage = ""
    }

    private var showSyncButton: Bool {
        model.totalChangeCount == 0 && (model.ahead > 0 || model.behind > 0)
    }

    private var syncButtonTitle: String {
        var title = L10n.t("Sync Changes")
        if model.behind > 0 { title += " \(model.behind)↓" }
        if model.ahead > 0 { title += " \(model.ahead)↑" }
        return title
    }

    private var commitButtonTitle: String {
        if settings.gitOperationMode == .simple {
            let count = checkedEntriesCount
            if count == 1 { return L10n.t("Commit 1 File") }
            if count > 1 {
                return L10n.format("Commit %d Files", count)
            }
            return L10n.t("Commit")
        }
        if model.stagedEntries.count == 1 { return L10n.t("Commit 1 Staged File") }
        if model.stagedEntries.count > 1 {
            return L10n.format("Commit %d Staged Files", model.stagedEntries.count)
        }
        if model.changedEntries.count == 1 { return L10n.t("Commit 1 File") }
        if model.changedEntries.count > 1 {
            return L10n.format("Commit %d Files", model.changedEntries.count)
        }
        return L10n.t("Commit Staged")
    }

    private var canCommitPrimary: Bool {
        if settings.gitOperationMode == .simple {
            return canCommit(includeAll: false)
        }
        return canCommit(includeAll: model.stagedEntries.isEmpty)
    }

    private func canCommit(includeAll: Bool) -> Bool {
        if settings.gitOperationMode == .simple {
            return hasCommitSubject
                && checkedEntriesCount > 0
                && model.mergeEntries.isEmpty
                && !model.isInteractionLocked
        }
        let hasEligibleChanges = includeAll
            ? (!model.changedEntries.isEmpty || !model.stagedEntries.isEmpty)
            : !model.stagedEntries.isEmpty
        return hasCommitSubject
            && hasEligibleChanges
            && model.mergeEntries.isEmpty
            && !model.isInteractionLocked
    }

    private func canAmend(includeAll: Bool) -> Bool {
        let hasCommit = !model.recentCommits.isEmpty
        let hasEligibleChanges = (settings.gitOperationMode == .simple)
            ? !allSimpleEntries.isEmpty
            : (!includeAll || !model.changedEntries.isEmpty || !model.stagedEntries.isEmpty)
        return hasCommitSubject
            && hasCommit
            && hasEligibleChanges
            && model.mergeEntries.isEmpty
            && !model.isInteractionLocked
    }

    private func performPrimaryAction() {
        guard canCommitPrimary else { return }
        if settings.gitOperationMode == .simple {
            performSimpleCommit()
            return
        }
        if !model.stagedEntries.isEmpty {
            performCommit(includeAll: false)
        } else if !model.changedEntries.isEmpty {
            performCommit(includeAll: true)
        }
    }

    private func performSimpleCommit(amend: Bool = false, trigger: GitActionTarget = .commit) {
        guard amend ? canAmend(includeAll: false) : canCommit(includeAll: false) else { return }
        let all = allSimpleEntries
        let checked = all.filter { checkedPaths.contains($0.path) }
        let unchecked = all.filter { !checkedPaths.contains($0.path) }
        let submittedMessage = composedCommitMessage
        beginGitAction(trigger) {
            model.commitSimple(
                message: submittedMessage,
                checkedEntries: checked,
                uncheckedEntries: unchecked,
                amend: amend
            ) { [weak self] success in
                guard let self, success, composedCommitMessage == submittedMessage else { return }
                clearCommitDraft()
                schedule()
            }
        }
    }

    private func performCommit(includeAll: Bool, amend: Bool = false, trigger: GitActionTarget = .commit) {
        guard amend ? canAmend(includeAll: includeAll) : canCommit(includeAll: includeAll) else { return }
        let submittedMessage = composedCommitMessage
        beginGitAction(trigger) {
            model.commit(message: submittedMessage, includeAll: includeAll, amend: amend) { [weak self] success in
                guard let self, success, composedCommitMessage == submittedMessage else { return }
                clearCommitDraft()
                schedule()
            }
        }
    }


    private func refreshList() {
        let context = GitListContext(root: model.repoRoot, branch: model.branch, head: model.headOID)
        let snapshot = ListSnapshot(
            context: context, merge: model.mergeEntries, staged: model.stagedEntries, changed: model.changedEntries,
            commits: model.recentCommits, filter: filterText,
            collapsed: [mergeCollapsed, stagedCollapsed, changesCollapsed, historyCollapsed],
            checked: checkedPaths, expanded: expandedCommitIDs, operation: activeActionTarget,
            mode: settings.gitOperationMode, fontSize: settings.sidebarFontSize, language: L10n.shared.language.id,
            switching: model.isSwitchingRoot, limited: model.statusLimitHit, disabled: model.isInteractionLocked,
            syncPending: model.ahead > 0 || model.behind > 0, paging: model.isLoadingMoreCommits,
            more: model.hasMoreRecentCommits, canAI: LocalAI.isEnabled && canGenerateAICommitMessage,
            runningAI: aiCommitTasks.isRunning(model.repoRoot), hasSession: session != nil
        )
        guard lastList != snapshot else { return }
        lastList = snapshot
        list.display(listRows(), context: context)
    }

    private func listRows() -> [GitListRow] {
        let merge = filteredMergeEntries
        let staged = filteredStagedEntries
        let changed = filteredChangedEntries
        let simpleMode = settings.gitOperationMode == .simple
        let simple = simpleMode ? filteredSimpleEntries : []
        let disabled = model.isInteractionLocked
        var rows: [GitListRow] = []
        if model.isSwitchingRoot { rows.append(.notice(id: "switching", title: L10n.t("Refreshing repository…"), symbol: "", busy: true)) }
        if model.statusLimitHit {
            rows.append(.notice(id: "limit", title: L10n.format("Too many changes. Only the first %d are shown.", GitScanner.statusEntryLimit),
                                symbol: "exclamationmark.triangle", warning: true))
        }
        if model.totalChangeCount == 0 {
            let syncing = model.ahead > 0 || model.behind > 0
            rows.append(.notice(id: "clean", title: L10n.t(syncing ? "Working tree clean, sync is pending" : "Working tree clean"),
                                symbol: syncing ? "arrow.triangle.2.circlepath" : "checkmark.circle"))
        } else if merge.isEmpty && (simpleMode ? simple.isEmpty : staged.isEmpty && changed.isEmpty) {
            rows.append(.notice(id: "filter", title: L10n.format("No changed files match “%@”", filterText),
                                symbol: "line.3.horizontal.decrease"))
        }

        if !merge.isEmpty {
            rows.append(.section(.init(group: .merge, title: L10n.t("MERGE CHANGES"), count: merge.count, collapsed: mergeCollapsed)))
            if !mergeCollapsed { rows += merge.map { makeChangeRow($0, status: "U", kind: .merge) } }
        }
        if !simpleMode, !staged.isEmpty {
            let actions: [GitListRow.Action] = filterText.isEmpty ? [
                .init(command: .unstageAll, symbol: "minus", title: L10n.t("Unstage All Changes"),
                      enabled: !disabled, busy: activeActionTarget == .unstageAll)
            ] : []
            rows.append(.section(.init(group: .staged, title: L10n.t("STAGED CHANGES"), count: staged.count,
                                       collapsed: stagedCollapsed, actions: actions)))
            if !stagedCollapsed { rows += staged.map { makeChangeRow($0, status: $0.staged, kind: .staged) } }
        }
        let changes = simpleMode ? simple : changed
        if !changes.isEmpty {
            var actions: [GitListRow.Action] = []
            if filterText.isEmpty {
                actions.append(.init(command: .discardAll, symbol: "arrow.uturn.backward", title: L10n.t("Discard All Changes"),
                                     enabled: !disabled, busy: activeActionTarget == .discardAll))
                if simpleMode {
                    let all = changes.allSatisfy { checkedPaths.contains($0.path) }
                    actions.append(.init(command: .checkAll, symbol: all ? "checkmark.square.fill" : "square",
                                         title: L10n.t(all ? "Deselect All" : "Select All"), enabled: !disabled, active: all))
                } else {
                    actions.append(.init(command: .stageAll, symbol: "plus", title: L10n.t("Stage All Changes"),
                                         enabled: !disabled, busy: activeActionTarget == .stageAll))
                }
            }
            rows.append(.section(.init(group: .changes, title: L10n.t("CHANGES"), count: changes.count,
                                       collapsed: changesCollapsed, actions: actions)))
            if !changesCollapsed {
                rows += changes.map { entry in
                    let status = simpleMode && entry.staged != "." && entry.staged != "?" ? entry.staged : entry.unstaged
                    return makeChangeRow(entry, status: status, kind: simpleMode ? .simple : .unstaged)
                }
            }
        }
        appendHistory(to: &rows, disabled: disabled)
        return rows
    }

    private func appendHistory(to rows: inout [GitListRow], disabled: Bool) {
        let commits = model.recentCommits
        guard filterText.isEmpty, !commits.isEmpty else { return }
        rows.append(.section(.init(group: .history, title: L10n.t("COMMIT HISTORY"), count: commits.count,
                                   collapsed: historyCollapsed)))
        guard !historyCollapsed else { return }
        let hasStaged = !model.stagedEntries.isEmpty
        let canAI = LocalAI.isEnabled && canGenerateAICommitMessage
        let runningAI = aiCommitTasks.isRunning(model.repoRoot)
        for (index, commit) in commits.enumerated() {
            let expanded = expandedCommitIDs.contains(commit.hash)
            let last = index == commits.count - 1
            rows.append(.commit(.init(entry: commit, expanded: expanded, first: index == 0, last: last,
                                      disabled: disabled, hasStaged: hasStaged, canAI: canAI, runningAI: runningAI)))
            if expanded {
                if commit.files.isEmpty { rows.append(.commitFile(commit, nil, continues: !last, disabled: disabled)) }
                else {
                    rows += commit.files.enumerated().map { index, file in
                        .commitFile(commit, file, continues: !last || index < commit.files.count - 1, disabled: disabled)
                    }
                }
            }
        }
        if model.hasMoreRecentCommits {
            rows.append(.more(count: commits.count, busy: model.isLoadingMoreCommits, disabled: disabled))
        }
    }

    private func makeChangeRow(_ entry: GitStatusModel.Entry, status: Character, kind: GitListRow.FileKind) -> GitListRow {
        let command: GitListCommand
        let symbol: String
        let title: String
        let target: GitActionTarget
        switch kind {
        case .merge:
            (command, symbol, title, target) = (.stage, "plus", "Mark Resolved (Stage)", .stage(path: entry.path))
        case .staged:
            (command, symbol, title, target) = (.unstage, "minus", "Unstage Changes", .unstage(path: entry.path))
        case .unstaged, .simple:
            (command, symbol, title, target) = (.discard, "arrow.uturn.backward", "Discard Changes", .discard(path: entry.path))
        }
        let disabled = model.isInteractionLocked
        return .change(.init(entry: entry, kind: kind, status: status, disabled: disabled,
                             checked: kind == .simple && checkedPaths.contains(entry.path),
                             action: .init(command: command, symbol: symbol, title: L10n.t(title), enabled: !disabled,
                                           busy: activeActionTarget == target),
                             canInsertInTerminal: session != nil))
    }

    private func handleListCommand(_ command: GitListCommand, row: GitListRow, context: GitListContext) {
        switch row {
        case .section(let section):
            handleSectionCommand(command, group: section.group)
        case .change(let change):
            handleChangeCommand(command, change: change)
        case .commit(let commit):
            handleHistoryCommand(command, commit: commit.entry, context: context)
        case .commitFile(let commit, let file, _, _):
            if command == .open, !model.isInteractionLocked, let file,
               model.recentCommits.contains(where: { $0.hash == commit.hash && $0.files.contains(file) }) {
                openCommitDiff(commit, file)
            }
        case .more:
            if (command == .open || command == .loadMore), !model.isInteractionLocked { model.loadMoreCommits() }
        case .notice:
            break
        }
    }

    private func handleSectionCommand(_ command: GitListCommand, group: GitListRow.Group) {
        if command == .open {
            switch group {
            case .merge: mergeCollapsed.toggle()
            case .staged: stagedCollapsed.toggle()
            case .changes: changesCollapsed.toggle()
            case .history: historyCollapsed.toggle()
            }
            return
        }
        guard !model.isInteractionLocked else { return }
        switch command {
        case .stageAll: beginGitAction(.stageAll) { model.stageAll() }
        case .unstageAll: beginGitAction(.unstageAll) { model.unstageAll() }
        case .discardAll: requestDiscard(settings.gitOperationMode == .simple ? allSimpleEntries : model.changedEntries, all: true)
        case .checkAll:
            let paths = filteredSimpleEntries.map(\.path)
            if paths.allSatisfy(checkedPaths.contains) { checkedPaths.subtract(paths) }
            else { checkedPaths.formUnion(paths) }
        default: break
        }
    }

    private func handleChangeCommand(_ command: GitListCommand, change: GitListRow.Change) {
        let entry = change.entry
        guard model.isCurrent(entry) else { return }
        let path = model.absolutePath(for: entry)
        switch command {
        case .open:
            if entry.isDirectoryEntry { openDirectory(entry); return }
            var diffEntry = entry
            if change.kind == .unstaged && (entry.staged == "R" || entry.staged == "C") { diffEntry.origPath = nil }
            openDiff(diffEntry, change.kind == .staged)
        case .openFile, .openToSide:
            if entry.isDirectoryEntry { openDirectory(entry) }
            else { openIfPossible(entry, toSide: command == .openToSide) }
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case .copyPath: copyToPasteboard(path)
        case .copyRelativePath: copyToPasteboard(entry.path)
        case .insertPath: session?.sendCommand(shellQuoted(path) + " ")
        default:
            guard !model.isInteractionLocked else { return }
            switch command {
            case .stage: beginGitAction(.stage(path: entry.path)) { model.stage(entry) }
            case .unstage: beginGitAction(.unstage(path: entry.path)) { model.unstage(entry) }
            case .discard: requestDiscard([entry], all: false)
            case .check:
                if checkedPaths.remove(entry.path) == nil { checkedPaths.insert(entry.path) }
            default: break
            }
        }
    }

    private func handleHistoryCommand(_ command: GitListCommand, commit: GitStatusModel.RecentCommit, context: GitListContext) {
        guard model.recentCommits.contains(where: { $0.hash == commit.hash }) else { return }
        switch command {
        case .open:
            if expandedCommitIDs.remove(commit.hash) == nil {
                expandedCommitIDs.insert(commit.hash)
                model.ensureDetailsFresh()
            }
        case .copyHash: copyToPasteboard(commit.hash)
        case .copyMessage: copyToPasteboard(commit.subject)
        case .cancelAI: aiCommitTasks.cancel(context.root, clearError: true)
        default:
            guard !model.isInteractionLocked else { return }
            switch command {
            case .editCommit:
                guard let parent = NSApp.keyWindow ?? NSApp.mainWindow else { return }
                NativeGitCommitEditView.present(in: parent, target: .init(repoRoot: context.root, hash: commit.hash,
                    shortHash: commit.shortHash, branch: context.branch, headOID: context.head)) {
                    self.model.refresh()
                }
            case .amendCommit, .dropCommit:
                Task {
                    guard await GitCommitEditor.isCurrent(repoRoot: context.root, branch: context.branch,
                                                          headOID: context.head) else {
                        model.refresh()
                        return
                    }
                    let head = commit.hash == context.head
                    if command == .amendCommit {
                        _ = await GitCommitEditor.amendIntoCommit(in: context.root, commitHash: commit.hash, isHead: head)
                    } else {
                        _ = await GitCommitEditor.dropCommit(in: context.root, commitHash: commit.hash, isHead: head)
                    }
                    model.refresh()
                }
            case .startAI: startAICommitMessage()
            default: break
            }
        }
    }

    private var allSimpleEntries: [GitStatusModel.Entry] {
        var result: [GitStatusModel.Entry] = []
        var seen = Set<String>()
        for entry in model.stagedEntries {
            if seen.insert(entry.path).inserted {
                result.append(entry)
            }
        }
        for entry in model.changedEntries {
            if seen.insert(entry.path).inserted {
                result.append(entry)
            }
        }
        return result
    }

    private var filteredSimpleEntries: [GitStatusModel.Entry] {
        allSimpleEntries.filter(matchesFilter)
    }

    private var checkedEntriesCount: Int {
        allSimpleEntries.filter { checkedPaths.contains($0.path) }.count
    }

    private func updateSimpleSelection() {
        let entries = allSimpleEntries
        let currentPaths = Set(entries.map(\.path))
        checkedPaths.formIntersection(currentPaths)
        knownPaths.formIntersection(currentPaths)
        for entry in entries {
            if !knownPaths.contains(entry.path) {
                knownPaths.insert(entry.path)
                checkedPaths.insert(entry.path)
            }
        }
    }

    private var filteredMergeEntries: [GitStatusModel.Entry] {
        model.mergeEntries.filter(matchesFilter)
    }

    private var filteredStagedEntries: [GitStatusModel.Entry] {
        model.stagedEntries.filter(matchesFilter)
    }

    private var filteredChangedEntries: [GitStatusModel.Entry] {
        model.changedEntries.filter(matchesFilter)
    }

    private func matchesFilter(_ entry: GitStatusModel.Entry) -> Bool {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || entry.path.localizedCaseInsensitiveContains(query)
    }

    private func openIfPossible(_ entry: GitStatusModel.Entry, toSide: Bool = false) {
        guard model.isCurrent(entry) else { return }
        let path = model.absolutePath(for: entry)
        guard FileManager.default.fileExists(atPath: path) else { return }
        if toSide {
            openToSide(path)
        } else {
            openFile(path)
        }
    }

    /// 打开未跟踪目录条目（VS Code 中未跟踪目录折叠为目录条目，无 diff）。
    private func openDirectory(_ entry: GitStatusModel.Entry) {
        let path = model.absolutePath(for: entry)
        guard FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
    }

    private func discardTitle(for entry: GitStatusModel.Entry?) -> String {
        guard let entry else { return "" }
        if entry.isUntracked {
            return L10n.format("Delete %@? Its contents will move to the Trash.", entry.fileName)
        }
        if entry.isWorktreeRename, let original = entry.origPath {
            return L10n.format(
                "Undo this rename? %@ will move to the Trash and %@ will be restored.",
                entry.fileName,
                (original as NSString).lastPathComponent
            )
        }
        if entry.isWorktreeCopy {
            return L10n.format("Discard this copy? %@ will move to the Trash.", entry.fileName)
        }
        return L10n.format("Discard changes in %@?", entry.fileName)
    }

    private func discardActionTitle(for entry: GitStatusModel.Entry?) -> String {
        guard let entry else { return L10n.t("Discard Changes") }
        if entry.isUntracked || entry.isWorktreeCopy { return L10n.t("Move to Trash") }
        if entry.isWorktreeRename { return L10n.t("Undo Rename") }
        return L10n.t("Discard Changes")
    }

    private func makePendingDiscard(_ entry: GitStatusModel.Entry) -> PendingDiscard {
        var paths = [entry.path]
        if entry.isWorktreeRename, let original = entry.origPath {
            paths.append(original)
        }
        return PendingDiscard(
            entry: entry,
            fingerprints: Dictionary(uniqueKeysWithValues: paths.map { path in
                (path, fileFingerprint(at: absolutePath(path, for: entry)))
            }),
            branch: model.branch,
            headOID: model.headOID
        )
    }

    private func discardSnapshotIsCurrent(_ pending: PendingDiscard) -> Bool {
        model.isCurrent(pending.entry)
            && model.branch == pending.branch
            && model.headOID == pending.headOID
            && model.changedEntries.contains(pending.entry)
            && pending.fingerprints.allSatisfy { path, fingerprint in
                fileFingerprint(at: absolutePath(path, for: pending.entry)) == fingerprint
            }
    }

    private func absolutePath(_ path: String, for entry: GitStatusModel.Entry) -> String {
        let root = entry.repositoryRoot.isEmpty ? model.repoRoot : entry.repositoryRoot
        return (root as NSString).appendingPathComponent(path)
    }

    private func fileFingerprint(at path: String) -> FileFingerprint {
        let fm = FileManager.default
        let linkDestination = try? fm.destinationOfSymbolicLink(atPath: path)
        guard linkDestination != nil || fm.fileExists(atPath: path) else {
            return FileFingerprint(
                exists: false, size: 0, modificationDate: nil,
                fileNumber: nil, symbolicLinkDestination: nil
            )
        }
        let attributes = try? fm.attributesOfItem(atPath: path)
        return FileFingerprint(
            exists: true,
            size: (attributes?[.size] as? NSNumber)?.uint64Value ?? 0,
            modificationDate: attributes?[.modificationDate] as? Date,
            fileNumber: (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value,
            symbolicLinkDestination: linkDestination
        )
    }

    private func selectCustomGitRepositoryPath() {
        guard let project, let parent = window, parent.attachedSheet == nil else { return }
        let openPanel = NSOpenPanel()
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = false
        openPanel.allowsMultipleSelection = false
        openPanel.prompt = L10n.t("Select")
        openPanel.title = L10n.t("Select Git Repository Directory")

        let initialDir: String
        if let customGitPath = project.customGitPath, project.isValidCustomGitPath(customGitPath) {
            initialDir = customGitPath
        } else if !project.projectDirectory.isEmpty, FileManager.default.fileExists(atPath: project.projectDirectory) {
            initialDir = project.projectDirectory
        } else {
            initialDir = NSHomeDirectory()
        }
        openPanel.directoryURL = URL(fileURLWithPath: initialDir, isDirectory: true)

        openPanel.beginSheetModal(for: parent) { [weak self, weak project, weak parent] response in
            guard let self, let project, self.project === project, let parent, window === parent,
                  response == .OK, let selectedURL = openPanel.url else { return }
            let selectedPath = selectedURL.path

            if project.isValidCustomGitPath(selectedPath) {
                project.customGitPath = selectedPath
                model.sync(root: selectedPath)
            } else {
                let alert = NSAlert()
                alert.messageText = L10n.t("Invalid Git Repository Path")
                alert.informativeText = L10n.t("The selected directory must be within the project directory.")
                alert.alertStyle = .warning
                alert.addButton(withTitle: L10n.t("OK"))
                alert.beginSheetModal(for: parent)
            }
        }
    }

    private func clearCustomGitRepositoryPath() {
        guard let project else { return }
        project.customGitPath = nil
        model.sync(root: project.gitRoot(followingSessionAt: session?.currentDirectoryPath ?? ""))
    }

    private func copyChangedPaths() {
        let paths = Set(
            (model.mergeEntries + model.stagedEntries + model.changedEntries).map(\.path)
        ).sorted()
        copyToPasteboard(paths.joined(separator: "\n"))
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func resetRepositoryDrafts() {
        clearCommitDraft()
        controls.resetDraft()
        filterText = ""
        showFilter = false
        newBranchName = ""
        showBranchCreator = false
        operationExpanded = false
        mergeCollapsed = false
        stagedCollapsed = false
        changesCollapsed = false
        historyCollapsed = true
        expandedCommitIDs.removeAll()
    }

    private func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

