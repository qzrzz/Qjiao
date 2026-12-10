import Foundation

/// 系统代理摘要（来自 `scutil --proxy`）。
struct SystemProxyInfo: Equatable {
    var enabled: Bool
    /// 一行摘要，如 `HTTP 127.0.0.1:7890` 或 `Off`。
    var summary: String
    /// HTTP URL 使用的代理。
    var httpProxyURL: String?
    /// HTTPS URL 使用的代理。
    var httpsProxyURL: String?
    /// 未配置对应 HTTP(S) 代理时可回退使用的 SOCKS 代理。
    var socksProxyURL: String?
    /// 系统自动代理配置（PAC）的地址；curl 无法直接执行 PAC 时保留此值以报告原因。
    var pacURL: String?
    /// 系统启用了 WPAD 自动发现；curl 无法直接执行该配置。
    var wpadEnabled: Bool
    /// 系统设置中应绕过代理的主机模式。
    var bypassHosts: [String]
    /// 系统设置中是否绕过无点号的简单主机名。
    var excludeSimpleHostnames: Bool

    /// 供界面展示和复制的优先代理端点。
    var curlProxyURL: String? { httpsProxyURL ?? httpProxyURL ?? socksProxyURL }

    /// 终端代理环境变量（zsh/bash 一行 `export`）；无可用 HTTP(S)/SOCKS 时为 nil。
    /// 示例：`export https_proxy=http://127.0.0.1:1886 http_proxy=http://127.0.0.1:1886 all_proxy=socks5://127.0.0.1:1886`
    var shellExportCommand: String? {
        let http = httpProxyURL
        let https = httpsProxyURL
        // shell 侧常用 socks5；curl 探测用的 socks5h 在此转为 socks5。
        let socks = socksProxyURL.map {
            $0.replacingOccurrences(of: "socks5h://", with: "socks5://")
        }

        // 仅 SOCKS：三项都指向 SOCKS。
        if http == nil, https == nil, let socks {
            return "export https_proxy=\(socks) http_proxy=\(socks) all_proxy=\(socks)"
        }

        var assignments: [String] = []
        // 顺序与常见终端习惯一致：https → http → all。
        if let https {
            assignments.append("https_proxy=\(https)")
        } else if let http {
            // 仅有 HTTP 代理时，HTTPS 也指向同一端点。
            assignments.append("https_proxy=\(http)")
        }
        if let http {
            assignments.append("http_proxy=\(http)")
        } else if let https {
            assignments.append("http_proxy=\(https)")
        }
        if let socks {
            assignments.append("all_proxy=\(socks)")
        } else if let fallback = https ?? http {
            // 无 SOCKS 时用 HTTP 代理填 all_proxy，便于 git 等读取。
            assignments.append("all_proxy=\(fallback)")
        }

        guard !assignments.isEmpty else { return nil }
        return "export " + assignments.joined(separator: " ")
    }
}

/// 一次 CLI 采集快照；字段均为可选，单项失败时 UI 显示 —。
struct SystemSnapshot: Equatable {
    var cpuUsagePercent: Double?
    var memoryTotalBytes: UInt64?
    /// 与活动监视器「已使用内存」一致：App + Wired + Compressed（不含文件缓存）。
    var memoryUsedBytes: UInt64?
    /// App 内存（匿名页 − purgeable），与活动监视器「App 内存」对齐。
    var memoryAppBytes: UInt64?
    /// Wired（不可换出）。
    var memoryWiredBytes: UInt64?
    /// Compressor 占用的物理页（活动监视器「被压缩」）。
    var memoryCompressedBytes: UInt64?
    /// 文件缓存（file-backed pages），可被系统回收。
    var memoryCachedBytes: UInt64?
    /// 真正空闲页（Pages free）。
    var memoryFreeBytes: UInt64?
    /// 交换区已用 / 总量（`sysctl vm.swapusage`）。
    var memorySwapUsedBytes: UInt64?
    var memorySwapTotalBytes: UInt64?
    var diskTotalBytes: UInt64?
    var diskFreeBytes: UInt64?
    /// 最近 1 分钟磁盘传输量（字节）；折线采样源。
    /// 注：macOS iostat 的 MB 为设备读写合计，无单独写入列。
    var diskWriteBytesLastMinute: Double?
    /// 自首次磁盘检测起的累计传输量（字节）；行内文本展示。
    var diskWriteBytesSession: Double?
    /// 自首次磁盘检测起的累计时长（秒）。
    var diskWriteElapsedSeconds: TimeInterval?
    var netDownloadBytesPerSec: Double?
    var netUploadBytesPerSec: Double?
    /// 本机局域网 IPv4（优先默认路由网卡）。
    var localIPv4Address: String?
    /// 对应网卡名，如 `en0` / `en6`。
    var localIPv4Interface: String?
    /// 本机出口 IP（通过 Cloudflare trace 获取）。
    var publicIPv4Address: String?
    /// 出口 IP 所在国家/地区代码（如 `JP`）。
    var publicIPLocation: String?
    /// 出口 IP 所在国家/地区的 Emoji 国旗（如 `🇯🇵`）。
    var publicIPLocationEmoji: String?
    var proxy: SystemProxyInfo?
    var reachability: [SystemReachabilityItem] = []
    var updatedAt: Date?
}

