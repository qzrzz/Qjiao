import AppKit

/// 独立 NSTextView 保留输入法与输入撤销，不使用系统表单 field editor。
final class HexSingleLineInput: NSView, NSTextViewDelegate {
    let editor = HexInputTextView()
    private let scroll = NSScrollView()
    private let icon = NSImageView()
    var onChange: (String) -> Void = { _ in }
    var onSubmit: (Bool) -> Void = { _ in }
    var onFocus: () -> Void = {}
    var onEscape: () -> Void = {}
    private var isEditing = false
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 5
        editor.isRichText = false
        editor.drawsBackground = false
        editor.allowsUndo = true
        editor.usesFindPanel = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isHorizontallyResizable = true
        editor.isVerticallyResizable = false
        editor.textContainerInset = NSSize(width: 0, height: 2)
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 24)
        editor.textContainer?.lineFragmentPadding = 0
        editor.delegate = self
        editor.onFocusChanged = { [weak self] focused in
            guard let self else { return }
            isEditing = focused
            updateBorder()
            if focused { onFocus() }
        }
        editor.onCompositionCommitted = { [weak self] in self?.publish() }
        scroll.documentView = editor
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets()
        addSubview(scroll)
        addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(text: String, placeholder: String, symbol: String) {
        editor.placeholder = placeholder
        editor.setAccessibilityLabel(placeholder)
        editor.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        editor.textColor = .labelColor
        editor.insertionPointColor = Theme.cursor
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        if editor.string != text, !editor.hasMarkedText() {
            let old = editor.selectedRange()
            editor.string = text
            editor.undoManager?.removeAllActions()
            let count = (text as NSString).length
            let start = min(old.location, count)
            editor.setSelectedRange(NSRange(location: start, length: min(old.length, count - start)))
        }
        updateBorder()
        needsLayout = true
    }
    private func updateBorder() {
        layer?.borderWidth = isEditing ? 1.5 : 1
        layer?.borderColor = (isEditing ? Theme.cursor : NSColor.labelColor.withAlphaComponent(0.14)).cgColor
    }
    func focus(selectAll: Bool = true) {
        guard !isHiddenOrHasHiddenAncestor, let window else { return }
        if selectAll, editor.hasMarkedText() { editor.unmarkText() }
        window.makeFirstResponder(editor)
        if selectAll { editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length)) }
        editor.scrollRangeToVisible(editor.selectedRange())
    }
    override func mouseDown(with event: NSEvent) { focus(selectAll: false) }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 7, y: (bounds.height - 12) / 2, width: 12, height: 12)
        scroll.frame = NSRect(x: 23, y: 0, width: max(0, bounds.width - 30), height: bounds.height)
        layoutText()
    }
    private func layoutText() {
        let font = editor.font ?? .monospacedSystemFont(ofSize: 11, weight: .regular)
        let width = (editor.string as NSString).size(withAttributes: [.font: font]).width + 3
        editor.setFrameSize(NSSize(width: max(scroll.contentSize.width, width), height: max(20, scroll.contentSize.height)))
        if isEditing { editor.scrollRangeToVisible(editor.selectedRange()) }
        editor.needsDisplay = true
    }
    func textDidChange(_ notification: Notification) { publish() }
    private func publish() {
        layoutText()
        guard !editor.hasMarkedText() else { return }
        onChange(editor.string)
    }
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let text = replacementString, text.rangeOfCharacter(from: .newlines) != nil else { return true }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines).joined(separator: " ")
        textView.insertText(normalized, replacementRange: affectedCharRange)
        return false
    }
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            onSubmit(NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
            return true
        case #selector(NSResponder.insertTab(_:)):
            window?.selectNextKeyView(textView)
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            window?.selectPreviousKeyView(textView)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onEscape()
            return true
        default: return false
        }
    }
}
final class HexInputTextView: NSTextView {
    private let inputUndoManager = UndoManager()
    var onFocusChanged: (Bool) -> Void = { _ in }
    var onCompositionCommitted: () -> Void = {}
    var placeholder = ""
    var onFindAction: (FindAction) -> Void = { _ in }
    override var undoManager: UndoManager? { inputUndoManager }
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { onFocusChanged(true) }
        return result
    }
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { onFocusChanged(false) }
        return result
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.contains(.command), !event.modifierFlags.contains(.control) else { return super.performKeyEquivalent(with: event) }
        let key = event.charactersIgnoringModifiers?.lowercased()
        let flags = event.modifierFlags
        if key == "f", !flags.contains(.shift) {
            onFindAction(flags.contains(.option) ? .replace : .show)
            return true
        }
        if key == "g", !flags.contains(.option) {
            onFindAction(flags.contains(.shift) ? .previous : .next)
            return true
        }
        if key == "e", !flags.contains(.option), !flags.contains(.shift) {
            onFindAction(.useSelection)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func unmarkText() { super.unmarkText(); onCompositionCommitted() }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty {
            (placeholder as NSString).draw(at: NSPoint(x: 0, y: 2), withAttributes: [.font: font ?? .monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.placeholderTextColor])
        }
    }
}
