import Foundation

/// 采集与原生界面共用的数据结构，不启动进程探测。
enum SidebarProbe {
    // MARK: - Types

    struct PackageScript: Identifiable, Equatable {
        let name: String
        let command: String
        var id: String { name }
    }

    /// 项目根目录下的包清单文件。
    enum PackageManifest: String, Equatable {
        case packageJSON = "package.json"
        case mygoJSON = "mygo.json"

        nonisolated var fileName: String { rawValue }
    }

    /// 包清单中的元数据信息（名称、版本、仓库地址）。
    struct PackageInfo: Equatable {
        let name: String?
        let version: String?
        let repositoryUrl: String?
        let manifest: PackageManifest

        /// 是否包含至少一项有效数据。
        nonisolated var hasContent: Bool {
            !(name?.isEmpty ?? true) || !(version?.isEmpty ?? true) || !(repositoryUrl?.isEmpty ?? true)
        }
    }

    struct ProcessItem: Identifiable, Equatable {
        var id: pid_t { pid }
        let pid: pid_t
        /// 可执行名，如 `node`。
        let name: String
        /// 完整路径，供 tooltip。
        let executable: String
        let cpu: Double
        /// RSS，单位 KB。
        let memoryKB: Int

        var memoryLabel: String {
            memoryKB >= 1024
                ? String(format: "%.0f MB", Double(memoryKB) / 1024)
                : "\(memoryKB) KB"
        }
    }

    struct PortItem: Identifiable, Equatable {
        nonisolated var id: String { "\(pid):\(port)" }
        let port: Int
        let pid: pid_t
        /// 该监听进程所属的终端 shell，用于精确绑定脚本状态。
        let rootShellPid: pid_t
        let processName: String

        var url: URL? { URL(string: "http://localhost:\(port)/") }
    }

    /// `package.json` 元数据；用于跳过未变更的解码。
    struct PackageFileState: Equatable {
        let exists: Bool
        let modificationDate: Date?
        let size: UInt64?
    }

}
