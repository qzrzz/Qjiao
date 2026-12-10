import AppKit

/// 图像元数据模型，描述图片像素尺寸、Points 尺寸、缩放因子、分辨率 DPI 及磁盘文件字节大小。
struct ImageMetadata {
    /// 真实像素宽度
    let pixelWidth: Int
    /// 真实像素高度
    let pixelHeight: Int
    /// 逻辑 Points 宽度 (考虑 @2x/@3x)
    let pointWidth: Double
    /// 逻辑 Points 高度 (考虑 @2x/@3x)
    let pointHeight: Double
    /// 水平 DPI 分辨率
    let dpiX: Int
    /// 垂直 DPI 分辨率
    let dpiY: Int
    /// 缩放倍率 (例如 @2x 为 2.0)
    let scaleFactor: Double
    /// 格式化后的磁盘文件大小字符串
    let fileSizeString: String

    /// 初始化解析 NSImage 与对应磁盘路径的元数据，自动支持 @2x/@3x 文件名解包与逻辑尺寸计算
    init(image: NSImage, path: String) {
        let filename = ((path as NSString).lastPathComponent as NSString).deletingPathExtension

        var detectedScale: Double = 1.0
        if filename.hasSuffix("@2x") || filename.contains("@2x.") || filename.contains("@2x_") {
            detectedScale = 2.0
        } else if filename.hasSuffix("@3x") || filename.contains("@3x.") || filename.contains("@3x_") {
            detectedScale = 3.0
        }

        var pWidth = Int(image.size.width)
        var pHeight = Int(image.size.height)
        var finalScale = detectedScale

        if let rep = image.representations.first(where: { $0 is NSBitmapImageRep }) as? NSBitmapImageRep {
            pWidth = rep.pixelsWide
            pHeight = rep.pixelsHigh

            let sWidth = image.size.width > 0 ? image.size.width : Double(pWidth)

            var ratioX = Double(pWidth) / sWidth

            if ratioX == 1.0 && detectedScale > 1.0 {
                ratioX = detectedScale
            }

            finalScale = ratioX
        }

        self.pixelWidth = pWidth
        self.pixelHeight = pHeight
        self.scaleFactor = finalScale

        // 计算基准 Logic Points 尺寸 (@2x 下 100px 对应 50pt)
        self.pointWidth = Double(pWidth) / finalScale
        self.pointHeight = Double(pHeight) / finalScale

        self.dpiX = Int(round(finalScale * 72.0))
        self.dpiY = Int(round(finalScale * 72.0))

        // 解析磁盘文件大小或内存图像数据大小 (例如剪贴板或拖拽数据)
        var calculatedSize: Int64 = 0
        if !path.isEmpty,
           let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let size = attrs[.size] as? Int64 {
            calculatedSize = size
        } else if let tiffData = image.tiffRepresentation {
            calculatedSize = Int64(tiffData.count)
        }

        if calculatedSize > 0 {
            self.fileSizeString = ByteCountFormatter.string(fromByteCount: calculatedSize, countStyle: .file)
        } else {
            self.fileSizeString = "Unknown"
        }
    }
}

/// 只有图片或路径变化才重新读取磁盘属性。拖动、缩放和悬停复用同一份元数据。
final class ImageMetadataCache {
    private weak var image: NSImage?
    private var path: String?
    private var metadata: ImageMetadata?

    func value(for image: NSImage, path: String) -> ImageMetadata {
        if self.image === image, self.path == path, let metadata { return metadata }
        let metadata = ImageMetadata(image: image, path: path)
        self.image = image
        self.path = path
        self.metadata = metadata
        return metadata
    }
}
