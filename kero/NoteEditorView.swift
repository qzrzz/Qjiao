import AppKit
import Combine

/// 原生笔记宿主持有编辑器，外部模型更新不重建 NSTextView，也不改动编辑中的组合文本。
final class NoteEditorView: NSView, NSTextViewDelegate {
    private let scroll = NoteScrollView()
    private let editor = NoteTextView()
    private let emptyState = SidebarEmptyStateView()
    private let dragBackground: NSView
    private var model: NoteModel?
    private var boundProjectID: UUID?
    private var hasProject = false
    private var applyingModel = false
    private var modelSubscription: AnyCancellable?
    private var subscriptions = Set<AnyCancellable>()

    init(dragBackground: NSView = NSView()) {
        self.dragBackground = dragBackground
        super.init(frame: .zero)
        addSubview(dragBackground)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets()
        scroll.scrollerInsets = NSEdgeInsets()
        scroll.clipsToBounds = true
        editor.minSize = NSSize(width: 0, height: 0)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 4
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.usesFindBar = true
        editor.isIncrementalSearchingEnabled = true
        editor.drawsBackground = false
        editor.backgroundColor = .clear
        editor.isSelectable = true
        editor.delegate = self
        scroll.documentView = editor
        addSubview(scroll)
        addSubview(emptyState)
        Theme.changes.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.updateAppearance() }
        }.store(in: &subscriptions)
        AppSettings.shared.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.updateAppearance() }
        }.store(in: &subscriptions)
        L10n.shared.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in self?.updateAppearance() }
        }.store(in: &subscriptions)
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(model: NoteModel, hasProject: Bool) {
        if self.model !== model {
            self.model?.flush()
            modelSubscription?.cancel()
            self.model = model
            boundProjectID = nil
            modelSubscription = model.objectWillChange.sink { [weak self] in
                Task { @MainActor [weak self] in self?.applyModel() }
            }
        }
        if self.hasProject && !hasProject { model.flush() }
        if !hasProject && scroll.ownsKeyboardFocus { window?.makeFirstResponder(nil) }
        self.hasProject = hasProject
        scroll.isHidden = !hasProject
        dragBackground.isHidden = hasProject
        emptyState.isHidden = hasProject
        editor.isEditable = hasProject && model.projectID != nil
        applyModel()
    }

    func flushAndStop() {
        if scroll.ownsKeyboardFocus { window?.makeFirstResponder(nil) }
        model?.flush()
        modelSubscription?.cancel()
        modelSubscription = nil
        subscriptions.removeAll()
    }

    private func applyModel() {
        guard let model else { return }
        let canEdit = hasProject && model.projectID != nil
        if editor.isEditable != canEdit { editor.isEditable = canEdit }
        let changedProject = boundProjectID != model.projectID
        applyingModel = true
        defer { applyingModel = false }
        if changedProject {
            // 项目边界先隔离组合输入与撤销栈，避免旧编辑事件写进新项目。
            if editor.hasMarkedText() { editor.unmarkText() }
            editor.undoManager?.removeAllActions()
            boundProjectID = model.projectID
        }
        guard editor.string != model.text else {
            if changedProject { editor.setSelectedRange(NSRange(location: 0, length: 0)) }
            return
        }
        guard changedProject || !editor.hasMarkedText() else { return }
        let selection = editor.selectedRanges
        editor.string = model.text
        if changedProject {
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.scrollToBeginningOfDocument(nil)
        } else {
            let count = (model.text as NSString).length
            editor.selectedRanges = selection.map { value in
                let range = value.rangeValue
                let location = min(count, range.location)
                return NSValue(range: NSRange(location: location, length: min(range.length, count - location)))
            }
        }
    }

    func textDidChange(_ notification: Notification) {
        guard !applyingModel, hasProject, boundProjectID == model?.projectID, notification.object as? NSTextView === editor else { return }
        model?.updateText(editor.string)
    }

    private func updateAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let font = NSFont.monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .regular)
        if editor.font != font { editor.font = font }
        let foreground = Theme.terminal(dark: dark).foreground
        if editor.textColor != foreground { editor.textColor = foreground }
        if editor.insertionPointColor != Theme.cursor { editor.insertionPointColor = Theme.cursor }
        editor.placeholder = L10n.t("Write a note…")
        editor.placeholderColor = .tertiaryLabelColor
        editor.setAccessibilityLabel(L10n.t("Project note"))
        emptyState.configure(symbol: "note.text", title: L10n.t("No project selected"), detail: L10n.t("Open a project to keep notes"), accessibilityLabel: L10n.t("No project selected for notes"))
        needsLayout = true
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateAppearance() }
    override func layout() {
        super.layout()
        dragBackground.frame = bounds
        emptyState.frame = bounds
        scroll.frame = bounds
    }
    override func mouseDown(with event: NSEvent) {
        if !hasProject { dragBackground.mouseDown(with: event) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { model?.flush() }
    }
}

