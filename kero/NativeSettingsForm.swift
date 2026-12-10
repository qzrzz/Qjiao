//
//  NativeSettingsForm.swift
//  kero
//
//  设置窗口通用的原生 AppKit 分组卡片、表单行、下拉菜单、滑块、导航与悬浮提示组件。
//

import AppKit
import Foundation

/// 顶向下坐标系容器，避免 NSScrollView 内内容倒置。
final class SettingsFlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// 分组卡片中的一行：左侧标题与可选副标题，右侧控件；支持禁用与动态显隐。
final class SettingsRowView: NSView {
    let contentStack = NSStackView()
    private let divider = NSBox()

    init(
        title: String? = nil,
        description: String? = nil,
        trailing: NSView? = nil,
        customContent: NSView? = nil,
        alignment: NSLayoutConstraint.Attribute = .centerY
    ) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        contentStack.orientation = .horizontal
        contentStack.alignment = alignment
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)

        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)

        if let customContent {
            contentStack.addArrangedSubview(customContent)
        } else if let title {
            let textStack = NSStackView()
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 3
            textStack.translatesAutoresizingMaskIntoConstraints = false

            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = .systemFont(ofSize: 13)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byWordWrapping
            titleLabel.maximumNumberOfLines = 0
            titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            textStack.addArrangedSubview(titleLabel)

            if let description, !description.isEmpty {
                let descLabel = NSTextField(wrappingLabelWithString: description)
                descLabel.font = .systemFont(ofSize: 11.5)
                descLabel.textColor = .secondaryLabelColor
                descLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                textStack.addArrangedSubview(descLabel)
            }

            contentStack.addArrangedSubview(textStack)
            let spacer = NSView()
            spacer.translatesAutoresizingMaskIntoConstraints = false
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            contentStack.addArrangedSubview(spacer)

            if let trailing {
                trailing.setContentHuggingPriority(.required, for: .horizontal)
                trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
                contentStack.addArrangedSubview(trailing)
            }
        }

        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),

            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setShowsDivider(_ visible: Bool) {
        divider.isHidden = !visible
    }
}

/// 仿 macOS 系统设置 grouped Form 分区：可选分区标题 + 圆角卡片容器。
final class SettingsSectionCardView: NSView {
    private let outerStack = NSStackView()
    private let cardView = NSView()
    private let rowsStack = NSStackView()
    private var titleLabel: NSTextField?

    init(title: String? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        outerStack.orientation = .vertical
        outerStack.alignment = .leading
        outerStack.spacing = 6
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(outerStack)

        if let title, !title.isEmpty {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            label.textColor = .labelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            titleLabel = label

            let titleContainer = NSView()
            titleContainer.translatesAutoresizingMaskIntoConstraints = false
            titleContainer.addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: titleContainer.topAnchor),
                label.bottomAnchor.constraint(equalTo: titleContainer.bottomAnchor),
                label.leadingAnchor.constraint(equalTo: titleContainer.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(lessThanOrEqualTo: titleContainer.trailingAnchor),
            ])
            outerStack.addArrangedSubview(titleContainer)
        }

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 10
        cardView.layer?.cornerCurve = .continuous
        cardView.layer?.borderWidth = 0.5
        cardView.translatesAutoresizingMaskIntoConstraints = false

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 0
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(rowsStack)

        NSLayoutConstraint.activate([
            rowsStack.topAnchor.constraint(equalTo: cardView.topAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),

            outerStack.topAnchor.constraint(equalTo: topAnchor),
            outerStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            outerStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            outerStack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        outerStack.addArrangedSubview(cardView)
        cardView.widthAnchor.constraint(equalTo: outerStack.widthAnchor).isActive = true
        updateCardAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateCardAppearance()
    }

    func setTitle(_ title: String?) {
        titleLabel?.stringValue = title ?? ""
    }

    func setRows(_ rows: [SettingsRowView]) {
        for view in rowsStack.arrangedSubviews {
            rowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for row in rows {
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }
        refreshVisibleDividers()
    }

    func refreshVisibleDividers() {
        let visibleRows = rowsStack.arrangedSubviews.compactMap { $0 as? SettingsRowView }.filter { !$0.isHidden }
        for (idx, row) in visibleRows.enumerated() {
            row.setShowsDivider(idx < visibleRows.count - 1)
        }
    }

    private func updateCardAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        cardView.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.045 : 0.032).cgColor
        cardView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(isDark ? 0.32 : 0.25).cgColor
    }
}

