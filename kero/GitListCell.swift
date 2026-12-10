import AppKit

final class GitListCell: NSTableCellView {
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let marker = NSTextField(labelWithString: "")
    private let summary = NSImageView()
    private let fileIcon = NativeMaterialFileIconView()
    private let disclosure = NSImageView()
    private let rail = NSView()
    private let dot = NSView()
    private let secondary = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let actions = [NativeSidebarButton(), NativeSidebarButton()]
    private var row: GitListRow?
    private var command: (GitListCommand) -> Void = { _ in }
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for field in [name, detail, badge, marker, secondary] {
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
        }
        detail.lineBreakMode = .byTruncatingHead
        secondary.alignment = .right
        marker.alignment = .center
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 7
        rail.wantsLayer = true
        dot.wantsLayer = true
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        for view in [name, detail, badge, marker, summary, fileIcon, disclosure, rail, dot, secondary, spinner] + actions {
            addSubview(view)
        }
        textField = name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ row: GitListRow, command: @escaping (GitListCommand) -> Void) {
        self.row = row
        self.command = command
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        guard let row else { return }
        for view in [name, detail, badge, marker, summary, fileIcon, disclosure, rail, dot, secondary] + actions { view.isHidden = true }
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        for button in actions { button.onInvoke = {} }
        toolTip = nil
        setAccessibilityHelp(nil)
        name.isHidden = false
        name.textColor = .secondaryLabelColor
        detail.textColor = .tertiaryLabelColor
        badge.textColor = .secondaryLabelColor
        badge.layer?.backgroundColor = nil
        name.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.bodySize, weight: .regular)
        detail.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
        badge.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.microSize, weight: .medium)
        secondary.font = .monospacedSystemFont(ofSize: SidebarTypography.sectionSize, weight: .regular)
        secondary.textColor = .secondaryLabelColor
        switch row {
        case .section(let section):
            name.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .semibold)
            name.stringValue = section.title
            marker.isHidden = true
            badge.isHidden = false
            badge.stringValue = String(section.count)
            setSymbol(section.collapsed ? "chevron.right" : "chevron.down", on: disclosure, size: 9)
            configureActions(section.actions)
        case .change(let change):
            configureChange(change)
        case .commit(let commit):
            name.stringValue = commit.entry.subject
            detail.stringValue = commit.entry.author + " · " + commit.entry.relativeDate
            detail.isHidden = false
            secondary.stringValue = commit.entry.shortHash
            secondary.isHidden = false
            if let reference = commit.reference {
                badge.isHidden = false
                badge.stringValue = reference
                badge.textColor = .white
                badge.layer?.backgroundColor = Theme.cursor.cgColor
            }
            rail.isHidden = false
            dot.isHidden = false
            setSymbol(commit.expanded ? "chevron.down" : "chevron.right", on: disclosure, size: 8)
            toolTip = commit.entry.subject
        case .commitFile(_, let file, let continues, _):
            rail.isHidden = !continues
            name.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .regular)
            name.stringValue = file?.fileName ?? L10n.t("No file changes")
            if let file {
                detail.stringValue = file.directory
                detail.isHidden = file.directory.isEmpty
                setSymbol(statusIcon(file.status), on: summary, size: 11, color: statusColor(file.status))
                toolTip = file.path
            }
        case .notice(_, let text, let symbol, let busy, let warning):
            name.stringValue = text
            name.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.captionSize, weight: .regular)
            let tint: NSColor = warning ? .systemOrange : .secondaryLabelColor
            name.textColor = tint
            if busy { showSpinner() } else { setSymbol(symbol, on: summary, size: 12, color: tint) }
            toolTip = text
        case .more(_, let busy, _):
            name.stringValue = L10n.t("Load More")
            name.font = .monospacedDigitSystemFont(ofSize: SidebarTypography.sectionSize, weight: .medium)
            if busy { showSpinner() }
        }
        setAccessibilityLabel(name.stringValue)
        needsLayout = true
    }

    private func configureChange(_ change: GitListRow.Change) {
        let entry = change.entry
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        fileIcon.isHidden = false
        fileIcon.configure(fileName: entry.fileName, isDirectory: entry.isDirectoryEntry, isExpanded: false,
                           isRoot: false, size: 14, isDark: dark)
        marker.isHidden = false
        marker.stringValue = String(change.status)
        marker.font = .monospacedSystemFont(ofSize: SidebarTypography.captionSize, weight: .semibold)
        marker.textColor = statusColor(change.status)
        name.attributedStringValue = NSAttributedString(string: entry.fileName, attributes: [
            .font: name.font ?? NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
            .strikethroughStyle: change.status == "D" ? NSUnderlineStyle.single.rawValue : 0,
        ])
        detail.stringValue = entry.directory
        detail.isHidden = entry.directory.isEmpty
        var rowActions = !change.disabled || change.action.busy ? [change.action] : []
        if change.kind == .simple {
            rowActions.append(.init(command: .check, symbol: change.checked ? "checkmark.square.fill" : "square",
                                    title: L10n.t(change.checked ? "Deselect" : "Select"), enabled: !change.disabled,
                                    active: change.checked))
        }
        configureActions(rowActions)
        toolTip = entry.path
        setAccessibilityHelp(change.statusName)
    }

    private func configureActions(_ descriptors: [GitListRow.Action]) {
        for (button, descriptor) in zip(actions, descriptors) {
            button.isHidden = descriptor.busy
            button.isEnabled = descriptor.enabled
            button.configure(descriptor.symbol, label: descriptor.title, active: descriptor.active)
            button.onInvoke = { [weak self] in self?.command(descriptor.command) }
            if descriptor.busy { showSpinner() }
        }
    }

    private func showSpinner() {
        spinner.isHidden = false
        spinner.startAnimation(nil)
    }

    private func setSymbol(_ symbol: String, on image: NSImageView, size: CGFloat, color: NSColor = .secondaryLabelColor) {
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
        image.contentTintColor = color
        image.isHidden = false
    }

    override func layout() {
        super.layout()
        guard let row else { return }
        let middle = bounds.midY
        var right = max(0, bounds.width - 8)
        for button in actions.reversed() where !button.isHidden {
            right -= 21
            button.frame = NSRect(x: right, y: middle - 10, width: 21, height: 20)
        }
        if !spinner.isHidden {
            right -= 18
            spinner.frame = NSRect(x: right + 1, y: middle - 7, width: 14, height: 14)
        }
        let oneLine = max(15, ceil((name.cell?.cellSize ?? name.intrinsicContentSize).height))
        switch row {
        case .section:
            disclosure.frame = NSRect(x: 8, y: middle - 6, width: 13, height: 12)
            let nameWidth = ceil((name.cell?.cellSize ?? name.intrinsicContentSize).width) + 4
            let width = min(max(0, right - 52), nameWidth)
            name.frame = NSRect(x: 25, y: middle - oneLine / 2, width: width, height: oneLine)
            badge.frame = NSRect(x: 29 + width, y: middle - 7, width: max(0, right - 29 - width), height: 14)
            badge.alignment = .left
        case .change:
            marker.frame = NSRect(x: 13, y: middle - 8, width: 14, height: 16)
            fileIcon.frame = NSRect(x: 33, y: middle - 7, width: 14, height: 14)
            layoutLabels(from: 53, to: right, height: oneLine)
        case .commit(let commit):
            let bottom = commit.expanded || !commit.last ? bounds.height : middle
            let top = commit.first ? middle : 0
            rail.frame = NSRect(x: 14, y: top, width: 1.5, height: bottom - top)
            rail.layer?.backgroundColor = Theme.cursor.withAlphaComponent(0.72).cgColor
            let diameter: CGFloat = commit.expanded ? 10 : 8
            dot.frame = NSRect(x: 14.75 - diameter / 2, y: middle - diameter / 2, width: diameter, height: diameter)
            dot.layer?.backgroundColor = Theme.cursor.cgColor
            dot.layer?.cornerRadius = diameter / 2
            disclosure.frame = NSRect(x: right - 11, y: 4, width: 11, height: 12)
            right -= 14
            badge.alignment = .center
            let badgeWidth = badge.isHidden ? 0 : min(max(0, (right - 24) * 0.46), ceil((badge.cell?.cellSize ?? badge.intrinsicContentSize).width) + 12)
            badge.frame = NSRect(x: right - badgeWidth, y: 3, width: badgeWidth, height: 16)
            name.frame = NSRect(x: 27, y: 2, width: max(0, right - 29 - badgeWidth), height: oneLine)
            let hashWidth = min(max(0, right - 29), ceil((secondary.cell?.cellSize ?? secondary.intrinsicContentSize).width) + 4)
            secondary.frame = NSRect(x: right - hashWidth, y: bounds.height - 17, width: hashWidth, height: 15)
            detail.frame = NSRect(x: 27, y: bounds.height - 17, width: max(0, right - hashWidth - 34), height: 15)
        case .commitFile:
            rail.frame = NSRect(x: 14, y: 0, width: 1.5, height: bounds.height)
            rail.layer?.backgroundColor = Theme.cursor.withAlphaComponent(0.4).cgColor
            summary.frame = NSRect(x: 28, y: middle - 7, width: 14, height: 14)
            layoutLabels(from: 48, to: right, height: oneLine)
        case .notice:
            if !spinner.isHidden { spinner.frame = NSRect(x: 10, y: middle - 7, width: 14, height: 14) }
            summary.frame = NSRect(x: 10, y: middle - 8, width: 16, height: 16)
            name.frame = NSRect(x: 31, y: middle - oneLine / 2, width: max(0, bounds.width - 39), height: oneLine)
        case .more:
            name.frame = NSRect(x: 10, y: middle - oneLine / 2, width: max(0, right - 10), height: oneLine)
        }
    }

    private func layoutLabels(from start: CGFloat, to end: CGFloat, height: CGFloat) {
        let available = max(0, end - start)
        let nameWidth = ceil((name.cell?.cellSize ?? name.intrinsicContentSize).width) + 4
        let width = detail.isHidden ? available : min(available * 0.82, nameWidth)
        name.frame = NSRect(x: start, y: bounds.midY - height / 2, width: width, height: height)
        detail.frame = NSRect(x: start + width + 5, y: bounds.midY - 8, width: max(0, available - width - 5), height: 16)
    }

    private func statusColor(_ letter: Character) -> NSColor {
        switch letter {
        case "M": .systemOrange
        case "A", "?": .systemGreen
        case "D": .systemRed
        case "R", "C": .systemBlue
        case "U": .systemPurple
        default: .secondaryLabelColor
        }
    }

    private func statusIcon(_ letter: Character) -> String {
        switch letter {
        case "A": "plus.circle"
        case "D": "minus.circle"
        case "R": "arrow.triangle.2.circlepath"
        case "C": "doc.on.doc"
        case "U": "exclamationmark.circle"
        default: "pencil.circle"
        }
    }
}
