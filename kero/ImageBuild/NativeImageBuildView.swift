import AppKit
import Combine
import ImageIO

final class NativeImageBuildView: NSView, NSTextFieldDelegate {
    let model: ImageBuildFormModel
    var onDismiss: () -> Void = {}
    private let previewImage: NSImage?
    private let scroll = NSScrollView()
    private let form = NSStackView()
    private let compression = NSStackView()
    private let exportRows = NSStackView()
    private let heading = NSStackView()
    private let thumbnail = NSImageView()
    private let sourceInfo = NSTextField(wrappingLabelWithString: "")
    private let filename = NSTextField(labelWithString: "")
    private let warning = NSTextField(wrappingLabelWithString: "")
    private let outputDirectory = NSTextField()
    private let overwrite = ImageBuildControlButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let start = ImageBuildControlButton()
    private let cancel = ImageBuildControlButton()
    private let reveal = ImageBuildControlButton()
    private let sizing = NSSize(width: 450, height: 590)
    private var thumbnailTask: Task<Void, Never>?
    private var thumbnailStripTask: Task<Void, Never>?
    private var sourceButtons: [ImageBuildControlButton] = []
    private let thumbnailLimit = 48
    private var thumbnails: [String: NSImage] = [:]
    private var dimensions: [String: NSSize] = [:]
    private var editHandlers: [ObjectIdentifier: (String) -> Void] = [:]
    private var localization: AnyCancellable?
    private var overwriteAttention = false
    override var intrinsicContentSize: NSSize { sizing }

    init(model: ImageBuildFormModel, previewImage: NSImage? = nil) {
        self.model = model
        self.previewImage = previewImage
        super.init(frame: NSRect(origin: .zero, size: sizing))
        wantsLayer = true
        updateBackground()
        configureColumns()
        configureExportFields()
        configureFooter()
        buildForm()

        model.statusDidChange = { [weak self] in self?.refreshStatus() }
        localization = L10n.shared.$language.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.buildForm() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    static func makeViewerSheet(path: String, image: NSImage) -> NSWindow {
        makeSheet(session: .fromViewer(path: path), previewImage: image)
    }

    static func makeSheet(session: ImageBuildSession, previewImage: NSImage? = nil) -> NSWindow {
        let content = NativeImageBuildView(model: ImageBuildFormModel(session: session), previewImage: previewImage)
        let window = NSWindow(contentRect: content.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = content
        content.onDismiss = { [weak window] in
            guard let window else { return }
            window.sheetParent?.endSheet(window)
        }
        return window
    }

    private func configureColumns() {
        for stack in [form, compression, exportRows, heading] {
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 7
        }
    }

    private func configureExportFields() {
        outputDirectory.stringValue = model.directory
        outputDirectory.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        outputDirectory.usesSingleLineMode = true
        outputDirectory.lineBreakMode = .byTruncatingMiddle
        outputDirectory.toolTip = model.directory
        outputDirectory.delegate = self
        outputDirectory.setContentHuggingPriority(.defaultLow, for: .horizontal)
        overwrite.setButtonType(.switch)
        overwrite.onPress = { [weak self] in
            guard let self else { return }
            model.allowOverwrite = overwrite.state == .on
            overwriteAttention = false
            refreshExportPreview()
        }
        overwrite.wantsLayer = true
        filename.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        filename.textColor = .secondaryLabelColor
        filename.lineBreakMode = .byTruncatingTail
        warning.textColor = .systemOrange
    }

    private func configureFooter() {
        start.keyEquivalent = "\r"
        start.keyEquivalentModifierMask = []
        start.bezelStyle = .rounded
        start.onPress = { [weak self] in self?.startBuild() }
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []
        cancel.bezelStyle = .rounded
        cancel.onPress = { [weak self] in self?.onDismiss() }
        reveal.bezelStyle = .rounded
        reveal.onPress = { [weak self] in
            guard let self, case .finished(let batch) = model.status,
                  let output = batch.results.reversed().compactMap(\.outputPath).first else { return }
            NSWorkspace.shared.selectFile(output, inFileViewerRootedAtPath: "")
        }
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    }

    private func buildForm() {
        subviews.forEach { $0.removeFromSuperview() }
        clear(form)
        clear(heading)
        editHandlers.removeAll()
        title(start, "Start Build")
        title(cancel, "Cancel")
        title(reveal, "Reveal")
        title(overwrite, "Overwrite source file")
        overwrite.toolTip = L10n.t("Export settings will overwrite source files; check this box to allow processing")
        outputDirectory.setAccessibilityLabel(L10n.t("Directory"))

        let header = makeHeader()
        let footer = makeFooter()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = ImageBuildScrollDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        form.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(form)

        add(sourceCard(), to: form)
        add(settingsCard(), to: form)
        add(exportCard(), to: form)
        for view in [header, scroll, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.heightAnchor.constraint(equalToConstant: 36),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            form.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 12),
            form.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12),
            form.topAnchor.constraint(equalTo: document.topAnchor, constant: 2),
            form.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -7),
            footer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        refreshExportPreview()
        refreshStatus()
    }

