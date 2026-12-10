//
//  FileTreeFont.swift
//  kero
//
//  右侧 Files / CWD 文件树的字体解析：读取 AppSettings 的 files 字体配置，
//  并提供与主字号联动的 caption / 行高 / 图标尺寸。
//  默认使用内置 Inter Variable（kero/Fonts/InterVariable.ttf）。
//

import AppKit

/// Files 树专用字体工具；与终端 `TerminalFont` 独立。
enum FileTreeFont {
    /// 内置默认字体族显示名（nameID 1 / Family）。
    static let bundledFamily = "Inter Variable"
    /// PostScript / 完整字体名，供 `NSFont(name:)` 解析。
    static let bundledFontName = "InterVariable"

    private static var resolvedNativeFont: (family: String, size: CGFloat, font: NSFont)?

    /// 设置页可选的字体族：内置 Inter 置顶，其余为系统已安装族。
    static func selectableFamilies() -> [String] {
        FontFamilyListCache.value(for: "files") { computeSelectableFamilies() }
    }

    private static func computeSelectableFamilies() -> [String] {
        let installed = NSFontManager.shared.availableFontFamilies
            .filter { family in
                !family.hasPrefix(".")
                    && !family.hasPrefix("Symbols Nerd Font")
                    && family != TerminalFont.bundledChineseFamily
                    // 内置默认单独占第一项，避免列表里再出现同名系统 Inter。
                    && family != bundledFamily
            }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return [bundledFamily] + installed
    }

    /// Files / CWD 面板正文用 AppKit 等宽数字字体。
    @MainActor
    static var nativeBody: NSFont {
        let settings = AppSettings.shared
        let size = CGFloat(settings.filesFontSize)
        let family = settings.filesFontFamily
        if let cached = resolvedNativeFont, cached.family == family, cached.size == size { return cached.font }
        let named: NSFont?
        if family.isEmpty || family == bundledFamily {
            named = NSFont(name: bundledFontName, size: size) ?? NSFont(name: bundledFamily, size: size)
        } else {
            named = NSFont(name: family, size: size)
                ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
        }
        let font = named ?? .monospacedDigitSystemFont(ofSize: size, weight: .regular)
        let descriptor = font.fontDescriptor.addingAttributes([.featureSettings: [
            [NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
             NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]
        ]])
        let resolved = NSFont(descriptor: descriptor, size: size) ?? font
        resolvedNativeFont = (family, size, resolved)
        return resolved
    }

    /// 密排行最小高度，随字号放大以免裁切。
    @MainActor
    static var rowMinHeight: CGFloat {
        max(SidebarTypography.rowMinHeight, CGFloat(AppSettings.shared.filesFontSize) + 9)
    }

    /// Material 文件图标边长，随字号在 14…20 间缩放。
    @MainActor
    static var iconSize: CGFloat {
        let size = CGFloat(AppSettings.shared.filesFontSize)
        return min(20, max(14, size + 3))
    }
}