// MARK: - 快捷键隔离

/// Note 获焦时的 ⌘ 键策略：先交给文本编辑，再处理本地查找，最后吞掉工作区快捷键。
private enum NoteKeyEquivalentPolicy {
    /// 仍放行到主菜单的系统级命令（退出 / 设置 / 隐藏 / 最小化）。
    private static let passthroughCharacters: Set<Character> = ["q", ",", "h", "m"]

    /// 在 `super.performKeyEquivalent` 未处理时调用。
    /// - Returns: `true` 表示已消费（含主动吞掉）；`false` 继续交给菜单。
    static func handleUnclaimed(
        _ event: NSEvent,
        textView: NSTextView?
    ) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) else { return false }

        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let ch = chars.count == 1 ? chars.first : nil

        // NSTextView.super 经常不认菜单级编辑快捷键；显式处理，避免被下方吞掉。
        if let ch, let textView,
           !flags.contains(.option), !flags.contains(.control),
           handleStandardEditing(ch, flags: flags, textView: textView) {
            return true
        }

        // 本地查找：不要落到 Kero 菜单的「按当前 pane 查找」（会打开终端/文件查找）。
        if let ch, ch == "f", !flags.contains(.shift), !flags.contains(.option),
           let textView {
            runFind(on: textView, action: .showFindPanel)
            return true
        }
        if let ch, ch == "g", !flags.contains(.option), let textView {
            runFind(
                on: textView,
                action: flags.contains(.shift) ? .previous : .next
            )
            return true
        }

        if let ch, passthroughCharacters.contains(ch),
           !flags.contains(.shift), !flags.contains(.option), !flags.contains(.control) {
            return false
        }

        // 其余 ⌘ / ⌘⇧ / ⌘⌥ 组合一律吞掉，避免新建会话、关面板、切项目等。
        return true
    }

    /// 处理全选 / 剪贴板 / 撤销等标准编辑键。
    private static func handleStandardEditing(
        _ ch: Character,
        flags: NSEvent.ModifierFlags,
        textView: NSTextView
    ) -> Bool {
        let shift = flags.contains(.shift)
        switch ch {
        case "a" where !shift:
            textView.selectAll(nil)
            return true
        case "c" where !shift:
            textView.copy(nil)
            return true
        case "v" where !shift:
            textView.paste(nil)
            return true
        case "x" where !shift:
            textView.cut(nil)
            return true
        case "z":
            if shift {
                textView.undoManager?.redo()
            } else {
                textView.undoManager?.undo()
            }
            return true
        default:
            return false
        }
    }

    private static func runFind(on textView: NSTextView, action: NSFindPanelAction) {
        let item = NSMenuItem()
        item.tag = Int(action.rawValue)
        textView.performFindPanelAction(item)
    }
}

