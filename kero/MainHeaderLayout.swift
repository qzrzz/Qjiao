import AppKit

/// AppKit 主窗口与标签条共同使用相同的宽度预算和换行高度。
struct MainHeaderLayout {
    static let newTabSpacing: CGFloat = 4
    let leading: CGFloat
    let top: CGFloat
    let bottom: CGFloat
    let stripWidth: CGFloat
    let verticalActions: Bool
    let height: CGFloat

    init(width: CGFloat, mode: TabsLayoutMode, tabCount: Int, hasProject: Bool,
         showsLeftToggle: Bool, isPaneZoomed: Bool) {
        let edge = HeaderTabActionMetrics.edgePadding
        let actionSize = HeaderTabActionMetrics.size
        let spacing = HeaderTabActionMetrics.spacing
        let wraps = mode == .wrap && tabCount > 0
        leading = showsLeftToggle ? 84 : edge
        top = 8 + (wraps ? TabStripMetrics.wrapTopInset : 0)
        bottom = 8 + (wraps ? TabStripMetrics.wrapBottomInset : 0)
        let base = max(0, width - leading - (showsLeftToggle ? actionSize + 12 : 0))
        let tentative = max(0, base - Self.newTabSpacing - actionSize - edge)
        verticalActions = wraps && TabStripMetrics.wrapRowCount(tabCount: tabCount, availableWidth: tentative) > 1

        let cluster = hasProject && !verticalActions
            ? actionSize * (isPaneZoomed ? 3 : 2) + spacing * (isPaneZoomed ? 2 : 1) : 0
        let reserve = cluster + (cluster > 0 ? spacing : 0) + (verticalActions ? 0 : edge)
        stripWidth = max(0, base - reserve - Self.newTabSpacing - actionSize - (verticalActions ? edge : 0))
        let stripHeight = TabStripMetrics.stripHeight(mode: mode, tabCount: tabCount, availableWidth: stripWidth)
        let count: CGFloat = isPaneZoomed ? 4 : 3
        let toolsHeight = verticalActions ? count * actionSize + (count - 1) * spacing : 0
        height = top + bottom + max(wraps ? TabStripMetrics.wrapRowHeight : TabStripMetrics.rowHeight, stripHeight, toolsHeight)
    }
}

enum HeaderTabActionMetrics {
    static let size: CGFloat = 26
    static let spacing: CGFloat = 2
    static let cornerRadius: CGFloat = 6
    static let edgePadding: CGFloat = 10
}
