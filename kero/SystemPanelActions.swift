import Foundation

struct SystemPanelActions {
    var refresh: () -> Void = {}
    var refreshIP: () -> Void = {}
    var probeAll: () -> Void = {}
    var setInterval: (ReachabilityInterval) -> Void = { _ in }
    var addSite: (String, String, ReachabilityHTTPMethod) -> Void = { _, _, _ in }
    var updateSite: (UUID, String, String, ReachabilityHTTPMethod) -> Void = { _, _, _, _ in }
    var deleteSite: (UUID) -> Void = { _ in }
    var setMethod: (UUID, ReachabilityHTTPMethod) -> Void = { _, _ in }
    var probeSite: (UUID) -> Void = { _ in }
    var copyText: (String) -> Void = { _ in }
}
