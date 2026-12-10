import AppKit

struct SystemPanelData: Equatable {
    var snapshot = SystemSnapshot()
    var cpuHistory: [Double] = []
    var memoryHistory: [Double] = []
    var diskHistory: [Double] = []
    var isRefreshing = false
    var isRefreshingIP = false
    var sites: [ReachabilitySite] = []
    var interval: ReachabilityInterval = .default
    var probingSiteIDs: Set<UUID> = []
    var historyCapacity = 60
    var diskHistoryCapacity = 60

    var memoryPercentText: String? {
        guard let used = snapshot.memoryUsedBytes,
              let total = snapshot.memoryTotalBytes, total > 0 else { return nil }
        let pct = Int((Double(used) / Double(total) * 100).rounded())
        return "\(pct)%"
    }

    var memoryDetailText: String? {
        guard let used = snapshot.memoryUsedBytes else { return nil }
        if let total = snapshot.memoryTotalBytes, total > 0 {
            return "\(formatBytesShort(used))/\(formatBytesShort(total))"
        }
        return formatBytesShort(used)
    }

    /// 内存 tooltip：与活动监视器口径一致（Used = App + Wired + Compressed，不含 Cached）。
    /// 固定标签栏宽（pad 到 10）+ 数值；数字由 Tooltip monospacedDigit 渲染。
    var memoryTooltip: String? {
        guard let used = snapshot.memoryUsedBytes else { return nil }
        var lines: [String] = []
        if let total = snapshot.memoryTotalBytes, total > 0 {
            let usedPct = Double(used) / Double(total) * 100
            lines = [
                tooltipLine("Total", formatBytes(total)),
                tooltipLine("Used", "\(formatBytes(used))  (\(formatPercent1(usedPct))%)"),
            ]
        } else {
            lines = [tooltipLine("Used", formatBytes(used))]
        }
        // 细分与活动监视器右侧列对应：App / Wired / Compressed。
        if let app = snapshot.memoryAppBytes {
            lines.append(tooltipLine("App", formatBytes(app)))
        }
        if let wired = snapshot.memoryWiredBytes {
            lines.append(tooltipLine("Wired", formatBytes(wired)))
        }
        if let compressed = snapshot.memoryCompressedBytes {
            lines.append(tooltipLine("Compressed", formatBytes(compressed)))
        }
        if let cached = snapshot.memoryCachedBytes {
            lines.append(tooltipLine("Cached", formatBytes(cached)))
        }
        if let free = snapshot.memoryFreeBytes {
            lines.append(tooltipLine("Free", formatBytes(free)))
        } else if let total = snapshot.memoryTotalBytes, total > used {
            // 无 vm_stat free 时回退为 total − used（可能含缓存）。
            lines.append(tooltipLine("Free", formatBytes(total - used)))
        }
        if let swapUsed = snapshot.memorySwapUsedBytes {
            if let swapTotal = snapshot.memorySwapTotalBytes, swapTotal > 0 {
                let pct = Double(swapUsed) / Double(swapTotal) * 100
                lines.append(
                    tooltipLine(
                        "Swap",
                        "\(formatBytes(swapUsed)) / \(formatBytes(swapTotal))  (\(formatPercent1(pct))%)"
                    )
                )
            } else {
                lines.append(tooltipLine("Swap", formatBytes(swapUsed)))
            }
        }
        return lines.joined(separator: "\n")
    }

    var diskPercentText: String? {
        guard let free = snapshot.diskFreeBytes,
              let total = snapshot.diskTotalBytes, total > 0 else { return nil }
        let used = total > free ? total - free : 0
        let pct = Int((Double(used) / Double(total) * 100).rounded())
        return "\(pct)%"
    }

    var diskDetailText: String? {
        // 行内浅色：仅会话累计传输量；累计时长只放 tooltip。
        snapshot.diskWriteBytesSession.map { "W \(formatDiskWriteAmount($0))" }
    }

    /// 磁盘百分比 tooltip：容量 + 最近 1 分钟 / 会话累计 / 累计时长。
    var diskCapacityTooltip: String? {
        guard let free = snapshot.diskFreeBytes,
              let total = snapshot.diskTotalBytes, total > 0 else { return nil }
        let used = total > free ? total - free : 0
        let usedPct = Double(used) / Double(total) * 100
        let freePct = Double(free) / Double(total) * 100
        var lines = [
            tooltipLine("Volume", "/"),
            tooltipLine("Total", formatBytes(total)),
            tooltipLine("Used", "\(formatBytes(used))  (\(formatPercent1(usedPct))%)"),
            tooltipLine("Free", "\(formatBytes(free))  (\(formatPercent1(freePct))%)"),
        ]
        if let lastMin = snapshot.diskWriteBytesLastMinute {
            lines.append(tooltipLine("Write 1m", formatDiskWriteAmount(lastMin)))
        }
        if let session = snapshot.diskWriteBytesSession {
            lines.append(tooltipLine("Write Σ", formatDiskWriteAmount(session)))
        }
        if let elapsed = snapshot.diskWriteElapsedSeconds {
            lines.append(tooltipLine("Elapsed", formatElapsed(elapsed)))
        }
        return lines.joined(separator: "\n")
    }

    /// tooltip 行：标签 pad 到固定字符宽，数值左起对齐（配合 monospacedDigit）。
    func tooltipLine(_ label: String, _ value: String, labelWidth: Int = 10) -> String {
        let padded = L10n.t(label).padding(toLength: labelWidth, withPad: " ", startingAt: 0)
        return "\(padded) \(value)"
    }