// MARK: - Controls

/// 回调包装，避免每个控件都写 @objc target。
@MainActor
final class SettingsActionTrampoline: NSObject {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func invoke() {
        handler()
    }
}

private var trampolineAssociationKey: UInt8 = 0

extension NSObject {
    func bindSettingsAction(_ handler: @escaping () -> Void) -> SettingsActionTrampoline {
        let trampoline = SettingsActionTrampoline(handler)
        objc_setAssociatedObject(self, &trampolineAssociationKey, trampoline, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return trampoline
    }
}

/// 设置项 Switch 行，保留描述文本与启用状态同步。
final class SettingsToggleControl: NSObject {
    let switchControl = NSSwitch()
    private var onChange: (Bool) -> Void

    init(isOn: Bool, onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        super.init()
        switchControl.controlSize = .regular
        switchControl.state = isOn ? .on : .off
        switchControl.target = self
        switchControl.action = #selector(toggled)
    }

    func update(isOn: Bool, enabled: Bool = true) {
        switchControl.state = isOn ? .on : .off
        switchControl.isEnabled = enabled
    }

    @objc private func toggled() {
        onChange(switchControl.state == .on)
    }
}

/// 设置项下拉菜单按钮（NSPopUpButton），支持分隔线与禁用条目。
final class SettingsPopUpControl<Value: Equatable>: NSObject {
    enum Entry {
        case item(title: String, value: Value, enabled: Bool = true)
        case separator
    }

    let button = NSPopUpButton(frame: .zero, pullsDown: false)
    private var entries: [Entry] = []
    private var onSelect: (Value) -> Void

    init(entries: [Entry] = [], selected: Value? = nil, onSelect: @escaping (Value) -> Void) {
        self.onSelect = onSelect
        super.init()
        button.controlSize = .regular
        button.target = self
        button.action = #selector(selectionChanged)
        setEntries(entries, selected: selected)
    }

    func setEntries(_ entries: [Entry], selected: Value?) {
        self.entries = entries
        button.menu?.autoenablesItems = false
        button.removeAllItems()
        var selectedIndex = -1
        for (idx, entry) in entries.enumerated() {
            switch entry {
            case .separator:
                button.menu?.addItem(.separator())
            case .item(let title, let value, let enabled):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.isEnabled = enabled
                item.representedObject = idx
                button.menu?.addItem(item)
                if let selected, selected == value {
                    selectedIndex = (button.menu?.numberOfItems ?? 1) - 1
                }
            }
        }
        if selectedIndex >= 0 {
            button.selectItem(at: selectedIndex)
        }
    }

    @objc private func selectionChanged() {
        guard let item = button.selectedItem,
              let idx = item.representedObject as? Int,
              entries.indices.contains(idx),
              case .item(_, let value, let enabled) = entries[idx],
              enabled else { return }
        onSelect(value)
    }
}

/// 滑块 + 等宽数字数值标签 + 可选步进器行，拖拽过程中仅更新数值而不重建宿主视图。
final class SettingsSliderRowControl: NSView {
    let slider = NSSlider()
    let valueLabel = NSTextField(labelWithString: "")
    private var stepper: NSStepper?
    private let range: ClosedRange<Double>
    private let step: Double
    private let formatter: (Double) -> String
    private let onChange: (Double) -> Void
    private var isUpdatingProgrammatically = false

