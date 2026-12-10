import AppKit

/// 图标直接复用 AppKit 图像缓存，模板着色不修改缓存中的原图。
final class NativeTerminalAppIconView: NSImageView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageScaling = .scaleProportionallyDown
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(source: TerminalAppIconSource, size: CGFloat, isSelected: Bool, isDark: Bool) {
        let presentation = Self.presentation(source: source, size: size, isDark: isDark)
        image = presentation.image ?? NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size * 0.85, weight: .medium))
        contentTintColor = isSelected ? Theme.cursor : Theme.secondaryForeground
        alphaValue = presentation.image == nil || isSelected || presentation.isMask ? 1 : 0.72
    }
    static func presentation(source: TerminalAppIconSource, size: CGFloat, isDark: Bool) -> (image: NSImage?, isMask: Bool) {
        let effectiveSource: TerminalAppIconSource
        switch source {
        case .imageFile(let path, let darkPath):
            effectiveSource = .imageFile(path: isDark ? (darkPath ?? path) : path, darkPath: nil)
        case .material:
            effectiveSource = source
        }
        let catalog = TerminalAppIconCatalog.shared
        guard let image = catalog.image(for: effectiveSource, pointSize: size, prefersLight: !isDark) else { return (nil, true) }
        let template = catalog.isTemplate(effectiveSource)
        let recolor = !template && catalog.shouldRecolor(source: effectiveSource, prefersLight: !isDark, isDark: isDark)
        let display = recolor ? (catalog.silhouetteImage(for: effectiveSource, pointSize: size, prefersLight: !isDark) ?? image) : image
        let isMask = template || recolor
        guard isMask else { return (display, false) }
        let copy = (display.copy() as? NSImage) ?? display
        copy.isTemplate = true
        return (copy, true)
    }
}

final class NativeMaterialFileIconView: NSImageView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageScaling = .scaleProportionallyDown
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(fileName: String, isDirectory: Bool, isExpanded: Bool, isRoot: Bool, size: CGFloat, isDark: Bool) {
        if let image = MaterialFileIconCatalog.shared.image(fileName: fileName, isDirectory: isDirectory, isExpanded: isExpanded, isRoot: isRoot, prefersLight: !isDark, pointSize: size) {
            self.image = image
            contentTintColor = Theme.foreground
        } else {
            image = NSImage(systemSymbolName: isDirectory ? "folder.fill" : "doc.text", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size * 0.85, weight: .regular))
            contentTintColor = isDirectory ? Theme.cursor.withAlphaComponent(0.8) : .secondaryLabelColor
        }
    }
}
