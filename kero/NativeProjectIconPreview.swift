import AppKit

/// Native preview shared by the picker grid and its selected icon.
final class NativeProjectIconPreview: NSView {
    private let image = NSImageView()
    private let emoji = NSTextField(labelWithString: "")
    private var request: Request?
    private var thumbnailTask: Task<Void, Never>?

    private struct Request: Equatable {
        let icon: ProjectIcon?
        let size: CGFloat
        let dark: Bool
        let version: UInt64
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        image.imageScaling = .scaleProportionallyDown
        emoji.alignment = .center
        emoji.usesSingleLineMode = true
        emoji.lineBreakMode = .byTruncatingTail
        addSubview(image)
        addSubview(emoji)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { thumbnailTask?.cancel() }

    func configure(_ icon: ProjectIcon?, size: CGFloat, tint: NSColor) {
        image.contentTintColor = tint
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let next = Request(icon: icon, size: size, dark: dark, version: ProjectIconThumbnailCache.cacheVersion)
        guard request != next else { return }
        request = next
        thumbnailTask?.cancel()
        emoji.isHidden = true
        image.isHidden = false
        switch icon {
        case .emoji(let value):
            emoji.font = .systemFont(ofSize: size)
            emoji.stringValue = value
            emoji.isHidden = false
            image.isHidden = true
        case .sfSymbol(let name):
            showSymbol(name, size: size)
        case .preset(let preset):
            showSymbol("folder", size: size)
            thumbnailTask = Task { [weak self] in
                let loaded = await ProjectIconThumbnailCache.load(preset: preset, pointSize: size, isDarkMode: dark)
                guard !Task.isCancelled, let self, request == next, let loaded else { return }
                image.image = loaded
            }
        case .file(let path):
            showSymbol("photo", size: size)
            let key = "f:\(path)@\(String(format: "%.1f", size))"
            if let cached = ProjectIconThumbnailCache.cachedFile(for: key) {
                image.image = cached
                break
            }
            thumbnailTask = Task { [weak self] in
                let loaded = await Task.detached(priority: .utility) {
                    MaterialFileIconCatalog.loadSizedImage(at: URL(fileURLWithPath: path), pointSize: size)
                }.value
                guard !Task.isCancelled, let self, request == next, let loaded else { return }
                if next.version == ProjectIconThumbnailCache.cacheVersion {
                    ProjectIconThumbnailCache.storeFile(loaded, for: key)
                }
                image.image = loaded
            }
        case nil:
            showSymbol("folder", size: size)
        }
        needsLayout = true
    }

    func reset() {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        request = nil
        image.image = nil
        emoji.stringValue = ""
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let request { configure(request.icon, size: request.size, tint: image.contentTintColor ?? .labelColor) }
    }

    override func layout() {
        super.layout()
        let size = min(request?.size ?? 22, bounds.width, bounds.height)
        image.frame = NSRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size)
        let height = emoji.intrinsicContentSize.height
        emoji.frame = NSRect(x: 0, y: bounds.midY - height / 2, width: bounds.width, height: height)
    }

    private func showSymbol(_ name: String, size: CGFloat) {
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: nil)
        image.image = symbol?.withSymbolConfiguration(.init(pointSize: size * 0.78, weight: .medium))
    }
}
