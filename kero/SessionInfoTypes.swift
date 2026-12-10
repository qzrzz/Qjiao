import AppKit

struct SessionInfoHeaderData {
    var title = ""
    var subtitle: String?
    var path = ""
    var displayedPath = ""
    var icon: NSImage?
    var busy = false
    var running = false
}
struct SessionInfoProcessItem {
    let data: SidebarProbe.ProcessItem
    let kill: (Bool) -> Void
    let copy: (String) -> Void
}
struct SessionInfoPortItem {
    let data: SidebarProbe.PortItem
    let kill: (Bool) -> Void
    let copy: (String) -> Void
    let open: () -> Void
}
struct SessionInfoAgentData: Equatable {
    let kind: AgentKind
    let status: AgentStatus
    @MainActor
    var color: NSColor {
        switch status {
        case .working: return .init(srgbRed: 0.25, green: 0.73, blue: 0.31, alpha: 1)
        case .blocked: return .init(srgbRed: 0.96, green: 0.62, blue: 0.14, alpha: 1)
        case .done: return Theme.cursor
        case .none: return .secondaryLabelColor
        }
    }
}
struct SidebarToolChoice {
    let id: String
    let name: String
    let icon: NSImage?
    let selected: Bool
    var section: String? = nil
    let open: () -> Void
}
struct SidebarToolGroup {
    let id: String
    let title: String
    let choices: [SidebarToolChoice]
    let enabled: Bool
}
struct SessionInfoContent {
    var contextID = ""
    var header = SessionInfoHeaderData()
    var refresh: () -> Void = {}
    var revealPath: () -> Void = {}
    var copyPath: () -> Void = {}
    var agent: SessionInfoAgentData?
    var tools: [SidebarToolGroup] = []
    var tasks: [NativeTaskSection] = []
    var processes: [SessionInfoProcessItem] = []
    var ports: [SessionInfoPortItem] = []
}
