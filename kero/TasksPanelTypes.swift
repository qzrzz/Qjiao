import Foundation

struct NativeTaskData: Equatable {
    let id: String
    let name: String
    let tooltip: String
    let status: UniversalScriptStatus
    let port: Int?
    let isNpm: Bool
    let hasPackageEditor: Bool
}
struct NativeTaskItem {
    let data: NativeTaskData
    let run: (UniversalScriptRunMode) -> Void
    let stop: () -> Void
    let restart: (UniversalScriptRunMode) -> Void
    var editPackage: (() -> Void)?
    var openPort: (() -> Void)?
}
struct NativeTaskSection {
    let id: String
    let title: String
    let emptyText: String
    let warning: String?
    let tasks: [NativeTaskItem]
}

