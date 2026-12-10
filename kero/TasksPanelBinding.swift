import AppKit
import Combine

final class TasksPanelBinding {
    struct Configuration {
        let model: ProjectPanelModel
        let project: Project
        let manager: TerminalManager
        let runPackageScript: (String, TerminalManager.PackageScriptRunMode) -> Void
        let openPackageJSON: () -> Void
    }

    private var subscriptions = Set<AnyCancellable>()
    private var identities: [ObjectIdentifier] = []
    private var pending = false
    private var refresh: () -> Void = {}
    func bind(view: TasksCollectionView, panel: Configuration) {
        refresh = { [weak view] in
            let sections = TasksPanelContent.sections(model: panel.model, project: panel.project, manager: panel.manager, runPackage: panel.runPackageScript, editPackage: panel.openPackageJSON)
            view?.configure(sections: sections, hasProject: true)
        }
        let next = [ObjectIdentifier(panel.model), ObjectIdentifier(panel.project), ObjectIdentifier(panel.manager)]
        if next != identities {
            identities = next
            subscriptions.removeAll()
            for publisher in [panel.model.objectWillChange.eraseToAnyPublisher(), panel.project.objectWillChange.eraseToAnyPublisher(), panel.manager.objectWillChange.eraseToAnyPublisher(), L10n.shared.objectWillChange.eraseToAnyPublisher()] {
                publisher.sink { [weak self] in self?.schedule() }.store(in: &subscriptions)
            }
        }
        refresh()
    }
    private func schedule() {
        guard !pending else { return }
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pending = false
            self.refresh()
        }
    }
    func stop() { subscriptions.removeAll(); refresh = {} }
}
