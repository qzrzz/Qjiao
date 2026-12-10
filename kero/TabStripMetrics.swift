import AppKit

struct ElasticTabSlot: Equatable {
    var width: CGFloat
    var iconOnly: Bool
}

/// 主内容 Tabs 宽度常量与弹性分配算法。
enum TabStripMetrics {
    static let interTabSpacing: CGFloat = 3
    /// 标签条未满时的单 Tab 最小宽度。
    static let relaxedTabMinWidth: CGFloat = 150
    /// 标签条已满（滚动模式）时的单 Tab 最小宽度。
    static let compressedTabMinWidth: CGFloat = 130
    /// 标签条未满时的单 Tab 最大宽度。
    static let relaxedTabMaxWidth: CGFloat = 220
    /// 标签条已满（滚动模式）时的单 Tab 最大宽度。
    static let compressedTabMaxWidth: CGFloat = 140
    /// 换行模式单列阈值：可用宽度低于 320pt 时才排 1 列，>= 320pt 时最少 2 列。
    static let wrapSingleColumnThreshold: CGFloat = 320
    /// 换行模式目标宽度（用于计算 3 列及以上断点）。
    static let wrapTabMinWidth: CGFloat = 240
    /// 换行模式单 Tab 均分保底宽度。
    static let wrapTabMinColumnWidth: CGFloat = 120
    /// 滚动 / 弹性模式的单行 Tab 高度。
    static let rowHeight: CGFloat = 26
    /// 多层模式的单行 Tab 高度（比默认高 4pt）。
    static let wrapRowHeight: CGFloat = 30
    /// 滚动 / 弹性模式条目上下内边距。
    static let tabVerticalPadding: CGFloat = 5
    /// 多层模式条目上下内边距（图标 16 + 7×2 = 30）。
    static let wrapTabVerticalPadding: CGFloat = 7
    /// 换行模式最多排几行。
    static let maxWrapRows = 3
    /// 换行模式第一行 Tab 上方的空白（可拖窗口）。
    static let wrapTopInset: CGFloat = 8
    /// 多层模式 Tabs 下方额外空白（可拖窗口，右键切换布局）。
    static let wrapBottomInset: CGFloat = 10
    /// 仅图标态固定宽度：图标 + 左右内边距。
    static let iconOnlyWidth: CGFloat = 32
    /// 分配宽度低于此值时切换为仅图标（无标题、无关闭）。
    static let iconOnlyThreshold: CGFloat = 72

    /// 图标 + 关闭占位 + 分栏提示等固定配件宽（与 `TabItemChrome` 布局一致）。
    /// leading 9 + icon 16 + HStack 间距×2 + close 14 + trailing 5 = 54；多分栏再加徽章约 24。
    static func accessoryWidth(paneCount: Int) -> CGFloat {
        paneCount > 1 ? 83 : 54
    }

    /// 标题理想像素宽（向上取整，避免与 SwiftUI 布局差 1pt 误判）。
    static func idealTitleWidth(_ title: String) -> CGFloat {
        ceil(
            (title as NSString).size(
                withAttributes: [.font: SidebarTypography.bodyNSFont]
            ).width
        )
    }

    static func naturalWidth(title: String, paneCount: Int) -> CGFloat {
        let titleWidth = idealTitleWidth(title)
        let floor = min(relaxedTabMinWidth, relaxedTabMaxWidth)
        return min(
            max(titleWidth + accessoryWidth(paneCount: paneCount), floor),
            relaxedTabMaxWidth
        )
    }

    /// 弹性模式：激活 Tab 保持自然全宽（受 max 限制）；先从最左侧非激活 Tab 连续压缩到仅图标，
    /// 仍不够再从最右侧非激活 Tab 压缩。激活 Tab 不参与压缩。
    static func resolveElastic(
        titles: [String],
        paneCounts: [Int],
        activeIndex: Int,
        availableWidth: CGFloat
    ) -> [ElasticTabSlot] {
        let count = titles.count
        guard count > 0 else { return [] }
        let safeActive = min(max(activeIndex, 0), count - 1)
        var widths: [CGFloat] = (0..<count).map { index in
            naturalWidth(title: titles[index], paneCount: paneCounts[index])
        }

        func totalWidth() -> CGFloat {
            widths.reduce(0, +) + interTabSpacing * CGFloat(max(count - 1, 0))
        }

        var deficit = totalWidth() - availableWidth
        if deficit > 0.5, availableWidth > 0 {
            // 左侧：从最左（远离激活）向激活方向压缩。
            if safeActive > 0 {
                for index in 0..<safeActive where deficit > 0.5 {
                    let reducible = widths[index] - iconOnlyWidth
                    guard reducible > 0 else { continue }
                    let take = min(reducible, deficit)
                    widths[index] -= take
                    deficit -= take
                }
            }
            // 右侧：从最右（远离激活）向激活方向压缩。
            if deficit > 0.5, safeActive < count - 1 {
                for index in stride(from: count - 1, through: safeActive + 1, by: -1)
                where deficit > 0.5 {
                    let reducible = widths[index] - iconOnlyWidth
                    guard reducible > 0 else { continue }
                    let take = min(reducible, deficit)
                    widths[index] -= take
                    deficit -= take
                }
            }
        }

        return widths.enumerated().map { index, width in
            let iconOnly = index != safeActive && width <= iconOnlyThreshold + 0.5
            let resolved = iconOnly ? iconOnlyWidth : width
            return ElasticTabSlot(width: resolved, iconOnly: iconOnly)
        }
    }