/// 查找栏获焦时 firstResponder 是栏内字段；在 scroll view 上拦截，避免快捷键漏到菜单。
private final class NoteScrollView: NSScrollView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // AppKit 会向窗口内所有可见视图询问 key equivalent，并不只调用
        // firstResponder。必须在 super 之前判断，否则未获焦的 Note 子视图
        // 也可能由 NSTextView 提前消费终端的 ⌘F。
        guard ownsKeyboardFocus else { return false }
        if super.performKeyEquivalent(with: event) { return true }
        let textView = documentView as? NSTextView
        return NoteKeyEquivalentPolicy.handleUnclaimed(event, textView: textView)
    }

    /// 键盘焦点是否在本笔记编辑器（正文或查找栏）内。
    fileprivate var ownsKeyboardFocus: Bool {
        guard !isHiddenOrHasHiddenAncestor else { return false }
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder === documentView || responder.isDescendant(of: self)
    }
}

/// Note 正文：不参与 ideal-size 测量；获焦时隔离工作区快捷键；自带缺省字绘制（输入法拼音/查找栏开启时隐藏）。
private final class NoteTextView: NSTextView {
    /// 专用撤销管理器：NSTextView 默认沿响应链复用窗口共享的 NSUndoManager。
    /// Note 编辑器会随项目切换 / 面板关闭频繁销毁重建，共享撤销栈会残留指向
    /// 已销毁编辑器的悬垂记录，⌘Z 撤销时命中悬垂目标导致崩溃（`_undoRedoTextOperation:`）。
    /// 每实例独享一个 UndoManager，随视图一起销毁，杜绝悬垂记录。
    private let undoManagerForText = UndoManager()

    override var undoManager: UndoManager? {
        allowsUndo ? undoManagerForText : nil
    }

    /// 缺省字文本
    var placeholder: String = "" {
        didSet {
            if placeholder != oldValue {
                needsDisplay = true
            }
        }
    }

    /// 缺省字颜色
    var placeholderColor: NSColor = .tertiaryLabelColor {
        didSet {
            if placeholderColor != oldValue {
                needsDisplay = true
            }
        }
    }

    /// 是否应当显示缺省字：无文本、无拼音/输入法组合、且查找栏未显示时显示。
    private var shouldShowPlaceholder: Bool {
        guard !placeholder.isEmpty else { return false }
        guard string.isEmpty else { return false }
        guard !hasMarkedText() else { return false }
        if let scrollView = enclosingScrollView, scrollView.isFindBarVisible {
            return false
        }
        return true
    }

    override var intrinsicContentSize: NSSize {
        // 文档高度由滚动视图管理，不参与父布局的理想尺寸计算。
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func draw(_ rect: NSRect) {
        super.draw(rect)

        if shouldShowPlaceholder {
            let usedFont = self.font ?? NSFont.systemFont(ofSize: SidebarTypography.bodySize)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: usedFont,
                .foregroundColor: placeholderColor
            ]

            let padding = textContainer?.lineFragmentPadding ?? 0
            let x = textContainerOrigin.x + padding
            let y = textContainerOrigin.y
            let width = bounds.width - x - textContainerInset.width
            let height = bounds.height - y

            let placeholderRect = NSRect(x: x, y: y, width: max(0, width), height: max(0, height))
            (placeholder as NSString).draw(in: placeholderRect, withAttributes: attrs)
        }
    }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        needsDisplay = true
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        needsDisplay = true
    }

    override func performFindPanelAction(_ sender: Any?) {
        super.performFindPanelAction(sender)
        needsDisplay = true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // performKeyEquivalent 会遍历非焦点视图；只有 Note 正文或其查找栏
        // 真正持有键盘焦点时，才允许 NSTextView 处理本地快捷键。
        guard let scrollView = enclosingScrollView as? NoteScrollView,
              scrollView.ownsKeyboardFocus
        else { return false }
        // 先让 NSTextView 处理拷贝/粘贴/全选/撤销等标准编辑键。
        if super.performKeyEquivalent(with: event) { return true }
        return NoteKeyEquivalentPolicy.handleUnclaimed(event, textView: self)
    }
}
