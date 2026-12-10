import AppKit

struct ImageComparisonAsset {
    let image: NSImage
    let path: String?
    let metadata: ImageMetadata

    init(image: NSImage, path: String? = nil) {
        self.image = image
        self.path = path
        metadata = ImageMetadata(image: image, path: path ?? "")
    }

    init?(url: URL) {
        guard url.isFileURL, let image = NSImage(contentsOf: url), image.isValid else { return nil }
        self.init(image: image, path: url.path)
    }
}

/// 画布和对比层接收同一个请求，新的导入会取消此前仍在加载的远程图片。
final class ImageComparisonDropReceiver {
    static let types: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .string] + NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }
    var onAsset: (ImageComparisonAsset) -> Void = { _ in }
    var onHighlight: (Bool) -> Void = { _ in }
    private var loadTask: Task<Void, Never>?

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
    }

    static func candidateURL(from pasteboard: NSPasteboard) -> URL? {
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = files.first { return first }
        guard let raw = pasteboard.string(forType: .URL) ?? pasteboard.string(forType: .string) else { return nil }
        let rawPath = (raw as NSString).expandingTildeInPath
        if rawPath.hasPrefix("/"), FileManager.default.fileExists(atPath: rawPath) {
            return URL(fileURLWithPath: rawPath)
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = (value as NSString).expandingTildeInPath
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["file", "https", "http"].contains(scheme) else { return nil }
        return url
    }

    func canReceive(_ pasteboard: NSPasteboard) -> Bool {
        if let url = Self.candidateURL(from: pasteboard) {
            var isDirectory: ObjCBool = false
            if !url.isFileURL || (FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) &&
                                  !isDirectory.boolValue) { return true }
        }
        return NSImage.canInit(with: pasteboard)
    }

    @discardableResult
    func receive(_ pasteboard: NSPasteboard) -> Bool {
        cancel()
        if let url = Self.candidateURL(from: pasteboard) {
            if let asset = ImageComparisonAsset(url: url) {
                onAsset(asset)
                return true
            }
            if !url.isFileURL {
                loadTask = Task { @MainActor [weak self] in
                    guard let (data, _) = try? await URLSession.shared.data(from: url),
                          !Task.isCancelled, let image = NSImage(data: data), image.isValid else { return }
                    self?.onAsset(ImageComparisonAsset(image: image))
                }
                return true
            }
        }
        guard let image = NSImage(pasteboard: pasteboard), image.isValid else { return false }
        onAsset(ImageComparisonAsset(image: image))
        return true
    }
}

class ImageComparisonDropView: NSView {
    var dropReceiver: ImageComparisonDropReceiver? {
        didSet {
            if oldValue == nil, dropReceiver != nil {
                registerForDraggedTypes(ImageComparisonDropReceiver.types)
            } else if oldValue != nil, dropReceiver == nil {
                unregisterDraggedTypes()
            }
        }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let dropReceiver, dropReceiver.canReceive(sender.draggingPasteboard) else { return [] }
        dropReceiver.onHighlight(true)
        return .copy
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dropReceiver?.onHighlight(false) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropReceiver?.onHighlight(false)
        return dropReceiver?.receive(sender.draggingPasteboard) ?? false
    }
}
