//
//  SidebarTypography.swift
//  kero
//

import AppKit

/// 应用 chrome 统一字号体系。
///
/// 左/右侧边栏与顶栏 Tabs 共用同一套 token，避免半点字号散落、列表主文字
/// 大小不一致。新增 UI 时应优先用这里的角色，而不是裸写 pt。
///
/// 默认值以列表主文字 13pt、正文 11pt 为可读性基线；用户调整侧栏字号后，
/// 各层级与密排列表行高（见 `rowMinHeight`）按同一比例缩放。
@MainActor
enum SidebarTypography {
    /// 设置值相对默认 13pt 的统一缩放比例。
    private static var scale: CGFloat {
        CGFloat(AppSettings.shared.sidebarFontSize / AppSettings.defaultSidebarFontSize)
    }

    /// 面板主标题（如 PanelHeader、Start 标题）。
    static var titleSize: CGFloat { 14 * scale }
    /// 列表 / Tab / 项目名主文字。是可读性的主杠杆。
    static var bodySize: CGFloat { 13 * scale }
    /// 次要正文（工具图标、表单、空状态说明、路径等）。
    static var secondarySize: CGFloat { 12.5 * scale }
    /// 副标题与元信息（路径副行、按钮、目录片段）。
    static var captionSize: CGFloat { 12 * scale }
    /// 分组标题与更密的辅助信息（项目描述、快捷键提示等）。
    static var sectionSize: CGFloat { 11 * scale }
    /// 微标、小图标与紧凑标签。
    static var microSize: CGFloat { 10.5 * scale }
    /// 更小的操作芯片 / 折叠旁的紧凑符号。
    static var compactSize: CGFloat { 10 * scale }
    /// 分组折叠 chevron。
    static var chevronSize: CGFloat { 10 * scale }
    /// 左侧项目列表的 SF Symbol / 默认文件夹图标。
    static var listIconSize: CGFloat { 16 * scale }
    /// 左侧项目列表的 Emoji 图标（字形偏大，略大于 SF Symbol）。
    static var listEmojiSize: CGFloat { 18 * scale }
    /// 图标选择器预览（中等）。
    static var pickerIconSize: CGFloat { 22 * scale }
    /// 图标选择器网格项。
    static var pickerGridIconSize: CGFloat { 18 * scale }
    /// 图标选择器 Emoji 大预览。
    static var pickerEmojiPreviewSize: CGFloat { 34 * scale }
    /// 整页空状态大图标。
    static var emptyIconSize: CGFloat { 28 * scale }
    /// 列表内空状态图标。
    static var emptyInlineIconSize: CGFloat { 20 * scale }
    /// 密排列表/分组行的最小内容高度，避免放大字号后被裁切。
    static var rowMinHeight: CGFloat { max(22, 22 * scale) }

    /// AppKit 测宽用：与正文同字号的系统字体。
    static var bodyNSFont: NSFont {
        .systemFont(ofSize: bodySize, weight: .regular)
    }
}
