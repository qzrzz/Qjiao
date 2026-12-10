import AppKit

final class GitCommitTextView: NSTextView {
    /// 专用撤销管理器：不沿响应链共享窗口的 NSUndoManager。
    /// Git 提交信息编辑器随面板开关 / 提交完成频繁销毁重建，若与窗口共享撤销栈，
    /// 已销毁编辑器的悬垂撤销记录会在 ⌘Z 时触发崩溃（`_undoRedoTextOperation:`）。
    /// 每实例独享一个 UndoManager，随视图一起销毁，杜绝悬垂记录。
    private let undoManagerForText = UndoManager()

    override var undoManager: UndoManager? {
        allowsUndo ? undoManagerForText : nil
    }

    var placeholderString: String = "" {
        didSet { needsDisplay = true }
    }

    var onCommit: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        // ⌘ + Return
        if (event.keyCode == 36 || event.keyCode == 76),
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, !hasMarkedText() {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.tertiaryLabelColor
            ]
            let rect = NSRect(
                x: textContainerInset.width,
                y: textContainerInset.height,
                width: bounds.width - textContainerInset.width * 2,
                height: bounds.height - textContainerInset.height * 2
            )
            placeholderString.draw(in: rect, withAttributes: attrs)
        }
    }
}

/// Scrollable commit text shared by the sidebar composer and the edit sheet.
final class NativeGitMessageEditor: NSScrollView, NSTextViewDelegate {
    let editor = GitCommitTextView()
    var onChange: (String) -> Void = { _ in }
    private var resetting = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        drawsBackground = false
        backgroundColor = .clear
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = NSSize(width: 6, height: 6)
        editor.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        editor.textColor = .labelColor
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.delegate = self
        documentView = editor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(text: String, placeholder: String) {
        if editor.string != text, !editor.hasMarkedText() { editor.string = text }
        if editor.placeholderString != placeholder { editor.placeholderString = placeholder }
    }

    func resetEditingContext() {
        resetting = true
        editor.unmarkText()
        editor.string = ""
        editor.undoManager?.removeAllActions()
        resetting = false
    }

    func textDidChange(_ notification: Notification) {
        if !resetting { onChange(editor.string) }
    }
}
