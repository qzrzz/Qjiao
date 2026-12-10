import AppKit
import CoreText

enum FileTreeByteCount {
    private static let formatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter
    }()

    static func string(_ bytes: UInt64) -> String {
        if bytes < 1000 { return "\(bytes) b" }
        return formatter.string(fromByteCount: Int64(clamping: bytes))
    }
}

final class NativeFileTreeCell: NSTableCellView, NSTextFieldDelegate {
    enum Action {
        case expand, newFolder, size(Bool), cancel, commit(String)
    }

    private let expand = NativeSidebarButton()
    private let newFolder = NativeSidebarButton()
    private let sizeButton = NativeSidebarButton()
    private let icon = NativeMaterialFileIconView()
    private let label = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let editor = NSTextField()
    private let spinner = NSProgressIndicator()
    private var item: FileTreeModel.Item?
    private var tracksEditing = false
    private var finishing = false
    private var hover = false
    private var itemSize = FileTreeModel.FolderSizeState.idle
    private var multiple = false
    private var tracking: NSTrackingArea?
    private var action: (Action) -> Void = { _ in }

    override var isFlipped: Bool { true }
    var isEditing: Bool { editor.currentEditor() != nil && tracksEditing }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 4
        for field in [label, badge, sizeLabel] {
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingMiddle
        }
        badge.alignment = .center
        sizeLabel.alignment = .right
        editor.delegate = self
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true
        [expand, icon, label, badge, sizeLabel, sizeButton, newFolder, editor, spinner].forEach(addSubview)
        textField = label
        expand.onInvoke = { [weak self] in self?.action(.expand) }
        newFolder.onInvoke = { [weak self] in self?.action(.newFolder) }
        sizeButton.onInvoke = { [weak self] in
            guard let self else { return }
            let recalc: Bool
            if case .ready = itemSize { recalc = true } else { recalc = false }
            action(.size(recalc))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ next: FileTreeModel.Item, expanded: Bool, selected: Bool, current: Bool, editing: Bool,
                   size: FileTreeModel.FolderSizeState, decoration: GitStatusModel.FileDecoration?, multiple: Bool,
                   action: @escaping (Action) -> Void) {
        let newEdit = editing && (!tracksEditing || item?.path != next.path)
        item = next
        tracksEditing = editing
        itemSize = size
        self.multiple = multiple
        self.action = action

        expand.isHidden = !next.isDirectory || editing || next.isLoading
        expand.configure(expanded ? "chevron.down" : "chevron.right", label: L10n.t(expanded ? "Collapse" : "Expand"))
        newFolder.configure("plus", label: L10n.t("New Folder…"), active: true)
        icon.isHidden = next.isLoading
        if !next.isLoading {
            icon.configure(fileName: next.name, isDirectory: next.isDirectory, isExpanded: expanded,
                           isRoot: false, size: FileTreeFont.iconSize,
                           isDark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        }
        let fileFont = FileTreeFont.nativeBody
        label.font = fileFont
        label.stringValue = next.isLoading ? L10n.t("Loading…") : next.name
        label.textColor = current || selected ? Theme.foreground : decoration?.nativeColor ??
            (next.isLoading || next.name.hasPrefix(".") ? .tertiaryLabelColor : .secondaryLabelColor)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = current && !selected ? NSColor.labelColor.withAlphaComponent(0.09).cgColor : nil
        }
        label.isHidden = editing
        badge.font = .monospacedDigitSystemFont(ofSize: max(10, fileFont.pointSize - 1), weight: .semibold)
        badge.stringValue = decoration?.badge ?? ""
        badge.textColor = decoration?.nativeColor ?? .secondaryLabelColor
        badge.isHidden = decoration == nil || decoration == .ignored || editing || next.isLoading
        editor.font = fileFont
        if !editing && editor.currentEditor() != nil {
            // 结束编辑后立刻摘除隐藏输入框的 field editor，避免残留焦点拦截键盘事件。
            editor.abortEditing()
        }
        editor.isHidden = !editing
        if newEdit {
            editor.stringValue = next.isDraft ? "" : next.name
            editor.placeholderString = L10n.t(next.isDraft ? (next.isDirectory ? "Folder name" : "File name") : "Name")
            editor.setAccessibilityLabel(editor.placeholderString)
        }
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: max(10, fileFont.pointSize - 1), weight: .regular)
        sizeLabel.textColor = .tertiaryLabelColor
        toolTip = next.isLoading ? nil : next.path
        setAccessibilityLabel(decoration.map { "\(label.stringValue), \($0.accessibilityName)" } ?? label.stringValue)
        updateActions()
    }

    private func updateActions() {
        guard let item else { return }
        sizeLabel.isHidden = true
        sizeButton.isHidden = true
        newFolder.isHidden = !hover || !item.isDirectory || tracksEditing || item.isLoading
        var busy = item.isLoading
        if !tracksEditing && !item.isLoading {
            if item.isDirectory {
                switch itemSize {
                case .calculating:
                    busy = true
                case .ready(let bytes):
                    let text = FileTreeByteCount.string(bytes)
                    if hover {
                        sizeButton.configure("", label: L10n.t("Recalculate folder size"), text: text)
                        sizeButton.isHidden = false
                    } else {
                        sizeLabel.stringValue = text
                        sizeLabel.isHidden = false
                    }
                case .idle, .failed:
                    if hover {
                        let text = L10n.t(itemSize == .failed ? "Retry" : "Size")
                        sizeButton.configure("", label: L10n.t(multiple ? "Calculate Size" : "Calculate folder size"),
                                             active: true, text: text)
                        sizeButton.isHidden = false
                    }
                }
            } else if AppSettings.shared.displayFileSize, let bytes = item.fileSize {
                sizeLabel.stringValue = FileTreeByteCount.string(bytes)
                sizeLabel.isHidden = false
            }
        }
        if busy && spinner.isHidden { spinner.isHidden = false; spinner.startAnimation(nil) }
        else if !busy && !spinner.isHidden { spinner.stopAnimation(nil); spinner.isHidden = true }
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        tracking = next
        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let hovering = visibleRect.contains(point)
            if hovering != hover { hover = hovering; updateActions() }
        }
    }

    override func mouseEntered(with event: NSEvent) { hover = true; updateActions() }
    override func mouseExited(with event: NSEvent) { hover = false; updateActions() }

    func focusEditor() {
        guard tracksEditing else { return }
        editor.selectText(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard tracksEditing, !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            finish(.commit(textView.string))
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finish(.cancel)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) { finish(.commit(editor.stringValue)) }

    private func finish(_ event: Action) {
        guard tracksEditing, !finishing else { return }
        finishing = true
        // 先关闭编辑追踪，防止 Esc 取消或提交过程中触发失焦回调造成二次提交。
        tracksEditing = false
        action(event)
        finishing = false
    }

    override func layout() {
        super.layout()
        guard let item else { return }
        let y = bounds.midY
        let x = min(CGFloat(item.depth) * 12 + 9, max(6, bounds.width - 84))
        var right = bounds.width - 7
        let side = FileTreeFont.iconSize
        expand.frame = NSRect(x: x, y: y - 10, width: 15, height: 20)
        icon.frame = NSRect(x: x + 17, y: y - side / 2, width: side, height: side)
        if !newFolder.isHidden {
            right -= 20
            newFolder.frame = NSRect(x: right, y: y - 10, width: 20, height: 20)
        }
        if !sizeButton.isHidden {
            let width = sizeButton.intrinsicContentSize.width + 8
            right -= width
            sizeButton.frame = NSRect(x: right, y: y - 10, width: width, height: 20)
        }
        if !sizeLabel.isHidden {
            let width = sizeLabel.intrinsicContentSize.width + 3
            right -= width
            sizeLabel.frame = NSRect(x: right, y: y - 9, width: width, height: 18)
        }
        if !spinner.isHidden {
            if !item.isLoading { right -= 18 }
            spinner.frame = NSRect(x: item.isLoading ? x + 17 : right + 1, y: y - 7, width: 14, height: 14)
        }
        let start = x + 22 + side
        if !badge.isHidden {
            right -= 21
            badge.frame = NSRect(x: right, y: y - 9, width: 18, height: 18)
        }
        let height = max(18, label.intrinsicContentSize.height)
        label.frame = NSRect(x: start, y: y - height / 2, width: max(0, right - start - 3), height: height)
        editor.frame = NSRect(x: start, y: y - 11, width: max(0, right - start), height: 22)
    }
}

extension GitStatusModel.FileDecoration {
    var nativeColor: NSColor {
        switch self {
        case .modified: .systemOrange
        case .added, .untracked: .systemGreen
        case .deleted: .systemRed
        case .renamed, .copied: .systemBlue
        case .conflict: .systemPurple
        case .ignored: .tertiaryLabelColor
        }
    }
}