    private func makeHeader() -> NSView {
        let image = NSImageView(image: NSImage(named: "ImageBuild") ??
                                NSImage(systemSymbolName: "photo", accessibilityDescription: nil) ?? NSImage())
        image.widthAnchor.constraint(equalToConstant: 18).isActive = true
        image.heightAnchor.constraint(equalToConstant: 18).isActive = true
        let title = label(L10n.t("Image Build"), weight: .semibold)
        let content = row([image, title, spacer()])
        let glass = NSGlassEffectView()
        glass.cornerRadius = 9
        glass.contentView = NSView()
        pin(content, to: glass.contentView!, inset: 8)
        return glass
    }

    private func makeFooter() -> NSView {
        let statusRow = row([progress, status, reveal])
        let stack = column()
        add(statusRow, to: stack)
        add(row([spacer(), cancel, start]), to: stack)
        return stack
    }

    private func sourceCard() -> NSView {
        let stack = column()
        sourceButtons.removeAll()
        if model.sourcePaths.count > 1 {
            let count = L10n.format("%d selected images", model.sourcePaths.count)
            if model.sourcePaths.count > thumbnailLimit {
                let paths = model.sourcePaths.map { ($0 as NSString).lastPathComponent }
                let choice = popup(paths, index: model.selection) { [weak self] index in
                    self?.selectSource(index)
                }
                for (index, path) in model.sourcePaths.enumerated() { choice.item(at: index)?.toolTip = path }
                add(row([label(count), choice]), to: stack)
            } else {
                add(label(count), to: stack)
            }
            add(makeThumbnailStrip(), to: stack)
        }
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.widthAnchor.constraint(equalToConstant: 44).isActive = true
        thumbnail.heightAnchor.constraint(equalToConstant: 44).isActive = true
        sourceInfo.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        sourceInfo.maximumNumberOfLines = 3
        add(row([thumbnail, sourceInfo]), to: stack)
        refreshSource()
        return card(stack)
    }

    private func selectSource(_ index: Int) {
        model.selection = index
        refreshSource()
        refreshExportPreview()
    }

    private func makeThumbnailStrip() -> NSView {
        thumbnailStripTask?.cancel()
        let paths = Array(model.sourcePaths.prefix(thumbnailLimit))
        let placeholder = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        sourceButtons = paths.enumerated().map { index, path in
            let button = ImageBuildControlButton()
            button.bezelStyle = .rounded
            button.setButtonType(.toggle)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.image = thumbnails[path] ?? (index == 0 ? previewImage : nil) ?? placeholder
            button.state = index == model.selection ? .on : .off
            button.toolTip = path
            button.setAccessibilityLabel((path as NSString).lastPathComponent)
            button.widthAnchor.constraint(equalToConstant: 46).isActive = true
            button.heightAnchor.constraint(equalToConstant: 42).isActive = true
            button.onPress = { [weak self] in self?.selectSource(index) }
            return button
        }

        let strip = row(sourceButtons)
        strip.frame = NSRect(x: 0, y: 0, width: 52 * paths.count - 6, height: 42)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = strip
        scroll.heightAnchor.constraint(equalToConstant: 46).isActive = true

        thumbnailStripTask = Task { [weak self] in
            for (index, path) in paths.enumerated() {
                guard !Task.isCancelled, self != nil else { break }
                if self?.thumbnails[path] != nil { continue }
                let loaded = await Task.detached(priority: .utility) { Self.readThumbnail(path) }.value
                guard !Task.isCancelled, let self, let loaded else { continue }
                let image = storeThumbnail(loaded, path: path)
                sourceButtons[index].image = image
                if model.selectedPath == path { refreshSource() }
            }
        }
        return scroll
    }

