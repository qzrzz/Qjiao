import Foundation

/// 图像查看器背景显示模式 (英文标题)
enum ImageBackgroundMode: String, CaseIterable, Identifiable {
    case defaultTheme = "Default"
    case black = "Black"
    case white = "White"
    case checkerboard = "Light Checkerboard"
    case darkCheckerboard = "Dark Checkerboard"

    var id: String { rawValue }

    /// 英文文案
    var title: String {
        switch self {
        case .defaultTheme: return L10n.t("Default")
        case .black: return L10n.t("Black")
        case .white: return L10n.t("White")
        case .checkerboard: return L10n.t("Light Checkerboard")
        case .darkCheckerboard: return L10n.t("Dark Checkerboard")
        }
    }
}

