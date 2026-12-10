import AppKit

/// 保存表单输入，并在开始导出时冻结一份批处理配置。
final class ImageBuildFormModel {
    enum Status {
        case idle, running(current: Int, total: Int), finished(ImageBuildBatchResult)
    }
    enum StartResult { case unavailable, needsOverwriteConfirmation, started }

    let sourcePaths: [String]
    let tools: ImageBuildToolAvailability
    let variantsDidChange: ([ImageExportVariant]) -> Void
    var statusDidChange: () -> Void = {}
    private(set) var status = Status.idle
    private(set) var options: ImageBuildOptions
    private(set) var variants: [ImageExportVariant]
    var selection = 0
    var mode = ImageBuildCompressUIMode.simple { didSet { applySimplePreset() } }
    var preset = ImageBuildQualityPreset.balanced { didSet { applySimplePreset() } }
    var lossyPNG = false { didSet { applySimplePreset() } }
    var allowOverwrite = false
    var directory: String { didSet { if oldValue != directory { allowOverwrite = false } } }

    init(session: ImageBuildSession, variants: [ImageExportVariant] = ImageBuildExportPreferences.loadVariants(),
         variantsDidChange: @escaping ([ImageExportVariant]) -> Void = ImageBuildExportPreferences.saveVariants) {
        sourcePaths = session.sourcePaths
        let path = sourcePaths.first ?? ""
        directory = path.isEmpty ? "" : URL(fileURLWithPath: path).deletingLastPathComponent().path
        options = .defaults(sourcePath: path, format: ImageOutputFormat.fromPathExtension((path as NSString).pathExtension) ?? .png)
        tools = ImageBuild.toolAvailability()
        self.variants = variants
        self.variantsDidChange = variantsDidChange
        applySimplePreset()
    }

    var format: ImageOutputFormat {
        get { options.format }
        set {
            guard options.format != newValue else { return }
            options.format = newValue
            allowOverwrite = false
            applySimplePreset()
        }
    }

    func setOption<Value>(_ keyPath: WritableKeyPath<ImageBuildOptions, Value>, to value: Value) {
        options[keyPath: keyPath] = value
    }

    private func applySimplePreset() {
        guard mode == .simple else { return }
        options = .defaults(sourcePath: sourcePaths.first ?? "", format: format)
        preset.apply(to: &options, forcePNGQuantize: format == .png && lossyPNG)
    }

    var namingMode: ImageExportNamingMode { variants.first?.namingMode ?? .suffix }
    var selectedPath: String? { sourcePaths.indices.contains(selection) ? sourcePaths[selection] : sourcePaths.first }
    private var normalizedDirectory: String? {
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    var filenamePreview: String? {
        guard let path = selectedPath, let variant = variants.first else { return nil }
        let output = ImageBuild.resolveOutputPath(sourcePath: path, variant: variant, format: format,
                                                 outputDirectory: normalizedDirectory)
        return (output.path as NSString).lastPathComponent
    }
    var wouldOverwrite: Bool {
        ImageBuild.wouldOverwriteAnySource(sourcePaths: sourcePaths, variants: variants,
                                           format: format, outputDirectory: normalizedDirectory)
    }
    var warning: String? {
        switch format {
        case .webp where !tools.cwebp: L10n.t("Cannot export WebP currently")
        case .jxl where !tools.cjxl: L10n.t("Cannot export JXL currently")
        default: nil
        }
    }
    var isRunning: Bool {
        if case .running = status { return true }
        return false
    }
    var canBuild: Bool { !isRunning && !sourcePaths.isEmpty && !variants.isEmpty && warning == nil }

    func updateVariant(_ id: UUID, size: String? = nil, name: String? = nil) {
        guard let index = variants.firstIndex(where: { $0.id == id }) else { return }
        var updated = variants
        if let size { updated[index].sizeText = size }
        if let name { updated[index].suffix = name }
        setVariants(updated)
    }

    func updateNamingMode(_ mode: ImageExportNamingMode) {
        setVariants(variants.map { row in
            var updated = row
            updated.namingMode = mode
            return updated
        })
    }

    func addVariant() {
        setVariants(variants + [.init(sizeText: "1x", suffix: namingMode == .suffix ? "_build" : "", namingMode: namingMode)])
    }

    func removeVariant(_ id: UUID) {
        guard variants.count > 1 else { return }
        setVariants(variants.filter { $0.id != id })
    }

    func applyTemplate(_ template: ImageExportTemplate) {
        allowOverwrite = false
        setVariants(template.rows.map { .init(sizeText: $0.sizeText, suffix: $0.suffix, namingMode: $0.namingMode) })
    }

    private func setVariants(_ updated: [ImageExportVariant]) {
        guard !updated.isEmpty, variants != updated else { return }
        // 尺寸修改不会改变输出路径。命名修改后需重新确认覆盖。
        if variants.map({ [$0.suffix, $0.namingMode.rawValue] }) != updated.map({ [$0.suffix, $0.namingMode.rawValue] }) {
            allowOverwrite = false
        }
        variants = updated
        variantsDidChange(updated)
    }

    @discardableResult
    func start() -> StartResult {
        guard canBuild else { return .unavailable }
        guard !wouldOverwrite || allowOverwrite else { return .needsOverwriteConfirmation }
        let input = sourcePaths
        let template = options
        let rows = variants
        let output = normalizedDirectory
        let overwrite = allowOverwrite
        updateStatus(.running(current: 0, total: input.count * rows.count))
        Task {
            let result = await ImageBuild.buildBatch(sourcePaths: input, template: template, variants: rows,
                                                      outputDirectory: output, allowOverwriteSource: overwrite) { current, total in
                self.updateStatus(.running(current: current, total: total))
            }
            updateStatus(.finished(result))
        }
        return .started
    }

    private func updateStatus(_ status: Status) {
        self.status = status
        statusDidChange()
    }
}