    init(
        title: String,
        description: String? = nil,
        value: Double,
        range: ClosedRange<Double>,
        step: Double,
        valueWidth: CGFloat = 44,
        includeStepper: Bool = false,
        formatter: @escaping (Double) -> String,
        onChange: @escaping (Double) -> Void
    ) {
        self.range = range
        self.step = step
        self.formatter = formatter
        self.onChange = onChange
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 4
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        let controlRow = NSStackView()
        controlRow.orientation = .horizontal
        controlRow.alignment = .centerY
        controlRow.spacing = 10
        controlRow.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        controlRow.addArrangedSubview(titleLabel)

        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderChanged)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        controlRow.addArrangedSubview(slider)

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.widthAnchor.constraint(equalToConstant: valueWidth).isActive = true
        controlRow.addArrangedSubview(valueLabel)

        if includeStepper {
            let st = NSStepper()
            st.minValue = range.lowerBound
            st.maxValue = range.upperBound
            st.increment = step
            st.valueWraps = false
            st.target = self
            st.action = #selector(stepperChanged)
            controlRow.addArrangedSubview(st)
            stepper = st
        }

        rootStack.addArrangedSubview(controlRow)
        controlRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        if let description, !description.isEmpty {
            let descLabel = NSTextField(wrappingLabelWithString: description)
            descLabel.font = .systemFont(ofSize: 11.5)
            descLabel.textColor = .secondaryLabelColor
            rootStack.addArrangedSubview(descLabel)
        }

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        setValue(value)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setValue(_ value: Double) {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        isUpdatingProgrammatically = true
        slider.doubleValue = clamped
        stepper?.doubleValue = clamped
        valueLabel.stringValue = formatter(clamped)
        isUpdatingProgrammatically = false
    }

    private func snapped(_ raw: Double) -> Double {
        guard step > 0 else { return min(max(raw, range.lowerBound), range.upperBound) }
        let steps = ((raw - range.lowerBound) / step).rounded()
        let result = range.lowerBound + steps * step
        // 避免浮点尾数（例如 0.30000000000000004）。
        let rounded = (result * 1000).rounded() / 1000
        return min(max(rounded, range.lowerBound), range.upperBound)
    }

    @objc private func sliderChanged() {
        guard !isUpdatingProgrammatically else { return }
        let next = snapped(slider.doubleValue)
        if abs(slider.doubleValue - next) > 0.0001 {
            slider.doubleValue = next
        }
        stepper?.doubleValue = next
        valueLabel.stringValue = formatter(next)
        onChange(next)
    }

    @objc private func stepperChanged() {
        guard !isUpdatingProgrammatically, let st = stepper else { return }
        let next = snapped(st.doubleValue)
        slider.doubleValue = next
        valueLabel.stringValue = formatter(next)
        onChange(next)
    }
}

/// 带可选色卡预览图标的 Pull-down / Popup 式菜单触发按钮（支持自定义 NSMenu 分组与图标）。
final class SettingsMenuTriggerButton: NSButton {
    var menuProvider: (() -> NSMenu)?
    private let swatchImageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = ""
        bezelStyle = .regularSquare
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        swatchImageView.imageScaling = .scaleProportionallyDown
        swatchImageView.translatesAutoresizingMaskIntoConstraints = false
        swatchImageView.isHidden = true
        stack.addArrangedSubview(swatchImageView)

        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(titleLabel)

        chevronView.image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)
        chevronView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        chevronView.contentTintColor = .secondaryLabelColor
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(chevronView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
        ])

        target = self
        action = #selector(openMenu)
        updateSurface()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSurface()
    }

    func update(title: String, image: NSImage? = nil, enabled: Bool = true) {
        titleLabel.stringValue = title
        titleLabel.textColor = enabled ? .labelColor : .tertiaryLabelColor
        chevronView.contentTintColor = enabled ? .secondaryLabelColor : .tertiaryLabelColor
        isEnabled = enabled
        if let image {
            swatchImageView.image = image
            swatchImageView.isHidden = false
        } else {
            swatchImageView.image = nil
            swatchImageView.isHidden = true
        }
    }

    @objc private func openMenu() {
        guard isEnabled, let menu = menuProvider?() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 2), in: self)
    }

    private func updateSurface() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.07 : 0.045).cgColor
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
    }
}

