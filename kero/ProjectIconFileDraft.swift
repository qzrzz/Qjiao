import AppKit
import UniformTypeIdentifiers

/// Owns temporary copies until Apply publishes an icon to the project.
final class ProjectIconFileDraft {
    static let contentTypes: [UTType] = [.image, .png, .jpeg, .gif, .webP, .tiff, .heic]
        + ["svg", "icns", "ico"].compactMap { UTType(filenameExtension: $0) }
    private static let fileExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "tif", "tiff", "icns", "ico", "bmp", "heic", "heif", "svg",
    ]
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qjiao-icon-\(UUID().uuidString)")
    private(set) var selection: URL?
    private(set) var message: String?
    private(set) var error: String?
    private var trimTask: Task<Void, Never>?
    var isTrimming: Bool { trimTask != nil }
    var onChange: () -> Void = {}

    init(icon: ProjectIcon?) {
        if case .file(let path) = icon {
            selection = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
    }

    deinit {
        trimTask?.cancel()
        try? FileManager.default.removeItem(at: directory)
    }

    func choose(_ url: URL) {
        guard !isTrimming else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true, Self.isImageFile(url) || NSImage(contentsOf: url) != nil else {
                fail(L10n.t("Failed to import image into the config folder."))
                return
            }
            let draft = try makeDraft(named: url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: draft)
            updateSelection(draft)
        } catch {
            fail(FileManager.default.fileExists(atPath: url.path)
                 ? L10n.t("Failed to import image into the config folder.") : L10n.t("File not found."))
        }
    }

    func clear() {
        guard !isTrimming else { return }
        updateSelection(nil)
    }

    func trim() {
        guard let selection, !isTrimming else { return }
        error = nil
        message = nil
        trimTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try ImageTrim.trimTransparentPixels(at: selection)
            }
            let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard !Task.isCancelled, let self else { return }
            trimTask = nil
            do {
                let trimmed = try result.get()
                let name = selection.deletingPathExtension().lastPathComponent + ".png"
                let url = try makeDraft(named: name)
                try ImageTrim.writePNG(trimmed.image, to: url)
                let oldSize = "\(trimmed.originalWidth)×\(trimmed.originalHeight)"
                let newSize = "\(trimmed.trimmedWidth)×\(trimmed.trimmedHeight)"
                updateSelection(url, message: L10n.format("Trimmed transparent pixels: %@ → %@", oldSize, newSize))
            } catch {
                fail(error.localizedDescription)
            }
        }
        onChange()
    }

    func paste(from board: NSPasteboard = .general) {
        guard !isTrimming else { return }
        if let url = Self.fileURL(on: board), Self.isImageFile(url) {
            choose(url)
            return
        }
        guard let image = NSImage(pasteboard: board) else {
            fail(L10n.t("No valid image data found in clipboard."))
            return
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            fail(L10n.t("Failed to parse clipboard image data."))
            return
        }
        do {
            let url = try makeDraft(named: "icon.png")
            try data.write(to: url, options: .atomic)
            updateSelection(url)
        } catch {
            fail(L10n.format("Failed to import clipboard image: %@", error.localizedDescription))
        }
    }

    func commit(for project: Project) -> ProjectIcon? {
        guard let selection, !isTrimming else { return nil }
        if project.icon == .file(selection.path), FileManager.default.fileExists(atPath: selection.path) {
            return .file(selection.path)
        }
        guard let managed = ProjectIconFileStore.importImage(from: selection, projectID: project.id) else {
            fail(L10n.t("Failed to import image into the config folder."))
            return nil
        }
        return .file(managed.path)
    }

    static func fileURL(on board: NSPasteboard) -> URL? {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
    }

    static func isImageFile(_ url: URL) -> Bool {
        fileExtensions.contains(url.pathExtension.lowercased())
            || UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    private func makeDraft(named name: String) throws -> URL {
        let parent = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        return parent.appendingPathComponent(name)
    }

    private func updateSelection(_ next: URL?, message: String? = nil) {
        if let selection, selection.deletingLastPathComponent().deletingLastPathComponent() == directory {
            try? FileManager.default.removeItem(at: selection.deletingLastPathComponent())
        }
        selection = next
        self.message = message
        error = nil
        onChange()
    }

    private func fail(_ description: String) {
        error = description
        message = nil
        onChange()
    }
}
