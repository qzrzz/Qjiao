//
//  TabSwitcher.swift
//  kero
//

import AppKit


/// 管理 Ctrl-Tab 切换手势；按住 Control 时只预选，松开后才真正切换。
@MainActor
final class TabSwitcherController {
    enum Change { case presentation, highlight, preview(UUID) }
    var onChange: (Change) -> Void = { _ in }
    private(set) var isPresented = false
    private(set) var highlightedTabID: UUID?
    private(set) var terminalPreviews: [UUID: String] = [:]
    /// 唤起切换手势时截取的 Tab 顺序列表（手势期间冻结，防止高亮卡片重新洗牌）。
    private(set) var orderedTabIDs: [UUID] = []

    private(set) weak var activeProject: Project?
    private var previewTask: Task<Void, Never>?
    private var previewedThisGesture = Set<UUID>()
    private var isConsumingTabKey = false
    private var isConsumingEscapeKey = false
    private var acceptsPointerHighlight = false

    /// 切换器在界面中渲染的 Tab 列表（按 Recency 或默认顺序）。
    func orderedTabs(in project: Project) -> [PaneTab] {
        guard AppSettings.shared.tabSwitcherSortByRecency else { return project.tabs }
        let byID = Dictionary(project.tabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = orderedTabIDs.compactMap { byID[$0] }
        return ordered.isEmpty ? project.tabs : ordered
    }

    /// 处理窗口级键盘事件；返回 true 表示事件应被切换器消费。
    func handle(_ event: NSEvent, manager: TerminalManager) -> Bool {
        switch event.type {
        case .mouseMoved:
            // 切换器刚出现时可能正好位于静止指针下，等待真实移动后才允许 Hover 改写键盘选择。
            acceptsPointerHighlight = isPresented
        case .keyUp:
            if event.keyCode == 48, isConsumingTabKey {
                isConsumingTabKey = false
                return true
            }
            if event.keyCode == 53, isConsumingEscapeKey {
                isConsumingEscapeKey = false
                return true
            }
        case .keyDown:
            if isPresented, event.keyCode == 53 {
                isConsumingEscapeKey = true
                cancel()
                return true
            }
            guard event.keyCode == 48 else { return false }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.control),
                  flags.isDisjoint(with: [.command, .option])
            else {
                isConsumingTabKey = false
                return false
            }
            if cycle(
                    manager: manager,
                    reverse: flags.contains(.shift)
            ) {
                isConsumingTabKey = true
                return true
            }
        case .flagsChanged:
            if isPresented, !event.modifierFlags.contains(.control) {
                commit()
                return true
            }
        default:
            break
        }
        return false
    }

    /// 点击列表项时立即选择并关闭切换器。
    func select(_ tabID: UUID, in project: Project) {
        guard project.tabs.contains(where: { $0.id == tabID }) else { return }
        project.selectTab(tabID)
        reset()
    }

    /// 指针移动到卡片后仅调整候选项，不提前切换真实标签。
    func highlight(_ tabID: UUID, in project: Project) {
        guard acceptsPointerHighlight,
              isPresented,
              activeProject === project,
              highlightedTabID != tabID,
              project.tabs.contains(where: { $0.id == tabID })
        else { return }
        highlightedTabID = tabID
        onChange(.highlight)
    }

    private func cycle(manager: TerminalManager, reverse: Bool) -> Bool {
        guard let project = manager.selectedProject,
              project.tabs.count > 1,
              let selectedID = project.selectedTabID else { return false }

        if activeProject !== project || !isPresented {
            previewTask?.cancel()
            previewedThisGesture.removeAll()
            activeProject = project
            if AppSettings.shared.tabSwitcherSortByRecency {
                orderedTabIDs = project.tabsByRecency.map(\.id)
                let tabs = orderedTabs(in: project)
                let initialIndex = (reverse ? (tabs.count - 1) : 1) % tabs.count
                highlightedTabID = tabs[initialIndex].id
            } else {
                orderedTabIDs = project.tabs.map(\.id)
                highlightedTabID = selectedID
            }
            acceptsPointerHighlight = false
            let contentIDs = Set(project.tabs.flatMap(\.allContents).map(\.id))
            terminalPreviews = terminalPreviews.filter { contentIDs.contains($0.key) }
            isPresented = true
            onChange(.presentation)
            return true
        }

        let tabs = orderedTabs(in: project)
        guard let currentID = highlightedTabID,
              let currentIndex = tabs.firstIndex(where: { $0.id == currentID })
        else {
            cancel()
            return false
        }
        let offset = reverse ? -1 : 1
        let nextIndex = (currentIndex + offset + tabs.count) % tabs.count
        highlightedTabID = tabs[nextIndex].id
        acceptsPointerHighlight = false
        onChange(.highlight)
        return true
    }

    private func commit() {
        guard let project = activeProject,
              let tabID = highlightedTabID,
              project.tabs.contains(where: { $0.id == tabID }) else {
            cancel()
            return
        }
        project.selectTab(tabID)
        reset()
    }

    func cancel() {
        reset()
    }

    private func reset() {
        let wasPresented = isPresented
        previewTask?.cancel()
        previewTask = nil
        isPresented = false
        highlightedTabID = nil
        activeProject = nil
        acceptsPointerHighlight = false
        if wasPresented { onChange(.presentation) }
    }

    /// 只为已经初始化的终端刷新预览。访问惰性 Session 的 `terminalView`
    /// 会启动 Shell，因此必须先过滤，保证打开切换器不会改变后台生命周期。
    func refreshTerminalPreviews(for tabs: [PaneTab]) {
        previewTask?.cancel()
        let sessions = tabs.flatMap(\.sessions).filter { $0.isInitialized && !previewedThisGesture.contains($0.id) }
        guard !sessions.isEmpty else { return }

        previewTask = Task { @MainActor [weak self] in
            await Task.yield()
            for session in sessions {
                guard !Task.isCancelled,
                      let self,
                      self.isPresented,
                      session.isInitialized
                else { return }
                previewedThisGesture.insert(session.id)
                if let preview = TerminalHistorySerializer.previewText(
                    from: session.terminalView,
                    maxLines: 28,
                    maxColumns: 140
                ), terminalPreviews[session.id] != preview {
                    terminalPreviews[session.id] = preview
                    onChange(.preview(session.id))
                }
                await Task.yield()
            }
        }
    }
}