    /// 最近 1 分钟传输量按窗口内峰值归一到 0...1，便于折线纵向铺满。
    func writeRateNormalize(_ history: [Double]) -> (Double) -> Double {
        let peak = history.max() ?? 0
        let scale = peak > 0 ? peak : 1
        return { value in min(max(value / scale, 0), 1) }
    }

    var localIPHelp: String {
        if let address = snapshot.localIPv4Address {
            if let iface = snapshot.localIPv4Interface {
                return "\(iface)  \(address)"
            }
            return address
        }
        return L10n.t("No local IPv4")
    }

    /// 出口 IP 的悬浮提示信息（含 Location 代码）。
    var publicIPHelp: String {
        if let publicAddr = snapshot.publicIPv4Address {
            if let loc = snapshot.publicIPLocation {
                return L10n.format("Public IP: %@ (%@)", publicAddr, loc)
            }
            return L10n.format("Public IP: %@", publicAddr)
        }
        return L10n.t("No public IP")
    }

    /// IP 行的可访问性说明文本。
    var ipRowAccessibilityLabel: String {
        var label = L10n.format("Local IP %@", snapshot.localIPv4Address ?? "—")
        if let publicAddr = snapshot.publicIPv4Address {
            label += ", " + L10n.format("Public IP %@", publicAddr)
        }
        return label
    }

    var proxyRowTooltip: String {
        snapshot.proxy?.summary ?? "—"
    }

    var proxyEnabled: Bool {
        snapshot.proxy?.enabled == true
    }

    /// 行内展示 host:port；PAC / Off 原样。
    var proxyEndpointText: String {
        guard let proxy = snapshot.proxy else { return "—" }
        if !proxy.enabled { return L10n.t("Off") }
        if let url = proxy.curlProxyURL,
           let stripped = url.range(of: "://").map({ String(url[$0.upperBound...]) }) {
            return stripped
        }
        // summary 形如 "HTTPS 127.0.0.1:1886" 或 "PAC …"
        let parts = proxy.summary.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2, parts[1].contains(":") || parts[0] == "PAC" {
            return parts[1]
        }
        return proxy.summary
    }

    /// 可复制的 `export http(s)_proxy=…` 命令；PAC/WPAD 且无显式代理时为 nil。
    var proxyShellExportCommand: String? {
        snapshot.proxy?.shellExportCommand
    }

    func latencyText(_ status: SystemReachabilityStatus, checking: Bool) -> String {
        if checking { return "..." }
        switch status {
        case .unknown: return "—"
        case .reachable(let ms):
            guard let ms else { return "OK" }
            if ms < 1000 { return "\(ms)ms" }
            let seconds = Double(ms) / 1000
            if seconds < 10 {
                return String(format: "%.1fs", seconds)
            }
            return String(format: "%.0fs", seconds)
        case .unreachable:
            return "—"
        }
    }

    // MARK: - Derived values

    var memoryFraction: Double {
        guard let used = snapshot.memoryUsedBytes,
              let total = snapshot.memoryTotalBytes, total > 0 else { return 0 }
        return Double(used) / Double(total)
    }

    var diskUsedFraction: Double {
        guard let free = snapshot.diskFreeBytes,
              let total = snapshot.diskTotalBytes, total > 0 else { return 0 }
        let used = total > free ? total - free : 0
        return Double(used) / Double(total)
    }

    /// 紧凑单位：1.2G / 512M，省横向空间。
    func formatBytesShort(_ bytes: UInt64) -> String {
        let units = ["B", "K", "M", "G", "T"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        if unit == 0 { return "\(bytes)B" }
        if value >= 100 {
            return String(format: "%.0f%@", value, units[unit])
        }
        if value >= 10 {
            return String(format: "%.1f%@", value, units[unit])
        }
        return String(format: "%.2f%@", value, units[unit])
    }

    /// 低负载偏 accent，升高后转琥珀/红。
    @MainActor
    func loadColor(_ fraction: Double, hasValue: Bool) -> NSColor {
        guard hasValue else { return .secondaryLabelColor.withAlphaComponent(0.35) }
        if fraction < 0.55 { return Theme.cursor }
        if fraction < 0.8 { return NSColor(srgbRed: 0.95, green: 0.65, blue: 0.2, alpha: 1) }
        return NSColor(srgbRed: 0.92, green: 0.35, blue: 0.3, alpha: 1)
    }

    func statusColor(_ status: SystemReachabilityStatus) -> NSColor {
        switch status {
        case .unknown: return .secondaryLabelColor.withAlphaComponent(0.45)
        case .reachable: return NSColor(srgbRed: 0.25, green: 0.73, blue: 0.31, alpha: 1)
        case .unreachable: return NSColor(srgbRed: 0.9, green: 0.35, blue: 0.3, alpha: 1)
        }
    }

    func formatBytes(_ bytes: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        if unit == 0 { return "\(bytes) B" }
        if value >= 100 {
            return String(format: "%.0f %@", value, units[unit])
        }
        if value >= 10 {
            return String(format: "%.1f %@", value, units[unit])
        }
        return String(format: "%.2f %@", value, units[unit])
    }

    func formatRate(_ bytesPerSec: Double) -> String {
        formatBytes(UInt64(max(0, bytesPerSec.rounded()))) + "/s"
    }

    /// 磁盘传输量（总量，非速率）。
    func formatDiskWriteAmount(_ bytes: Double) -> String {
        formatBytes(UInt64(max(0, bytes.rounded())))
    }

    /// 累计时长：`<1m` 显示秒，否则 `12m` / `1h 05m`。
    func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours == 0 { return "\(minutes)m" }
        return String(format: "%dh %02dm", hours, minutes)
    }

    /// tooltip 内一位小数百分比，与 monospacedDigit 搭配宽度更稳。
    func formatPercent1(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}
