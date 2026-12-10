import AppKit
import Combine

final class SessionInfoPanelBinding {
    struct Configuration {
        let model: SessionInfoModel
        let manager: TerminalManager
        let projectID: UUID
        let runPackageScript: (String, TerminalManager.PackageScriptRunMode) -> Void
        let openPackageJSON: () -> Void
    }

    private var subscriptions = Set<AnyCancellable>()
    private var identities: [ObjectIdentifier] = []
    private var pending = false
    private var refresh: () -> Void = {}
    private var refreshIcon: () -> Void = {}
    private let poller = SidebarVisiblePoller(interval: 0.3)
    func bind(_ panel: Configuration, to view: SessionInfoPanelView) {
        refresh = { [weak view] in
            guard let view else { return }
            view.configure(SessionInfoPanelContent.make(model: panel.model, manager: panel.manager, projectID: panel.projectID, prefersLight: view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua, runPackage: panel.runPackageScript, editPackage: panel.openPackageJSON))
        }
        refreshIcon = { [weak view, weak manager = panel.manager] in
            guard let view, let manager, view.isPanelVisible else { return }
            let icon = SessionInfoPanelContent.headerIcon(manager: manager, prefersLight: view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua)
            view.header.configureIcon(image: icon.0, running: icon.1)
        }
        let next = [ObjectIdentifier(panel.model), ObjectIdentifier(panel.manager)]
        if identities != next {
            identities = next
            subscriptions.removeAll()
            for publisher in [panel.model.objectWillChange.eraseToAnyPublisher(), panel.manager.objectWillChange.eraseToAnyPublisher(), AgentWatcher.shared.objectWillChange.eraseToAnyPublisher(), CodeEditorRegistry.shared.objectWillChange.eraseToAnyPublisher(), AIToolRegistry.shared.objectWillChange.eraseToAnyPublisher(), Theme.changes.objectWillChange.eraseToAnyPublisher(), AppSettings.shared.objectWillChange.eraseToAnyPublisher(), L10n.shared.objectWillChange.eraseToAnyPublisher()] {
                publisher.sink { [weak self] in self?.schedule() }.store(in: &subscriptions)
            }
            AgentWatcher.shared.activate(manager: panel.manager)
            if let session = panel.manager.selectedProject?.selectedSession { AgentWatcher.shared.refresh(session: session) }
        }
        view.onVisibilityChanged = { [weak self] visible in self?.setVisible(visible) }
        setVisible(view.isPanelVisible)
        refresh()
    }
    private func setVisible(_ visible: Bool) {
        // 前台图标没有发布事件，只刷新图标；面板隐藏时停止此轮询。
        poller.onTick = refreshIcon
        poller.setActive(visible)
    }
    private func schedule() {
        guard !pending else { return }
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pending = false
            refresh()
        }
    }
    func stop() { poller.setActive(false); poller.onTick = {}; subscriptions.removeAll(); refresh = {}; refreshIcon = {} }
}