    private func storeThumbnail(_ loaded: (image: CGImage, size: NSSize), path: String) -> NSImage {
        // NSButton scales down only. Store the preview at a suitable point size.
        let width = CGFloat(loaded.image.width)
        let height = CGFloat(loaded.image.height)
        let scale = min(1, 36 / max(width, height))
        let image = NSImage(cgImage: loaded.image, size: NSSize(width: width * scale, height: height * scale))
        thumbnails[path] = image
        dimensions[path] = loaded.size
        return image
    }

    private func refreshSource() {
        thumbnailTask?.cancel()
        guard let path = model.selectedPath else { return }
        for (index, button) in sourceButtons.enumerated() {
            button.state = index == model.selection ? .on : .off
        }
        let preview = model.selection == 0 ? previewImage : nil
        thumbnail.image = thumbnails[path] ?? preview
        if let preview, dimensions[path] == nil {
            let size = ImageResize.pixelSize(of: preview)
            dimensions[path] = NSSize(width: size.width, height: size.height)
        }
        let name = (path as NSString).lastPathComponent
        let size = dimensions[path].map { L10n.format("%@ × %@ px", String(Int($0.width)), String(Int($0.height))) }
        let fileSize = ((try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber)
            .map { ByteCountFormatter.string(fromByteCount: $0.int64Value, countStyle: .file) }
        sourceInfo.stringValue = [name, [size, fileSize].compactMap { $0 }.joined(separator: "  •  ")]
            .filter { !$0.isEmpty }.joined(separator: "\n")
        sourceInfo.toolTip = path
        guard thumbnails[path] == nil, !sourceButtons.indices.contains(model.selection) else { return }
        thumbnailTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { Self.readThumbnail(path) }.value
            guard !Task.isCancelled, let self, model.selectedPath == path, let loaded else { return }
            _ = storeThumbnail(loaded, path: path)
            refreshSource()
        }
    }

