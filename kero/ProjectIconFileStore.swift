import AppKit

/// 将用户选择的图片复制到项目配置目录，保证重启后仍可加载（不依赖原路径）。
@MainActor
enum ProjectIconFileStore {
    private static let allowedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "tif", "tiff",
        "icns", "ico", "bmp", "heic", "heif", "svg",
    ]

    /// 导入图片为项目托管图标（`projects/{id}/icon.{ext}`），返回绝对路径；失败返回 nil。
    static func importImage(from sourceURL: URL, projectID: UUID) -> URL? {
        let fm = FileManager.default
        let ext = sourceURL.pathExtension.lowercased()
        let keepFormat = allowedExtensions.contains(ext)
        do {
            let dir = ProjectConfigStore.projectDirectoryURL(for: projectID)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent("icon.\(keepFormat ? ext : "png")")
            if keepFormat {
                let data = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
                try data.write(to: dest, options: .atomic)
            } else {
                guard let image = NSImage(contentsOf: sourceURL) else { return nil }
                try ImageTrim.writePNG(image, to: dest)
            }
            // 替换失败时保留旧图标；新文件写入后才清理其它格式。
            removeManagedIcons(for: projectID, excluding: dest)
            return dest
        } catch {
            NSLog("qjiao: failed to import project icon: \(error)")
            return nil
        }
    }

    /// 删除该项目配置目录下托管的自定义图标文件（不删 config / note）。
    static func removeManagedIcons(for projectID: UUID, excluding retainedURL: URL? = nil) {
        let fm = FileManager.default
        let dir = ProjectConfigStore.projectDirectoryURL(for: projectID)
        if let files = try? fm.contentsOfDirectory(atPath: dir.path) {
            for name in files where name.lowercased().hasPrefix("icon.") && name != retainedURL?.lastPathComponent {
                try? fm.removeItem(at: dir.appendingPathComponent(name))
            }
        }
        removeLegacyIcons(for: projectID)
    }

    /// 查找已存在的托管图标路径（新布局 `icon.*`）。
    static func existingIconURL(for projectID: UUID) -> URL? {
        let dir = ProjectConfigStore.projectDirectoryURL(for: projectID)
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path)
        else { return nil }
        guard let name = files.first(where: { $0.lowercased().hasPrefix("icon.") }) else {
            return nil
        }
        return dir.appendingPathComponent(name)
    }

    /// 删除旧布局 `projects/icons/{id}.*`。
    static func removeLegacyIcons(for projectID: UUID) {
        let fm = FileManager.default
        let dir = ProjectConfigStore.legacyIconsDirectoryURL
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
        let prefix = projectID.uuidString.lowercased()
        for name in files where name.lowercased().hasPrefix(prefix) {
            try? fm.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    /// 路径是否为当前托管布局下的项目图标（`…/projects/{id}/icon.*`）。
    static func isManagedPath(_ path: String) -> Bool {
        let root = ProjectConfigStore.projectsRootURL.standardizedFileURL.path
        let standardized = path.standardizedFilePath
        guard standardized.hasPrefix(root + "/") else {
            return isLegacyManagedPath(path)
        }
        let fileName = (standardized as NSString).lastPathComponent.lowercased()
        return fileName.hasPrefix("icon.")
    }

    /// 路径是否位于旧版 `projects/icons/` 下。
    static func isLegacyManagedPath(_ path: String) -> Bool {
        let icons = ProjectConfigStore.legacyIconsDirectoryURL.standardizedFileURL.path
        return path.standardizedFilePath.hasPrefix(icons)
    }
}

private extension String {
    /// 展开 ~ 并标准化，便于路径前缀比较。
    var standardizedFilePath: String {
        let expanded = (self as NSString).expandingTildeInPath
        return (expanded as NSString).standardizingPath
    }
}