/// 侧栏导航项按钮（仿系统设置风格：圆角选中底色 + 强调色图标与文字）。
final class SettingsSidebarNavButton: NSView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let rowStack = NSStackView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isSelected = false
    private let onClick: () -> Void

    init(title: String, symbolName: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous

        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 8
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowStack)

        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 18).isActive = true
        rowStack.addArrangedSubview(iconView)

        titleLabel.stringValue = title
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        rowStack.addArrangedSubview(titleLabel)

        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            rowStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, symbolName: String, selected: Bool) {
        titleLabel.stringValue = title
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        isSelected = selected
        setAccessibilityLabel(title)
        setAccessibilityValue(selected ? 1 : 0)
        applyAppearance()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        applyAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onClick()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        if isSelected {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            iconView.contentTintColor = .controlAccentColor
            titleLabel.textColor = .controlAccentColor
            titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        } else {
            layer?.backgroundColor = isHovered
                ? NSColor.labelColor.withAlphaComponent(0.06).cgColor
                : NSColor.clear.cgColor
            iconView.contentTintColor = .labelColor
            titleLabel.textColor = .labelColor
            titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        }
    }
}

/// 带悬停底色与 MacTooltipPresenter 浮窗提示的原生轻量按钮（用于版本号与网站图标）。
final class SettingsHoverTooltipButton: NSView {
    private let label = NSTextField(labelWithString: "")
    private let imageView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var tooltipKey = ""
    private let cornerRadiusValue: CGFloat
    private let onClick: () -> Void

    init(
        text: String? = nil,
        symbolName: String? = nil,
        cornerRadius: CGFloat = 5,
        horizontalPadding: CGFloat = 4,
        verticalPadding: CGFloat = 2,
        fixedSize: NSSize? = nil,
        tooltip: String,
        onClick: @escaping () -> Void
    ) {
        self.cornerRadiusValue = cornerRadius
        self.tooltipKey = tooltip
        self.onClick = onClick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        toolTip = tooltip

        if let text {
            label.stringValue = text
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: topAnchor, constant: verticalPadding),
                label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalPadding),
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPadding),
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPadding),
            ])
        } else if let symbolName {
            imageView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)
            imageView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            imageView.contentTintColor = .secondaryLabelColor
            imageView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
                imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        if let fixedSize {
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: fixedSize.width),
                heightAnchor.constraint(equalToConstant: fixedSize.height),
            ])
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(tooltip)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(text: String? = nil, tooltip: String) {
        if let text { label.stringValue = text }
        tooltipKey = tooltip
        toolTip = tooltip
        setAccessibilityLabel(tooltip)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        applyHoverStyle()
        MacTooltipPresenter.scheduleShow(
            text: tooltipKey,
            shortcut: nil,
            anchor: self,
            position: .top,
            alignment: .center,
            delay: 0.35
        )
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        applyHoverStyle()
        MacTooltipPresenter.hide(for: self)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick()
        }
    }

    private func applyHoverStyle() {
        layer?.backgroundColor = isHovered
            ? NSColor.labelColor.withAlphaComponent(0.12).cgColor
            : NSColor.clear.cgColor
        label.textColor = isHovered ? .labelColor : .secondaryLabelColor
        imageView.contentTintColor = isHovered ? .labelColor : .secondaryLabelColor
    }
}

/// 构造设置页原生 NSMenu 的共享工具（支持分组标题、色卡图标与选中态）。
@MainActor
enum SettingsMenuBuilder {
    static func item(
        title: String,
        image: NSImage? = nil,
        checked: Bool = false,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> NSMenuItem {
        let trampoline = SettingsActionTrampoline(action)
        let menuItem = NSMenuItem(title: title, action: #selector(SettingsActionTrampoline.invoke), keyEquivalent: "")
        menuItem.target = trampoline
        menuItem.representedObject = trampoline
        menuItem.state = checked ? .on : .off
        menuItem.isEnabled = enabled
        if let image {
            menuItem.image = image
            if #available(macOS 27.0, *) {
                menuItem.preferredImageVisibility = .visible
            }
        }
        return menuItem
    }

    static func addSection(title: String, to menu: NSMenu) {
        menu.addItem(NSMenuItem.sectionHeader(title: title))
    }

    static func submenuItem(title: String, menu submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }
}
