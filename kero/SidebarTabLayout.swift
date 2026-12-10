import AppKit

/// Tabs 按内容测宽的自适应布局：能完整展示标题时全部展示，
/// 否则优先保留选中项标题，再退回仅图标。左右侧栏共用。
enum SidebarTabLayout {
    enum TitleMode {
        /// 全部 tab 显示图标 + 完整标题。
        case all
        /// 仅选中项显示标题，其余仅图标。
        case activeOnly
        /// 全部仅图标。
        case iconsOnly
    }

    struct Result {
        let mode: TitleMode
        let spacing: CGFloat
        let activeIndex: Int

        func showsTitle(at index: Int) -> Bool {
            switch mode {
            case .all: return true
            case .activeOnly: return index == activeIndex
            case .iconsOnly: return false
            }
        }
    }

    struct MeasureItem {
        var title: String
        var badgeCount: Int = 0
    }

    static let iconSide: CGFloat = 14
    static let iconTitleSpacing: CGFloat = 4
    static let horizontalPaddingWithTitle: CGFloat = 7
    static let horizontalPaddingIconOnly: CGFloat = 6
    /// tab chip 右侧相对左侧多出的内边距，避免标题贴边。
    static let trailingPaddingExtra: CGFloat = 2
    static let interTabSpacingWide: CGFloat = 4
    static let interTabSpacingNarrow: CGFloat = 2
    static let barHorizontalPadding: CGFloat = 8
    /// 底栏收起/展开按钮热区边长。
    static let collapseButtonSide: CGFloat = 24
    /// 测宽相对渲染的余量，避免字体度量与 SwiftUI 布局的细微偏差裁切尾字。
    private static let measureSlack: CGFloat = 2

    /// 根据实际文案宽度决定展缩模式与 tab 间距。
    ///
    /// `allTitlesExtraSlack` 只加在「全部显示标题」的判定上：值越大，越早退回
    /// 只显示激活项标题，避免窄栏里所有标题挤在一起。
    static func resolve(
        items: [MeasureItem],
        activeIndex: Int,
        availableWidth: CGFloat,
        trailingReserve: CGFloat = 0,
        allTitlesExtraSlack: CGFloat = 0
    ) -> Result {
        let count = items.count
        guard count > 0, availableWidth > 0 else {
            return Result(mode: .iconsOnly, spacing: interTabSpacingNarrow, activeIndex: 0)
        }
        let safeActive = min(max(activeIndex, 0), count - 1)
        let barInsets = barHorizontalPadding * 2 + trailingReserve

        func totalWidth(mode: TitleMode, spacing: CGFloat) -> CGFloat {
            var sum: CGFloat = 0
            for (index, item) in items.enumerated() {
                let showTitle = mode == .all || (mode == .activeOnly && index == safeActive)
                sum += chipWidth(title: showTitle ? item.title : nil, badgeCount: item.badgeCount)
            }
            sum += spacing * CGFloat(max(0, count - 1))
            return sum + barInsets + measureSlack
        }

        if totalWidth(mode: .all, spacing: interTabSpacingWide) + allTitlesExtraSlack <= availableWidth {
            return Result(mode: .all, spacing: interTabSpacingWide, activeIndex: safeActive)
        }
        if totalWidth(mode: .all, spacing: interTabSpacingNarrow) + allTitlesExtraSlack <= availableWidth {
            return Result(mode: .all, spacing: interTabSpacingNarrow, activeIndex: safeActive)
        }
        if totalWidth(mode: .activeOnly, spacing: interTabSpacingWide) <= availableWidth {
            return Result(mode: .activeOnly, spacing: interTabSpacingWide, activeIndex: safeActive)
        }
        if totalWidth(mode: .activeOnly, spacing: interTabSpacingNarrow) <= availableWidth {
            return Result(mode: .activeOnly, spacing: interTabSpacingNarrow, activeIndex: safeActive)
        }
        return Result(mode: .iconsOnly, spacing: interTabSpacingNarrow, activeIndex: safeActive)
    }

    static func resolve(
        titles: [String],
        activeIndex: Int,
        availableWidth: CGFloat,
        trailingReserve: CGFloat = 0
    ) -> Result {
        resolve(
            items: titles.map { MeasureItem(title: $0) },
            activeIndex: activeIndex,
            availableWidth: availableWidth,
            trailingReserve: trailingReserve
        )
    }

    /// 等宽分段中，完整标题（含图标、徽章和内边距）是否放得下。
    static func canFitTitle(
        _ title: String,
        badgeCount: Int = 0,
        availableWidth: CGFloat
    ) -> Bool {
        chipWidth(title: title, badgeCount: badgeCount) <= availableWidth
    }

    private static func chipWidth(title: String?, badgeCount: Int = 0) -> CGFloat {
        var base: CGFloat = 0
        if let title {
            base = horizontalPaddingWithTitle * 2
                + trailingPaddingExtra
                + iconSide
                + iconTitleSpacing
                + titleWidth(title)
        } else {
            base = horizontalPaddingIconOnly * 2 + trailingPaddingExtra + iconSide
        }
        if badgeCount > 0 {
            base += iconTitleSpacing + badgeWidth(count: badgeCount)
        }
        return base
    }

    private static func badgeWidth(count: Int) -> CGFloat {
        let text = count > 99 ? "99+" : "\(count)"
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: 10,
            weight: .semibold
        )
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return max(16, textWidth + 8)
    }

    private static func titleWidth(_ title: String) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: SidebarTypography.secondarySize,
            weight: .medium
        )
        let cell = NSTextFieldCell(textCell: title)
        cell.font = font
        return ceil(cell.cellSize.width)
    }
}