    /// 按自然宽度从左到右装满一行再换行；单枚过宽也独占一行。
    static func packWrapRows(widths: [CGFloat], availableWidth: CGFloat) -> [[Int]] {
        var rows: [[Int]] = []
        var current: [Int] = []
        var used: CGFloat = 0
        let limit = max(availableWidth, 1)
        for (index, width) in widths.enumerated() {
            let extra = current.isEmpty ? width : used + interTabSpacing + width
            if !current.isEmpty, extra > limit + 0.5 {
                rows.append(current)
                current = [index]
                used = width
            } else {
                current.append(index)
                used = extra
            }
        }
        if !current.isEmpty {
            rows.append(current)
        }
        return rows
    }

    static func wrapRowCount(widths: [CGFloat], availableWidth: CGFloat) -> Int {
        max(packWrapRows(widths: widths, availableWidth: availableWidth).count, 1)
    }

    static func wrapRowCount(tabCount: Int, availableWidth: CGFloat) -> Int {
        guard availableWidth > 0, tabCount > 0 else { return 1 }
        let tabWidth = wrapFilledWidth(
            tabCount: tabCount,
            availableWidth: availableWidth
        )
        // 标签宽度统一时直接算行容量，避免窗口拖动时为所有标签构造行数组。
        let lineBudget = max(1, availableWidth) + 0.5 + interTabSpacing
        let capacity = min(tabCount, max(1, Int(floor(lineBudget / (tabWidth + interTabSpacing)))))
        return (tabCount - 1) / capacity + 1
    }

    /// 换行内容的总高度（可超过 3 行，供纵向滚动）。
    static func wrapContentHeight(rowCount: Int) -> CGFloat {
        let rows = max(rowCount, 1)
        return CGFloat(rows) * wrapRowHeight + CGFloat(max(rows - 1, 0)) * interTabSpacing
    }

    /// 换行视口高度：最多 3 行。
    static func wrapViewportHeight(rowCount: Int) -> CGFloat {
        wrapContentHeight(rowCount: min(max(rowCount, 1), maxWrapRows))
    }

    /// 一行按最小宽度最多能放下的 Tab 数（320pt 以下才为 1 列，>= 320pt 时最少 2 列）。
    static func wrapTabsPerFullRow(availableWidth: CGFloat) -> Int {
        guard availableWidth > 0 else { return 1 }
        if availableWidth < wrapSingleColumnThreshold {
            return 1
        }
        let slot = wrapTabMinWidth + interTabSpacing
        let calculated = Int(floor((availableWidth + interTabSpacing) / slot))
        return max(2, calculated)
    }

    /// 均分容器宽度：单行按实际枚数填满；多行按满行枚数均分（末行同宽，右侧可留白）。
    static func wrapFilledWidth(tabCount: Int, availableWidth: CGFloat) -> CGFloat {
        guard availableWidth > 0, tabCount > 0 else { return iconOnlyWidth }
        let perRow = min(wrapTabsPerFullRow(availableWidth: availableWidth), tabCount)
        let spacing = interTabSpacing * CGFloat(max(perRow - 1, 0))
        let filled = (availableWidth - spacing) / CGFloat(perRow)
        let minFloor = availableWidth < wrapSingleColumnThreshold ? iconOnlyWidth : wrapTabMinColumnWidth
        // 向下取整，避免 2/3 枚 × 均分宽因浮点略超容器而挤到下一行。
        return min(availableWidth, max(minFloor, filled.rounded(.down)))
    }

    /// 顶栏标签条高度：非换行始终单行；换行按填满后的宽度排行，最多 3 行。
    static func stripHeight(
        mode: TabsLayoutMode,
        tabCount: Int,
        availableWidth: CGFloat
    ) -> CGFloat {
        guard mode == .wrap, availableWidth > 0, tabCount > 0 else {
            return rowHeight
        }
        return wrapViewportHeight(rowCount: wrapRowCount(tabCount: tabCount, availableWidth: availableWidth))
    }
}