    private nonisolated static func readThumbnail(_ path: String) -> (image: CGImage, size: NSSize)? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let source = CGImageSourceCreateWithURL(url, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 96,
              ] as CFDictionary) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? image.width
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? image.height
        return (image, NSSize(width: width, height: height))
    }

    private func settingsCard() -> NSView {
        let stack = column()
        let formats = ImageOutputFormat.allCases
        add(labeled("Format", segments(formats.map(\.title), index: formats.firstIndex(of: model.format) ?? 0) { [weak self] index in
            self?.model.format = formats[index]
            self?.refreshCompression()
            self?.refreshExportPreview()
        }), to: stack)
        let modes = ImageBuildCompressUIMode.allCases
        add(labeled("Compression", segments(modes.map(\.title), index: modes.firstIndex(of: model.mode) ?? 0) { [weak self] index in
            self?.model.mode = modes[index]
            self?.refreshCompression()
        }), to: stack)
        add(compression, to: stack)
        add(warning, to: stack)
        refreshCompression()
        return card(stack)
    }

    private func refreshCompression() {
        clear(compression)
        warning.stringValue = model.warning ?? ""
        warning.isHidden = model.warning == nil
        if model.mode == .simple {
            let presets = ImageBuildQualityPreset.allCases
            add(segments(presets.map(\.title), index: presets.firstIndex(of: model.preset) ?? 0) { [weak self] index in
                self?.model.preset = presets[index]
            }, to: compression)
            if model.format == .png {
                add(toggle("Lossy PNG (quantize colors)", on: model.lossyPNG) { [weak self] in self?.model.lossyPNG = $0 },
                    to: compression)
            }
            return
        }
        switch model.format {
        case .jpeg:
            add(slider("Quality", \.jpegQuality, range: 1...100), to: compression)
        case .webp:
            add(toggle("Lossless", on: model.options.webpLossless) { [weak self] value in
                self?.model.setOption(\.webpLossless, to: value)
                self?.refreshCompression()
            }, to: compression)
            if !model.options.webpLossless { add(slider("Quality", \.webpQuality, range: 0...100), to: compression) }
        case .jxl:
            add(slider("Quality", \.jxlQuality, range: 0...100), to: compression)
            add(slider("Effort", \.jxlEffort, range: 1...10), to: compression)
        case .png:
            let quantize = model.options.pngCompressMode == .quantizeThenLossless
            add(segments([L10n.t("Lossless"), L10n.t("Quantize")], index: quantize ? 1 : 0) { [weak self] index in
                self?.model.setOption(\.pngCompressMode, to: index == 1 ? .quantizeThenLossless : .lossless)
                self?.refreshCompression()
            }, to: compression)
            add(slider("Level", \.pngOptLevel, range: 0...6), to: compression)
            if quantize { add(slider("Colors", \.pngQuantColors, range: 2...256), to: compression) }
            add(toggle("Strip metadata", on: model.options.stripMetadata) { [weak self] value in
                self?.model.setOption(\.stripMetadata, to: value)
            }, to: compression)
        }
    }

    private func exportCard() -> NSView {
        let stack = column()
        let choose = button("Choose…") { [weak self] in self?.chooseOutputDirectory() }
        add(heading, to: stack)
        add(exportRows, to: stack)
        add(filename, to: stack)
        add(overwrite, to: stack)
        add(labeled("Directory", row([outputDirectory, choose])), to: stack)
        rebuildExportRows()
        return card(stack)
    }

    private func rebuildExportRows() {
        clear(heading)
        clear(exportRows)
        editHandlers.removeAll()
        let templates = ImageExportTemplate.all
        let templatePicker = popup([L10n.t("Templates")] + templates.map(\.title), index: 0) { [weak self] index in
            guard index > 0 else { return }
            self?.model.applyTemplate(templates[index - 1])
            self?.rebuildExportRows()
        }
        for (index, template) in templates.enumerated() { templatePicker.item(at: index + 1)?.toolTip = template.detail }
        templatePicker.toolTip = L10n.t("Replace current export settings with a template")
        let addRow = button("Add an export row", symbol: "plus.circle") { [weak self] in
            self?.model.addVariant()
            self?.rebuildExportRows()
        }
        add(row([label(L10n.t("Export"), weight: .semibold),
                 label(L10n.format("%d items", model.variants.count)), spacer(), templatePicker, addRow]), to: heading)
        let modes = ImageExportNamingMode.allCases
        add(labeled("Size", popup(modes.map(\.title), index: modes.firstIndex(of: model.namingMode) ?? 0) { [weak self] index in
            self?.model.updateNamingMode(modes[index])
            self?.rebuildExportRows()
        }), to: exportRows)
        for variant in model.variants {
            let size = editField(variant.sizeText, prompt: "Size") { [weak self] value in
                self?.model.updateVariant(variant.id, size: value)
                self?.refreshExportPreview()
            }
            size.widthAnchor.constraint(equalToConstant: 76).isActive = true
            let preset = popup(["▾"] + ImageExportVariant.sizePresets, index: 0) { [weak self, weak size] index in
                guard let self, index > 0 else { return }
                let value = ImageExportVariant.sizePresets[index - 1]
                size?.stringValue = value
                model.updateVariant(variant.id, size: value)
                refreshExportPreview()
            }
            preset.pullsDown = true
            preset.toolTip = L10n.t("Preset sizes")
            preset.setAccessibilityLabel(preset.toolTip)
            let name = editField(variant.suffix, prompt: variant.namingMode == .suffix ? "Suffix" : "File Name") { [weak self] value in
                self?.model.updateVariant(variant.id, name: value)
                self?.refreshExportPreview()
            }
            let remove = button("Remove", symbol: "minus.circle") { [weak self] in
                self?.model.removeVariant(variant.id)
                self?.rebuildExportRows()
            }
            remove.isEnabled = model.variants.count > 1
            add(row([size, preset, name, remove]), to: exportRows)
        }
        refreshExportPreview()
    }

    private func refreshExportPreview() {
        let risk = model.wouldOverwrite
        if !risk { overwriteAttention = false }
        overwrite.isHidden = !risk
        overwrite.state = model.allowOverwrite ? .on : .off
        overwrite.layer?.cornerRadius = 4
        overwrite.layer?.backgroundColor = overwriteAttention && !model.allowOverwrite
            ? NSColor.systemYellow.withAlphaComponent(0.22).cgColor : nil
        outputDirectory.toolTip = model.directory
        filename.stringValue = model.filenamePreview.map { L10n.format("Filename preview: %@", $0) } ?? ""
        filename.toolTip = model.filenamePreview
        start.isEnabled = model.canBuild
    }

    private func startBuild() {
        if model.start() == .needsOverwriteConfirmation {
            overwriteAttention = true
            refreshExportPreview()
            scroll.documentView?.layoutSubtreeIfNeeded()
            if let document = scroll.documentView {
                document.scrollToVisible(overwrite.convert(overwrite.bounds, to: document))
            }
            window?.makeFirstResponder(overwrite)
        } else {
            overwriteAttention = false
            refreshExportPreview()
        }
    }

    private func refreshStatus() {
        reveal.isHidden = true
        status.textColor = .secondaryLabelColor
        switch model.status {
        case .idle:
            status.isHidden = true
            progress.stopAnimation(nil)
            progress.isHidden = true
        case .running(let current, let total):
            status.isHidden = false
            status.stringValue = "\(L10n.t("Processing…"))  \(current)/\(total)"
            progress.isHidden = false
            progress.startAnimation(nil)
        case .finished(let batch):
            status.isHidden = false
            progress.stopAnimation(nil)
            progress.isHidden = true
            let error = batch.results.compactMap(\.errorMessage).first
            status.stringValue = [batch.successCount > 0 ? batch.summaryMessage : nil, error].compactMap { $0 }.joined(separator: "\n")
            if status.stringValue.isEmpty { status.stringValue = L10n.t("Processing failed") }
            if batch.failureCount > 0 { status.textColor = .systemOrange }
            reveal.isHidden = !batch.results.contains { $0.outputPath != nil }
        }
        title(start, model.isRunning ? "Processing…" : "Start Build")
        start.isEnabled = model.canBuild
    }

    private func chooseOutputDirectory() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = URL(fileURLWithPath: model.directory.isEmpty ? NSHomeDirectory() : model.directory)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let path = panel.url?.path, let self else { return }
            model.directory = path
            outputDirectory.stringValue = path
            refreshExportPreview()
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === outputDirectory {
            model.directory = field.stringValue
            refreshExportPreview()
        } else {
            editHandlers[ObjectIdentifier(field)]?(field.stringValue)
        }
    }

    private func editField(_ value: String, prompt: String, onEdit: @escaping (String) -> Void) -> NSTextField {
        let field = NSTextField(string: value)
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.usesSingleLineMode = true
        field.placeholderString = L10n.t(prompt)
        field.setAccessibilityLabel(field.placeholderString)
        field.delegate = self
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        editHandlers[ObjectIdentifier(field)] = onEdit
        return field
    }

    private func slider(_ key: String, _ option: WritableKeyPath<ImageBuildOptions, Int>,
                        range: ClosedRange<Int>) -> NSView {
        let value = model.options[keyPath: option]
        let number = label(String(value))
        number.alignment = .right
        number.widthAnchor.constraint(equalToConstant: 28).isActive = true
        let slider = ImageBuildOptionSlider()
        slider.minValue = Double(range.lowerBound)
        slider.maxValue = Double(range.upperBound)
        slider.integerValue = value
        slider.isContinuous = true
        slider.setAccessibilityLabel(L10n.t(key))
        slider.onChange = { [weak self, weak number] value in
            self?.model.setOption(option, to: value)
            number?.stringValue = String(value)
        }
        return labeled(key, row([slider, number]))
    }

    private func button(_ key: String, symbol: String? = nil, action: @escaping () -> Void) -> ImageBuildControlButton {
        let button = ImageBuildControlButton()
        button.bezelStyle = .rounded
        button.controlSize = .small
        title(button, key)
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            button.toolTip = L10n.t(key)
        }
        button.onPress = action
        return button
    }

    private func toggle(_ key: String, on: Bool, action: @escaping (Bool) -> Void) -> NSButton {
        let button = self.button(key) {}
        button.setButtonType(.switch)
        button.state = on ? .on : .off
        button.onPress = { [weak button] in action(button?.state == .on) }
        return button
    }

    private func popup(_ items: [String], index: Int, action: @escaping (Int) -> Void) -> NSPopUpButton {
        let button = ImageBuildOptionPopup(frame: .zero)
        button.controlSize = .small
        for title in items {
            button.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        }
        button.selectItem(at: index)
        button.onChange = action
        return button
    }

    private func segments(_ items: [String], index: Int, action: @escaping (Int) -> Void) -> NSSegmentedControl {
        let control = ImageBuildOptionSegments()
        control.controlSize = .small
        control.segmentCount = items.count
        for (index, title) in items.enumerated() { control.setLabel(title, forSegment: index) }
        control.selectedSegment = index
        control.onChange = action
        return control
    }

    private func title(_ button: NSButton, _ key: String) {
        button.title = L10n.t(key)
        button.setAccessibilityLabel(button.title)
    }

    private func label(_ title: String, weight: NSFont.Weight = .regular) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: weight)
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func labeled(_ key: String, _ control: NSView) -> NSStackView {
        let heading = label(L10n.t(key))
        heading.textColor = .secondaryLabelColor
        heading.widthAnchor.constraint(equalToConstant: 86).isActive = true
        control.setAccessibilityLabel(L10n.t(key))
        return row([heading, control])
    }

    private func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    private func card(_ content: NSView) -> NSView {
        let card = NSBox()
        card.boxType = .custom
        card.borderColor = .separatorColor
        card.fillColor = NSColor.labelColor.withAlphaComponent(0.035)
        card.cornerRadius = 8
        card.contentViewMargins = .zero
        if let body = card.contentView { pin(content, to: body, inset: 9) }
        return card
    }

    private func pin(_ view: NSView, to parent: NSView, inset: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
            view.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset),
        ])
    }

    private func column() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        return stack
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        return stack
    }

    private func add(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        // NSStackView removes hidden rows from layout and detaches their constraints.
        let width = view.widthAnchor.constraint(equalTo: stack.widthAnchor)
        width.priority = .defaultHigh
        width.isActive = true
    }

    private func clear(_ stack: NSStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }
}

private final class ImageBuildScrollDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class ImageBuildControlButton: NSButton {
    var onPress: () -> Void = {}
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(pressed)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func pressed() { onPress() }
}

private final class ImageBuildOptionPopup: NSPopUpButton {
    var onChange: (Int) -> Void = { _ in }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect, pullsDown: false)
        target = self
        action = #selector(changed)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func changed() {
        if indexOfSelectedItem >= 0 { onChange(indexOfSelectedItem) }
    }
}

private final class ImageBuildOptionSegments: NSSegmentedControl {
    var onChange: (Int) -> Void = { _ in }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(changed)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func changed() {
        if selectedSegment >= 0 { onChange(selectedSegment) }
    }
}

private final class ImageBuildOptionSlider: NSSlider {
    var onChange: (Int) -> Void = { _ in }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(changed)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func changed() { onChange(integerValue) }
}
