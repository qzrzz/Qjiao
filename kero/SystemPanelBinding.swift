import AppKit
import Combine

final class SystemPanelBinding {
    private var subscription: AnyCancellable?
    private var identity: ObjectIdentifier?
    private var pending = false
    private var refresh: () -> Void = {}
    func bind(_ model: SystemInfoModel, to view: SystemPanelView) {
        refresh = { [weak model, weak view] in
            guard let model, let view else { return }
            var data = SystemPanelData()
            data.snapshot = model.snapshot
            data.cpuHistory = model.cpuHistory
            data.memoryHistory = model.memoryHistory
            data.diskHistory = model.diskWriteHistory
            data.isRefreshing = model.isRefreshing
            data.isRefreshingIP = model.isRefreshingIP
            data.sites = model.sites
            data.interval = model.reachabilityInterval
            data.probingSiteIDs = model.probingSiteIDs
            data.historyCapacity = SystemInfoModel.historyCapacity
            data.diskHistoryCapacity = SystemInfoModel.diskWriteHistoryCapacity
            var actions = SystemPanelActions()
            actions.refresh = { [weak model] in model?.refreshNow() }
            actions.refreshIP = { [weak model] in Task { await model?.refreshIP() } }
            actions.probeAll = { [weak model] in model?.probeAllNow() }
            actions.setInterval = { [weak model] in model?.setReachabilityInterval($0) }
            actions.addSite = { [weak model] in model?.addSite(name: $0, url: $1, method: $2) }
            actions.updateSite = { [weak model] in model?.updateSite(id: $0, name: $1, url: $2, method: $3) }
            actions.deleteSite = { [weak model] in model?.deleteSite(id: $0) }
            actions.setMethod = { [weak model] in model?.setSiteMethod(id: $0, method: $1) }
            actions.probeSite = { [weak model] in model?.probeSiteNow(id: $0) }
            actions.copyText = { text in NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
            view.configure(data, actions: actions)
        }
        if identity != ObjectIdentifier(model) {
            identity = ObjectIdentifier(model)
            subscription = model.objectWillChange.sink { [weak self] in self?.schedule() }
        }
        refresh()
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
    func stop() { subscription = nil; refresh = {}; identity = nil }
}
